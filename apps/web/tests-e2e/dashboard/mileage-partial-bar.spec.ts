import { expect, test } from '../fixtures/test';

import { browserDate, noonOnBrowserDay } from '../fixtures/dates';
import { acceptCookieConsent } from '../fixtures/helpers';
import { createSagaUsers, deleteSagaUsers, type SagaUser } from '../fixtures/saga-users';
import { insertRun } from '../fixtures/simulate';

/**
 * The mileage chart's Month and Year views are drawn from the dashboard's
 * 730-day read, which starts on an arbitrary day. The year that day falls in
 * is a bar made of what is left of it, and the chart has to say so: in the
 * bar's own label, in the readout, and in a sentence under the chart
 * (decisions § 3346).
 *
 * The plant is one run today and one on the day after the window starts.
 * The second sits in the year the window cuts on every day but one: when the
 * window starts on 31 December the day after is already the next year, the
 * cut year holds no run, and there is no cut bar to mark.
 *
 * The two runs are also two years apart, so every month between them is one
 * with no run, and each keeps its slot (decisions § 3350).
 */

const WINDOW_DAYS = 730;
const OLD_RUN_OFFSET = -(WINDOW_DAYS - 1);
const cutYear = browserDate(-WINDOW_DAYS).slice(0, 4);
const monthIndex = (day: string) => Number(day.slice(0, 4)) * 12 + Number(day.slice(5, 7));
const monthsShown = monthIndex(browserDate()) - monthIndex(browserDate(OLD_RUN_OFFSET)) + 1;
const oldRunYear = browserDate(OLD_RUN_OFFSET).slice(0, 4);

test.describe('mileage chart: the bar the two-year window cuts', () => {
	let user: SagaUser;

	test.beforeAll(async () => {
		[user] = await createSagaUsers(1, { displayNames: ['Two Year Runner'] });
		await insertRun({
			user_id: user.id,
			started_at: new Date().toISOString(),
			distance_m: 6_000,
			duration_s: 1_800,
		});
		await insertRun({
			user_id: user.id,
			started_at: noonOnBrowserDay(OLD_RUN_OFFSET),
			distance_m: 9_000,
			duration_s: 2_700,
		});
	});

	test.afterAll(async () => {
		if (user) await deleteSagaUsers([user]);
	});

	test('the year the window cuts says where its total starts; the week view says nothing', async ({
		browser
	}) => {
		const ctx = await browser.newContext({ storageState: user.storageStatePath });
		await acceptCookieConsent(ctx);
		const page = await ctx.newPage();

		try {
			await page.goto('/dashboard/progress');
			const card = page
				.locator('section')
				.filter({ has: page.getByRole('heading', { name: 'Distance', exact: true, level: 2 }) });
			const note = card.getByTestId('mileage-partial-note');

			await expect(card.getByRole('listitem').first()).toBeVisible({ timeout: 15_000 });
			await expect(note).toHaveCount(0);

			await card.getByRole('button', { name: 'Year', exact: true }).click();
			const oldest = card.getByRole('listitem').first();
			await expect(oldest).toHaveAccessibleName(new RegExp(`^${oldRunYear} · `));

			if (oldRunYear === cutYear) {
				await expect(oldest).toHaveAccessibleName(new RegExp(`^${cutYear} · from .+ · 9\\.00 km$`));
				await expect(oldest).toHaveClass(/partial/);
				await expect(note).toContainText('goes back two years');
				await expect(note).toContainText(cutYear);
				await oldest.hover();
				await expect(card.getByTestId('mileage-readout')).toContainText(`${cutYear} · from `);
				await expect(card.getByRole('listitem').last()).not.toHaveClass(/partial/);
			} else {
				await expect(oldest).not.toHaveClass(/partial/);
				await expect(note).toHaveCount(0);
			}

			await card.getByRole('button', { name: 'Month', exact: true }).click();
			const months = card.getByRole('listitem');
			await expect(months).toHaveCount(monthsShown);
			await expect(card.locator('.bar-col.empty')).toHaveCount(monthsShown - 2);
			await expect(months.nth(1)).toHaveAccessibleName(/ · 0\.00 km$/);
			await expect(months.nth(1)).not.toHaveClass(/partial/);
			await months.nth(1).hover();
			await expect(card.getByTestId('mileage-readout')).toContainText('0.00 km');
			await expect(months.last()).toHaveAccessibleName(/ · 6\.00 km$/);

			await card.getByRole('button', { name: 'Week', exact: true }).click();
			await expect(note).toHaveCount(0);
		} finally {
			await ctx.close();
		}
	});
});
