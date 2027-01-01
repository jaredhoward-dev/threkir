import { createHash, randomBytes } from 'node:crypto';

import { expect, type Browser } from '@playwright/test';

import { acceptCookieConsent } from './helpers';
import { loadSupabaseEnv } from './local-supabase';

/**
 * A real connection to the connector's database functions: a client registered
 * through Auth's dynamic registration, approved by the runner on /oauth/consent,
 * its code exchanged for the token Auth issues to a connected app. A spec then
 * calls the functions the connector's tools call, so the session, the consent
 * page, the level and the switches (seed.sql turns them on locally) are checked
 * by the database as they are for an app. The Edge Function in between is not
 * run; `connector_e2e.test.ts` drives it.
 */

const CALLBACK = 'https://connector.example/callback';
const b64url = (b: Buffer) => b.toString('base64url');

async function registerClient(appName: string): Promise<string> {
	const { url, anonKey } = loadSupabaseEnv();
	const res = await fetch(`${url}/auth/v1/oauth/clients/register`, {
		method: 'POST',
		headers: { 'content-type': 'application/json', apikey: anonKey },
		body: JSON.stringify({
			client_name: appName,
			redirect_uris: [CALLBACK],
			grant_types: ['authorization_code', 'refresh_token'],
			response_types: ['code'],
			token_endpoint_auth_method: 'none',
		}),
	});
	expect(res.status, 'dynamic client registration').toBe(201);
	return ((await res.json()) as { client_id: string }).client_id;
}

/// Connects an app as the runner would, at "Add, edit and delete": the consent
/// page in a browser, then the code for a token. Nothing of the token is printed on a failure.
export async function connectApp(
	browser: Browser,
	opts: { storageStatePath: string; appName: string },
): Promise<string> {
	const { url, anonKey } = loadSupabaseEnv();
	const clientId = await registerClient(opts.appName);
	const verifier = b64url(randomBytes(32));
	const q = new URLSearchParams({
		response_type: 'code',
		client_id: clientId,
		redirect_uri: CALLBACK,
		code_challenge: b64url(createHash('sha256').update(verifier).digest()),
		code_challenge_method: 'S256',
		state: b64url(randomBytes(16)),
		scope: 'openid',
	});
	const started = await fetch(`${url}/auth/v1/oauth/authorize?${q}`, { headers: { apikey: anonKey }, redirect: 'manual' });
	const location = started.headers.get('location');
	expect(location, `authorize answered ${started.status}`).toBeTruthy();
	const authorizationId = new URL(location!, url).searchParams.get('authorization_id');
	expect(authorizationId, 'authorize redirects to the consent path with an authorization_id').toBeTruthy();

	const ctx = await browser.newContext({ storageState: opts.storageStatePath });
	await acceptCookieConsent(ctx);
	const page = await ctx.newPage();
	const seen: { code: string | null } = { code: null };
	await page.route(`${CALLBACK}**`, async (route) => {
		seen.code = new URL(route.request().url()).searchParams.get('code');
		await route.fulfill({ status: 200, contentType: 'text/html', body: '<p>back at the client</p>' });
	});
	await page.goto(`/oauth/consent?authorization_id=${authorizationId}`);
	await page.getByTestId('connector-level-edit').check();
	await page.getByTestId('oauth-consent-approve').click();
	await page.waitForURL(`${CALLBACK}**`);
	await ctx.close();
	expect(seen.code, 'approval returns a code').toBeTruthy();

	const metadata = await fetch(`${url}/auth/v1/.well-known/oauth-authorization-server`);
	expect(metadata.status, 'authorization server metadata').toBe(200);
	const { token_endpoint: tokenEndpoint } = (await metadata.json()) as { token_endpoint: string };
	const exchanged = await fetch(tokenEndpoint, {
		method: 'POST',
		headers: { 'content-type': 'application/x-www-form-urlencoded' },
		body: new URLSearchParams({
			grant_type: 'authorization_code',
			code: seen.code!,
			redirect_uri: CALLBACK,
			client_id: clientId,
			code_verifier: verifier,
			resource: `${url}/functions/v1/mcp`,
		}).toString(),
	});
	expect(exchanged.status, 'the code is exchanged for a token').toBe(200);
	const body = (await exchanged.json()) as { access_token?: string };
	expect(typeof body.access_token, 'the exchange answers an access token').toBe('string');
	return body.access_token!;
}

/// One database function called with a connected app's token.
export async function callAsApp<T>(
	token: string,
	name: string,
	args: Record<string, unknown>,
): Promise<{ status: number; body: T }> {
	const { url, anonKey } = loadSupabaseEnv();
	const res = await fetch(`${url}/rest/v1/rpc/${name}`, {
		method: 'POST',
		headers: { 'content-type': 'application/json', apikey: anonKey, authorization: `Bearer ${token}` },
		body: JSON.stringify(args),
	});
	return { status: res.status, body: (await res.json()) as T };
}
