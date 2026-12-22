import type { Page } from '@playwright/test';
import { expect, test } from '../fixtures/test';
import type { MockRoute } from '../fixtures/mock-route';
import { USER_A } from '../fixtures/users';
import { acceptCookieConsent, setStorageOnLoad } from '../fixtures/helpers';
import { waitForExploreSettled } from '../fixtures/heatmap';

/**
 * Explore's way into "Post a group run" (issue #1623): with the Events layer
 * on and nothing in view, the sheet offers it beside "Build a route here",
 * and only while posting is open. A wide screen under the Routes tab draws
 * the list column in the sheet's place, and its empty state offers the same
 * link under the same two conditions. The reads are stubbed, so the view is
 * empty whatever the seed holds and the flag is whichever the test says.
 */

const json = (body: string) => ({ status: 200, contentType: 'application/json', body });

async function stubEmptyView(page: Page, mockRoute: MockRoute, viewRpc: string, postingOpen: boolean) {
	await mockRoute(page, `**/rest/v1/rpc/${viewRpc}*`, (route) => route.fulfill(json('[]')));
	await mockRoute(page, '**/rest/v1/rpc/explore_nearest*', (route) => route.fulfill(json('[]')));
	await mockRoute(page, '**/rest/v1/rpc/clubless_group_runs_enabled*', (route) =>
		route.fulfill(json(postingOpen ? 'true' : 'false')),
	);
}

/**
 * Open Explore and wait until the view's read and the closest-item read that
 * follows an empty view have both answered. The sheet starts out empty before
 * any read, so asserting straight after `goto` scores the page before the
 * stubs it is meant to be read through have run.
 */
async function openEmptyView(page: Page, url: string, viewRpc: string) {
	const answered = (rpc: string) =>
		page.waitForResponse((r) => r.url().includes(`/rest/v1/rpc/${rpc}`), { timeout: 15_000 });
	const view = answered(viewRpc);
	const nearest = answered('explore_nearest');
	await page.goto(url);
	await view;
	await nearest;
	await waitForExploreSettled(page);
}

test.describe('Explore offers Post a group run where no event is in view', () => {
	test.use({ storageState: USER_A.storageStatePath, viewport: { width: 390, height: 844 } });

	test.beforeEach(async ({ context }) => {
		await acceptCookieConsent(context);
		await setStorageOnLoad(context, { local: { explore_map_last_view: '30,-45,9' } });
	});

	test('posting open: the empty Events view links to the posting form', async ({ page, mockRoute }) => {
		await stubEmptyView(page, mockRoute, 'public_events_in_bbox', true);
		await openEmptyView(page, '/explore?show=events', 'public_events_in_bbox');
		await expect(page.getByTestId('explore-sheet')).toHaveAttribute('data-state', 'empty', { timeout: 15_000 });
		const post = page.getByTestId('explore-post-group-run');
		await expect(post).toHaveText(/Post a group run/);
		await expect(post).toHaveAttribute('href', '/group-runs/new');
		await expect(post).not.toHaveClass(/btn-primary/);
	});

	test('posting closed: the empty Events view has no such link', async ({ page, mockRoute }) => {
		await stubEmptyView(page, mockRoute, 'public_events_in_bbox', false);
		await openEmptyView(page, '/explore?show=events', 'public_events_in_bbox');
		await expect(page.getByTestId('explore-sheet')).toHaveAttribute('data-state', 'empty', { timeout: 15_000 });
		await expect(page.getByTestId('explore-build-here')).toBeVisible();
		await expect(page.getByTestId('explore-post-group-run')).toHaveCount(0);
	});

	test('with only Routes on, the empty view does not offer it', async ({ page, mockRoute }) => {
		await stubEmptyView(page, mockRoute, 'discoverable_routes_in_bbox', true);
		await openEmptyView(page, '/explore?show=routes', 'discoverable_routes_in_bbox');
		await expect(page.getByTestId('explore-sheet')).toHaveAttribute('data-state', 'empty', { timeout: 15_000 });
		await expect(page.getByTestId('explore-build-here')).toBeVisible();
		await expect(page.getByTestId('explore-post-group-run')).toHaveCount(0);
	});
});

test.describe('Explore list column offers Post a group run where no event is in view', () => {
	test.use({ storageState: USER_A.storageStatePath, viewport: { width: 1300, height: 900 } });

	test.beforeEach(async ({ context }) => {
		await acceptCookieConsent(context);
		await setStorageOnLoad(context, { local: { explore_map_last_view: '30,-45,9' } });
	});

	async function stubEmptyColumn(page: Page, mockRoute: MockRoute, postingOpen: boolean, eventsOn = true) {
		await stubEmptyView(page, mockRoute, 'discoverable_routes_in_bbox', postingOpen);
		if (eventsOn) {
			await mockRoute(page, '**/rest/v1/rpc/public_events_in_bbox*', (route) => route.fulfill(json('[]')));
		}
	}

	test('posting open, Events on: the column empty state links to the posting form', async ({ page, mockRoute }) => {
		await stubEmptyColumn(page, mockRoute, true);
		await openEmptyView(page, '/explore?show=routes,events&under=routes', 'public_events_in_bbox');
		const empty = page.getByTestId('explore-list-empty');
		await expect(empty).toBeVisible({ timeout: 15_000 });
		const post = empty.getByTestId('explore-post-group-run');
		await expect(post).toHaveText(/Post a group run/);
		await expect(post).toHaveAttribute('href', '/group-runs/new');
		await expect(post).not.toHaveClass(/btn-primary/);
		await expect(empty.getByTestId('explore-build-here')).toBeVisible();
	});

	test('posting closed: the column empty state has no such link', async ({ page, mockRoute }) => {
		await stubEmptyColumn(page, mockRoute, false);
		await openEmptyView(page, '/explore?show=routes,events&under=routes', 'public_events_in_bbox');
		const empty = page.getByTestId('explore-list-empty');
		await expect(empty).toBeVisible({ timeout: 15_000 });
		await expect(empty.getByTestId('explore-build-here')).toBeVisible();
		await expect(page.getByTestId('explore-post-group-run')).toHaveCount(0);
	});

	test('with only Routes on, the column empty state does not offer it', async ({ page, mockRoute }) => {
		await stubEmptyColumn(page, mockRoute, true, false);
		await openEmptyView(page, '/explore?show=routes&under=routes', 'discoverable_routes_in_bbox');
		const empty = page.getByTestId('explore-list-empty');
		await expect(empty).toBeVisible({ timeout: 15_000 });
		await expect(empty.getByTestId('explore-build-here')).toBeVisible();
		await expect(page.getByTestId('explore-post-group-run')).toHaveCount(0);
	});
});
