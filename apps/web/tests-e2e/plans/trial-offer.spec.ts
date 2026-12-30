import { expect, test } from '../fixtures/test';

import { browserDate } from '../fixtures/dates';
import { acceptCookieConsent } from '../fixtures/helpers';
import { USER_A, USER_C_PRO } from '../fixtures/users';

/**
 * The Pro offer beside a plan being built for a race (issue #1753).
 * `planTrialOffer` is unit-tested; this pins where the offer mounts: for a
 * free runner on a race plan and nowhere else, never in the way of the
 * wizard, and gone for that race once answered.
 *
 * The web checkout grants no trial today, so the offer is the plain link and
 * states no price, trial length or charge date.
 */
const raceDate = browserDate(300);
const otherRaceDate = browserDate(307);

function racePlanUrl(date: string): string {
	return `/plans/new?type=training&raceDate=${date}&raceName=${encodeURIComponent('E2E Trial Half')}&raceDistance=21097`;
}

test.describe('/plans/new — Pro offer, free runner', () => {
	test.use({ storageState: USER_A.storageStatePath });

	test.beforeEach(async ({ context }) => {
		await acceptCookieConsent(context);
	});

	test('a race plan shows the offer as a link to the Pro page, with no terms it cannot promise', async ({
		page,
	}) => {
		await page.goto(racePlanUrl(raceDate));
		await expect(page.getByTestId('race-preset-note')).toBeVisible({ timeout: 10_000 });

		const offer = page.getByTestId('plan-trial-offer');
		await expect(offer).toBeVisible();
		await expect(offer).toContainText('your plan changes itself when you miss a run');
		await expect(offer).toContainText('Your plan is free and works without Pro.');

		const link = offer.getByTestId('plan-trial-link');
		await expect(link).toHaveAttribute('href', '/settings/upgrade');
		await expect(link).toHaveAttribute('target', '_blank');
		await expect(offer.getByTestId('plan-trial-terms')).toHaveCount(0);
		await expect(offer.getByTestId('plan-trial-start')).toHaveCount(0);

		await expect(page.getByRole('button', { name: /Create plan/ })).toBeEnabled({ timeout: 5_000 });
	});

	test('"Not now" hides the offer for that race across a reload, and another race still shows it', async ({
		page,
	}) => {
		await page.goto(racePlanUrl(raceDate));
		const offer = page.getByTestId('plan-trial-offer');
		await expect(offer).toBeVisible({ timeout: 10_000 });

		await offer.getByTestId('plan-trial-dismiss').click();
		await expect(offer).toHaveCount(0);
		await expect(page.getByRole('button', { name: /Create plan/ })).toBeEnabled({ timeout: 5_000 });

		await page.reload();
		await expect(page.getByTestId('race-preset-note')).toBeVisible({ timeout: 10_000 });
		await expect(page.getByTestId('plan-trial-offer')).toHaveCount(0);

		await page.goto(racePlanUrl(otherRaceDate));
		await expect(page.getByTestId('plan-trial-offer')).toBeVisible({ timeout: 10_000 });
	});

	test('a race entered in the wizard raises the offer, and "Not now" holds for that race day', async ({
		page,
		mockRoute,
	}) => {
		const typedRaceDate = browserDate(70);
		await mockRoute(page, '**/api/coach/plan-request', async (route) => {
			await route.fulfill({
				status: 200,
				contentType: 'application/json',
				body: JSON.stringify({
					inputs: {
						goalEvent: 'distance_10k',
						raceDate: typedRaceDate,
						goalTimeSec: null,
						recent5kSec: null,
						daysPerWeek: 4,
						weeks: null,
						beginnerWalkRun: false,
						planName: 'E2E Typed 10K',
						assumptions: [],
					},
				}),
			});
		});

		await page.goto('/plans/new?type=training');
		const editor = page.locator('form.plan-editor');
		await expect(editor).toBeVisible({ timeout: 10_000 });
		await expect(page.getByTestId('plan-trial-offer')).toHaveCount(0);

		await editor.getByRole('textbox', { name: 'Describe the plan you want' }).fill('a 10K in ten weeks');
		await editor.getByRole('button', { name: 'Fill in the form' }).click();
		await expect(editor.locator('.ai-applied')).toBeVisible({ timeout: 10_000 });

		const offer = page.getByTestId('plan-trial-offer');
		await expect(offer).toBeVisible();
		await expect(offer.getByTestId('plan-trial-link')).toHaveAttribute('href', '/settings/upgrade');

		await offer.getByTestId('plan-trial-dismiss').click();
		await expect(offer).toHaveCount(0);

		await page.goto(`/plans/new?type=training&raceDate=${typedRaceDate}&raceName=E2E&raceDistance=10000`);
		await expect(page.getByTestId('race-preset-note')).toBeVisible({ timeout: 10_000 });
		await expect(page.getByTestId('plan-trial-offer')).toHaveCount(0);
	});

	test('a plan with no race shows no offer', async ({ page }) => {
		await page.goto('/plans/new?type=training');
		await expect(page.getByRole('button', { name: /Create plan/ })).toBeVisible({ timeout: 10_000 });
		await expect(page.getByTestId('race-preset-note')).toHaveCount(0);
		await expect(page.getByTestId('plan-trial-offer')).toHaveCount(0);
	});
});

test.describe('/plans/new — Pro offer, Pro runner', () => {
	test.use({ storageState: USER_C_PRO.storageStatePath });

	test.beforeEach(async ({ context }) => {
		await acceptCookieConsent(context);
	});

	test('a Pro runner building a race plan is never shown the offer', async ({ page }) => {
		await page.goto(racePlanUrl(raceDate));
		await expect(page.getByTestId('race-preset-note')).toBeVisible({ timeout: 10_000 });
		await expect(page.getByRole('button', { name: /Create plan/ })).toBeEnabled({ timeout: 5_000 });
		await expect(page.getByTestId('plan-trial-offer')).toHaveCount(0);
	});
});
