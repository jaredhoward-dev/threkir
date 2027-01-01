import type { Page } from '@playwright/test';
import { expect, test } from '../fixtures/test';

import { getAdminClient } from '../fixtures/local-supabase';
import { USER_A } from '../fixtures/users';

/**
 * /coach: a question that was not answered (decisions § 3519). It goes back in
 * the composer when the server never had it, stays in the conversation when it
 * did, and is never sent twice. A reply and a live message stay out of an open
 * archive.
 */

const QUESTION = 'How should I taper for ten days?';
const ARCHIVED_AT = '2026-05-02T12:00:00.000Z';

const sse = (events: [string, object][]) =>
	events.map(([event, data]) => `event: ${event}\ndata: ${JSON.stringify(data)}\n\n`).join('');

const answer = (text: string) =>
	sse([
		['meta', { user_message_id: null, tier: 'pro', limits: { daily_limit: 20 } }],
		['token', { text }],
		['done', { assistant_message_id: null }]
	]);

async function clearThread() {
	const { error } = await getAdminClient()
		.from('coach_messages')
		.delete()
		.eq('user_id', USER_A.id)
		.is('plan_id', null);
	if (error) throw new Error(error.message);
}

async function store(rows: { role: string; content: string; archived_at?: string; created_at?: string }[]) {
	const { data, error } = await getAdminClient()
		.from('coach_messages')
		.insert(rows.map((r) => ({ user_id: USER_A.id, plan_id: null, ...r })))
		.select('id');
	if (error) throw new Error(error.message);
	return data!.map((r) => r.id as string);
}

async function open(page: Page) {
	await page.goto('/coach?plan=none');
	const composer = page.locator('form.composer textarea');
	await expect(composer).toBeVisible({ timeout: 15_000 });
	await expect(page.locator('.primer')).toBeVisible({ timeout: 15_000 });
	return composer;
}

test.describe('/coach: a question that was not answered', () => {
	test.use({ storageState: USER_A.storageStatePath });
	test.beforeEach(async ({ page }) => {
		await clearThread();
		await page.route('**/rest/v1/rpc/is_pro*', (route) =>
			route.fulfill({ status: 200, contentType: 'application/json', body: 'true' })
		);
	});
	test.afterEach(clearThread);

	test('one the server never had goes back in the composer', async ({ page, mockRoute }) => {
		await mockRoute(page, '**/api/coach', (route) =>
			route.fulfill({ status: 503, contentType: 'application/json', body: '{}' })
		);
		const composer = await open(page);
		await composer.fill(QUESTION);
		await composer.press('Enter');
		await expect(page.locator('.error')).toBeVisible({ timeout: 10_000 });
		await expect(composer).toHaveValue(QUESTION);
		await expect(page.locator('.bubble')).toHaveCount(0);
	});

	test('something newer in the composer is kept, and the question waits above it', async ({
		page,
		mockRoute
	}) => {
		let release = () => {};
		const held = new Promise<void>((resolve) => (release = resolve));
		const asked: string[] = [];
		await mockRoute(page, '**/api/coach', async (route) => {
			const body = route.request().postDataJSON();
			asked.push(body.messages.at(-1).content);
			if (asked.length === 1) {
				await held;
				await route.fulfill({ status: 503, contentType: 'application/json', body: '{}' });
				return;
			}
			await route.fulfill({ status: 200, contentType: 'text/event-stream', body: answer('Cut a third.') });
		});
		const composer = await open(page);
		await composer.fill(QUESTION);
		await composer.press('Enter');
		await expect(composer).toHaveValue('');
		await composer.fill('And what about sleep?');
		release();

		const waiting = page.getByTestId('coach-unsent');
		await expect(waiting).toContainText(QUESTION, { timeout: 10_000 });
		await expect(composer).toHaveValue('And what about sleep?');

		await waiting.getByRole('button', { name: 'Try again' }).click();
		await expect(page.locator('.bubble', { hasText: 'Cut a third.' })).toBeVisible({ timeout: 10_000 });
		await expect(waiting).toHaveCount(0);
		await expect(composer).toHaveValue('And what about sleep?');
		expect(asked).toEqual([QUESTION, QUESTION]);
	});

	test('one the server kept stays put, and Try again asks for the answer only', async ({
		page,
		mockRoute
	}) => {
		const modes: string[] = [];
		await mockRoute(page, '**/api/coach', async (route) => {
			modes.push(route.request().postDataJSON().mode);
			if (modes.length === 1) {
				await store([{ role: 'user', content: QUESTION }]);
				await route.fulfill({ status: 502, contentType: 'application/json', body: '{}' });
				return;
			}
			await route.fulfill({ status: 200, contentType: 'text/event-stream', body: answer('Cut a third.') });
		});
		const composer = await open(page);
		await composer.fill(QUESTION);
		await composer.press('Enter');

		const cut = page.getByTestId('coach-answer-cut');
		await expect(cut).toBeVisible({ timeout: 10_000 });
		await expect(composer).toHaveValue('');
		await expect(page.locator('.bubble.user')).toHaveCount(1);

		await cut.getByRole('button', { name: 'Try again' }).click();
		await expect(page.locator('.bubble', { hasText: 'Cut a third.' })).toBeVisible({ timeout: 10_000 });
		await expect(cut).toHaveCount(0);
		await expect(page.locator('.bubble.user')).toHaveCount(1);
		expect(modes).toEqual(['send', 'regenerate']);
	});

	test('a retry while the first request is still answering waits for that answer', async ({
		page,
		mockRoute
	}) => {
		const asked: { mode: string; turn_id: string }[] = [];
		await mockRoute(page, '**/api/coach', async (route) => {
			asked.push(route.request().postDataJSON());
			if (asked.length === 1) {
				await store([{ role: 'user', content: QUESTION }]);
				await route.abort();
				return;
			}
			await route.fulfill({
				status: 409,
				contentType: 'application/json',
				body: JSON.stringify({ code: 'coach_turn_answering' })
			});
		});
		const composer = await open(page);
		await composer.fill(QUESTION);
		await composer.press('Enter');
		const cut = page.getByTestId('coach-answer-cut');
		await cut.getByRole('button', { name: 'Try again' }).click();
		await expect.poll(() => asked.length).toBe(2);
		await expect(cut).toHaveCount(0);

		await store([{ role: 'assistant', content: 'Cut a third.' }]);
		await expect(page.locator('.bubble', { hasText: 'Cut a third.' })).toHaveCount(1, { timeout: 10_000 });
		await expect(page.locator('.bubble.user')).toHaveCount(1);
		await expect(cut).toHaveCount(0);
		expect(asked.map((a) => a.mode)).toEqual(['send', 'regenerate']);
		expect(asked[1].turn_id).toBe(asked[0].turn_id);
	});

	test('the cut question typed again asks for its answer only', async ({ page, mockRoute }) => {
		const asked: { mode: string; turn_id: string }[] = [];
		await mockRoute(page, '**/api/coach', async (route) => {
			asked.push(route.request().postDataJSON());
			if (asked.length === 1) {
				await store([{ role: 'user', content: QUESTION }]);
				await route.fulfill({ status: 502, contentType: 'application/json', body: '{}' });
				return;
			}
			await route.fulfill({ status: 200, contentType: 'text/event-stream', body: answer('Cut a third.') });
		});
		const composer = await open(page);
		await composer.fill(QUESTION);
		await composer.press('Enter');
		await expect(page.getByTestId('coach-answer-cut')).toBeVisible({ timeout: 10_000 });
		await composer.fill(QUESTION);
		await composer.press('Enter');
		await expect(page.locator('.bubble', { hasText: 'Cut a third.' })).toBeVisible({ timeout: 10_000 });
		await expect(page.locator('.bubble.user')).toHaveCount(1);
		expect(asked.map((a) => a.mode)).toEqual(['send', 'regenerate']);
		expect(asked[1].turn_id).toBe(asked[0].turn_id);
	});

	test('a question answered out of sight is asked again under a new id', async ({ page, mockRoute }) => {
		const asked: { turn_id: string }[] = [];
		await mockRoute(page, '**/api/coach', async (route) => {
			asked.push(route.request().postDataJSON());
			if (asked.length === 1) {
				await store([{ role: 'user', content: QUESTION }]);
				await route.abort();
				return;
			}
			if (asked.length === 2) {
				await route.fulfill({
					status: 409,
					contentType: 'application/json',
					body: JSON.stringify({ code: 'coach_turn_answered' })
				});
				return;
			}
			await route.fulfill({ status: 200, contentType: 'text/event-stream', body: answer('Cut a third.') });
		});
		const composer = await open(page);
		await composer.fill(QUESTION);
		await composer.press('Enter');
		const retry = page.getByTestId('coach-answer-cut').getByRole('button', { name: 'Try again' });
		await retry.click();
		await expect.poll(() => asked.length).toBe(2);
		await retry.click();
		await expect(page.locator('.bubble', { hasText: 'Cut a third.' })).toBeVisible({ timeout: 10_000 });
		expect(asked[1].turn_id).toBe(asked[0].turn_id);
		expect(asked[2].turn_id).not.toBe(asked[0].turn_id);
	});

	test('a live message stays out of an open archive', async ({ page }) => {
		await store([
			{ role: 'user', content: 'An old question', archived_at: ARCHIVED_AT, created_at: '2026-05-02T11:59:00.000Z' },
			{ role: 'assistant', content: 'An old answer', archived_at: ARCHIVED_AT, created_at: '2026-05-02T11:59:30.000Z' }
		]);
		await open(page);
		await page.getByRole('button', { name: /Show conversations/i }).click();
		await page.locator('.archive-row', { hasText: 'An old question' }).click();
		await expect(page.locator('.bubble', { hasText: 'An old answer' })).toBeVisible({ timeout: 10_000 });

		// The active row's count says the live message has arrived. Realtime may
		// still be joining, so each try stores another.
		const active = page.locator('.thread-row').first();
		await expect(async () => {
			await store([{ role: 'assistant', content: 'From another device' }]);
			await expect(active).toContainText(/Active · \d/, { timeout: 2_000 });
		}).toPass({ timeout: 30_000 });
		await expect(page.locator('.bubble')).toHaveCount(2);
		await expect(page.locator('.bubble', { hasText: 'From another device' })).toHaveCount(0);

		await page.getByRole('button', { name: 'Back to active' }).click();
		await expect(page.locator('.bubble', { hasText: 'From another device' }).first()).toBeVisible({ timeout: 10_000 });
		await expect(page.locator('.bubble', { hasText: 'An old answer' })).toHaveCount(0);
	});

	test('the edit form refuses more than the limit and keeps the text', async ({ page }) => {
		await store([
			{ role: 'user', content: QUESTION, created_at: '2026-05-02T11:59:00.000Z' },
			{ role: 'assistant', content: 'Cut a third.', created_at: '2026-05-02T11:59:30.000Z' }
		]);
		await page.goto('/coach?plan=none');
		const mine = page.locator('.bubble.user').last();
		await mine.getByRole('button', { name: 'Edit', exact: true }).click();
		const field = mine.getByRole('textbox', { name: 'Edit your message' });
		await field.fill('a'.repeat(601));
		await expect(mine.getByTestId('char-limit-note')).toContainText('601');
		await expect(mine.getByRole('button', { name: 'Save & resend' })).toBeDisabled();
		await expect(field).toHaveValue('a'.repeat(601));
	});
});
