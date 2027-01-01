import type { Page } from '@playwright/test';
import { expect, test } from '../fixtures/test';
import { browserDate, noonOnBrowserDay } from '../fixtures/dates';
import { acceptCookieConsent, setStorageOnLoad } from '../fixtures/helpers';
import { itemsWiderThanScreen, openAtTextSize } from '../fixtures/large-text';
import { getAdminClient } from '../fixtures/local-supabase';
import { createSagaUsers, deleteSagaUsers, type SagaUser } from '../fixtures/saga-users';
import { insertRun } from '../fixtures/simulate';

/**
 * A plan with a race two weeks off, a change it made to itself and a request
 * waiting for the coach, read at large text on a phone (WCAG 1.4.4, 1.4.10).
 * The static sweep in large-text-reflow.spec.ts has no plan to open.
 */
const SIZES = [
	{ name: '150 % on 390 px', width: 390, height: 844, px: 24 },
	{ name: '200 % on 320 px', width: 320, height: 640, px: 32 },
];

const admin = getAdminClient();
let athlete: SagaUser;
let coach: SagaUser;
const planId = crypto.randomUUID();

test.describe.configure({ mode: 'serial' });

test.beforeAll(async ({}, testInfo) => {
	[athlete, coach] = await createSagaUsers(2, {
		displayNames: ['Large Text Athlete', 'Large Text Coach'],
		baseURL: testInfo.project.use.baseURL,
	});
	const weekId = crypto.randomUUID();
	const easyId = crypto.randomUUID();
	const tempoId = crypto.randomUUID();
	const seeded = [
		await admin.from('coach_athletes').insert({
			coach_id: coach.id,
			athlete_id: athlete.id,
			status: 'active',
			invite_token: `e2e-large-text-${planId}`,
			accepted_at: new Date().toISOString(),
		}),
		await admin.from('training_plans').insert({
			id: planId,
			user_id: athlete.id,
			name: 'e2e large text',
			goal_event: 'distance_half',
			goal_distance_m: 21_097,
			start_date: browserDate(0),
			end_date: browserDate(13),
			status: 'active',
			days_per_week: 4,
			assigned_by_coach_id: coach.id,
		}),
		await admin
			.from('plan_weeks')
			.insert({ id: weekId, plan_id: planId, week_index: 0, phase: 'build', target_volume_m: 16_000 }),
		await admin.from('plan_workouts').insert([
			{ id: easyId, week_id: weekId, scheduled_date: browserDate(2), kind: 'easy', target_distance_m: 8_000 },
			{ id: tempoId, week_id: weekId, scheduled_date: browserDate(4), kind: 'tempo', target_distance_m: 8_000 },
			{ id: crypto.randomUUID(), week_id: weekId, scheduled_date: browserDate(6), kind: 'marathon_pace', target_distance_m: 12_500 },
		]),
		await admin.from('plan_adjustments').insert({
			plan_id: planId,
			user_id: athlete.id,
			trigger: 'missed_session',
			week_index: 0,
			occurrence_key: 'e2e-large-text',
			changes: [
				{
					workout_id: tempoId,
					reason: 'drop_key_session',
					before: { scheduled_date: browserDate(4), kind: 'easy', target_distance_m: 5_000 },
					after: { scheduled_date: browserDate(4), kind: 'tempo', target_distance_m: 8_000 },
					restore: {},
				},
			],
		}),
		await admin.from('plan_change_requests').insert({
			plan_id: planId,
			athlete_id: athlete.id,
			coach_id: coach.id,
			include_following: false,
			workouts: [{ id: easyId, scheduled_date: browserDate(3) }],
			weeks: [],
		}),
	];
	expect(seeded.map((r) => r.error)).toEqual(seeded.map(() => null));
	// A recent run, so the race day panel has a finish to split.
	await insertRun({
		user_id: athlete.id,
		started_at: noonOnBrowserDay(-3),
		duration_s: 3_600,
		distance_m: 10_000,
	});
});

test.afterAll(async () => {
	await deleteSagaUsers([athlete, coach].filter(Boolean));
});

for (const size of SIZES) {
	test(`the plan and the coach conversation fit at ${size.name}`, async ({ browser }) => {
		for (const [who, route, testId] of [
			[athlete, `/plans/${planId}`, 'plan-adjust-card'],
			[coach, `/plans/${planId}`, 'coach-adjust-card'],
			[coach, `/messages/${athlete.id}`, 'plan-change-request'],
		] as const) {
			const ctx = await browser.newContext({
				storageState: who.storageStatePath,
				viewport: { width: size.width, height: size.height },
			});
			try {
				await acceptCookieConsent(ctx);
				const page = await ctx.newPage();
				await openAtTextSize(page, route, size.px);
				await expect(page.getByTestId(testId).first()).toBeVisible({ timeout: 15_000 });
				const { wide, cut } = await itemsWiderThanScreen(page);
				expect(wide, `${who === coach ? 'coach' : 'athlete'} ${route}:\n${wide.join('\n')}`).toEqual([]);
				const words = cut.filter((line) => line.includes('"') && !line.includes('.visually-hidden'));
				expect(words, `${route} cuts words:\n${words.join('\n')}`).toEqual([]);

				// A day name must fit its own cell, not only the screen.
				const spilling = await page
					.locator('.strip-row .day')
					.evaluateAll((days) => days.filter((d) => d.scrollWidth > d.clientWidth + 1).length);
				expect(spilling, `${route}: week cells narrower than their text`).toBe(0);

				if (testId === 'plan-change-request') {
					const line = page.getByTestId(testId).locator('.diff li').first();
					const chars = await line.evaluate(
						(el) => el.getBoundingClientRect().width / parseFloat(getComputedStyle(el).fontSize)
					);
					expect(chars, 'a line of the request is a column of letters').toBeGreaterThan(5);
				}
			} finally {
				await ctx.close();
			}
		}
	});
}

/** Words of the month calendar on show that leave their own box, or its day's. */
function calendarSpills(page: Page): Promise<string[]> {
	return page.locator('.cal').evaluate((cal) => {
		const out: string[] = [];
		for (const el of cal.querySelectorAll<HTMLElement>('h3, .day-num, .kind-pill, .dist')) {
			if (el.getClientRects().length === 0) continue;
			const box = (el.closest('.cell') ?? el).getBoundingClientRect();
			const words = document.createRange();
			words.selectNodeContents(el);
			const drawn = words.getBoundingClientRect();
			if (drawn.left < box.left - 1 || drawn.right > box.right + 1 || el.scrollWidth > el.clientWidth + 1)
				out.push(`${el.className || el.tagName}: ${el.textContent?.trim()}`);
		}
		return out;
	});
}

for (const size of [{ name: '100 % on 320 px', width: 320, height: 640, px: 16 }, ...SIZES]) {
	for (const [locale, kinds] of [
		['en', ['Easy', 'Tempo', 'Marathon pace']],
		['de', ['Locker', 'Tempo', 'Marathontempo']],
	] as const) {
		test(`the month lists its planned days in full at ${size.name}, ${locale}`, async ({ browser }) => {
			const ctx = await browser.newContext({
				storageState: athlete.storageStatePath,
				viewport: { width: size.width, height: size.height },
				locale,
			});
			try {
				await acceptCookieConsent(ctx);
				await setStorageOnLoad(ctx, { local: { locale } });
				const page = await ctx.newPage();
				await openAtTextSize(page, `/plans/${planId}`, size.px);
				await expect(page.locator('html')).toHaveAttribute('lang', locale);
				const cal = page.locator('.cal');
				if (!(await cal.isVisible())) await page.locator('.calendar-section summary').click();
				await expect(cal).toBeVisible();

				// The plan may run into next month, so its days are read across both.
				const listed: string[] = [];
				for (;;) {
					const days = cal.locator('.cell:visible');
					expect(await days.count(), 'a month in the plan lists at least a day').toBeGreaterThan(0);
					const boxes = await days.evaluateAll((els) => els.map((el) => el.getBoundingClientRect().top));
					expect(new Set(boxes).size, 'one day to a row').toBe(boxes.length);
					for (const day of await days.locator('.day-num').all())
						expect(await day.evaluate((el) => getComputedStyle(el, '::before').content)).toMatch(/^"\p{L}/u);
					listed.push(...(await cal.locator('.kind-full:visible').allInnerTexts()));
					expect(await calendarSpills(page)).toEqual([]);
					const next = cal.locator('.nav').last();
					if (await next.isDisabled()) break;
					await next.click();
				}
				expect(listed.map((k) => k.toLowerCase())).toEqual(kinds.map((k) => k.toLowerCase()));
			} finally {
				await ctx.close();
			}
		});
	}
}
