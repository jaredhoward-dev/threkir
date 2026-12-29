import type { BrowserContext, Page, Route } from '@playwright/test';

import { browserDayAt, noonOnBrowserDay } from '../fixtures/dates';
import { acceptCookieConsent } from '../fixtures/helpers';
import type { MockRoute } from '../fixtures/mock-route';
import { createSagaUsers, deleteSagaUsers, type SagaUser } from '../fixtures/saga-users';
import { insertRun, setUserSetting } from '../fixtures/simulate';
import { expect, test } from '../fixtures/test';

/**
 * A changed setting shows without a reload (issue #1684 P5.9, decisions
 * § 3330 and § 3559): on the page that approved or undid it under Waiting for
 * you, and in the runner's other open tab, whether the change came from
 * Waiting for you or from the settings pages.
 *
 * The three Waiting for you functions are stubbed at the network, as in
 * waiting-for-you.spec.ts, because only a connected app can make a request.
 * What the stub cannot do is change the setting, so it writes the settings
 * row with the service role as the database function would; the page's own
 * read after the answer is the real one. The database side has pgTAP.
 *
 * Asserted strings: 10000 m is "10.00 km" and 10000 / 1609.344 = 6.2137,
 * "6.21 mi" (units.svelte.ts).
 */

const LIST = '**/rest/v1/rpc/list_change_requests*';
const ANSWER = '**/rest/v1/rpc/answer_change_request*';
const UNDO = '**/rest/v1/rpc/undo_change_request*';
const KM = '10.00 km';
const MI = '6.21 mi';

const reply = (route: Route, body: unknown) =>
	route.fulfill({ status: 200, contentType: 'application/json', body: JSON.stringify(body) });

function unitRequest(over: Record<string, unknown> = {}) {
	return {
		id: '51111111-1111-4111-8111-111111111111',
		app_name: 'Claude',
		item_kind: 'setting',
		item_id: null,
		item_name: null,
		item_date: null,
		action: 'edit',
		before: { setting: 'preferred_unit', value: 'km' },
		after: { setting: 'preferred_unit', value: 'mi' },
		status: 'waiting',
		created_at: browserDayAt(0, 0),
		expires_at: browserDayAt(1, 0),
		...over,
	};
}

/// Lost by any document load, so its presence says the page was not reloaded.
const MARK = '__settingsSpecSamePage';
const mark = (page: Page) => page.evaluate((k) => void ((window as never as Record<string, boolean>)[k] = true), MARK);
const marked = (page: Page) => page.evaluate((k) => (window as never as Record<string, boolean>)[k] === true, MARK);

let user: SagaUser;
let runId: string;

test.describe('a changed setting shows without a reload, here and in another tab', () => {
	test.describe.configure({ mode: 'serial', timeout: 90_000 });

	test.beforeAll(async ({}, testInfo) => {
		[user] = await createSagaUsers(1, {
			displayNames: ['Other Tab Tester'],
			baseURL: testInfo.project.use.baseURL,
		});
		runId = await insertRun({
			user_id: user.id,
			started_at: noonOnBrowserDay(-1),
			duration_s: 3_000,
			distance_m: 10_000,
			is_public: false,
		});
	});

	test.afterAll(async () => {
		if (user) await deleteSagaUsers([user]);
	});

	let ctx: BrowserContext;
	test.beforeEach(async ({ browser }) => {
		await setUserSetting(user.id, 'preferred_unit', 'km');
		ctx = await browser.newContext({ storageState: user.storageStatePath });
		await acceptCookieConsent(ctx);
	});
	test.afterEach(async () => {
		await ctx.close();
	});

	/// The recent-runs row on /dashboard/progress, which stays on screen.
	const distance = (page: Page) => page.locator(`a[href="/runs/${runId}"].run-row .run-distance`);

	/// Waiting for you with one request to switch to miles, then one change to
	/// undo. Each answer writes the setting as the database function does.
	async function stubWaiting(page: Page, mockRoute: MockRoute) {
		let rows: unknown[] = [unitRequest()];
		await mockRoute(page, LIST, (route) => reply(route, rows));
		await mockRoute(page, ANSWER, async (route) => {
			await setUserSetting(user.id, 'preferred_unit', 'mi');
			rows = [unitRequest({ status: 'applied' })];
			return reply(route, 'applied');
		});
		await mockRoute(page, UNDO, async (route) => {
			await setUserSetting(user.id, 'preferred_unit', 'km');
			rows = [];
			return reply(route, 'undone');
		});
	}

	test('approved, then undone, under Waiting for you: the next view on the same page reads the new unit', async ({
		mockRoute,
	}) => {
		const page = await ctx.newPage();
		await stubWaiting(page, mockRoute);
		await page.goto('/settings/account/waiting');
		const card = page.getByTestId('waiting-request');
		await expect(card.getByTestId('waiting-diff')).toContainText('Miles');
		await mark(page);

		await card.getByTestId('waiting-approve').click();
		await expect(page.getByTestId('waiting-applied')).toBeVisible();

		const row = page.locator(`a[href="/runs/${runId}"]`);
		await page.locator('a[href="/runs"]').first().click();
		await expect(page).toHaveURL(/\/runs$/);
		await page.getByLabel('Date range').selectOption('all');
		await expect(row.locator('.run-stat-value').first()).toHaveText(MI);
		expect(await marked(page), 'no reload between the approval and the reading').toBe(true);

		await page.goBack();
		await expect(page).toHaveURL(/\/settings\/account\/waiting$/);
		await page.getByTestId('waiting-applied').getByTestId('waiting-undo').click();
		await expect(page.getByTestId('waiting-empty')).toBeVisible();

		await page.locator('a[href="/runs"]').first().click();
		await page.getByLabel('Date range').selectOption('all');
		await expect(row.locator('.run-stat-value').first()).toHaveText(KM);
		expect(await marked(page), 'no reload between the undo and the reading').toBe(true);
	});

	test('approved, then undone, under Waiting for you: a second open tab follows without a reload', async ({
		mockRoute,
	}) => {
		const other = await ctx.newPage();
		await other.goto('/dashboard/progress');
		await expect(distance(other)).toHaveText(KM);
		await mark(other);

		const page = await ctx.newPage();
		await stubWaiting(page, mockRoute);
		await page.goto('/settings/account/waiting');
		await page.getByTestId('waiting-request').getByTestId('waiting-approve').click();
		await expect(page.getByTestId('waiting-applied')).toBeVisible();
		await expect(distance(other)).toHaveText(MI);

		await page.getByTestId('waiting-applied').getByTestId('waiting-undo').click();
		await expect(page.getByTestId('waiting-empty')).toBeVisible();
		await expect(distance(other)).toHaveText(KM);
		expect(await marked(other), 'the second tab was never reloaded').toBe(true);
	});

	test('changed on Units & display: a second open tab follows without a reload', async () => {
		const other = await ctx.newPage();
		await other.goto('/dashboard/progress');
		await expect(distance(other)).toHaveText(KM);
		await mark(other);

		const page = await ctx.newPage();
		await page.goto('/settings/display');
		await page.getByRole('button', { name: 'Miles', exact: true }).click();
		await expect(page.getByTestId('save-status')).toContainText('Saved', { timeout: 10_000 });
		await expect(distance(other)).toHaveText(MI);

		await page.getByRole('button', { name: 'Kilometres', exact: true }).click();
		await expect(page.getByTestId('save-status')).toContainText('Saved', { timeout: 10_000 });
		await expect(distance(other)).toHaveText(KM);
		expect(await marked(other), 'the second tab was never reloaded').toBe(true);
	});

	test('the ping between tabs names no account, setting or value', async () => {
		const other = await ctx.newPage();
		await other.goto('/dashboard/progress');
		await expect(distance(other)).toHaveText(KM);
		await other.evaluate(() => {
			const heard: unknown[] = [];
			(window as never as Record<string, unknown>).__settingsSpecHeard = heard;
			new BroadcastChannel('threkir.settings.changed').addEventListener('message', (e) => heard.push(e.data));
		});

		const page = await ctx.newPage();
		await page.goto('/settings/display');
		await page.getByRole('button', { name: 'Miles', exact: true }).click();
		await expect(page.getByTestId('save-status')).toContainText('Saved', { timeout: 10_000 });
		await expect(distance(other)).toHaveText(MI);

		const heard = await other.evaluate(() => (window as never as Record<string, unknown[]>).__settingsSpecHeard);
		expect(heard.length).toBeGreaterThan(0);
		expect(new Set(heard)).toEqual(new Set(['changed']));
		expect(await other.evaluate(() => localStorage.getItem('threkir.settings.changed_at'))).toMatch(/^\d+$/);
	});
});
