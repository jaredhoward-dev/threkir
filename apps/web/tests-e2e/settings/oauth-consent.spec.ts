import { createHash, randomBytes } from 'node:crypto';

import type { Page } from '@playwright/test';

import { expect, test } from '../fixtures/test';
import { acceptCookieConsent } from '../fixtures/helpers';
import { getAdminClient, loadSupabaseEnv } from '../fixtures/local-supabase';
import { createSagaUsers, deleteSagaUsers, type SagaUser } from '../fixtures/saga-users';

/**
 * The OAuth consent screen and the connected-apps card (issue #1650,
 * decisions § 3032). A client registers through Auth's dynamic registration
 * the way Claude does, its authorize request lands on /oauth/consent, the
 * runner approves it, and the grant shows on Settings, Integrations until it
 * is removed there. The client's redirect host is fulfilled by the test so the
 * approve never leaves the browser.
 *
 * A brand-new account (no consent, not onboarded) reaching the consent link
 * passes both gates and is handed back to the same request, and neither gate
 * follows a return_to off the site.
 */

const CALLBACK = 'https://connector.example/callback';
let runner: SagaUser;
let newcomer: SagaUser;
let clientId: string;

const b64url = (b: Buffer) => b.toString('base64url');

async function owesGates(userId: string, gates: { consent: boolean }): Promise<void> {
	const { error } = await getAdminClient()
		.from('user_profiles')
		.update({
			onboarded_at: null,
			...(gates.consent ? { age_confirmed_at: null, terms_accepted_at: null } : {}),
		})
		.eq('id', userId);
	if (error) throw error;
}

async function passConsentGate(page: Page): Promise<void> {
	const boxes = page.getByRole('checkbox');
	await boxes.nth(0).check();
	await boxes.nth(1).check();
	await page.getByRole('button', { name: 'Continue' }).click();
}

async function skipOnboarding(page: Page): Promise<void> {
	await page.getByRole('button', { name: 'Skip onboarding' }).click();
}

async function registerClient(name = 'Consent e2e client', redirectUris = [CALLBACK]): Promise<string> {
	const { url, anonKey } = loadSupabaseEnv();
	const res = await fetch(`${url}/auth/v1/oauth/clients/register`, {
		method: 'POST',
		headers: { 'content-type': 'application/json', apikey: anonKey },
		body: JSON.stringify({
			client_name: name,
			redirect_uris: redirectUris,
			grant_types: ['authorization_code', 'refresh_token'],
			response_types: ['code'],
			token_endpoint_auth_method: 'none',
		}),
	});
	expect(res.status, 'dynamic client registration').toBe(201);
	return ((await res.json()) as { client_id: string }).client_id;
}

async function startAuthorization(client = clientId, redirectUri = CALLBACK): Promise<string> {
	const { url, anonKey } = loadSupabaseEnv();
	const verifier = b64url(randomBytes(32));
	const q = new URLSearchParams({
		response_type: 'code',
		client_id: client,
		redirect_uri: redirectUri,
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
		[runner, newcomer] = await createSagaUsers(2, {
			displayNames: ['Consent Runner', 'Consent Newcomer'],
			baseURL: testInfo.project.use.baseURL,
		});
		clientId = await registerClient();
	});

	test.afterAll(async () => {
		await deleteSagaUsers([runner, newcomer]);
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

	test('a borrowed brand name is warned about, and one we cannot check says so', async ({ browser }) => {
		const ctx = await browser.newContext({ storageState: runner.storageStatePath });
		const page = await ctx.newPage();
		for (const [name, shown, hidden] of [
			['ChatGPT', 'oauth-consent-mismatch', 'oauth-consent-unconfirmed'],
			['Grok', 'oauth-consent-unconfirmed', 'oauth-consent-mismatch'],
		] as const) {
			await page.goto(`/oauth/consent?authorization_id=${await startAuthorization(await registerClient(name))}`);
			await expect(page.getByTestId(shown)).toContainText('connector.example');
			await expect(page.getByTestId(hidden)).toHaveCount(0);
		}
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
		// What the connector may write is named beside what it reads and what
		// it cannot touch, each under its own heading with its own list.
		const access = page.locator('.access');
		for (const [heading, list] of [
			['It can see', 'ul.can'],
			['It can change', 'ul.change'],
			['It cannot see or do', 'ul.cannot'],
		] as const) {
			await expect(access.getByRole('heading', { level: 3, name: heading })).toBeVisible();
			await expect(access.locator(list).locator('li').first()).toBeVisible();
		}
		await expect(access.locator('ul.change')).toContainText('your own session plans');

		// The runner has never answered the cookie banner, as someone arriving
		// from Claude in a fresh browser may not have, so the card is still up
		// over the corner Allow access sits in at the page's end.
		await expect(page.getByRole('dialog', { name: /Cookies/ })).toBeVisible();
		await page.getByTestId('oauth-consent-approve').click();
		await expect.poll(() => seen.url?.searchParams.get('code') ?? null).toBeTruthy();
		// The route sees the request before the navigation commits; a goto in
		// that gap is interrupted by it (run 50494559200).
		await page.waitForURL(`${CALLBACK}**`);

		await page.goto('/settings/integrations');
		const row = page.getByTestId('connected-app-row');
		await expect(row).toHaveCount(1);
		await expect(row).toContainText('Consent e2e client');
		const cardAccess = page.getByTestId('connected-apps-access');
		await cardAccess.locator('summary').click();
		await expect(cardAccess.locator('ul.change')).toContainText('your own session plans');

		// The app reaches only what this version of the page listed.
		const { data, error } = await getAdminClient().rpc('export_connected_apps', { p_user_id: runner.id });
		if (error) throw error;
		expect(data.map((g: { consent_page_version: number }) => g.consent_page_version), 'Allow recorded the page').toEqual([5]);

		await row.getByTestId('connected-app-revoke').click();
		await page.getByTestId('connected-app-revoke-confirm').getByRole('button', { name: 'Remove access' }).click();
		await expect(page.getByTestId('connected-apps-empty')).toBeVisible();
		await ctx.close();
	});

	test('an app must be confirmed each time it returns to an address', async ({ browser, mockRoute }) => {
		const second = 'https://second.example/callback';
		const app = await registerClient('ChatGPT', [CALLBACK, second]);
		const ctx = await browser.newContext({ storageState: runner.storageStatePath });
		await acceptCookieConsent(ctx);
		const page = await ctx.newPage();
		const visits: URL[] = [];
		for (const callback of [CALLBACK, second]) {
			await mockRoute(page, `${callback}**`, async (route) => {
				visits.push(new URL(route.request().url()));
				await route.fulfill({ status: 200, contentType: 'text/html', body: '<p>back at the client</p>' });
			});
		}
		const open = async (redirectUri: string) =>
			page.goto(`/oauth/consent?authorization_id=${await startAuthorization(app, redirectUri)}`);

		await open(CALLBACK);
		await page.getByTestId('oauth-consent-approve').click();
		await page.waitForURL(`${CALLBACK}**`);
		expect(visits.map((u) => u.hostname)).toEqual(['connector.example']);

		for (const [redirectUri, host] of [[second, 'second.example'], [CALLBACK, 'connector.example']] as const) {
			await open(redirectUri);
			await expect(page.getByTestId('oauth-consent-host')).toContainText(host);
			await expect(page.getByTestId('oauth-consent-host')).toContainText('If you allow this');
			await expect(page.getByTestId('oauth-consent-mismatch')).toContainText(host);
			await page.getByTestId('oauth-consent-deny').click();
			await expect(page.getByTestId('oauth-consent-stopped')).toContainText(host);
		}
		expect(visits, 'the page went nowhere without a yes').toHaveLength(1);

		await open(second);
		await page.getByTestId('oauth-consent-approve').click();
		await page.waitForURL(`${second}**`);
		expect(visits.at(-1)?.searchParams.get('code')).toBeTruthy();

		await page.goto('/settings/integrations');
		await page.getByTestId('connected-app-revoke').click();
		await page.getByTestId('connected-app-revoke-confirm').getByRole('button', { name: 'Remove access' }).click();
		await expect(page.getByTestId('connected-apps-empty')).toBeVisible();
		await ctx.close();
	});

	test('with several connected apps a repeat request names the one asking, survives no reload, and stops once an app is removed', async ({
		browser,
		mockRoute,
	}) => {
		const ctx = await browser.newContext({ storageState: runner.storageStatePath });
		await acceptCookieConsent(ctx);
		const page = await ctx.newPage();
		const visits: string[] = [];
		await mockRoute(page, `${CALLBACK}**`, async (route) => {
			visits.push(route.request().url());
			await route.fulfill({ status: 200, contentType: 'text/html', body: '<p>back at the client</p>' });
		});
		const [first, other] = [await registerClient('First tool'), await registerClient('Other tool')];
		const open = async (client: string) =>
			page.goto(`/oauth/consent?authorization_id=${await startAuthorization(client)}`);
		for (const client of [first, other]) {
			await open(client);
			if (client === other) await page.getByRole('radio', { name: 'Read only' }).check();
			await page.getByTestId('oauth-consent-approve').click();
			await page.waitForURL(`${CALLBACK}**`);
		}
		expect(visits).toHaveLength(2);

		// Each request shows its own app's level, and one that can't be read is
		// said until a retry reads it.
		const levelNow = page.getByTestId('oauth-consent-level-now');
		const unread = page.getByTestId('oauth-consent-level-unread');
		const LEVEL = '**/rest/v1/rpc/connector_request_app_level*';
		await mockRoute(page, LEVEL, (route) =>
			route.fulfill({ status: 500, contentType: 'application/json', body: '{}' }),
		);
		await open(other);
		await expect(unread).toBeVisible();
		await expect(levelNow).not.toContainText(/Read only|Add/);
		await page.unroute(LEVEL);
		await page.getByTestId('oauth-consent-level-retry').click();
		await expect(levelNow).toContainText('Read only');
		await expect(unread).toHaveCount(0);

		await open(first);
		await expect(levelNow).toContainText('Add new things');
		await expect(page.getByRole('heading', { level: 1 })).toContainText('First tool');
		await expect(page.getByTestId('oauth-consent-host')).toContainText('connector.example');
		await expect(page.getByTestId('oauth-consent-unknown-app')).toHaveCount(0);
		await page.reload();
		await expect(page.getByTestId('oauth-consent-error')).toHaveAttribute('data-failure', 'answered');
		await expect(page.getByTestId('oauth-consent-approve')).toHaveCount(0);

		await mockRoute(page, '**/rest/v1/rpc/connector_request_app_name*', (route) =>
			route.fulfill({ status: 500, contentType: 'application/json', body: '{}' }),
		);
		await open(first);
		await expect(page.getByTestId('oauth-consent-unknown-app')).toContainText('connector.example');
		await expect(page.getByRole('heading', { level: 1 })).not.toContainText('tool');
		const settings = await ctx.newPage();
		await settings.goto('/settings/integrations');
		const rows = settings.getByTestId('connected-app-row');
		for (const left of [1, 0]) {
			await rows.first().getByTestId('connected-app-revoke').click();
			await settings.getByTestId('connected-app-revoke-confirm').getByRole('button', { name: 'Remove access' }).click();
			await expect(rows).toHaveCount(left);
		}
		await page.getByTestId('oauth-consent-approve').click();
		await expect(page.getByTestId('oauth-consent-error')).toHaveAttribute('data-failure', 'answered');
		expect(visits, 'the page went nowhere').toHaveLength(2);
		await ctx.close();
	});

	test('a page that dies while Read only is being saved leaves the app read-only in every browser', async ({ browser, mockRoute }) => {
		const app = await registerClient('Interrupted tool');
		const HOLD = '**/rest/v1/rpc/hold_connector_read_only*';
		const open = async () => {
			const ctx = await browser.newContext({ storageState: runner.storageStatePath });
			await acceptCookieConsent(ctx);
			const page = await ctx.newPage();
			await page.goto(`/oauth/consent?authorization_id=${await startAuthorization(app)}`);
			return { ctx, page };
		};

		// Not held: nothing is approved, so the app is asked about again.
		const first = await open();
		await first.page.getByRole('radio', { name: 'Read only' }).check();
		await mockRoute(first.page, HOLD, (route) => route.fulfill({ status: 500, contentType: 'application/json', body: '{}' }));
		await first.page.getByTestId('oauth-consent-approve').click();
		await expect(first.page.getByTestId('oauth-consent-error')).toHaveAttribute('data-failure', 'levelNotSaved');
		await first.ctx.close();

		// Approved, then gone before the level is saved.
		const second = await open();
		await second.page.getByRole('radio', { name: 'Read only' }).check();
		let reached = () => {};
		const approved = new Promise<void>((resolve) => (reached = resolve));
		await mockRoute(second.page, '**/rest/v1/rpc/record_connector_consent*', () => reached());
		await second.page.getByTestId('oauth-consent-approve').click();
		await approved;
		await second.ctx.close();

		const third = await open();
		await expect(third.page.getByTestId('oauth-consent-level-now')).toContainText('Read only');
		await third.page.goto('/settings/integrations');
		await third.page.getByTestId('connected-app-revoke').click();
		await third.page.getByTestId('connected-app-revoke-confirm').getByRole('button', { name: 'Remove access' }).click();
		await expect(third.page.getByTestId('connected-apps-empty')).toBeVisible();
		await third.ctx.close();
	});

	test('the runner sets how much an app may change, when connecting and later in Settings', async ({ browser, mockRoute }) => {
		const ctx = await browser.newContext({ storageState: runner.storageStatePath });
		await acceptCookieConsent(ctx);
		const page = await ctx.newPage();
		const visits: string[] = [];
		await mockRoute(page, `${CALLBACK}**`, async (route) => {
			visits.push(route.request().url());
			await route.fulfill({ status: 200, contentType: 'text/html', body: '<p>back at the client</p>' });
		});
		const app = await registerClient('Level tool');
		const level = (name: string) => page.getByRole('radio', { name });

		await page.goto(`/oauth/consent?authorization_id=${await startAuthorization(app)}`);
		await expect(level('Add new things')).toBeChecked();
		await level('Read only').check();

		// A choice that was not saved takes the approval back: the app would
		// otherwise connect with more than they chose.
		const SAVE = '**/rest/v1/rpc/set_connector_level*';
		const REVOKE = '**/auth/v1/user/oauth/grants*';
		const failure = page.getByTestId('oauth-consent-error');
		const fail = async (pattern: string) =>
			mockRoute(page, pattern, (route) => route.fulfill({ status: 500, contentType: 'application/json', body: '{}' }));
		await fail(SAVE);
		await page.getByTestId('oauth-consent-approve').click();
		await expect(failure).toHaveAttribute('data-failure', 'levelNotSaved');
		await page.goto('/settings/integrations');
		await expect(page.getByTestId('connected-apps-empty')).toBeVisible();

		// When that fails too, the approval is left behind and the page says so.
		// The database already holds the choice, so connecting again, in any
		// browser, lets the app in only as chosen.
		await page.goto(`/oauth/consent?authorization_id=${await startAuthorization(app)}`);
		await level('Read only').check();
		await mockRoute(page, REVOKE, async (route) => {
			if (route.request().method() === 'DELETE') {
				await route.fulfill({ status: 500, contentType: 'application/json', body: '{}' });
			} else await route.fallback();
		});
		await page.getByTestId('oauth-consent-approve').click();
		await expect(failure).toHaveAttribute('data-failure', 'levelNotUndone');
		await page.reload();
		await expect(failure).toBeVisible();
		await expect(page.getByTestId('oauth-consent-approve')).toHaveCount(0);
		expect(visits, 'the page went nowhere').toEqual([]);
		await page.unroute(SAVE);
		await page.unroute(REVOKE);
		await page.goto(`/oauth/consent?authorization_id=${await startAuthorization(app)}`);
		await expect(page.getByTestId('oauth-consent-level-now')).toContainText('Read only');
		await page.getByTestId('oauth-consent-approve').click();
		await page.waitForURL(`${CALLBACK}**`);

		await page.goto('/settings/integrations');
		await expect(level('Read only')).toBeChecked();
		await expect(page.getByTestId('connected-app-older-page')).toHaveCount(0);
		// The widest level asks first, and saying no leaves the app as it was.
		const ask = page.getByTestId('connected-app-edit-confirm');
		await level('Add, edit and delete').click();
		await expect(ask).toContainText('Let Level tool edit and delete?');
		await ask.getByRole('button', { name: 'Cancel' }).click();
		await expect(ask).toHaveCount(0);
		await expect(level('Read only')).toBeChecked();
		await level('Add, edit and delete').click();
		await ask.getByRole('button', { name: 'Allow' }).click();
		await expect(page.getByText('Level tool is now set to “Add, edit and delete”.')).toBeVisible();
		await page.reload();
		await expect(level('Add, edit and delete')).toBeChecked();

		// One that did not save goes back, so the runner is never shown less
		// access than the app has.
		await mockRoute(page, SAVE, (route) => route.fulfill({ status: 500, contentType: 'application/json', body: '{}' }));
		await level('Read only').click();
		await expect(page.getByTestId('connected-app-level-error')).toBeVisible();
		await expect(level('Add, edit and delete')).toBeChecked();
		await page.unroute(SAVE);

		// Levels that cannot be read are said, and the app can still be removed.
		await mockRoute(page, '**/rest/v1/rpc/list_connector_levels*', (route) => route.fulfill({ status: 500, contentType: 'application/json', body: '{}' }));
		await page.reload();
		await expect(page.getByTestId('connected-apps-levels-error')).toBeVisible();

		await page.getByTestId('connected-app-revoke').click();
		await page.getByTestId('connected-app-revoke-confirm').getByRole('button', { name: 'Remove access' }).click();
		await expect(page.getByTestId('connected-apps-empty')).toBeVisible();
		await page.unroute('**/rest/v1/rpc/list_connector_levels*');

		// Connected again it starts from the middle, and with no page on record
		// it is held to the oldest one, which offered no editing or deleting.
		const RECORD = '**/rest/v1/rpc/record_connector_consent*';
		await mockRoute(page, RECORD, (route) => route.fulfill({ status: 500, contentType: 'application/json', body: '{}' }));
		await page.goto(`/oauth/consent?authorization_id=${await startAuthorization(app)}`);
		await expect(level('Add new things')).toBeChecked();
		await page.getByTestId('oauth-consent-approve').click();
		await page.waitForURL(`${CALLBACK}**`);
		await page.goto('/settings/integrations');
		await expect(level('Add new things')).toBeChecked();
		await expect(level('Add, edit and delete')).toBeDisabled();
		await expect(page.getByTestId('connected-app-older-page')).toContainText('connect it again from Level tool');
		await page.getByTestId('connected-app-revoke').click();
		await page.getByTestId('connected-app-revoke-confirm').getByRole('button', { name: 'Remove access' }).click();
		await expect(page.getByTestId('connected-apps-empty')).toBeVisible();
		await ctx.close();
	});

	// The database's half is stood in for, so this holds whatever the choice's
	// switch says on the local stack (issue #1684 P4.1b, decisions § 3551).
	test('reading run titles and notes is its own choice, off until the runner ticks it, when connecting and later in Settings', async ({ browser, mockRoute }) => {
		const ctx = await browser.newContext({ storageState: runner.storageStatePath });
		await acceptCookieConsent(ctx);
		const page = await ctx.newPage();
		await mockRoute(page, `${CALLBACK}**`, (route) =>
			route.fulfill({ status: 200, contentType: 'text/html', body: '<p>back at the client</p>' }),
		);
		const app = await registerClient('Notes tool');
		const allowed = new Set<string>();
		const saved: { p_client_id: string; p_allowed: boolean }[] = [];
		let failSave = false;
		let failList = false;
		const LIST = '**/rest/v1/rpc/list_connector_run_notes*';
		const SAVE = '**/rest/v1/rpc/set_connector_run_notes*';
		await mockRoute(page, LIST, (route) =>
			failList
				? route.fulfill({ status: 500, contentType: 'application/json', body: '{}' })
				: route.fulfill({
						status: 200,
						contentType: 'application/json',
						body: JSON.stringify([{ client_id: app, run_notes_allowed: allowed.has(app) }]),
					}),
		);
		await mockRoute(page, SAVE, async (route) => {
			if (failSave) return route.fulfill({ status: 500, contentType: 'application/json', body: '{}' });
			const args = route.request().postDataJSON() as { p_client_id: string; p_allowed: boolean };
			saved.push(args);
			if (args.p_allowed) allowed.add(args.p_client_id);
			else allowed.delete(args.p_client_id);
			return route.fulfill({ status: 204, body: '' });
		});
		const box = page.getByRole('checkbox', { name: 'It may read my run titles and notes' });
		const failure = page.getByTestId('oauth-consent-error');

		// Never ticked for the runner, and it says why it is a choice.
		await page.goto(`/oauth/consent?authorization_id=${await startAuthorization(app)}`);
		await expect(box).not.toBeChecked();
		await expect(page.getByTestId('oauth-consent-run-notes')).toContainText('notes can hold health details');

		// A choice that was not saved takes the approval back.
		await box.check();
		failSave = true;
		await page.getByTestId('oauth-consent-approve').click();
		await expect(failure).toHaveAttribute('data-failure', 'notesNotSaved');
		await page.goto('/settings/integrations');
		await expect(page.getByTestId('connected-apps-empty')).toBeVisible();
		failSave = false;

		// Approved with the box empty, nothing is written and the app is off.
		await page.goto(`/oauth/consent?authorization_id=${await startAuthorization(app)}`);
		await expect(box).not.toBeChecked();
		await page.getByTestId('oauth-consent-approve').click();
		await page.waitForURL(`${CALLBACK}**`);
		expect(saved).toEqual([]);

		// In Settings the same box turns it on and off, and says so.
		await page.goto('/settings/integrations');
		const row = page.getByTestId('connected-app-run-notes');
		await expect(row).toContainText('notes can hold health details');
		await expect(box).not.toBeChecked();
		await box.check();
		await expect(page.getByText('Notes tool may now read your run titles and notes.')).toBeVisible();
		expect(saved).toEqual([{ p_client_id: app, p_allowed: true }]);
		await page.reload();
		await expect(box).toBeChecked();

		// One that did not save goes back to what holds.
		failSave = true;
		await box.click();
		await expect(page.getByTestId('connected-app-run-notes-error')).toBeVisible();
		await expect(box).toBeChecked();
		failSave = false;
		await box.uncheck();
		await expect(page.getByText('Notes tool can no longer read your run titles and notes.')).toBeVisible();
		await expect(box).not.toBeChecked();

		// A choice that cannot be read is said, with a retry, and no box is shown.
		failList = true;
		await page.reload();
		await expect(page.getByTestId('connected-apps-run-notes-load-error')).toBeVisible();
		await expect(box).toHaveCount(0);
		failList = false;
		await page.getByTestId('connected-apps-run-notes-retry').click();
		await expect(box).not.toBeChecked();

		await page.getByTestId('connected-app-revoke').click();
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
		await page.waitForURL(`${CALLBACK}**`);

		await page.goto('/settings/integrations');
		await expect(page.getByTestId('connected-apps-empty')).toBeVisible();
		await ctx.close();
	});

	test('a runner under 18 is told why, and can only go back to the app', async ({ browser }) => {
		const admin = getAdminClient();
		const { error } = await admin
			.from('user_profiles')
			.update({ date_of_birth: `${new Date().getUTCFullYear() - 16}-01-01` })
			.eq('id', runner.id);
		if (error) throw error;
		const ctx = await browser.newContext({ storageState: runner.storageStatePath });
		await acceptCookieConsent(ctx);
		const page = await ctx.newPage();
		const seen: { url: URL | null } = { url: null };
		await page.route(`${CALLBACK}**`, async (route) => {
			seen.url = new URL(route.request().url());
			await route.fulfill({ status: 200, contentType: 'text/html', body: '<p>back at the client</p>' });
		});
		try {
			await page.goto(`/oauth/consent?authorization_id=${await startAuthorization()}`);
			await expect(page.getByTestId('oauth-consent-age')).toHaveAttribute('data-age', 'under_18');
			await expect(page.getByTestId('oauth-consent-approve')).toHaveCount(0);
			await page.getByTestId('oauth-consent-back').click();
			await expect.poll(() => seen.url?.searchParams.get('error') ?? null).toBe('access_denied');
		} finally {
			await admin.from('user_profiles').update({ date_of_birth: null }).eq('id', runner.id);
			await ctx.close();
		}
	});

	test('a brand-new account passes both gates and lands back on the same request', async ({ browser }) => {
		await owesGates(newcomer.id, { consent: true });
		const ctx = await browser.newContext({ storageState: newcomer.storageStatePath });
		await acceptCookieConsent(ctx);
		const page = await ctx.newPage();

		const consentPath = `/oauth/consent?authorization_id=${await startAuthorization()}`;
		const carried = encodeURIComponent(consentPath);
		await page.goto(consentPath);

		await page.waitForURL((u) => u.pathname === '/auth/confirm-age', { timeout: 15_000 });
		expect(new URL(page.url()).search).toBe(`?return_to=${carried}`);
		await passConsentGate(page);

		await page.waitForURL((u) => u.pathname === '/onboarding', { timeout: 15_000 });
		expect(new URL(page.url()).search).toBe(`?return_to=${carried}`);
		await skipOnboarding(page);

		await page.waitForURL((u) => u.pathname + u.search === consentPath, { timeout: 15_000 });
		await expect(page.getByRole('heading', { level: 1 })).toContainText('Consent e2e client');
		await expect(page.getByTestId('oauth-consent-approve')).toBeVisible();
		await ctx.close();
	});

	test('a gate never follows a return_to off the site', async ({ browser }) => {
		const ctx = await browser.newContext({ storageState: newcomer.storageStatePath });
		await acceptCookieConsent(ctx);
		const page = await ctx.newPage();
		const offSite: string[] = [];
		// A listener, not a route mock: nothing is stubbed, and `.example` never
		// resolves, so a followed off-site return_to can only show up here.
		page.on('request', (req) => {
			if (new URL(req.url()).hostname === 'evil.example') offSite.push(req.url());
		});

		await owesGates(newcomer.id, { consent: true });
		await page.goto(`/auth/confirm-age?return_to=${encodeURIComponent('https://evil.example/')}`);
		await passConsentGate(page);
		await page.waitForURL((u) => u.pathname === '/onboarding', { timeout: 15_000 });
		expect(new URL(page.url()).search).toBe('');

		await owesGates(newcomer.id, { consent: false });
		await page.goto(`/onboarding?return_to=${encodeURIComponent('//evil.example')}`);
		await skipOnboarding(page);
		await page.waitForURL((u) => u.pathname === '/dashboard', { timeout: 15_000 });

		expect(offSite).toEqual([]);
		await ctx.close();
	});
});
