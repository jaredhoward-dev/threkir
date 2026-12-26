import { expect, test } from '../fixtures/test';

import { switchRunsToAllTime } from '../fixtures/helpers';
import { USER_A } from '../fixtures/users';

/**
 * /runs — load-failure vs empty-state split.
 *
 * A transient network / DB failure loading the run list used to collapse to
 * an empty array — indistinguishable from a brand-new account with zero runs
 * — so /runs showed the "No runs yet / log your first run" onboarding card
 * with no way to retry. fetchRunsWithError now distinguishes a real error
 * from a genuinely-empty result, and the page renders a distinct, retryable
 * error card. This pins that split.
 */
test.describe('/runs — load failure', () => {
	test.use({ storageState: USER_A.storageStatePath });

	test('a failed runs fetch shows a retryable error, NOT the empty state', async ({ page }) => {
		let failNext = true;
		await page.route('**/rest/v1/runs**', async (route) => {
			if (route.request().method() === 'GET' && failNext) {
				failNext = false;
				await route.fulfill({
					status: 500,
					contentType: 'application/json',
					body: JSON.stringify({ message: 'simulated failure' })
				});
				return;
			}
			await route.fallback();
		});

		await page.goto('/runs');

		// Error state, not the "no runs yet" onboarding card.
		await expect(page.getByTestId('runs-load-error')).toBeVisible({ timeout: 15_000 });
		await expect(page.getByTestId('runs-empty-no-data')).toHaveCount(0);
		// The detail line is catalogue copy, not the response's own English.
		await expect(page.getByTestId('runs-load-error')).not.toContainText('simulated failure');

		// Retry recovers — the second runs fetch is allowed through, so the
		// list resolves and the error card clears.
		await page.getByTestId('runs-load-error-retry').click();
		await expect(page.getByTestId('runs-load-error')).toHaveCount(0, { timeout: 15_000 });
	});

	test('Retry keeps focus while the load keeps failing, then hands it to the page heading', async ({
		page
	}) => {
		let fail = true;
		await page.route('**/rest/v1/runs**', async (route) => {
			if (route.request().method() === 'GET' && fail) {
				await route.fulfill({
					status: 500,
					contentType: 'application/json',
					body: JSON.stringify({ message: 'simulated failure' })
				});
				return;
			}
			await route.fallback();
		});

		await page.goto('/runs');
		const retry = page.getByTestId('runs-load-error-retry');
		await expect(retry).toBeVisible({ timeout: 15_000 });

		await retry.press('Enter');
		await expect(retry, 'a second failure mounts a new Retry, which takes focus').toBeFocused({
			timeout: 15_000
		});

		fail = false;
		await retry.press('Enter');
		await expect(page.getByTestId('runs-load-error')).toHaveCount(0, { timeout: 15_000 });
		await expect(page.getByRole('heading', { level: 1 })).toBeFocused();
	});

	test('a failed Load more keeps the button and says so, instead of ending the list', async ({
		page
	}) => {
		// The second page used the swallowing fetch, so a failed read came
		// back as zero rows, cleared hasMore, and unmounted the button — the
		// runner's history silently stopped at the first page with no hint
		// that anything had gone wrong.
		//
		// The affordance only exists in paginated mode, which is "All time"
		// with both other filters at "all". USER_A's seeded back-history is
		// deep enough to fill more than one 50-run page.
		await page.goto('/runs');
		await switchRunsToAllTime(page);

		const loadMore = page.getByRole('button', { name: /Load \d+ more/ });
		await expect(loadMore).toBeVisible({ timeout: 15_000 });

		// Fail the page-two read only. It is the one runs GET carrying the
		// keyset cursor — an `or` filter opening on `started_at.lt.` — so
		// that identifies it exactly; matching on "the next runs GET" instead
		// would fire on whichever read happened to be in flight.
		let failNext = true;
		await page.route('**/rest/v1/runs**', async (route) => {
			const url = new URL(route.request().url());
			const isPageTwo = (url.searchParams.get('or') ?? '').startsWith('(started_at.lt.');
			if (route.request().method() === 'GET' && isPageTwo && failNext) {
				failNext = false;
				await route.fulfill({
					status: 500,
					contentType: 'application/json',
					body: JSON.stringify({ message: 'simulated page-2 failure' })
				});
				return;
			}
			await route.fallback();
		});

		await loadMore.click();
		await expect(page.getByTestId('runs-load-more-error')).toBeVisible({ timeout: 15_000 });

		// The affordance survives as the retry, and recovers.
		const retry = page.getByRole('button', { name: 'Retry' });
		await expect(retry).toBeVisible();
		await expect(retry).toBeFocused();
		await retry.click();
		await expect(page.getByTestId('runs-load-more-error')).toHaveCount(0, { timeout: 15_000 });
	});

	test('the last Load more takes the button away and focuses the first run it added', async ({ page }) => {
		const LAST_PAGE = 3;
		await page.goto('/runs');
		await switchRunsToAllTime(page);
		const loadMore = page.getByRole('button', { name: /Load \d+ more/ });
		await expect(loadMore).toBeVisible({ timeout: 15_000 });

		// A page shorter than the limit is the last one.
		await page.route('**/rest/v1/runs**', async (route) => {
			const url = new URL(route.request().url());
			const isPageTwo = (url.searchParams.get('or') ?? '').startsWith('(started_at.lt.');
			if (route.request().method() !== 'GET' || !isPageTwo) {
				await route.fallback();
				return;
			}
			const response = await route.fetch();
			const rows = (await response.json()) as unknown[];
			await route.fulfill({ response, json: rows.slice(0, LAST_PAGE) });
		});

		const cards = page.getByTestId('runs-grid-view').locator('.run-card');
		const before = await cards.count();
		await loadMore.press('Enter');
		await expect(cards).toHaveCount(before + LAST_PAGE, { timeout: 15_000 });
		await expect(loadMore).toHaveCount(0);
		await expect(cards.nth(before)).toBeFocused();
	});

	test('a second press while Load more is loading asks for nothing', async ({ page, mockRoute }) => {
		await page.goto('/runs');
		await switchRunsToAllTime(page);
		const loadMore = page.getByTestId('runs-load-more');
		await expect(loadMore).toBeVisible({ timeout: 15_000 });

		let asked = 0;
		let release!: () => void;
		const held = new Promise<void>((resolve) => (release = resolve));
		await mockRoute(page, '**/rest/v1/runs**', async (route) => {
			const url = new URL(route.request().url());
			const isPageTwo = (url.searchParams.get('or') ?? '').startsWith('(started_at.lt.');
			if (route.request().method() === 'GET' && isPageTwo) {
				asked += 1;
				await held;
			}
			await route.fallback();
		});

		const cards = page.getByTestId('runs-grid-view').locator('.run-card');
		const before = await cards.count();
		await loadMore.press('Enter');
		await expect(loadMore).toHaveAttribute('aria-disabled', 'true');
		await expect.poll(() => asked).toBe(1);
		await loadMore.press('Enter');
		await expect(loadMore).toHaveAttribute('aria-busy', 'true');
		release();

		await expect.poll(() => cards.count(), { timeout: 15_000 }).toBeGreaterThan(before);
		expect(asked).toBe(1);
	});
});
