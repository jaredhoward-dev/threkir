import { createHash, randomBytes } from 'node:crypto';

import { expect, test } from '../fixtures/test';
import { loadSupabaseEnv } from '../fixtures/local-supabase';
import { createSagaUsers, deleteSagaUsers, type SagaUser } from '../fixtures/saga-users';

/**
 * The OAuth consent screen and the connected-apps card (issue #1650,
 * decisions § 3032). A client registers through Auth's dynamic registration
 * the way Claude does, its authorize request lands on /oauth/consent, the
 * runner approves it, and the grant shows on Settings, Integrations until it
 * is removed there. The client's redirect host is fulfilled by the test so the
 * approve never leaves the browser.
 */

const CALLBACK = 'https://connector.example/callback';
let runner: SagaUser;
let clientId: string;

const b64url = (b: Buffer) => b.toString('base64url');

async function registerClient(): Promise<string> {
	const { url, anonKey } = loadSupabaseEnv();
	const res = await fetch(`${url}/auth/v1/oauth/clients/register`, {
		method: 'POST',
		headers: { 'content-type': 'application/json', apikey: anonKey },
		body: JSON.stringify({
			client_name: 'Consent e2e client',
			redirect_uris: [CALLBACK],
			grant_types: ['authorization_code', 'refresh_token'],
			response_types: ['code'],
			token_endpoint_auth_method: 'none',
		}),
	});
	expect(res.status, 'dynamic client registration').toBe(201);
	return ((await res.json()) as { client_id: string }).client_id;
}

async function startAuthorization(): Promise<string> {
	const { url, anonKey } = loadSupabaseEnv();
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
	const res = await fetch(`${url}/auth/v1/oauth/authorize?${q}`, { headers: { apikey: anonKey }, redirect: 'manual' });
	const location = res.headers.get('location');
	expect(location, `authorize answered ${res.status}`).toBeTruthy();
	const id = new URL(location!, url).searchParams.get('authorization_id');
	expect(id, 'authorize redirects to the consent path with an authorization_id').toBeTruthy();
	return id!;
}

test.describe('OAuth consent and connected apps', () => {
	test.describe.configure({ mode: 'serial', timeout: 90_000 });

	test.beforeAll(async ({}, testInfo) => {
		[runner] = await createSagaUsers(1, {
			displayNames: ['Consent Runner'],
			baseURL: testInfo.project.use.baseURL,
		});
		clientId = await registerClient();
	});

	test.afterAll(async () => {
		await deleteSagaUsers([runner]);
	});

	test('a signed-out visitor signs in and comes back to the same request', async ({ page }) => {
		await page.goto('/oauth/consent?authorization_id=abc');
		await expect(page).toHaveURL(/\/login\?return_to=%2Foauth%2Fconsent%3Fauthorization_id%3Dabc/);
	});

	test('a missing or unknown request explains itself and offers no approve', async ({ browser }) => {
		const ctx = await browser.newContext({ storageState: runner.storageStatePath });
		const page = await ctx.newPage();
		await page.goto('/oauth/consent');
		await expect(page.getByTestId('oauth-consent-error')).toHaveAttribute('data-failure', 'missing');
		await page.goto(`/oauth/consent?authorization_id=${crypto.randomUUID()}`);
		await expect(page.getByTestId('oauth-consent-error')).toHaveAttribute('data-failure', 'gone');
		await expect(page.getByTestId('oauth-consent-approve')).toHaveCount(0);
		await ctx.close();
	});

	test('approving sends the runner back with a code, and the grant can be removed', async ({ browser }) => {
		const ctx = await browser.newContext({ storageState: runner.storageStatePath });
		const page = await ctx.newPage();
		const seen: { url: URL | null } = { url: null };
		await page.route(`${CALLBACK}**`, async (route) => {
			seen.url = new URL(route.request().url());
			await route.fulfill({ status: 200, contentType: 'text/html', body: '<p>back at the client</p>' });
		});

		await page.goto('/settings/integrations');
		await expect(page.getByTestId('connected-apps-empty')).toBeVisible();

		await page.goto(`/oauth/consent?authorization_id=${await startAuthorization()}`);
		await expect(page.getByRole('heading', { level: 1 })).toContainText('Consent e2e client');
		await expect(page.getByTestId('oauth-consent-host')).toContainText('connector.example');
		await expect(page.getByTestId('oauth-consent-mismatch')).toHaveCount(0);

		await page.getByTestId('oauth-consent-approve').click();
		await expect.poll(() => seen.url?.searchParams.get('code') ?? null).toBeTruthy();

		await page.goto('/settings/integrations');
		const row = page.getByTestId('connected-app-row');
		await expect(row).toHaveCount(1);
		await expect(row).toContainText('Consent e2e client');

		await row.getByTestId('connected-app-revoke').click();
		await page.getByTestId('connected-app-revoke-confirm').getByRole('button', { name: 'Remove access' }).click();
		await expect(page.getByTestId('connected-apps-empty')).toBeVisible();
		await ctx.close();
	});

	test('denying sends the runner back with access_denied and leaves no grant', async ({ browser }) => {
		const ctx = await browser.newContext({ storageState: runner.storageStatePath });
		const page = await ctx.newPage();
		const seen: { url: URL | null } = { url: null };
		await page.route(`${CALLBACK}**`, async (route) => {
			seen.url = new URL(route.request().url());
			await route.fulfill({ status: 200, contentType: 'text/html', body: '<p>back at the client</p>' });
		});

		await page.goto(`/oauth/consent?authorization_id=${await startAuthorization()}`);
		await page.getByTestId('oauth-consent-deny').click();
		await expect.poll(() => seen.url?.searchParams.get('error') ?? null).toBe('access_denied');

		await page.goto('/settings/integrations');
		await expect(page.getByTestId('connected-apps-empty')).toBeVisible();
		await ctx.close();
	});
});
