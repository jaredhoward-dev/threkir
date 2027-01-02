import type { Page } from '@playwright/test';

import { expect, test } from '../fixtures/test';
import { getAdminClient } from '../fixtures/local-supabase';
import { brokenIcons, itemsWiderThanScreen, openAtTextSize } from '../fixtures/large-text';
import { catchUpButton } from '../fixtures/session-runner';
import { spokenLines, stubSpeech } from '../fixtures/speech';
import { USER_A } from '../fixtures/users';

/**
 * The player's voice (issue #1690, decisions § 3670): off until the runner
 * turns it on in the player, remembered in this browser, and silent once the
 * player is left. The page's clock is stopped and moved by hand, so a slow
 * machine drops no count.
 */
test.describe('/sessions/[id] - the player speaks', () => {
	test.use({ storageState: USER_A.storageStatePath });

	const planIds: string[] = [];

	test.afterEach(async () => {
		const admin = getAdminClient();
		for (const id of planIds.splice(0)) {
			await admin.from('gym_workouts').delete().eq('metadata->>session_plan_id', id);
			await admin.from('session_plans').delete().eq('id', id);
		}
	});

	async function seedPlan(): Promise<string> {
		const admin = getAdminClient();
		const { data, error } = await admin
			.from('session_plans')
			.insert({
				author_id: USER_A.id,
				wait_between_steps: false,
				title: `e2e voice ${Math.random().toString(36).slice(2, 7)}`
			})
			.select('id')
			.single();
		if (error) throw error;
		const id = data.id as string;
		planIds.push(id);
		const item = { plan_id: id, kind: 'hold', duration_s: 4, per_side: false, repeats: 1, side_order: 'alternate' };
		const { error: itemError } = await admin.from('session_plan_items').insert([
			{ ...item, position: 0, movement_name: 'Bird dog', repeats: 2, rest_s: 4, cue: 'Hold 30 s' },
			{ ...item, position: 1, movement_name: 'Side plank', per_side: true },
			{ ...item, position: 2, movement_name: 'Squat', kind: 'reps', duration_s: null, reps: 8 }
		]);
		if (itemError) throw itemError;
		return id;
	}

	async function openPlayer(page: Page, id: string) {
		await page.clock.install();
		await page.goto(`/sessions/${id}`);
		const start = page.getByTestId('session-start');
		await expect(start).toBeVisible({ timeout: 10_000 });
		await page.clock.pauseAt(await page.evaluate(() => Date.now() + 1000));
		await start.click();
		const runner = page.getByTestId('session-runner');
		await expect(runner).toBeVisible();
		return runner;
	}

	test('says nothing until it is turned on, and is remembered', async ({ page }) => {
		await stubSpeech(page);
		const id = await seedPlan();
		let runner = await openPlayer(page, id);
		const voice = runner.getByTestId('session-voice');
		await expect(voice).toHaveAccessibleName('Turn on the voice');
		await expect(runner.getByTestId('session-phase-status')).toHaveText(
			'Get ready, Repeat 1 of 2'
		);
		await page.clock.runFor(4_000);
		expect(await spokenLines(page)).toEqual([]);

		await voice.click();
		await expect(voice).toHaveAccessibleName('Turn off the voice');
		// Joined part-way through, so not the length, which is no longer true.
		expect((await spokenLines(page))[0]).toBe('Bird dog. Repeat 1 of 2. Hold 30 seconds');
		await expect(runner.getByTestId('session-phase-status')).toHaveText('');

		runner = await openPlayer(page, id);
		await expect(voice).toHaveAccessibleName('Turn off the voice');
		await expect.poll(() => spokenLines(page)).toContain('Bird dog');

		await voice.click();
		const said = await spokenLines(page);
		await page.clock.runFor(4_000);
		expect((await spokenLines(page)).filter((l) => l !== '(cut)')).toEqual(
			said.filter((l) => l !== '(cut)')
		);
		await expect(runner.getByTestId('session-phase-status')).not.toHaveText('');
		await openPlayer(page, id);
		await expect(voice).toHaveAccessibleName('Turn on the voice');
	});

	test('says a whole session in order, and stops when it is left', async ({ page }) => {
		await stubSpeech(page);
		const id = await seedPlan();
		const runner = await openPlayer(page, id);
		await runner.getByTestId('session-voice').click();
		await page.clock.runFor(30_000);
		await expect(runner.getByTestId('session-step-name')).toHaveText('Squat');
		await runner.getByTestId('session-done').click();
		await expect(runner.getByTestId('session-summary-save')).toBeVisible();
		await page.clock.runFor(1_000);
		expect(await spokenLines(page)).toEqual([
			'Bird dog', '3', '2', '1',
			'Hold. Repeat 1 of 2. 4 seconds. Hold 30 seconds', '3', '2', '1',
			'Rest. 4 seconds. Next: Bird dog. Repeat 2 of 2', '3', '2', '1',
			'Hold. Repeat 2 of 2. 4 seconds', '3', '2', '1',
			'Side plank (Left)', '3', '2', '1',
			'Hold. 4 seconds', '3', '2', '1',
			'Switch sides. Side plank (Right)',
			'Hold. 4 seconds', '3', '2', '1',
			'Squat',
			'Session complete'
		]);
		// The heading says the same words, so the focus is not on it.
		await expect(runner).toBeFocused();
		await runner.getByTestId('session-summary-save').click();
		await expect(runner).toBeHidden({ timeout: 10_000 });
	});

	test('leaving the player cuts the line off and says no more', async ({ page }) => {
		await stubSpeech(page);
		const runner = await openPlayer(page, await seedPlan());
		await runner.getByTestId('session-voice').click();
		await runner.getByTestId('session-abandon').click();
		await page
			.getByTestId('session-abandon-dialog')
			.getByRole('button', { name: 'Discard' })
			.click();
		await expect(runner).toBeHidden();
		expect(await spokenLines(page)).toEqual(['Bird dog', '(cut)']);
		await page.clock.runFor(10_000);
		expect(await spokenLines(page)).toEqual(['Bird dog', '(cut)']);
	});

	test('a movement done from the summary is said like any other, and ends on the summary', async ({
		page
	}) => {
		await stubSpeech(page);
		const runner = await openPlayer(page, await seedPlan());
		await runner.getByTestId('session-voice').click();
		for (const step of ['Bird dog', 'Rest', 'Bird dog', 'Side plank', 'Side plank', 'Squat']) {
			await expect(runner.getByTestId('session-step-name')).toHaveText(step);
			await page.clock.runFor(1_000);
			await runner.getByTestId(step === 'Rest' ? 'session-done' : 'session-skip').click();
		}
		await page.clock.runFor(1_000);
		const before = await spokenLines(page);
		// Nothing was done, so it is not called complete.
		expect(before.at(-1)).toBe('Session summary');
		await expect(runner).toBeFocused();

		await catchUpButton(runner, 'Side plank').click();
		await page.clock.runFor(500);
		await runner.getByTestId('session-catch-up-back').click();
		// Opened again, it is named again.
		await catchUpButton(runner, 'Side plank').click();
		await page.clock.runFor(20_000);
		await expect(runner.getByRole('heading', { name: 'Partly done' })).toBeFocused();
		expect((await spokenLines(page)).slice(before.length)).toEqual([
			'Side plank (Left)', '3',
			'Side plank (Left)', '3', '2', '1',
			'Hold. 4 seconds', '3', '2', '1',
			'Switch sides. Side plank (Right)',
			'Hold. 4 seconds', '3', '2', '1',
			'Session summary'
		]);
	});

	for (const [choice, left] of [
		['Stop for now', false],
		['Review and save', true]
	] as const) {
		test(`${choice} cuts the line off and says no more`, async ({ page }) => {
			await stubSpeech(page);
			const runner = await openPlayer(page, await seedPlan());
			await page.clock.runFor(7_500);
			await expect(runner.getByTestId('session-step-name')).toHaveText('Rest');
			await runner.getByTestId('session-voice').click();
			await runner.getByTestId('session-abandon').click();
			await page
				.getByTestId('session-abandon-dialog')
				.getByRole('button', { name: choice })
				.click();
			if (left) await expect(runner.getByTestId('session-summary-save')).toBeVisible();
			else await expect(runner).toBeHidden();
			const said = await spokenLines(page);
			expect(said).toHaveLength(2);
			expect(said[0]).toMatch(/^Rest\./);
			expect(said[1]).toBe('(cut)');
			await page.clock.runFor(10_000);
			expect(await spokenLines(page)).toEqual(said);
		});
	}

	test('a browser that swallows the voice until a press speaks on the first one', async ({
		page
	}) => {
		await stubSpeech(page, ['en-US'], true);
		const id = await seedPlan();
		let runner = await openPlayer(page, id);
		const voice = runner.getByTestId('session-voice');
		await voice.click();
		await expect(voice).toHaveAccessibleName('Turn off the voice');

		runner = await openPlayer(page, id);
		await expect(voice).toHaveAccessibleName('Turn off the voice');
		await page.clock.runFor(5_000);
		expect((await spokenLines(page)).filter((l) => l !== '(cut)')).toEqual([]);
		await expect(voice).toHaveAccessibleName('Turn on the voice');
		await expect(runner.getByTestId('session-voice-note')).not.toBeEmpty();
		await voice.click();
		expect((await spokenLines(page)).at(-1)).toMatch(/^Bird dog/);
		await page.clock.runFor(50);
		await expect(runner.getByTestId('session-voice-note')).toBeEmpty();
	});

	test('nothing goes back to a session that is being saved', async ({ page, mockRoute }) => {
		let release = () => {};
		const held = new Promise<void>((resolve) => (release = resolve));
		let posts = 0;
		await mockRoute(page, '**/rest/v1/gym_workouts*', async (route) => {
			if (route.request().method() === 'POST') {
				posts++;
				await held;
			}
			await route.continue();
		});
		const runner = await openPlayer(page, await seedPlan());
		await page.clock.runFor(7_500);
		await runner.getByTestId('session-abandon').click();
		await page
			.getByTestId('session-abandon-dialog')
			.getByRole('button', { name: 'Review and save' })
			.click();
		await runner.getByTestId('session-summary-save').click();
		await expect.poll(() => posts).toBe(1);

		const back = runner.getByTestId('session-summary-back');
		await expect(back).toHaveAttribute('aria-disabled', 'true');
		await back.dispatchEvent('click');
		await page.keyboard.press('Escape');
		await expect(runner.getByTestId('session-summary-save')).toBeVisible();
		await expect(runner.getByTestId('session-execution-band')).toHaveCount(0);
		release();
		await expect(runner).toBeHidden({ timeout: 10_000 });
	});

	test('a skip and a back each say the step they land on', async ({ page }) => {
		await stubSpeech(page);
		const runner = await openPlayer(page, await seedPlan());
		await page.clock.runFor(1_000);
		await runner.getByTestId('session-voice').click();
		await runner.getByTestId('session-skip').click();
		await expect(runner.getByTestId('session-step-name')).toHaveText('Rest');
		await page.clock.runFor(1_000);
		await runner.getByTestId('session-menu-trigger').click();
		await runner.getByTestId('session-back').click();
		await page.clock.runFor(50);
		const said = (await spokenLines(page)).filter((l) => !/^(\d|\(cut\))$/.test(l));
		expect(said).toEqual([
			'Bird dog',
			'Rest. 4 seconds. Next: Bird dog. Repeat 2 of 2',
			'Bird dog'
		]);
	});

	for (const [voices, note] of [
		[null, "This browser can't speak."],
		[['ja-JP'], 'This device has no voice for your language.']
	] as const) {
		test(`says so at the control: ${note}`, async ({ page }) => {
			await stubSpeech(page, voices && [...voices]);
			const runner = await openPlayer(page, await seedPlan());
			const shown = runner.getByTestId('session-voice-note');
			await expect(shown).toBeEmpty();
			await runner.getByTestId('session-voice').click();
			await expect(shown).toHaveText(note);
			expect(await spokenLines(page)).toEqual([]);
			// The screen reader is not left with neither.
			await expect(runner.getByTestId('session-phase-status')).not.toHaveText('');
			await page.clock.runFor(4_000);
			await expect(runner.getByTestId('session-remaining')).toHaveText('3');
		});
	}

	for (const [width, px] of [
		[390, 16],
		[320, 32]
	]) {
		test(`the control and its note fit ${width} px at ${px} px text`, async ({ page }) => {
			await page.setViewportSize({ width, height: 844 });
			await stubSpeech(page, ['ja-JP']);
			const id = await seedPlan();
			await openAtTextSize(page, `/sessions/${id}`, px, page.getByTestId('session-start'));
			await page.getByTestId('session-start').click();
			const runner = page.getByTestId('session-runner');
			await runner.getByTestId('session-voice').click();
			await expect(runner.getByTestId('session-voice-note')).not.toBeEmpty();
			expect(await brokenIcons(page)).toEqual([]);
			expect((await itemsWiderThanScreen(page)).wide).toEqual([]);
		});
	}
});
