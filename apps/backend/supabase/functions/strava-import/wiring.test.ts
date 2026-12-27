/// Run with `cd apps/backend && deno test --allow-read supabase/functions/strava-import/wiring.test.ts`.
///
/// Source-grep guards in the `delete-account/wiring.test.ts` idiom. The
/// handler needs a live Supabase + a real Strava grant to exercise, so what
/// is checked here is the SHAPE the validation has to keep: the value each
/// handler runs on is the value that was validated, not a second read of the
/// untyped request bag.

import { assert } from 'https://deno.land/std@0.224.0/assert/mod.ts';

const SRC = await Deno.readTextFile(new URL('./index.ts', import.meta.url));
const WALK = await Deno.readTextFile(new URL('./backfill.ts', import.meta.url));

Deno.test('the sync handler runs on the validated lookback, not a re-read of the body', () => {
	// The bound check and the call site used to read `body.lookbackDays`
	// independently — the check tested it, then `handleSync(..., body
	// .lookbackDays ?? 90)` went back to the bag for it. Nothing tied the two,
	// and only `Number.isInteger` stood between a JSON `null` and the epoch
	// arithmetic: reorder that `||` chain so a bound came first and `null`
	// reached `backfill`, where `null * 86400_000` is 0 and the sync silently
	// looks back to this instant and imports nothing.
	assert(
		/return handleSync\(supabase, user\.id, lookbackDays\);/.test(SRC),
		'handleSync must be handed the validated `lookbackDays` local, not an expression ' +
			'that reads `body.lookbackDays` a second time',
	);
	assert(
		!/handleSync\([^)]*body\.lookbackDays/.test(SRC),
		'handleSync must not read `body.lookbackDays` — the bag is untyped and unvalidated ' +
			'at that point',
	);
	assert(
		/typeof requested !== 'number'/.test(SRC),
		"the lookback validation must narrow with an explicit `typeof ... !== 'number'` " +
			'test; leaning on `Number.isInteger` alone to reject a JSON `null` makes the ' +
			'refusal an accident of clause order',
	);
});

Deno.test('the connect handler runs on the validated strings, not a re-read of the body', () => {
	// Same shape, same reason: `body.code` / `body.scope` / `body.redirect_uri`
	// were type-checked in one block and read again at the call site in
	// another, so the values passed on were never the narrowed ones.
	assert(
		/return handleConnect\(supabase, user\.id, code, scope, redirectUri\);/.test(SRC),
		'handleConnect must be handed the validated locals',
	);
	assert(
		!/handleConnect\([^)]*body\./.test(SRC),
		'handleConnect must not read the request bag directly',
	);
});

Deno.test('the connect code is validated where it is read, not inside the handler', () => {
	// `handleConnect` carried an `if (!code) return missing_code` that could
	// never fire: the top level rejects a non-string or an empty `code` before
	// the handler is called at all. Deleting the branch is only safe while the
	// check it duplicated is still there, so pin that instead.
	assert(
		/typeof body\.code !== 'string' \|\| body\.code\.length === 0/.test(SRC),
		'the top level must reject a non-string or empty `code` — `handleConnect` no ' +
			'longer re-checks it',
	);
	assert(
		!/missing_code/.test(SRC),
		'`handleConnect` must not re-check `code`: the branch is unreachable and reads ' +
			'as though the validation above it were optional',
	);
});

Deno.test('only an end-of-window exit may report the backfill as complete', () => {
	// The page loop has seven exits and five of them leave activities in the
	// lookback window unfetched: Strava throttling us (429/503), an upstream
	// error, a transport failure, a malformed page body, and the 20-page safety
	// cap. Only the throttle case ever carried a field, so the others reported
	// a truncated import as a finished one. `complete` is the field that says
	// otherwise, and it may only be raised on the two exits that reached the
	// end of the window — an empty page and a short page.
	const raises = WALK.match(/windowDone = true;/g) ?? [];
	assert(
		raises.length === 2,
		`exactly two exits may set \`windowDone = true\` (an empty page and a short ` +
			`page); found ${raises.length}. A new \`windowDone = true\` on an error or ` +
			`cap path re-opens the bug: a truncated import reported as a finished one.`,
	);
	assert(
		/const complete = windowDone && !rateLimited && !owed\.unread && owed\.remaining === 0;/.test(WALK),
		'a throttled sync, or one that leaves a track owed or could not count them, must not report itself complete',
	);
	assert(
		/resumable: !complete &&/.test(WALK),
		'`backfill` must return `resumable` alongside `complete` — a client cannot ' +
			'fail closed on a field the function never sends',
	);
});

Deno.test('a transport failure is a truncation, not an escape', () => {
	// `fetch` rejects on DNS / TLS / a dropped connection and `resp.json()` on
	// an HTML error page from anything in front of Strava. Both used to
	// propagate past `handleSync` into `withSentry`, which answers 500
	// `internal_error` — the one truncation shape `complete` could not describe,
	// because it never reached the return.
	assert(
		/try \{\s*\n\s*const resp = await fetch\(url,/.test(WALK),
		'the page fetch + its JSON parse must sit inside a try/catch, or a transport ' +
			'failure discards every count the walk had earned',
	);
	assert(
		/\} catch \(err\) \{\s*\n\s*console\.warn\('strava backfill transport error'/.test(WALK),
		'the transport catch must break the walk rather than rethrow',
	);
});

Deno.test('last_sync_at is stamped, and the resume point cleared, only on a finished window', () => {
	// Both integration tiles render `last_sync_at` as "Last synced <ago>".
	// Stamping it after a truncated backfill is a second, independent claim
	// that the import finished — and it survives the toast the runner
	// dismissed. The resume cursor is the mirror of the same rule: a finished
	// window subsumes any point inside it, and a cursor left behind would
	// narrow every later sync to a window that is already done.
	assert(
		/if \(complete\) patch\.last_sync_at = new Date\(now\(\)\)\.toISOString\(\);/.test(WALK),
		'the `last_sync_at` stamp must sit inside an `if (complete)` guard',
	);
	assert(
		/if \(windowDone\) \{[^}]*patch\.sync_cursor = null;/s.test(WALK),
		'a finished window must clear `sync_cursor`',
	);
	assert(
		/\} else if \(nextCursor\) \{\s*\n\s*patch\.sync_cursor = serialiseSyncCursor\(nextCursor\);/
			.test(WALK),
		'a resume point may only be written on a truncated walk',
	);
});

Deno.test('the dev allow-list carries the callback the mobile clients send', async () => {
	// The mobile connect flow posts `kStravaCallbackUri`, and the comparison in
	// `_shared/redirect_allowlist.ts` is whole-string. A list carrying only the
	// web callback answers an in-app connect with 400 `invalid_redirect_uri`
	// whatever the developer registered with Strava — and `.env.example` is
	// what an operator copies to configure production.
	const dart = await Deno.readTextFile(
		new URL('../../../../mobile_android/lib/strava.dart', import.meta.url),
	);
	const scheme = dart.match(/kStravaCallbackScheme = '([^']+)'/)?.[1];
	assert(scheme, 'mobile_android/lib/strava.dart no longer declares kStravaCallbackScheme');
	const expected = `${scheme}://strava-callback`;
	assert(
		dart.includes(`kStravaCallbackUri = '$kStravaCallbackScheme://strava-callback'`),
		'kStravaCallbackUri is no longer the scheme plus /strava-callback — this guard ' +
			'reconstructs it and would now be pinning the wrong URI',
	);
	for (const envFile of ['.env.development', '.env.example']) {
		const src = await Deno.readTextFile(new URL(`../../../${envFile}`, import.meta.url));
		const line = src.match(/^STRAVA_ALLOWED_REDIRECTS=(.*)$/m)?.[1] ?? '';
		assert(
			line.split(',').map((v) => v.trim()).includes(expected),
			`${envFile}'s STRAVA_ALLOWED_REDIRECTS must contain ${expected}. Found: ${line}`,
		);
	}
});

function connectHandler(): string {
	const start = SRC.indexOf('async function handleConnect(');
	assert(start >= 0, 'handleConnect moved');
	const end = SRC.indexOf('\nasync function ', start + 1);
	return SRC.slice(start, end < 0 ? undefined : end);
}

Deno.test('a connect checks who holds the athlete before it writes, and refuses another owner', () => {
	const h = connectHandler();
	const lookup = h.indexOf('liveStravaAthleteHolders(admin, athleteId)');
	const decision = h.indexOf('connectLinkDecision(userId, holders)');
	const store = h.indexOf('storeStravaLink(supabase, admin, userId, athleteId, tokens)');
	assert(lookup !== -1 && decision !== -1 && store !== -1, 'the holder lookup, decision and store must all be present');
	assert(lookup < decision && decision < store, 'the athlete-holder check must run before the integration is written');
	assert(h.includes("connectRefusal('strava_already_linked', 409)"), 'another owner is a coded 409 refusal');
	assert(h.includes("const admin = createClient<Database>(Deno.env.get('SUPABASE_URL')!, secretKey())"),
		'the holder lookup crosses users, so it needs the secret key, not the RLS-scoped client');
});

Deno.test('the missing-scope refusal revokes the just-issued grant only through the holder guard', () => {
	const h = connectHandler();
	const scope = h.indexOf("if (!grantedScopes.includes('activity:read_all')) {");
	const refusal = h.indexOf("connectRefusal('missing_scope', 400)", scope);
	assert(scope !== -1 && refusal > scope);
	const region = h.slice(scope, refusal);
	const guard = region.indexOf('mayDeauthorizeRefusedGrant(holders)');
	const revoke = region.indexOf('deauthorizeStravaToken(tokens.access_token)');
	assert(guard !== -1 && revoke > guard, 'the revoke must sit inside the holder guard, before the refusal');
});

Deno.test('the previous grant is read before Vault is overwritten and revoked only after the new one is stored', () => {
	const h = connectHandler();
	const read = h.indexOf('readPreviousGrant(supabase, userId)');
	const store = h.indexOf('storeStravaLink(');
	const storeFailed = h.indexOf("connectRefusal('store_tokens_failed', 500)");
	const revoke = h.indexOf('deauthorizePreviousGrant(previous!');
	assert(read !== -1 && store !== -1 && revoke !== -1);
	assert(read < store, 'the old tokens must be read before storeStravaLink replaces them');
	assert(storeFailed < revoke, 'a failed store keeps the old grant: the revoke comes after it');
	const guarded = h.slice(h.indexOf('if (mayDeauthorizePreviousGrant(', storeFailed), revoke);
	assert(guarded.includes('try {'), 'the revoke is best effort and cannot fail the reconnect');
});

Deno.test('Disconnect revokes through the shared deauthorize helper', () => {
	assert(SRC.includes("grant === 'revoke'\n\t\t? link.accessToken\n\t\t\t? await deauthorizeStravaToken(link.accessToken)\n\t\t\t: await tokenlessDeauthOutcome(supabase, userId)"),
		'with no stored token the live link decides whether the grant may remain');
	assert(SRC.indexOf('tokenlessDeauthOutcome(supabase, userId)') < SRC.indexOf("disconnectStravaLocally(supabase, userId, link.updatedAt, stravaDeauthOutcome)"),
		'the live link is read before the row is stamped disconnected');
	assert(!SRC.includes("fetch('https://www.strava.com/oauth/deauthorize'"),
		'the deauthorize call lives in _shared/strava_disconnect.ts only');
});

Deno.test('Disconnect revokes the grant only when no other live link holds the athlete', () => {
	const start = SRC.indexOf('async function handleDisconnect(');
	const end = SRC.indexOf('async function handleConnect(');
	assert(start !== -1 && end > start);
	const h = SRC.slice(start, end);
	const seen = h.indexOf('readStravaLinkSeen(supabase, userId)');
	assert(seen !== -1 && seen < h.indexOf('refreshStravaToken('), 'the link to end is read before Strava is asked anything');
	const check = h.indexOf('ownStravaGrantRevocable(supabase, userId)');
	const refresh = h.indexOf('refreshStravaToken(');
	const revoke = h.indexOf('deauthorizeStravaToken(link.accessToken)');
	const local = h.indexOf("disconnectStravaLocally(supabase, userId, link.updatedAt, stravaDeauthOutcome)");
	assert(check !== -1 && refresh !== -1 && revoke !== -1 && local !== -1);
	assert(check < refresh, 'the holder check runs before the refresh, so a shared grant is not refreshed');
	assert(h.includes("grant === 'revoke' && link.refreshToken"), 'the refresh runs only for a revoke');
	assert(revoke < local, 'the local disconnect still runs after the (possibly skipped) revoke');
	assert(!/if \(grant[^)]*\)\s*\{?\s*return/.test(h), 'a shared or unknown grant must not skip the local disconnect');
	assert(h.includes(": grant === 'shared'\n\t\t? 'skipped'\n\t\t: 'failed';"),
		'a shared grant reports skipped and a failed holder lookup reports failed');
});

Deno.test('both backfill call sites hand the walk a service-role writer for the runs', () => {
	// A provenance Strava reports is server-written only when the service role
	// inserts the run (trigger runs_keep_import_provenance, decisions § 2623).
	// backfill's writer defaults to the reader for the unit suites, so a call
	// site that drops the fifth argument would silently write as the runner.
	// Each passes a `{ client, callerId }` writer bound to the handler's owner
	// id (the `user.id` pinned below), so backfill / ingestActivity refuse a
	// run for anyone else.
	const calls = [...SRC.matchAll(/await backfill\(([\s\S]*?)\);/g)].map((m) => m[1]);
	assert(calls.length === 2, `expected the connect and sync call sites, found ${calls.length}`);
	for (const args of calls) {
		assert(/^supabase, userId, /.test(args), `backfill(${args}) must read with the caller client for \`userId\``);
		const writer = /\{\s*client: (\w+),\s*callerId: userId,?\s*\}$/.exec(args.trim())?.[1];
		assert(writer !== undefined && writer !== 'supabase', `backfill(${args}) must pass { client, callerId: userId } with a client other than the caller's`);
		assert(
			new RegExp(`const ${writer} = createClient<Database>\\(Deno\\.env\\.get\\('SUPABASE_URL'\\)!, secretKey\\(\\)\\);`).test(SRC),
			`the writer \`${writer}\` must be built from the secret key`,
		);
	}
	assert(
		/if \(writer\) assertServiceWriteForCaller\(userId, writer\.callerId\);/.test(WALK),
		"backfill must check the writer's caller before any read or write",
	);
	assert(/await ingestActivity\(\s*writer\?\.client \?\? supabase,\s*userId,[\s\S]*?writer\?\.callerId,[^;]*?\);/.test(WALK), 'the walk must ingest through its writer, naming its caller');
});

Deno.test('the run owner is the signed-in caller, never a value from the request body', () => {
	// The import writes runs with a service-role client, which RLS does not
	// check, so the owner id it writes for must come from the JWT alone.
	// Positive first: the id is read off `auth.getUser()` and each handler is
	// handed `user.id`.
	assert(
		/const \{ data: userData \} = await supabase\.auth\.getUser\(\);\s*const user = userData\.user;/.test(SRC),
		'the caller must be resolved from the JWT with `supabase.auth.getUser()`',
	);
	for (const handler of ['handleConnect', 'handleSync', 'handleDisconnect']) {
		assert(
			new RegExp(`return ${handler}\\(supabase, user\\.id[,)]`).test(SRC),
			`${handler} must be handed \`user.id\` as its owner id`,
		);
	}
	// The body is read through `body.<field>`; none of those may name a user.
	const bodyFields = [...SRC.matchAll(/\bbody\.([A-Za-z_]+)/g)].map((m) => m[1]);
	assert(bodyFields.includes('action') && bodyFields.includes('code'), 'fixture: the body reads were found');
	for (const field of bodyFields) {
		assert(!/user|owner|sub|athlete/i.test(field), `index.ts must not read \`body.${field}\``);
	}
	assert(!/body\[/.test(SRC), 'index.ts must not index the body bag dynamically');
});

Deno.test('the sync reads tokens of a live link only', () => {
	const start = SRC.indexOf('async function handleSync(');
	const body = SRC.slice(start, SRC.indexOf('\n}\n', start));
	assert(start >= 0 && body.includes('readLiveStravaTokens('));
	assert(!body.includes('get_integration_tokens'));
});

Deno.test('the connect exchanges its code through the tested exchange, after the redirect check', () => {
	// `connect_exchange.test.ts` covers what Strava may answer. Here: the
	// handler has no second, unchecked call to the token endpoint, a failed
	// exchange is the coded refusal, and the code is not spent on a redirect
	// the allow-list refused.
	const start = SRC.indexOf('async function handleConnect(');
	const body = SRC.slice(start, SRC.indexOf('\n}\n', start));
	const exchanged = body.indexOf('await exchangeStravaCode(code, client)');
	assert(start >= 0 && exchanged >= 0, 'handleConnect must call exchangeStravaCode with the validated code');
	assert(!/fetch\([^)]*oauth\/token/.test(SRC), 'index.ts must not call the token endpoint itself');
	assert(
		/if \(!exchange\.ok\) \{[\s\S]*?return connectRefusal\('strava_token_exchange_failed', 502\);\s*\}\s*const tokens = exchange\.tokens;/
			.test(body),
		'a failed exchange must answer strava_token_exchange_failed before the tokens are read',
	);
	const refused = body.indexOf("return connectRefusal('invalid_redirect_uri', 400);");
	assert(refused >= 0 && refused < exchanged, 'the redirect allow-list must refuse before the exchange');
	const unset = body.indexOf("if (!client) return connectRefusal('strava_not_configured', 503);");
	assert(unset >= 0 && unset < exchanged, 'unset Strava credentials must refuse before the code is spent');
});

Deno.test('a sync that needs a refresh this deployment cannot make answers strava_not_configured', () => {
	const start = SRC.indexOf('async function handleSync(');
	const body = SRC.slice(start, SRC.indexOf('\n}\n', start));
	assert(/onPermanentFailure\),\s*stravaClient\(\),\s*\);/.test(body), 'the sync must hand its credentials to accessTokenForSync');
	assert(
		/token\.kind === 'not_configured'\) \{\s*return Response\.json\(\{ error: 'strava_not_configured' \}, \{ status: 503 \}\);/
			.test(body),
	);
});
