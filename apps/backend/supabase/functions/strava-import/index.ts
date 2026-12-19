import { createClient } from 'npm:@supabase/supabase-js@2.120.0';
import type { Database, DbClient } from '../_shared/database.ts';
import { checkRateLimit, checkRateLimitTiered } from '../_shared/rate_limit.ts';
import { readJsonWithLimit } from '../_shared/body_limit.ts';
import { withSentry } from '../_shared/sentry.ts';
import { withCors } from '../_shared/cors.ts';
import { type StravaTokens, refreshStravaToken } from '../_shared/strava.ts';
import {
	deauthorizeStravaToken,
	disconnectStravaLocally,
	liveStravaAthleteHolders,
	ownStravaGrantRevocable,
	type StravaDeauthOutcome,
} from '../_shared/strava_disconnect.ts';
import { publishableKey, secretKey } from '../_shared/api_keys.ts';
import { isExactRedirectAllowed, parseRedirectAllowlist } from '../_shared/redirect_allowlist.ts';
import { backfill } from './backfill.ts';
import { connectRefusal } from './connect_errors.ts';
import {
	connectLinkDecision,
	deauthorizePreviousGrant,
	mayDeauthorizePreviousGrant,
	mayDeauthorizeRefusedGrant,
	type PreviousGrant,
} from './connect_link.ts';
import { refuseConnectorTokens } from '../_shared/connector_token.ts';

// `strava-import` handles two modes, selected by the `action` field:
//
// - `connect` — first-time OAuth handshake. Exchanges the auth code
//   Strava handed the browser for access / refresh tokens and stores
//   them in `integrations`. Triggers an immediate `sync` so the user
//   sees data on first connect.
//
// - `sync` — pulls activities for an already-connected user. Fetches
//   `/api/v3/athlete/activities` paginated back `lookbackDays` days
//   (default 90), and for each running activity upserts a row into
//   `runs` with `source = 'strava'`, keyed by the Strava activity ID
//   (stored in `metadata.strava_id`). Skips activities already ingested
//   so repeat syncs are cheap.
//
// Per-activity ingestion (insert + GPS-stream fetch + Storage upload)
// lives in `../_shared/strava.ts` so the `strava-webhook` EF reuses
// the same path without drift.

Deno.serve(withCors(refuseConnectorTokens(withSentry('strava-import', async (req: Request) => {
	if (req.method !== 'POST') {
		return Response.json({ error: 'method_not_allowed' }, { status: 405 });
	}

	// 4 KB is plenty for both action shapes — `connect` carries a code
	// (~40 chars), scope (~40 chars) and a redirect_uri (~80 chars);
	// `sync` carries action + lookbackDays.
	const guarded = await readJsonWithLimit<Record<string, unknown>>(req, 4096);
	if ('tooLarge' in guarded) return guarded.tooLarge;

	const authHeader = req.headers.get('Authorization');
	if (!authHeader) return Response.json({ error: 'unauthorized' }, { status: 401 });

	const supabase = createClient<Database>(
		Deno.env.get('SUPABASE_URL')!,
		publishableKey(),
		{ global: { headers: { Authorization: authHeader } } },
	);

	const { data: userData } = await supabase.auth.getUser();
	const user = userData.user;
	if (!user) return Response.json({ error: 'unauthorized' }, { status: 401 });

	const body = (guarded.body ?? {}) as Record<string, unknown>;
	// audit/edge-functions Low: require an explicit action. Both the
	// web OAuth callback (`apps/web/src/lib/strava.ts:73`) and the
	// mobile sync caller (`packages/api_client/.../api_client.dart:2511`)
	// now send `action` explicitly, so the prior `body.code ? 'connect'`
	// implicit-routing fallback was retired in /audit/all 2026-05-07.
	const action = body.action as string | undefined;
	if (action !== 'connect' && action !== 'sync' && action !== 'disconnect') {
		return Response.json(
			{ error: 'invalid_action', expected: ['connect', 'sync', 'disconnect'] },
			{ status: 400 },
		);
	}

	// Validate body shape per action before any side effects, and hand each
	// handler the VALIDATED value rather than let it re-read the untyped bag.
	// The checks and the call sites used to read `body.<field>` independently,
	// so nothing tied what ran to what had been checked: the bounds test read
	// `body.lookbackDays` while `handleSync` read it again through `?? 90`,
	// and the only thing that rejected a JSON `null` was `Number.isInteger`
	// happening to sit first in the `||` chain below. Re-order that chain so a
	// bound comes first — the natural edit — and `null` reached the epoch
	// arithmetic, where `null * 86400_000` is 0: the backfill would look back
	// to this instant and report success having imported nothing. The explicit
	// `typeof` test is what makes the refusal deliberate instead.
	let code = '';
	let scope = '';
	let redirectUri = '';
	// Absent means the 90-day default, which is what the web + mobile clients
	// send explicitly anyway.
	let lookbackDays = 90;
	if (action === 'connect') {
		if (typeof body.code !== 'string' || body.code.length === 0) {
			return connectRefusal('invalid_code', 400);
		}
		if (typeof body.scope !== 'string') {
			return connectRefusal('invalid_scope', 400);
		}
		if (typeof body.redirect_uri !== 'string') {
			return connectRefusal('invalid_redirect_uri', 400);
		}
		code = body.code;
		scope = body.scope;
		redirectUri = body.redirect_uri;
	} else if (action === 'sync') {
		if (body.lookbackDays !== undefined) {
			const requested = body.lookbackDays;
			if (
				typeof requested !== 'number' ||
				!Number.isInteger(requested) ||
				requested <= 0 ||
				requested > 365
			) {
				return Response.json({ error: 'invalid_lookback_days' }, { status: 400 });
			}
			lookbackDays = requested;
		}
	}

	// Connect is one-shot per user (re-running just rotates tokens),
	// so 10/h is plenty and tier doesn't matter. Sync is the heavy
	// path: free 4/h, pro 16/h. Strava's own per-user budget is
	// 100 requests / 15 min and our backfill walks ~20 pages per call;
	// the pro 16/h still stays well inside that envelope while
	// removing the "refresh again in an hour" UX friction for paying
	// users.
	// Every action is fail-closed, `sync` most of all. It used to be the one
	// exception here, on the grounds that it is "idempotent and read-mostly" —
	// but the resource a sync spends is not ours: it walks ~20 pages of Strava's
	// API and uploads a track per activity against Strava's PER-APPLICATION
	// budget, which every user of this deployment shares. The posture was
	// therefore inverted relative to the helper's own rule, guarding the two
	// cheap single-write actions and dropping the guard on the expensive one.
	// And the fail-open buys nothing even for the caller: the RPC that failed is
	// `check_rate_limit` on the SAME database this import must then write its
	// runs rows to, so letting the request through spends third-party quota on a
	// walk that ends in a 500 at the insert (decisions § 974).
	const denied = action === 'connect'
		? await checkRateLimit(supabase, user.id, 'strava-import:connect', 10, 3600, {
			failClosed: true,
		})
		: action === 'disconnect'
			? await checkRateLimit(supabase, user.id, 'strava-import:disconnect', 10, 3600, {
				failClosed: true,
			})
			: await checkRateLimitTiered(supabase, user.id, 'strava-import:sync', 4, 16, 3600, {
				failClosed: true,
			});
	if (denied) return denied;

	// A switch over the narrowed union rather than three `if`s and a trailing
	// `unknown_action`: that fallthrough was as unreachable as `handleConnect`'s
	// own `if (!code)` was, and a shape the compiler proves exhaustive cannot
	// grow a fourth one.
	switch (action) {
		case 'connect':
			return handleConnect(supabase, user.id, code, scope, redirectUri);
		case 'sync':
			return handleSync(supabase, user.id, lookbackDays);
		case 'disconnect':
			return handleDisconnect(supabase, user.id);
	}
}))));

// audit/strava May 2026 High #1 — user-initiated Disconnect must
// (a) revoke at Strava's end so the token can't be replayed,
// (b) wipe the vault rows so the operator can't read decoded
// secrets at rest, (c) stamp `disconnected_at` so the UI shows
// Reconnect Strava. Pre-fix the disconnect path was a bare DELETE
// FROM integrations — left vault secrets orphaned + Strava-side
// connection live indefinitely.
async function handleDisconnect(
	_userScopedSupabase: DbClient,
	userId: string,
): Promise<Response> {
	// `delete_user_provider_secrets` is GRANTed to service_role only
	// (migration 20261005_001) — the user-scoped client would 42501
	// on the RPC. The user-scoped client gated the caller's identity
	// at the EF entrypoint; from here on we run as service-role on
	// `userId`. The other writes here (vault read via DEFINER RPC,
	// integrations UPDATE on the user's own row) are reachable from
	// either, so consolidating on one client keeps the path uniform.
	const supabase = createClient<Database>(
		Deno.env.get('SUPABASE_URL')!,
		secretKey(),
	);

	const { data: tokenRows } = await supabase.rpc('get_integration_tokens', {
		p_user_id: userId,
		p_provider: 'strava',
	});
	const tokenRow = tokenRows?.[0];

	// Decided before the refresh below, so a shared grant is not refreshed
	// for a revoke that will not happen (see the deauthorize step).
	const grant = await ownStravaGrantRevocable(supabase, userId);

	// audit/strava L6 — best-effort pre-deauth refresh. If the
	// stored access token is expired, deauth would 401 and we'd
	// record `'failed'` while the upstream connection persists.
	// Refresh first; swallow failures so the deauth attempt still
	// runs with whatever token we have.
	let accessToken = (tokenRow?.access_token ?? '') as string;
	if (grant === 'revoke' && tokenRow?.refresh_token && tokenRow.token_expiry) {
		const expiryMs = new Date(tokenRow.token_expiry as string).getTime();
		if (Date.now() + 60_000 > expiryMs) {
			try {
				const fresh = await refreshStravaToken(
					supabase,
					userId,
					tokenRow.refresh_token as string,
				);
				if (fresh) accessToken = fresh;
			} catch (_) {
				/* fall through with stale token — best-effort */
			}
		}
	}

	// POST /oauth/deauthorize — Strava revokes the access token at
	// their end. Best-effort: a 401 here is fine (the token aged out
	// before we got around to disconnecting); a 5xx outage just
	// means Strava's side stays live a bit longer.
	//
	// A deauthorize revokes the athlete's WHOLE grant to this app, so it
	// is skipped when another account still holds the same athlete live
	// (a duplicate that predates the unique index, decisions § 2622):
	// that account would lose its link too. The local disconnect below
	// runs either way. 'skipped' when shared (nothing of ours to revoke
	// that is not also theirs); 'failed' when the holder lookup failed,
	// because the grant may then still be live and nobody revoked it.
	const stravaDeauthOutcome: StravaDeauthOutcome = grant === 'revoke'
		? await deauthorizeStravaToken(accessToken)
		: grant === 'shared'
		? 'skipped'
		: 'failed';

	const result = await disconnectStravaLocally(supabase, userId, 'user_initiated');
	if (result !== 'ok') {
		return Response.json({ error: result }, { status: 500 });
	}

	return Response.json({ ok: true, strava_deauth: stravaDeauthOutcome });
}

async function handleConnect(
	supabase: DbClient,
	userId: string,
	code: string,
	_clientClaimedScope: string,
	redirectUri: string,
): Promise<Response> {
	// We don't trust the client-supplied `scope` field — it's just a
	// hint Strava's redirect echoed back, and a man-in-the-middle on
	// that redirect could rewrite it. The authoritative scope comes
	// from Strava's /oauth/token response and is checked after the
	// exchange below.

	// Pin the redirect_uri the client claims it used. Strava's
	// /oauth/authorize already enforces that callbacks land on the
	// registered domain (`Authorization Callback Domain`), but that
	// validation is path-prefix loose — any path under our domain
	// counts. A code captured from an unrelated path under our domain
	// (e.g. an old or experimental route that got a code in its query
	// string) would still token-exchange. The allow-list pins the
	// exchange to an explicit set of redirect URIs declared via env,
	// closing that window. We never call Strava with this value
	// (Strava's token endpoint ignores redirect_uri); it's purely a
	// client-claim assertion against our own allow-list.
	//
	// Fail closed when unset — matches the secret-gated webhooks
	// (CRON_SECRET, REVENUECAT_WEBHOOK_SECRET, STRAVA_WEBHOOK_SECRET)
	// which 503 on missing config. A silent fall-through to "allow
	// any redirect" would defeat the remediation in a single missed
	// `supabase secrets set`.
	const allowed = parseRedirectAllowlist(Deno.env.get('STRAVA_ALLOWED_REDIRECTS'));
	if (allowed.length === 0) {
		return connectRefusal('strava_not_configured', 503);
	}
	if (!isExactRedirectAllowed(redirectUri, allowed)) {
		// audit/strava May 2026 Low #1 — debug log only on the host
		// part of the URL (NOT the path or query — those can carry the
		// OAuth code in some malformed callers). Lets an operator
		// diagnose a `STRAVA_ALLOWED_REDIRECTS` typo during cutover
		// without dumping anything sensitive into logs.
		let receivedHost = '<unparseable>';
		try {
			receivedHost = redirectUri ? new URL(redirectUri).host : '<missing>';
		} catch (_) {
			/* keep <unparseable> */
		}
		console.warn('strava-import: redirect_uri mismatch', {
			received_host: receivedHost,
			allowed_count: allowed.length,
		});
		return connectRefusal('invalid_redirect_uri', 400);
	}

	const tokenResponse = await fetch('https://www.strava.com/oauth/token', {
		method: 'POST',
		headers: { 'Content-Type': 'application/json' },
		body: JSON.stringify({
			client_id: Deno.env.get('STRAVA_CLIENT_ID'),
			client_secret: Deno.env.get('STRAVA_CLIENT_SECRET'),
			code,
			grant_type: 'authorization_code',
		}),
	});

	if (!tokenResponse.ok) {
		// Don't log Strava's response body — it can echo our client_id
		// and partial code state, both of which are credential-adjacent
		// and shouldn't sit in function logs. The status alone is
		// enough to debug a real exchange failure.
		console.error('strava-import: token exchange failed', { status: tokenResponse.status });
		return connectRefusal('strava_token_exchange_failed', 502);
	}

	const tokens = (await tokenResponse.json()) as StravaTokens;

	// Authoritative scope check, against Strava's response — not the
	// client-claimed `scope` field (which a MITM on the redirect can
	// forge). Strava returns the actually-granted scopes here; if
	// `activity:read_all` is missing, the backfill below would
	// silently 401 every page and the user would see "connected,
	// 0 imports" instead of a useful "missing permission, please
	// reconnect" prompt. A code, not a sentence: the clients word it.
	//
	// Who else holds this athlete is read first, with the secret key because
	// it crosses users (RLS shows the caller only their own row). A Strava
	// deauthorize revokes the athlete's whole grant to this app, so the
	// just-issued grant is revoked on a missing-scope refusal only when no
	// live integration holds the athlete, and never on an already-linked one:
	// there it would cut the other account off (decisions § 2622).
	const athleteId = String(tokens.athlete.id);
	const admin = createClient<Database>(Deno.env.get('SUPABASE_URL')!, secretKey());
	const holders = await liveStravaAthleteHolders(admin, athleteId);
	const grantedScopes = (tokens.scope ?? '').split(',').map((s) => s.trim()).filter(Boolean);
	if (!grantedScopes.includes('activity:read_all')) {
		if (mayDeauthorizeRefusedGrant(holders)) {
			const outcome = await deauthorizeStravaToken(tokens.access_token);
			if (outcome !== 'ok') console.warn('strava-import: refused grant not revoked', { outcome });
		}
		return connectRefusal('missing_scope', 400);
	}
	switch (connectLinkDecision(userId, holders)) {
		case 'already_linked':
			return connectRefusal('strava_already_linked', 409);
		case 'lookup_failed':
			return connectRefusal('store_integration_failed', 500);
		case 'proceed':
			break;
	}

	// The grant this connect replaces, read before Vault is overwritten and
	// revoked once the new one is stored. Best effort throughout: nothing here
	// can fail the reconnect.
	const previous = await readPreviousGrant(supabase, userId);
	const previousHolders = previous && previous.externalId !== athleteId
		? await liveStravaAthleteHolders(admin, previous.externalId)
		: { status: 'ok' as const, userIds: [] };

	// Upsert non-secret fields (external_id, scope) directly; the
	// access / refresh tokens go to Vault via set_integration_tokens.
	// Persist the *granted* scope, not the client-claimed value.
	//
	// `sync_cursor` is cleared because a connect starts a fresh 90-day walk:
	// a resume point left by the previous connection describes a window of a
	// possibly different athlete's list, and honouring it would skip the
	// backfill this connect exists to run.
	const { error: upsertErr } = await supabase.from('integrations').upsert(
		{
			user_id: userId,
			provider: 'strava',
			external_id: athleteId,
			scope: tokens.scope ?? '',
			sync_cursor: null,
			disconnected_at: null,
			disconnected_reason: null,
		},
		{ onConflict: 'user_id,provider' },
	);
	if (upsertErr) {
		// integrations_live_external_id_uniq: another connect of the same
		// athlete committed between the holder lookup and this write.
		if (upsertErr.code === '23505') return connectRefusal('strava_already_linked', 409);
		console.error('strava-import: integrations upsert failed:', upsertErr?.message ?? String(upsertErr));
		return connectRefusal('store_integration_failed', 500);
	}

	const { error: tokErr } = await supabase.rpc('set_integration_tokens', {
		p_user_id: userId,
		p_provider: 'strava',
		p_access_token: tokens.access_token,
		p_refresh_token: tokens.refresh_token,
		p_token_expiry: new Date(tokens.expires_at * 1000).toISOString(),
	});
	if (tokErr) {
		// audit/strava May 2026 Medium #5 — the vault.update_secret
		// upstream message can embed the secret's label
		// (`integration_access_<uuid>_<provider>`), leaking the user
		// UUID into the log aggregator. Strip the label pattern.
		const msg = (tokErr?.message ?? String(tokErr))
			.replace(/integration_(access|refresh)_[0-9a-f-]{8,}_[a-z_]+/gi, 'integration_<provider>_<redacted>');
		console.error('strava-import: set_integration_tokens RPC failed', {
			rpc: 'set_integration_tokens',
			error_class: 'vault_write',
			error: msg,
		});
		return connectRefusal('store_tokens_failed', 500);
	}

	if (mayDeauthorizePreviousGrant(userId, previous, athleteId, previousHolders)) {
		try {
			const outcome = await deauthorizePreviousGrant(previous!, {
				id: Deno.env.get('STRAVA_CLIENT_ID'),
				secret: Deno.env.get('STRAVA_CLIENT_SECRET'),
			});
			if (outcome !== 'ok') console.warn('strava-import: previous grant not revoked', { outcome });
		} catch (err) {
			console.warn('strava-import: previous grant revoke threw', {
				error: err instanceof Error ? err.name : 'unknown',
			});
		}
	}

	// First-time connects always trigger a backfill so the user sees data
	// immediately. 90 days is a sensible default — Strava's athlete list
	// goes much further back but that's rarely what someone wants on day
	// one.
	// The runs are written by the service role so a provenance Strava reports
	// is server-written (decisions § 2623); reads stay on the caller's client.
	const result = await backfill(supabase, userId, tokens.access_token, 90, {
		client: admin,
		callerId: userId,
	});
	return Response.json({ ...result, athlete_id: athleteId });
}

/// The caller's live Strava link and its stored tokens, or null. Any read
/// failure is null: the previous grant then simply is not revoked.
async function readPreviousGrant(supabase: DbClient, userId: string): Promise<PreviousGrant | null> {
	try {
		const { data: row } = await supabase
			.from('integrations')
			.select('external_id, disconnected_at')
			.eq('user_id', userId)
			.eq('provider', 'strava')
			.maybeSingle();
		if (!row?.external_id || row.disconnected_at !== null) return null;
		const { data: tokenRows } = await supabase.rpc('get_integration_tokens', {
			p_user_id: userId,
			p_provider: 'strava',
		});
		const t = tokenRows?.[0];
		return {
			externalId: row.external_id,
			accessToken: (t?.access_token as string | null | undefined) ?? null,
			refreshToken: (t?.refresh_token as string | null | undefined) ?? null,
			tokenExpiry: (t?.token_expiry as string | null | undefined) ?? null,
		};
	} catch (_) {
		return null;
	}
}

async function handleSync(
	supabase: DbClient,
	userId: string,
	lookbackDays: number,
): Promise<Response> {
	const { data: tokenRows, error: tokenErr } = await supabase.rpc(
		'get_integration_tokens',
		{ p_user_id: userId, p_provider: 'strava' },
	);
	const tokenRow = tokenRows?.[0];
	if (tokenErr || !tokenRow?.access_token) {
		return Response.json({ error: 'strava_not_connected' }, { status: 400 });
	}

	let accessToken = tokenRow.access_token as string;

	// Refresh on-demand if the stored token is within 5 minutes of expiry.
	// This path runs independently of the scheduled refresh job so an
	// ad-hoc sync after a long gap still works.
	//
	// /audit/strava May 2026 Medium #4: a null `refreshed` means the
	// Strava refresh endpoint returned 4xx (revoked grant) or 5xx
	// (transient). The handler used to silently proceed with the stale
	// access token; the next page fetch 401'd and we'd return "imported
	// 0, skipped 0" with no signal to the user that they need to
	// reconnect. Surface the failure as a structured 401 so the UI can
	// prompt Reconnect Strava — matches the shape of `strava_not_connected`
	// 400 above. The token-refresh cron (Go worker handler_token_refresh)
	// stamps `disconnected_at` on a 4xx refresh; the next sync attempt
	// won't even reach this branch.
	if (tokenRow.token_expiry) {
		const expiryMs = new Date(tokenRow.token_expiry as string).getTime();
		if (Date.now() + 300_000 > expiryMs) {
			const refreshed = await refreshStravaToken(supabase, userId, tokenRow.refresh_token as string);
			if (!refreshed) {
				return Response.json(
					{ error: 'refresh_failed', reconnect_required: true },
					{ status: 401 },
				);
			}
			accessToken = refreshed;
		}
	}

	// As in handleConnect: the service role writes the runs, the caller reads.
	const importWriter = createClient<Database>(Deno.env.get('SUPABASE_URL')!, secretKey());
	const result = await backfill(supabase, userId, accessToken, lookbackDays, {
		client: importWriter,
		callerId: userId,
	});
	return Response.json(result);
}
