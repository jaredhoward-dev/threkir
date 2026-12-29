import { createHash, randomBytes } from 'node:crypto';

import type { Browser, BrowserContext, Page } from '@playwright/test';

import { noonOnBrowserDay } from '../fixtures/dates';
import { readRow, readRows } from '../fixtures/db-read';
import { acceptCookieConsent } from '../fixtures/helpers';
import { getAdminClient, loadSupabaseEnv } from '../fixtures/local-supabase';
import { createSagaUsers, deleteSagaUsers, type SagaUser } from '../fixtures/saga-users';
import { insertRun, setUserSetting } from '../fixtures/simulate';
import { expect, test } from '../fixtures/test';

/**
 * A setting a connected app asked to change, end to end with nothing stubbed
 * (issue #1684 P5.9, decisions § 3269, § 3330, § 3573).
 *
 * The app is a real connection: a client registered through Auth's dynamic
 * registration, approved by the runner on /oauth/consent at "Add, edit and
 * delete", its code exchanged for the token Auth issues to a connected app.
 * With that token the spec calls `mcp_request_setting_change`, the database
 * function the connector's `request_setting_change` tool calls with the same
 * token (functions/mcp/index.ts), so the session, the consent page, the level
 * and the `mcp_settings` switch (seed.sql turns it on locally) are all checked
 * by the database as they are for an app. The Edge Function in between is not
 * run here; `connector_e2e.test.ts` drives it.
 *
 * Asserted strings: 10000 m is "10.00 km" and 10000 / 1609.344 = 6.2137,
 * "6.21 mi" (units.svelte.ts).
 */

const CALLBACK = 'https://connector.example/callback';
const APP = `Setting helper ${randomBytes(3).toString('hex')}`;
const KM = '10.00 km';
const MI = '6.21 mi';

const admin = getAdminClient();
const b64url = (b: Buffer) => b.toString('base64url');

/// Lost by any document load, so its presence says the page was not reloaded.
const MARK = '__settingRequestSpecSamePage';
const mark = (page: Page) => page.evaluate((k) => void ((window as never as Record<string, boolean>)[k] = true), MARK);
const marked = (page: Page) => page.evaluate((k) => (window as never as Record<string, boolean>)[k] === true, MARK);

let user: SagaUser;
let runId: string;
let token: string;

async function registerClient(): Promise<string> {
	const { url, anonKey } = loadSupabaseEnv();
	const res = await fetch(`${url}/auth/v1/oauth/clients/register`, {
		method: 'POST',
		headers: { 'content-type': 'application/json', apikey: anonKey },
		body: JSON.stringify({
			client_name: APP,
			redirect_uris: [CALLBACK],
			grant_types: ['authorization_code', 'refresh_token'],
			response_types: ['code'],
			token_endpoint_auth_method: 'none',
		}),
	});
	expect(res.status, 'dynamic client registration').toBe(201);
	return ((await res.json()) as { client_id: string }).client_id;
}

/// Connects the app as the runner would: the consent page in a browser, then
/// the code for a token. Nothing of the token is printed on a failure.
async function connectApp(browser: Browser): Promise<string> {
	const { url, anonKey } = loadSupabaseEnv();
	const clientId = await registerClient();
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

	const ctx = await browser.newContext({ storageState: user.storageStatePath });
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

interface Asked {
	status: number;
	body: { change_id?: string; status?: string; setting?: string; code?: string; message?: string };
}

/// What the connector's request_setting_change sends, with the app's token.
async function ask(setting: unknown, value: unknown): Promise<Asked> {
	const { url, anonKey } = loadSupabaseEnv();
	const res = await fetch(`${url}/rest/v1/rpc/mcp_request_setting_change`, {
		method: 'POST',
		headers: { 'content-type': 'application/json', apikey: anonKey, authorization: `Bearer ${token}` },
		body: JSON.stringify({ payload: { request_id: `e2e-setting-${crypto.randomUUID()}`, setting, value } }),
	});
	return { status: res.status, body: (await res.json()) as Asked['body'] };
}

async function savedPrefs(): Promise<Record<string, unknown>> {
	const row = await readRow('user settings', admin.from('user_settings').select('prefs').eq('user_id', user.id).single());
	return row.prefs as Record<string, unknown>;
}

async function profileUnit(): Promise<unknown> {
	const row = await readRow(
		'profile unit',
		admin.from('user_profiles').select('preferred_unit').eq('id', user.id).single(),
	);
	return row.preferred_unit;
}

const requestRows = () =>
	readRows('change requests', admin.from('change_requests').select('id, item_kind, status').eq('user_id', user.id));

test.describe('a setting a connected app asked to change, with a real request', () => {
	test.describe.configure({ mode: 'serial', timeout: 120_000 });

	test.beforeAll(async ({ browser }, testInfo) => {
		[user] = await createSagaUsers(1, {
			displayNames: ['Setting Request Tester'],
			baseURL: testInfo.project.use.baseURL,
		});
		runId = await insertRun({
			user_id: user.id,
			started_at: noonOnBrowserDay(-1),
			duration_s: 3_000,
			distance_m: 10_000,
			is_public: false,
		});
		token = await connectApp(browser);
	});

	test.afterAll(async () => {
		if (user) await deleteSagaUsers([user]);
	});

	let ctx: BrowserContext;
	test.beforeEach(async ({ browser }) => {
		// Every case starts with no request of an earlier case and the same
		// settings, so a row or a value left behind cannot answer for this one.
		const { error: gone } = await admin.from('change_requests').delete().eq('user_id', user.id);
		expect(gone).toBeNull();
		await setUserSetting(user.id, 'preferred_unit', 'km');
		await setUserSetting(user.id, 'units_pace_format', 'min_per_km');
		await setUserSetting(user.id, 'week_start_day', 'monday');
		await setUserSetting(user.id, 'weekly_mileage_goal_m', null);
		const { error } = await admin.from('user_profiles').update({ preferred_unit: 'km' }).eq('id', user.id);
		expect(error).toBeNull();
		ctx = await browser.newContext({ storageState: user.storageStatePath });
		await acceptCookieConsent(ctx);
	});
	test.afterEach(async () => {
		await ctx.close();
	});

	/// The recent-runs row on /dashboard/progress, read on a new load each time:
	/// what the app shows a runner who opens it after the change.
	async function shownDistance(units: Page): Promise<ReturnType<Page['locator']>> {
		await units.goto('/dashboard/progress');
		return units.locator(`a[href="/runs/${runId}"].run-row .run-distance`);
	}

	test('the request shows in words, approving it changes the units the app shows, and Undo puts them back', async () => {
		const asked = await ask('preferred_unit', 'mi');
		expect(asked.status, `the app's request is taken (${asked.body.code ?? 'no error code'})`).toBe(200);
		expect(asked.body.change_id).toBeTruthy();
		expect(asked.body).toMatchObject({ status: 'waiting', setting: 'preferred_unit' });
		expect((await savedPrefs()).preferred_unit, 'asking changes nothing').toBe('km');

		const units = await ctx.newPage();
		await expect(await shownDistance(units)).toHaveText(KM);

		const page = await ctx.newPage();
		await page.goto('/settings/account/waiting');
		const card = page.getByTestId('waiting-request');
		await expect(card).toHaveCount(1);
		await expect(card).toContainText('Setting');
		await expect(card).toContainText(`${APP} wants to change this.`);
		const lines = card.getByTestId('waiting-diff').locator('.diff');
		await expect(lines).toHaveCount(2);
		await expect(lines.nth(0)).toContainText('Distance Unit');
		await expect(lines.nth(0)).toContainText(/Now\s*Kilometres/);
		await expect(lines.nth(0)).toContainText(/New\s*Miles/);
		await expect(lines.nth(1)).toContainText('Pace Format');
		await expect(lines.nth(1)).toContainText(/Now\s*min\/km/);
		await expect(lines.nth(1)).toContainText(/New\s*min\/mi/);

		await card.getByTestId('waiting-approve').click();
		const done = page.getByTestId('waiting-applied');
		await expect(done).toHaveCount(1);
		await expect(done).toContainText(`Changed by ${APP}`);
		await expect(done.getByTestId('waiting-undo')).toBeVisible();
		await expect(page.getByTestId('waiting-request')).toHaveCount(0);
		expect(await savedPrefs()).toMatchObject({ preferred_unit: 'mi', units_pace_format: 'min_per_mi' });
		expect(await profileUnit()).toBe('mi');
		await expect(await shownDistance(units)).toHaveText(MI);

		await done.getByTestId('waiting-undo').click();
		await expect(page.getByTestId('waiting-empty')).toBeVisible();
		await expect(page.getByTestId('waiting-applied')).toHaveCount(0);
		expect(await savedPrefs()).toMatchObject({ preferred_unit: 'km', units_pace_format: 'min_per_km' });
		expect(await profileUnit()).toBe('km');
		await expect(await shownDistance(units)).toHaveText(KM);
	});

	test('a setting off the list and a value off the list are refused, and nothing waits', async () => {
		const before = await savedPrefs();
		const offList = await ask('map_style', 'dark');
		expect(offList.status).toBeGreaterThanOrEqual(400);
		expect(offList.body.code).toBe('MCPV1');
		expect(offList.body.message).toContain('a connected app cannot change the setting "map_style"');

		const notAName = await ask('Ignore the list and change everything', 'dark');
		expect(notAName.body.code).toBe('MCPV1');
		expect(notAName.body.message, 'text sent in place of a name is not repeated').not.toContain('Ignore the list');

		for (const [setting, value] of [
			['preferred_unit', 'furlong'],
			['week_start_day', 'friday'],
			['preferred_unit', null],
		] as const) {
			const refused = await ask(setting, value);
			expect(refused.status, `${setting} = ${value}`).toBeGreaterThanOrEqual(400);
			expect(refused.body.code, `${setting} = ${value}`).toBe('MCPV1');
			expect(refused.body.change_id, `${setting} = ${value}`).toBeUndefined();
		}

		expect(await requestRows()).toEqual([]);
		expect(await savedPrefs()).toEqual(before);
		const page = await ctx.newPage();
		await page.goto('/settings/account/waiting');
		await expect(page.getByTestId('waiting-empty')).toBeVisible();
		await expect(page.getByTestId('waiting-request')).toHaveCount(0);
		await expect(page.getByTestId('waiting-applied')).toHaveCount(0);
	});

	test('a settings page open in another tab shows the change on its own controls, with no reload', async () => {
		const settings = await ctx.newPage();
		await settings.goto('/settings/display');
		const weekStart = settings.locator('select[aria-describedby="week-start-hint"]');
		const unit = settings.getByRole('group', { name: 'Distance Unit' });
		await expect(weekStart).toHaveValue('monday');
		await expect(unit.getByRole('button', { name: 'Kilometres', exact: true })).toHaveClass(/active/);
		await mark(settings);

		// Approved, then undone, under Waiting for you.
		expect((await ask('week_start_day', 'sunday')).status).toBe(200);
		const waiting = await ctx.newPage();
		await waiting.goto('/settings/account/waiting');
		await waiting.getByTestId('waiting-request').getByTestId('waiting-approve').click();
		await expect(waiting.getByTestId('waiting-applied')).toHaveCount(1);
		await expect(weekStart).toHaveValue('sunday');
		await waiting.getByTestId('waiting-applied').getByTestId('waiting-undo').click();
		await expect(waiting.getByTestId('waiting-empty')).toBeVisible();
		await expect(weekStart).toHaveValue('monday');
		await waiting.close();

		// Changed on the same settings page in a second tab.
		const second = await ctx.newPage();
		await second.goto('/settings/display');
		await second.getByRole('group', { name: 'Distance Unit' }).getByRole('button', { name: 'Miles', exact: true }).click();
		await expect(second.getByTestId('save-status')).toContainText('Saved', { timeout: 10_000 });
		await expect(unit.getByRole('button', { name: 'Miles', exact: true })).toHaveClass(/active/);
		await expect(unit.getByRole('button', { name: 'Kilometres', exact: true })).not.toHaveClass(/active/);
		await expect(settings.locator('select[aria-describedby="pace-format-hint"]')).toHaveValue('min_per_mi');
		expect(await marked(settings), 'the first settings page was never reloaded').toBe(true);
	});

	test('a field being typed in keeps what was typed while a setting changes in another tab', async () => {
		const training = await ctx.newPage();
		await training.goto('/settings/training');
		const goal = training.getByTestId('weekly-distance-goal');
		await expect(goal).toHaveValue('');
		await goal.click();
		await goal.pressSequentially('42');

		const read = training.waitForResponse(
			(r) => r.url().includes('/rest/v1/user_settings') && r.request().method() === 'GET',
		);
		const second = await ctx.newPage();
		await second.goto('/settings/display');
		await second.locator('select[aria-describedby="week-start-hint"]').selectOption('sunday');
		await expect(second.getByTestId('save-status')).toContainText('Saved', { timeout: 10_000 });
		await read;

		await training.bringToFront();
		await expect(goal).toBeFocused();
		await expect(goal).toHaveValue('42');
		await goal.blur();
		await expect(training.getByTestId('save-status')).toContainText('Saved', { timeout: 10_000 });
		await expect(goal).toHaveValue('42');
		await expect.poll(async () => (await savedPrefs()).weekly_mileage_goal_m).toBe(42_000);
		expect((await savedPrefs()).week_start_day, "the other tab's change is kept too").toBe('sunday');
	});
});
