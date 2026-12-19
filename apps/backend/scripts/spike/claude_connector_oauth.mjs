// Spike for issue #1650: walks Supabase Auth's OAuth 2.1 server (beta) through
// the steps Claude's connector client takes, against the LOCAL stack only, and
// prints one line per step with its HTTP status and error code. It never
// prints a token, a code, a key or a password: claim NAMES are printed, and
// only the non-secret claim values `aud`, `client_id`, `role`, `iss` and
// `scope`. Results and how to run it: docs/architecture/claude_connector_oauth_spike.md.
//
// Run from the repo root with the stack up (`heavy bin/supabase start`):
//   node apps/backend/scripts/spike/claude_connector_oauth.mjs
import { createHash, randomBytes } from 'node:crypto';
import { execFileSync } from 'node:child_process';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const REPO = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..', '..', '..', '..');
const API = 'http://127.0.0.1:24321';
const ISSUER_PATH = '/auth/v1';
const CLAUDE_CALLBACK = 'https://claude.ai/api/mcp/auth_callback';
const RESOURCE = `${API}/functions/v1/mcp`;
const RUNNER = { email: 'runner@test.com', password: 'testtest' };
const ALEX = { email: 'alex@test.com', password: 'testtest' };

/** @type {Array<{ step: string, ok: boolean, detail: string }>} */
const results = [];

/**
 * @param {string} step
 * @param {boolean} ok
 * @param {string} detail
 */
function record(step, ok, detail) {
	results.push({ step, ok, detail });
	console.log(`${ok ? 'PASS' : 'FAIL'}  ${step}  ${detail}`);
}

/** The local stack's public anon key, read into memory and never printed. */
function localApiKey() {
	const out = execFileSync(path.join(REPO, 'bin', 'supabase'), ['status', '-o', 'json'], {
		encoding: 'utf8',
		stdio: ['ignore', 'pipe', 'ignore'],
	});
	const json = JSON.parse(out.slice(out.indexOf('{')));
	const key = json.ANON_KEY ?? json.PUBLISHABLE_KEY;
	if (typeof key !== 'string') throw new Error('no anon key in `supabase status`');
	return key;
}

/** @param {Buffer} buf */
const b64url = (buf) => buf.toString('base64url');

/**
 * Error code from a JSON error body, without echoing anything else.
 * @param {Response} res
 */
async function errorCode(res) {
	const text = await res.text();
	try {
		const j = JSON.parse(text);
		const codes = [j.error ? `error=${j.error}` : '', j.error_code ? `error_code=${j.error_code}` : '', j.code ? `code=${j.code}` : ''].filter(Boolean).join(' ');
		const msg = j.error_description ?? j.msg ?? j.message ?? '';
		return `${codes}${msg ? ` (${String(msg).slice(0, 160)})` : ''}`;
	} catch {
		return text.slice(0, 120).replace(/\s+/g, ' ');
	}
}

/**
 * Claim names, plus the values that are not secret.
 * @param {string} jwt
 */
function describeJwt(jwt) {
	const [h, p] = jwt.split('.');
	const header = JSON.parse(Buffer.from(h, 'base64url').toString());
	const payload = JSON.parse(Buffer.from(p, 'base64url').toString());
	const shown = Object.fromEntries(
		['aud', 'client_id', 'role', 'iss', 'scope'].filter((k) => k in payload).map((k) => [k, payload[k]]),
	);
	return `alg=${header.alg} kid=${header.kid ? 'present' : 'absent'} claims=[${Object.keys(payload).sort().join(',')}] values=${JSON.stringify(shown)}`;
}

/**
 * @param {{ email: string, password: string }} user
 * @param {string} apikey
 */
async function passwordSession(user, apikey) {
	const res = await fetch(`${API}/auth/v1/token?grant_type=password`, {
		method: 'POST',
		headers: { apikey, 'content-type': 'application/json' },
		body: JSON.stringify(user),
	});
	if (!res.ok) throw new Error(`password sign-in ${res.status} ${await errorCode(res)}`);
	const j = /** @type {any} */ (await res.json());
	return { accessToken: /** @type {string} */ (j.access_token), userId: /** @type {string} */ (j.user.id) };
}

/**
 * @param {string} url
 * @param {RequestInit} init
 * @param {string} apikey
 * @param {string} step
 * Tries without the apikey header first (Claude sends none), then with it, and
 * records which one the gateway needed.
 */
async function claudeFetch(url, init, apikey, step) {
	const bare = await fetch(url, { ...init, redirect: 'manual' });
	if (bare.status !== 401) return { res: bare, neededApikey: false };
	const code = await errorCode(bare);
	record(`${step} without apikey header`, false, `HTTP 401 ${code}`);
	const headers = new Headers(init.headers);
	headers.set('apikey', apikey);
	return { res: await fetch(url, { ...init, headers, redirect: 'manual' }), neededApikey: true };
}

async function discovery() {
	const urls = {
		'RFC 8414 path-inserted (what Claude derives from the issuer)': `${API}/.well-known/oauth-authorization-server${ISSUER_PATH}`,
		'issuer-relative': `${API}${ISSUER_PATH}/.well-known/oauth-authorization-server`,
		'OIDC issuer-relative': `${API}${ISSUER_PATH}/.well-known/openid-configuration`,
	};
	/** @type {Record<string, any> | null} */
	let meta = null;
	for (const [label, url] of Object.entries(urls)) {
		const res = await fetch(url);
		if (res.ok) {
			meta ??= /** @type {Record<string, any>} */ (await res.json());
			record(`discovery ${label}`, true, `HTTP ${res.status}`);
		} else {
			record(`discovery ${label}`, false, `HTTP ${res.status}`);
		}
	}
	if (!meta) throw new Error('no authorization server metadata');
	const fields = [
		'issuer',
		'authorization_endpoint',
		'token_endpoint',
		'registration_endpoint',
		'revocation_endpoint',
		'scopes_supported',
		'response_types_supported',
		'grant_types_supported',
		'token_endpoint_auth_methods_supported',
		'code_challenge_methods_supported',
		'client_id_metadata_document_supported',
	];
	for (const f of fields) console.log(`      metadata ${f} = ${JSON.stringify(meta[f])}`);
	const methods = /** @type {string[]} */ (meta.token_endpoint_auth_methods_supported ?? []);
	record('metadata lists `none` auth method (public clients)', methods.includes('none'), JSON.stringify(methods));
	record('metadata lists S256', (meta.code_challenge_methods_supported ?? []).includes('S256'), JSON.stringify(meta.code_challenge_methods_supported));
	record('metadata lists offline_access', (meta.scopes_supported ?? []).includes('offline_access'), JSON.stringify(meta.scopes_supported));
	record(
		'metadata advertises CIMD (client_id_metadata_document_supported)',
		meta.client_id_metadata_document_supported === true,
		String(meta.client_id_metadata_document_supported),
	);
	return meta;
}

/**
 * @param {Record<string, any>} meta
 * @param {string[]} redirectUris
 * @param {string} apikey
 * @param {string} label
 */
async function register(meta, redirectUris, apikey, label) {
	const { res } = await claudeFetch(
		meta.registration_endpoint,
		{
			method: 'POST',
			headers: { 'content-type': 'application/json' },
			body: JSON.stringify({
				client_name: 'Claude (spike)',
				redirect_uris: redirectUris,
				grant_types: ['authorization_code', 'refresh_token'],
				response_types: ['code'],
				token_endpoint_auth_method: 'none',
			}),
		},
		apikey,
		`DCR ${label}`,
	);
	if (!res.ok) {
		record(`DCR ${label}`, false, `HTTP ${res.status} ${await errorCode(res)}`);
		return null;
	}
	const j = /** @type {any} */ (await res.json());
	record(
		`DCR ${label}`,
		true,
		`HTTP ${res.status} token_endpoint_auth_method=${j.token_endpoint_auth_method} client_type=${j.client_type ?? '?'} secret_issued=${'client_secret' in j && !!j.client_secret}`,
	);
	return /** @type {string} */ (j.client_id);
}

/**
 * One authorize -> consent lookup -> approve, returning the code (kept in memory).
 * @param {Record<string, any>} meta
 * @param {{ clientId: string, redirectUri: string, scope: string, resource?: string, label: string, userToken: string, apikey: string, approve: boolean }} o
 */
async function authorizeAndConsent(meta, o) {
	const verifier = b64url(randomBytes(32));
	const challenge = b64url(createHash('sha256').update(verifier).digest());
	const state = b64url(randomBytes(16));
	const q = new URLSearchParams({
		response_type: 'code',
		client_id: o.clientId,
		redirect_uri: o.redirectUri,
		code_challenge: challenge,
		code_challenge_method: 'S256',
		state,
		scope: o.scope,
	});
	if (o.resource) q.set('resource', o.resource);
	const { res } = await claudeFetch(`${meta.authorization_endpoint}?${q}`, {}, o.apikey, `authorize [${o.label}]`);
	const loc = res.headers.get('location');
	if (res.status < 300 || res.status >= 400 || !loc) {
		record(`authorize [${o.label}]`, false, `HTTP ${res.status} ${await errorCode(res)}`);
		return null;
	}
	const locUrl = new URL(loc, API);
	const authorizationId = locUrl.searchParams.get('authorization_id');
	if (!authorizationId) {
		record(`authorize [${o.label}]`, false, `HTTP ${res.status} redirected to ${locUrl.origin}${locUrl.pathname} error=${locUrl.searchParams.get('error')} ${locUrl.searchParams.get('error_description') ?? ''}`);
		return null;
	}
	record(`authorize [${o.label}]`, true, `HTTP ${res.status} -> ${locUrl.origin}${locUrl.pathname}?authorization_id=…`);

	const userHeaders = { apikey: o.apikey, authorization: `Bearer ${o.userToken}` };
	const details = await fetch(`${API}/auth/v1/oauth/authorizations/${authorizationId}`, { headers: userHeaders });
	if (!details.ok) {
		record(`consent lookup GET /oauth/authorizations/{id} [${o.label}] (#2820)`, false, `HTTP ${details.status} ${await errorCode(details)}`);
		return null;
	}
	const d = /** @type {any} */ (await details.json());
	record(
		`consent lookup GET /oauth/authorizations/{id} [${o.label}] (#2820)`,
		true,
		`HTTP ${details.status} client_keys=[${Object.keys(d.client ?? {}).sort().join(',')}] client_name=${JSON.stringify(d.client?.name ?? d.client?.client_name)} scope=${JSON.stringify(d.scope)} redirect_uri_host=${d.redirect_uri ? new URL(d.redirect_uri).host : '?'} keys=[${Object.keys(d).sort().join(',')}]`,
	);
	if ('redirect_url' in d && !('authorization_id' in d)) {
		record(`consent auto-approved [${o.label}]`, true, 'existing consent covered the scopes');
		return finishRedirect(d.redirect_url, state, verifier, o);
	}
	const consent = await fetch(`${API}/auth/v1/oauth/authorizations/${authorizationId}/consent`, {
		method: 'POST',
		headers: { ...userHeaders, 'content-type': 'application/json' },
		body: JSON.stringify({ action: o.approve ? 'approve' : 'deny' }),
	});
	if (!consent.ok) {
		record(`consent ${o.approve ? 'approve' : 'deny'} [${o.label}]`, false, `HTTP ${consent.status} ${await errorCode(consent)}`);
		return null;
	}
	const c = /** @type {any} */ (await consent.json());
	record(`consent ${o.approve ? 'approve' : 'deny'} [${o.label}]`, true, `HTTP ${consent.status}`);
	return finishRedirect(c.redirect_url, state, verifier, o);
}

/**
 * @param {string} redirectUrl
 * @param {string} state
 * @param {string} verifier
 * @param {{ redirectUri: string, label: string, approve: boolean }} o
 */
function finishRedirect(redirectUrl, state, verifier, o) {
	const u = new URL(redirectUrl);
	const sameTarget = `${u.origin}${u.pathname}` === o.redirectUri;
	const stateOk = u.searchParams.get('state') === state;
	const code = u.searchParams.get('code');
	const err = u.searchParams.get('error');
	record(
		`redirect back to client [${o.label}]`,
		sameTarget && stateOk && (o.approve ? !!code : err === 'access_denied'),
		`target_matches=${sameTarget} state_matches=${stateOk} code=${code ? 'present' : 'absent'} error=${err}`,
	);
	return code ? { code, verifier } : null;
}

/**
 * @typedef {{ access_token: string, refresh_token?: string, token_type?: string, expires_in?: number, scope?: string }} TokenJson
 * @typedef {{ ok: boolean, status: number, detail: string, json: TokenJson | null }} TokenResult
 */
/**
 * @param {Record<string, any>} meta
 * @param {Record<string, string>} form
 * @param {string} apikey
 * @param {string} step
 * @returns {Promise<TokenResult>}
 */
async function token(meta, form, apikey, step) {
	const { res } = await claudeFetch(
		meta.token_endpoint,
		{ method: 'POST', headers: { 'content-type': 'application/x-www-form-urlencoded' }, body: new URLSearchParams(form).toString() },
		apikey,
		step,
	);
	if (!res.ok) return { ok: false, status: res.status, detail: await errorCode(res), json: null };
	const json = /** @type {TokenJson} */ (await res.json());
	return { ok: true, status: res.status, detail: '', json };
}

/**
 * @param {string} accessToken
 * @param {string} apikey
 * @param {string} ownerId
 */
async function countRuns(accessToken, apikey, ownerId) {
	const res = await fetch(`${API}/rest/v1/runs?select=id&user_id=eq.${ownerId}`, {
		headers: { apikey, authorization: `Bearer ${accessToken}`, prefer: 'count=exact', range: '0-0' },
	});
	const range = res.headers.get('content-range') ?? '';
	return { status: res.status, count: Number(range.split('/')[1] ?? NaN) };
}

/**
 * Full Claude-web flow for one user; returns the tokens (kept in memory).
 * @param {Record<string, any>} meta
 * @param {string} clientId
 * @param {{ email: string, password: string }} user
 * @param {string} apikey
 * @param {string} label
 */
async function fullFlow(meta, clientId, user, apikey, label) {
	const session = await passwordSession(user, apikey);
	const got = await authorizeAndConsent(meta, {
		clientId,
		redirectUri: CLAUDE_CALLBACK,
		scope: 'openid email profile offline_access',
		resource: RESOURCE,
		label,
		userToken: session.accessToken,
		apikey,
		approve: true,
	});
	if (!got) return null;
	const t = await token(
		meta,
		{ grant_type: 'authorization_code', code: got.code, redirect_uri: CLAUDE_CALLBACK, client_id: clientId, code_verifier: got.verifier, resource: RESOURCE },
		apikey,
		`code exchange [${label}]`,
	);
	if (!t.ok || !t.json) {
		record(`code exchange [${label}]`, false, `HTTP ${t.status} ${t.detail}`);
		return null;
	}
	record(
		`code exchange [${label}]`,
		true,
		`HTTP ${t.status} token_type=${t.json.token_type} expires_in=${t.json.expires_in} refresh_token=${t.json.refresh_token ? 'present' : 'absent'} scope=${JSON.stringify(t.json.scope)}`,
	);
	console.log(`      access token: ${describeJwt(t.json.access_token)}`);
	const replay = await token(
		meta,
		{ grant_type: 'authorization_code', code: got.code, redirect_uri: CLAUDE_CALLBACK, client_id: clientId, code_verifier: got.verifier },
		apikey,
		`code replay [${label}]`,
	);
	record(`code replay refused [${label}]`, !replay.ok, `HTTP ${replay.status} ${replay.detail}`);
	return { access: /** @type {string} */ (t.json.access_token), refresh: /** @type {string | undefined} */ (t.json.refresh_token), session };
}

async function main() {
	const apikey = localApiKey();
	const meta = await discovery();

	const port = 40000 + Math.floor(Math.random() * 20000);
	const loopback = `http://localhost:${port}/callback`;
	const claudeClient = await register(meta, [CLAUDE_CALLBACK], apikey, 'public client, Claude web callback');
	const codeClient = await register(meta, [loopback], apikey, `public client, loopback localhost:${port}`);
	await register(meta, ['http://127.0.0.1/callback'], apikey, 'public client, portless 127.0.0.1 loopback');
	if (!claudeClient) throw new Error('registration failed; nothing further to test');

	const runner = await passwordSession(RUNNER, apikey);
	const alexSession = await passwordSession(ALEX, apikey);
	console.log(`      first-party app session token, for comparison: ${describeJwt(runner.accessToken)}`);

	// The #2820 trigger matrix: each variant on its own, then all together.
	/** @type {Array<{ label: string, scope: string, resource?: string }>} */
	const variants = [
		{ label: 'public, scope=openid', scope: 'openid' },
		{ label: 'public, +offline_access', scope: 'openid offline_access' },
		{ label: 'public, +resource', scope: 'openid', resource: RESOURCE },
		{ label: 'public, +resource +offline_access (Claude)', scope: 'openid email profile offline_access', resource: RESOURCE },
	];
	for (const v of variants) {
		await authorizeAndConsent(meta, { clientId: claudeClient, redirectUri: CLAUDE_CALLBACK, ...v, userToken: alexSession.accessToken, apikey, approve: false });
	}
	await authorizeAndConsent(meta, {
		clientId: claudeClient,
		redirectUri: CLAUDE_CALLBACK,
		scope: 'openid training:read',
		label: 'custom scope training:read (#2977)',
		userToken: alexSession.accessToken,
		apikey,
		approve: false,
	});

	if (codeClient) {
		const otherPort = port === 59999 ? port - 1 : port + 1;
		for (const [label, uri] of [
			['Claude Code loopback, registered port', loopback],
			['Claude Code loopback, different port (#2871)', `http://localhost:${otherPort}/callback`],
			['Claude Code loopback, 127.0.0.1 for localhost', `http://127.0.0.1:${port}/callback`],
		]) {
			await authorizeAndConsent(meta, { clientId: codeClient, redirectUri: uri, scope: 'openid offline_access', resource: RESOURCE, label, userToken: alexSession.accessToken, apikey, approve: false });
		}
	}

	// Full flow as alex (who coaches nobody) and as runner (who coaches alex).
	const alex = await fullFlow(meta, claudeClient, ALEX, apikey, 'alex, Claude web');
	const run = await fullFlow(meta, claudeClient, RUNNER, apikey, 'runner, Claude web');

	if (alex) {
		const own = await countRuns(alex.access, apikey, alex.session.userId);
		record('RLS: OAuth token reads own runs', own.status < 300 && own.count > 0, `HTTP ${own.status} rows=${own.count}`);
		const other = await countRuns(alex.access, apikey, runner.userId);
		record("RLS: OAuth token cannot read another user's runs", other.status < 300 && other.count === 0, `HTTP ${other.status} rows=${other.count}`);
		const control = await countRuns(runner.accessToken, apikey, runner.userId);
		record("positive control: that user's own session sees those runs", control.count > 0, `HTTP ${control.status} rows=${control.count}`);

		if (alex.refresh) {
			const r1 = await token(meta, { grant_type: 'refresh_token', refresh_token: alex.refresh, client_id: claudeClient }, apikey, 'refresh');
			const rotated = r1.ok && r1.json && r1.json.refresh_token && r1.json.refresh_token !== alex.refresh;
			record('refresh grant (public client)', r1.ok, `HTTP ${r1.status} ${r1.detail}`);
			record('refresh token rotated', !!rotated, `new_refresh=${r1.json?.refresh_token ? 'present' : 'absent'} differs=${!!rotated}`);
			if (r1.json?.access_token) console.log(`      refreshed access token: ${describeJwt(r1.json.access_token)}`);
			// GoTrue always accepts the immediate parent of the live token (a
			// concurrency allowance), so reuse detection is probed on the
			// grandparent: r0 -> r1 -> r2, wait past the reuse interval, replay r0.
			const r2 = r1.json?.refresh_token
				? await token(meta, { grant_type: 'refresh_token', refresh_token: r1.json.refresh_token, client_id: claudeClient }, apikey, 'second refresh')
				: null;
			record('second refresh (r1 -> r2)', !!r2?.ok, `HTTP ${r2?.status} ${r2?.detail ?? ''}`);
			await new Promise((r) => setTimeout(r, 12_000));
			const parent = r1.json?.refresh_token
				? await token(meta, { grant_type: 'refresh_token', refresh_token: r1.json.refresh_token, client_id: claudeClient }, apikey, 'parent reuse late')
				: null;
			record('immediate parent (r1) reused 12 s later: accepted by design', !!parent?.ok, `HTTP ${parent?.status} ${parent?.detail ?? ''}`);
			const late = await token(meta, { grant_type: 'refresh_token', refresh_token: alex.refresh, client_id: claudeClient }, apikey, 'refresh reuse late');
			record('grandparent (r0) reused 12 s later is refused with error=invalid_grant', !late.ok && /error=invalid_grant/.test(late.detail), `HTTP ${late.status} ${late.detail}`);
			const newest = r2?.json?.refresh_token
				? await token(meta, { grant_type: 'refresh_token', refresh_token: parent?.json?.refresh_token ?? r2.json.refresh_token, client_id: claudeClient }, apikey, 'refresh newest after reuse')
				: null;
			if (newest) record('newest refresh token after that reuse (refused = whole family revoked)', true, `HTTP ${newest.status} ${newest.detail}`);
			const live = newest?.ok && newest.json?.refresh_token ? newest.json.refresh_token : r1.json?.refresh_token;
			if (live) alex.refresh = live;
			if (newest?.ok && newest.json?.access_token && r1.json) r1.json.access_token = newest.json.access_token;

			const grants = await fetch(`${API}/auth/v1/user/oauth/grants`, { headers: { apikey, authorization: `Bearer ${alex.session.accessToken}` } });
			const gj = grants.ok ? await grants.json() : null;
			record('list grants GET /user/oauth/grants', grants.ok, `HTTP ${grants.status} count=${Array.isArray(gj) ? gj.length : '?'}`);
			const revoke = await fetch(`${API}/auth/v1/user/oauth/grants?client_id=${claudeClient}`, {
				method: 'DELETE',
				headers: { apikey, authorization: `Bearer ${alex.session.accessToken}` },
			});
			record('revoke grant DELETE /user/oauth/grants', revoke.ok, `HTTP ${revoke.status}`);
			if (alex.refresh) {
				const after = await token(meta, { grant_type: 'refresh_token', refresh_token: alex.refresh, client_id: claudeClient }, apikey, 'refresh after revoke');
				record('refresh after revoke refused', !after.ok, `HTTP ${after.status} ${after.detail}`);
			}
			if (r1.json?.access_token) {
				const stillReads = await countRuns(r1.json.access_token, apikey, alex.session.userId);
				record(
					'access token stops reading data after revoke (PostgREST)',
					stillReads.count === 0 || stillReads.status === 401,
					`HTTP ${stillReads.status} rows=${stillReads.count}`,
				);
			}
		}
	}
	if (run) {
		const coachRead = await countRuns(run.access, apikey, alexSession.userId);
		record(
			"coach's OAuth token cannot read athlete runs (needs explicit user_id filter in tools)",
			coachRead.count === 0,
			`HTTP ${coachRead.status} rows=${coachRead.count}`,
		);
	}

	const failed = results.filter((r) => !r.ok).length;
	console.log(`\n${results.length} checks, ${failed} not passing`);
}

main().catch((e) => {
	console.error(`spike aborted: ${e instanceof Error ? e.message : String(e)}`);
	process.exit(1);
});
