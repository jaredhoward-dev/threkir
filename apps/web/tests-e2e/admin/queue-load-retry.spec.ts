import { expect, test } from '../fixtures/test';

import { USER_A } from '../fixtures/users';

/**
 * The two admin queues (/admin/club-verification, /admin/park-alerts) offer
 * Retry on a failed read. Their rows and actions are pinned by
 * clubs/verification-request.spec.ts and parks/park-nps-alerts.spec.ts; this
 * spec plants nothing and only follows a read that fails, then answers. The
 * park jobs' activity page is held to the same, and to its empty state; its
 * rows are in parks/park-alert-activity.spec.ts.
 */

const QUEUES = [
	{ name: 'club verification', path: '/admin/club-verification', rpc: 'club_verification_queue', id: 'club-verification' },
	{ name: 'park alerts', path: '/admin/park-alerts', rpc: 'admin_park_nps_alerts', id: 'park-alerts' },
];

test.describe('admin queues: a failed read', () => {
	test.use({ storageState: USER_A.storageStatePath });

	for (const queue of QUEUES) {
		test(`${queue.name}: Retry reads the queue again and lands on the selected tab`, async ({ page, mockRoute }) => {
			let fail = true;
			await mockRoute(page, `**/rest/v1/rpc/${queue.rpc}*`, (route) =>
				fail
					? route.fulfill({ status: 500, contentType: 'application/json', body: '{"message":"boom"}' })
					: route.continue(),
			);
			await page.goto(queue.path);
			const retry = page.getByTestId(`${queue.id}-load-retry`);
			await expect(retry).toBeVisible({ timeout: 15_000 });
			await expect(page.getByTestId(`${queue.id}-load-error`)).toBeVisible();

			fail = false;
			await retry.click();
			await expect(page.getByTestId(`${queue.id}-load-error`)).toHaveCount(0, { timeout: 15_000 });
			await expect(retry).toHaveCount(0);
			await expect(page.getByTestId(`${queue.id}-tab-pending`)).toBeFocused();
		});
	}

	test('club verification: a tab opened after a failed read is loading, not empty', async ({ page, mockRoute }) => {
		let fail = true;
		let release = () => {};
		const held = new Promise<void>((r) => (release = r));
		await mockRoute(page, '**/rest/v1/rpc/club_verification_queue*', async (route) => {
			if (fail) {
				await route.fulfill({ status: 500, contentType: 'application/json', body: '{"message":"boom"}' });
				return;
			}
			await held;
			await route.fulfill({ status: 200, contentType: 'application/json', body: '[]' });
		});
		await page.goto('/admin/club-verification');
		await expect(page.getByTestId('club-verification-load-error')).toBeVisible({ timeout: 15_000 });

		fail = false;
		await page.getByTestId('club-verification-tab-verified').click();
		await expect(page.getByTestId('club-verification-load-error')).toHaveCount(0);
		await expect(page.getByTestId('club-verification-empty')).toHaveCount(0);
		release();
		await expect(page.getByTestId('club-verification-empty')).toBeVisible({ timeout: 15_000 });
	});

	test("club verification: the last tab's requests leave before the next tab's are read", async ({ page, mockRoute }) => {
		const row = (view: string) => ({
			request_id: view === 'pending' ? '00000000-0000-4000-8000-000000000001' : null,
			club_id: `00000000-0000-4000-8000-00000000000${view === 'pending' ? 2 : 3}`,
			club_name: `Mock ${view} club`,
			club_slug: `mock-${view}-club`,
			club_website_url: null,
			club_is_verified: view === 'verified',
			club_is_public: true,
			member_count: 4,
			owner_name: 'Mock Owner',
			organisation: null,
			domain: null,
			note: null,
			status: view === 'pending' ? 'pending' : null,
			proof_method: null,
			proof_verified_at: null,
			proof_detail: null,
			last_checked_at: null,
			check_failures: 0,
			decision_reason: null,
			close_reason: null,
			created_at: null,
			decided_at: null,
			closed_at: null,
		});
		let release!: () => void;
		const held = new Promise<void>((r) => (release = r));
		await mockRoute(page, '**/rest/v1/rpc/club_verification_queue*', async (route) => {
			const view = new URL(route.request().url()).searchParams.get('p_view') ?? '';
			if (view === 'verified') await held;
			await route.fulfill({ status: 200, contentType: 'application/json', body: JSON.stringify([row(view)]) });
		});
		await page.goto('/admin/club-verification');
		const rows = page.getByTestId('club-verification-row');
		await expect(rows).toHaveAttribute('data-club', 'mock-pending-club', { timeout: 15_000 });

		// A pending request under Verified was offered Remove badge.
		await page.getByTestId('club-verification-tab-verified').click();
		await expect(page.getByTestId('club-verification-tab-verified')).toHaveAttribute('aria-pressed', 'true');
		await expect(rows).toHaveCount(0);
		await expect(page.getByTestId('club-verification-revoke')).toHaveCount(0);
		await expect(page.getByTestId('club-verification-empty')).toHaveCount(0);

		release();
		await expect(rows).toHaveAttribute('data-club', 'mock-verified-club', { timeout: 15_000 });
		await expect(rows.getByTestId('club-verification-revoke')).toBeVisible();
	});

	test('park job activity: Retry reads the period again and lands on it', async ({ page, mockRoute }) => {
		let fail = true;
		await mockRoute(page, '**/rest/v1/rpc/admin_park_alert_activity*', (route) =>
			fail
				? route.fulfill({ status: 500, contentType: 'application/json', body: '{"message":"boom"}' })
				: route.continue(),
		);
		await page.goto('/admin/park-alerts/activity');
		const retry = page.getByTestId('park-activity-load-retry');
		await expect(retry).toBeVisible({ timeout: 15_000 });

		fail = false;
		await retry.click();
		await expect(page.getByTestId('park-activity-switch')).toBeVisible({ timeout: 15_000 });
		await expect(page.getByTestId('park-activity-load-error')).toHaveCount(0);
		await expect(page.getByTestId('park-activity-period-30')).toBeFocused();
	});

	test('park job activity: a period in which nothing happened says so', async ({ page, mockRoute }) => {
		await mockRoute(page, '**/rest/v1/rpc/admin_park_alert_activity*', (route) =>
			route.fulfill({
				status: 200,
				contentType: 'application/json',
				body: JSON.stringify({
					reopen_enabled: false,
					close_enabled: false,
					outcomes: { closed: 0, dismissed: 0, reviewed: 0, waiting: 0, ambiguous: 0 },
					changes: [],
					held: [],
					would_close: [],
				}),
			}),
		);
		await page.goto('/admin/park-alerts/activity');
		await expect(page.getByTestId('park-activity-empty')).toBeVisible({ timeout: 15_000 });
		await expect(page.getByTestId('park-activity-switch')).toHaveAttribute('data-on', 'false');
		await expect(page.getByTestId('park-activity-close-switch')).toHaveText('Automatic closing is off.');
	});

	test('park job activity: a closure the sweep held back is listed with its alert and its reason', async ({ page, mockRoute }) => {
		await mockRoute(page, '**/rest/v1/rpc/admin_park_alert_activity*', (route) =>
			route.fulfill({
				status: 200,
				contentType: 'application/json',
				body: JSON.stringify({
					reopen_enabled: false,
					close_enabled: false,
					outcomes: { closed: 0, dismissed: 0, reviewed: 0, waiting: 1, ambiguous: 0 },
					changes: [],
					held: [],
					would_close: [
						{
							id: 41,
							at: '2026-12-20T11:41:09.5+00:00',
							matched_trail: 'Limberlost Trail',
							alert_title: 'Limberlost Trail closed for bridge work',
							url: 'https://www.nps.gov/zzzy/planyourvisit/conditions.htm',
							course_name: 'Limberlost Loop',
							course_slug: 'limberlost-loop',
							park_name: 'Mock Park',
							park_slug: 'mock-park',
							region_code: 'US-VA',
						},
					],
				}),
			}),
		);
		await page.goto('/admin/park-alerts/activity');
		const row = page.getByTestId('park-activity-would-close-row');
		await expect(row).toHaveAttribute('data-course', 'limberlost-loop', { timeout: 15_000 });
		await expect(row).toContainText('Limberlost Loop');
		await expect(row).toContainText('Limberlost Trail closed for bridge work');
		await expect(row).toContainText('The alert closes the whole Limberlost Trail, which this course walks.');
		await expect(row.getByRole('link', { name: 'Read on nps.gov' })).toHaveAttribute(
			'href',
			'https://www.nps.gov/zzzy/planyourvisit/conditions.htm',
		);
		await expect(page.getByRole('heading', { name: 'Would have closed' })).toBeVisible();
	});

	test('club verification: a slow read that fails after a tab switch does not replace the newer read', async ({
		page,
		mockRoute,
	}) => {
		const RPC = '/rest/v1/rpc/club_verification_queue';
		let hold = false;
		let caught!: () => void;
		const held = new Promise<void>((resolve) => (caught = resolve));
		let release!: () => void;
		const released = new Promise<void>((resolve) => (release = resolve));
		await mockRoute(page, `**${RPC}*`, async (route) => {
			if (!hold) return route.continue();
			hold = false;
			caught();
			await released;
			await route.fulfill({ status: 500, contentType: 'application/json', body: '{"message":"boom"}' });
		});
		await page.goto('/admin/club-verification');
		const pending = page.getByTestId('club-verification-tab-pending');
		await expect(pending).toBeVisible({ timeout: 15_000 });

		hold = true;
		await page.getByTestId('club-verification-tab-verified').click();
		await held;
		const newer = page.waitForResponse((r) => r.url().includes(RPC) && r.status() === 200);
		await pending.click();
		await newer;
		const late = page.waitForResponse((r) => r.url().includes(RPC) && r.status() === 500);
		release();
		await late;
		await page.evaluate(() => new Promise((done) => requestAnimationFrame(() => requestAnimationFrame(done))));

		await expect(pending).toHaveAttribute('aria-pressed', 'true');
		await expect(page.getByTestId('club-verification-load-error')).toHaveCount(0);
	});
});
