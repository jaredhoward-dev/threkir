import { expect, test } from '../fixtures/test';

import { openRouteActions } from '../fixtures/route-actions';
import { deleteRoute, insertRoute } from '../fixtures/simulate';
import { USER_A } from '../fixtures/users';

/**
 * /routes/[id]: who can see a route is said to be unread when it is. A route
 * that is not public may still be shared with named people.
 */

const SHARING = '**/rest/v1/rpc/audience_sharing_enabled*';
const UNREAD = "Couldn't load who this is shared with.";
const DOWN = { status: 500, contentType: 'application/json', body: '{"message":"down"}' };
const answer = (body: 'true' | 'false') => ({ status: 200, contentType: 'application/json', body });

test.describe('/routes/[id] audience', () => {
	test.use({ storageState: USER_A.storageStatePath });

	let routeId = '';

	test.beforeEach(async () => {
		routeId = await insertRoute({
			user_id: USER_A.id,
			name: `Audience ${Date.now()}`,
			waypoints: [
				{ lat: 38.9, lng: -77.05 },
				{ lat: 38.91, lng: -77.05 },
			],
			distance_m: 1_100,
		});
	});

	test.afterEach(async () => {
		await deleteRoute(routeId);
	});

	for (const [name, sharing, shares] of [
		['a share list', answer('true'), DOWN],
		['a sharing check', DOWN, null],
	] as const) {
		test(`${name} that failed is never described as Only me`, async ({ page, mockRoute }) => {
			await mockRoute(page, SHARING, (r) => r.fulfill(sharing));
			if (shares) await mockRoute(page, '**/rest/v1/route_shares?*', (r) => r.fulfill(shares));
			await page.goto(`/routes/${routeId}`);
			await openRouteActions(page);
			const row = page.getByTestId('route-audience-btn');
			await expect(row).toHaveAccessibleDescription(UNREAD, { timeout: 15_000 });
			await expect(page.getByTestId('route-visibility-btn')).toHaveCount(0);
			await expect(page.getByRole('menu')).not.toContainText('Only me');

			await row.click();
			await expect(page.getByTestId('audience-dialog')).toBeVisible();
			if (!shares) return;
			await page.getByTestId('audience-level-private').click();
			await expect(page.getByText('Stop sharing with everyone?')).toBeVisible();
		});
	}

	test('a route is not called Private before its audience is read', async ({ page, mockRoute }) => {
		let release = () => {};
		const held = new Promise<void>((resolve) => (release = resolve));
		await mockRoute(page, SHARING, async (r) => {
			await held;
			await r.fulfill(answer('false'));
		});
		await page.goto(`/routes/${routeId}`);
		await openRouteActions(page);
		const row = page.getByTestId('route-audience-btn');
		await expect(row).toHaveAccessibleDescription('Loading…');
		await expect(row).toHaveAttribute('aria-disabled', 'true');
		await expect(page.getByTestId('route-visibility-btn')).toHaveCount(0);
		release();
		await expect(page.getByTestId('route-visibility-btn')).toHaveAccessibleName('Private');
		await expect(row).toHaveCount(0);
	});

	test('with sharing off the row is the plain Private switch', async ({ page, mockRoute }) => {
		await mockRoute(page, SHARING, (r) => r.fulfill(answer('false')));
		const read = page.waitForResponse((r) => r.url().includes('audience_sharing_enabled'));
		await page.goto(`/routes/${routeId}`);
		await read;
		await openRouteActions(page);
		await expect(page.getByTestId('route-visibility-btn')).toHaveAccessibleName('Private');
		await expect(page.getByTestId('route-visibility-btn')).toHaveAccessibleDescription('Private — tap to make public');
		await expect(page.getByTestId('route-audience-btn')).toHaveCount(0);
	});
});
