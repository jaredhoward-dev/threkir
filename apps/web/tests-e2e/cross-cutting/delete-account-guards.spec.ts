import { expect, test } from '../fixtures/test';

import { getAdminClient, getUserClient, loadSupabaseEnv } from '../fixtures/local-supabase';
import { createSagaUsers, deleteSagaUsers } from '../fixtures/saga-users';
import { USER_A } from '../fixtures/users';

/**
 * `delete-account` Edge Function guards — pre-side-effect gates
 * that protect the destructive account-deletion endpoint from
 * malformed requests before the rate-limit + Storage walk + auth
 * admin delete chain runs.
 *
 * Care: every successful POST here would actually drain the
 * seed user's data on the local stack. The tests below stop at
 * the gates that fire BEFORE auth.getUser() — method check,
 * body-limit check, and the platform's JWT-verify gate. Pinning
 * just these is enough to catch the regression vectors that
 * matter (a refactor that accepted GET; a body-limit loosening
 * that let a chunked payload bypass the cap; a verify_jwt = false
 * flip that exposed the URL anon-callable).
 *
 * Mirror of strava-import-guards.spec.ts + clip-public-track-
 * guards.spec.ts for the third of five JWT-gated EFs.
 */

const FUNCTION_URL_PATH = '/functions/v1/delete-account';

async function callEf(opts: {
	method?: string;
	body?: unknown;
	authHeader?: string;
	rawBody?: string;
}): Promise<{ status: number; ok: unknown }> {
	const { url, anonKey } = loadSupabaseEnv();
	const headers: Record<string, string> = {
		'content-type': 'application/json',
		apikey: anonKey
	};
	if (opts.authHeader) headers['Authorization'] = opts.authHeader;
	const body =
		opts.rawBody !== undefined
			? opts.rawBody
			: opts.body === undefined
				? undefined
				: JSON.stringify(opts.body);
	const res = await fetch(`${url}${FUNCTION_URL_PATH}`, {
		method: opts.method ?? 'POST',
		headers,
		body
	});
	const answer = await res.json().catch(() => null);
	return { status: res.status, ok: answer?.ok };
}

async function freshUserToken(
	who: { email: string; password: string } = USER_A
): Promise<string> {
	const client = await getUserClient({
		email: who.email,
		password: who.password
	});
	const { data } = await client.auth.getSession();
	const tok = data.session?.access_token;
	if (!tok) throw new Error('failed to mint user JWT for delete-account test');
	return `Bearer ${tok}`;
}

test.describe('delete-account — pre-side-effect guards', () => {
	test('GET (with auth) → 405 method not allowed', async () => {
		// Method check is the first gate in the handler (line 63). A
		// regression that loosened it (e.g. accepted GET for a
		// debug-only "preview" path) would expose the destructive
		// endpoint to URL-only browsing — the worst possible failure
		// mode. The GET request never reaches auth.getUser() so the
		// seed user's data is safe to exercise.
		const auth = await freshUserToken();
		const r = await callEf({ method: 'GET', authHeader: auth });
		expect(r.status).toBe(405);
	});

	test('PUT (with auth) → 405 method not allowed', async () => {
		// Same gate, different verb. A `!== 'POST'` → `!== 'PUT'`
		// drive-by edit would pass the GET test alone.
		const auth = await freshUserToken();
		const r = await callEf({ method: 'PUT', authHeader: auth });
		expect(r.status).toBe(405);
	});

	test('POST without Authorization → 401 (platform gate)', async () => {
		// config.toml line 30-33 leaves delete-account on the default
		// verify_jwt=true so the platform 401s before the handler
		// runs. The handler also has its own 401 for defence-in-depth
		// (line 73-76); the platform's response shape is what reaches
		// the wire. Pin status only — a regression that flipped
		// verify_jwt to false WITHOUT keeping the handler-side gate
		// equivalent would surface the destructive endpoint as
		// anon-callable.
		const r = await callEf({ body: {} });
		expect(r.status).toBe(401);
	});

	test('POST with auth + oversized body → 413 (body limit cap)', async () => {
		// delete-account takes no body — readJsonWithLimit caps at
		// 256 bytes (line 70). The cap exists to close the
		// chunked-transfer-encoding bypass that the bare Content-
		// Length header check left open. A regression that widened
		// the cap (e.g. accidentally bumped to 1 MB during a copy-
		// paste) would let an attacker stream a malformed body to
		// stall the handler's body reader. The reader returns the
		// tooLarge response BEFORE auth.getUser() so this fires
		// without consuming a rate-limit slot on the seed user.
		const auth = await freshUserToken();
		// 512 bytes of junk — past the 256-byte cap.
		const oversized = JSON.stringify({ pad: 'a'.repeat(512) });
		const r = await callEf({
			rawBody: oversized,
			authHeader: auth
		});
		expect(r.status).toBe(413);
	});
});

// Issue #1691, decisions § 3186: the first answer can be lost after the
// account is gone, and a yes to the repeat has the phone erase its only copy.
// The yes rests on Auth checking the token before it looks the user up, which
// only the live stack can show.
test.describe('delete-account — asked again', () => {
	test('a gone account is confirmed; a forged token and a banned user are not', async () => {
		const [gone, banned] = await createSagaUsers(2);
		const admin = getAdminClient();
		try {
			const auth = await freshUserToken(gone);
			expect(await callEf({ authHeader: auth })).toEqual({ status: 200, ok: true });
			expect(await callEf({ authHeader: auth })).toEqual({ status: 200, ok: true });

			const [head, payload, sig] = auth.split('.');
			const forged = [head, payload, sig.split('').reverse().join('')].join('.');
			const refused = await callEf({ authHeader: forged });
			expect(refused.status).toBe(401);
			expect(refused.ok).not.toBe(true);

			const bannedAuth = await freshUserToken(banned);
			const ban = await admin.auth.admin.updateUserById(banned.id, { ban_duration: '1h' });
			expect(ban.error).toBeNull();
			// Whether Auth refuses a banned user's live token depends on its
			// version; this one's token names a session that is gone too.
			await admin.auth.admin.signOut(bannedAuth.replace('Bearer ', ''), 'global');
			const stillThere = await callEf({ authHeader: bannedAuth });
			expect(stillThere.status).toBe(401);
			expect((await admin.auth.admin.getUserById(banned.id)).data.user?.id).toBe(banned.id);
		} finally {
			await deleteSagaUsers([gone, banned]);
		}
	});
});
