import { expect, test } from '../fixtures/test';

import { getAdminClient } from '../fixtures/local-supabase';
import { deleteRoute, deleteRun, insertRoute, insertRun, scoreRunOnServer } from '../fixtures/simulate';
import { USER_A } from '../fixtures/users';
import { readRows } from '../fixtures/db-read';
import { acceptCookieConsent } from '../fixtures/helpers';

/**
 * After the run, on a saved route (issue #1636 § 11, decisions § 3011): one
 * measure of how much of the route a run covered decides which linked runs
 * are attempts, and which route an unlinked run is offered.
 *
 *   - "Best on this route": an abandoned run linked to the route is faster
 *     than every run that finished it, and must not be the best.
 *   - An unlinked run that fits two saved routes asks which, and files the
 *     run under the one the runner picks.
 *   - An unlinked run that fits one saved route keeps the one-tap link.
 *   - Once linked, the times over the route's own segments appear when the
 *     server has timed the run, without a reload.
 */

const uniq = (prefix: string) => `${prefix} ${Date.now()}-${Math.random().toString(36).slice(2, 6)}`;
const M_PER_DEG_LAT = 111_320;
const BASE_LAT = -37.6;
const LNG = 144.6;

/** A run due north from the route's start for `lengthM`, one fix every 20 m. */
function northTrack(lengthM: number, speedMps: number, startedAt: string) {
	const t0 = Date.parse(startedAt);
	const pts: { lat: number; lng: number; ts: string }[] = [];
	for (let d = 0; d <= lengthM + 1e-6; d += 20) {
		pts.push({
			lat: BASE_LAT + d / M_PER_DEG_LAT,
			lng: LNG,
			ts: new Date(t0 + (d / speedMps) * 1000).toISOString(),
		});
	}
	return pts;
}

const northLine = (lengthM: number) => [
	{ lat: BASE_LAT, lng: LNG },
	{ lat: BASE_LAT + lengthM / M_PER_DEG_LAT, lng: LNG },
];

test.describe('after the run: attempts and links on a saved route', () => {
	test.use({ storageState: USER_A.storageStatePath });

	test.beforeEach(async ({ context }) => {
		await acceptCookieConsent(context);
	});

	test('an abandoned run linked to the route is not the best on it', async ({ page }) => {
		let routeId = '';
		const runIds: string[] = [];
		try {
			routeId = await insertRoute({
				user_id: USER_A.id,
				name: uniq('e2e-attempts-route'),
				waypoints: northLine(1200),
				distance_m: 1200,
			});
			const seed = async (lengthM: number, durationS: number, day: string) => {
				const startedAt = `2026-04-${day}T08:00:00Z`;
				const id = await insertRun({
					user_id: USER_A.id,
					started_at: startedAt,
					duration_s: durationS,
					distance_m: lengthM,
					route_id: routeId,
					track: northTrack(lengthM, lengthM / durationS, startedAt),
				});
				runIds.push(id);
				await scoreRunOnServer(id);
				return id;
			};
			const slow = await seed(1200, 600, '20');
			await seed(1200, 540, '21');
			// A quarter of the route in 100 s: the fastest linked run by far.
			await seed(300, 100, '22');

			await page.goto(`/runs/${slow}`);
			const card = page.locator('.route-history');
			await expect(card).toBeVisible({ timeout: 15_000 });
			await expect(card.locator('.meta')).toHaveText('Attempt 2 of 2 — PB: 9:00');
			await expect(card.locator('.headline')).toHaveText('+1:00 behind PB');
		} finally {
			for (const id of runIds) await deleteRun(id).catch(() => {});
			if (routeId) await deleteRoute(routeId).catch(() => {});
		}
	});

	test('a run that fits two saved routes asks which, and links the one picked', async ({ page }) => {
		const whole = uniq('e2e-link-whole');
		const shorter = uniq('e2e-link-shorter');
		const routeIds: string[] = [];
		let runId = '';
		try {
			const wholeId = await insertRoute({
				user_id: USER_A.id,
				name: whole,
				waypoints: northLine(1200),
				distance_m: 1200,
			});
			routeIds.push(wholeId);
			routeIds.push(
				await insertRoute({ user_id: USER_A.id, name: shorter, waypoints: northLine(1050), distance_m: 1050 }),
			);
			runId = await insertRun({
				user_id: USER_A.id,
				started_at: '2026-04-23T08:00:00Z',
				duration_s: 600,
				distance_m: 1200,
				track: northTrack(1200, 2, '2026-04-23T08:00:00Z'),
			});

			await page.goto(`/runs/${runId}`);
			const choice = page.getByTestId('run-route-choice');
			await expect(choice).toBeVisible({ timeout: 15_000 });
			await expect(choice).toContainText('Which route was this?');
			const options = choice.getByTestId('run-route-choice-option');
			await expect(options).toHaveCount(2);
			await expect(options.filter({ hasText: whole })).toHaveCount(1);
			await expect(options.filter({ hasText: shorter })).toHaveCount(1);

			// Nothing is filed until the runner picks.
			const before = await readRows(
				'runs by id',
				getAdminClient().from('runs').select('route_id').eq('id', runId),
			);
			expect(before[0]?.route_id).toBeNull();

			await options.filter({ hasText: whole }).click();
			await expect(choice).toHaveCount(0);
			await expect
				.poll(async () => {
					const rows = await readRows(
						'runs by id',
						getAdminClient().from('runs').select('route_id').eq('id', runId),
					);
					return rows[0]?.route_id;
				})
				.toBe(wholeId);
		} finally {
			if (runId) await deleteRun(runId).catch(() => {});
			for (const id of routeIds) await deleteRoute(id).catch(() => {});
		}
	});

	test('once linked, the segment times appear when the server has timed the run', async ({ page }) => {
		let routeId = '';
		let runId = '';
		const segment = uniq('e2e-link-segment');
		try {
			routeId = await insertRoute({
				user_id: USER_A.id,
				name: uniq('e2e-link-timed'),
				waypoints: northLine(1200),
				distance_m: 1200,
			});
			const { error } = await getAdminClient().from('segments').insert({
				route_id: routeId,
				name: segment,
				start_distance_m: 200,
				end_distance_m: 800,
				author_id: USER_A.id,
			});
			if (error) throw error;
			runId = await insertRun({
				user_id: USER_A.id,
				started_at: '2026-04-26T08:00:00Z',
				duration_s: 600,
				distance_m: 1200,
				track: northTrack(1200, 2, '2026-04-26T08:00:00Z'),
			});

			await page.clock.install();
			await page.goto(`/runs/${runId}`);
			await expect(page.getByTestId('run-segment-efforts-none')).toBeVisible({ timeout: 15_000 });
			await page.locator('.route-suggest-banner').getByRole('button', { name: 'Link', exact: true }).click();
			const note = page.getByTestId('run-segment-efforts-link-check');
			await expect(note).toHaveText('Checking segments…');
			await expect(page.getByTestId('run-segment-efforts-none')).toHaveCount(0);

			// Nothing drains the job queue here, so this is the pass the link queued.
			await scoreRunOnServer(runId);
			await page.clock.fastForward(30_000);
			const row = page.getByTestId('run-segment-efforts').locator('li').filter({ hasText: segment });
			await expect(row).toHaveCount(1, { timeout: 15_000 });
			await expect(row.locator('.time')).toHaveText('5:00');
			await expect(note).toHaveCount(0);
		} finally {
			if (runId) await deleteRun(runId).catch(() => {});
			if (routeId) await deleteRoute(routeId).catch(() => {});
		}
	});

	test('a linked run the server timed over no segment says so', async ({ page }) => {
		let routeId = '';
		let runId = '';
		try {
			routeId = await insertRoute({
				user_id: USER_A.id,
				name: uniq('e2e-no-segment-route'),
				waypoints: northLine(1200),
				distance_m: 1200,
			});
			runId = await insertRun({
				user_id: USER_A.id,
				started_at: '2026-04-27T08:00:00Z',
				duration_s: 600,
				distance_m: 1200,
				route_id: routeId,
				track: northTrack(1200, 2, '2026-04-27T08:00:00Z'),
			});
			await scoreRunOnServer(runId);
			await page.goto(`/runs/${runId}`);
			await expect(page.getByTestId('run-segment-efforts-none')).toHaveText('No segment efforts on this run.', {
				timeout: 15_000,
			});
		} finally {
			if (runId) await deleteRun(runId).catch(() => {});
			if (routeId) await deleteRoute(routeId).catch(() => {});
		}
	});

	test('a run that fits one saved route is offered it, and a run that only starts it is offered nothing', async ({
		page,
	}) => {
		const name = uniq('e2e-link-only');
		let routeId = '';
		const runIds: string[] = [];
		try {
			routeId = await insertRoute({ user_id: USER_A.id, name, waypoints: northLine(1200), distance_m: 1200 });
			const whole = await insertRun({
				user_id: USER_A.id,
				started_at: '2026-04-24T08:00:00Z',
				duration_s: 600,
				distance_m: 1200,
				track: northTrack(1200, 2, '2026-04-24T08:00:00Z'),
			});
			runIds.push(whole);
			const abandoned = await insertRun({
				user_id: USER_A.id,
				started_at: '2026-04-25T08:00:00Z',
				duration_s: 150,
				distance_m: 300,
				track: northTrack(300, 2, '2026-04-25T08:00:00Z'),
			});
			runIds.push(abandoned);

			await page.goto(`/runs/${whole}`);
			const banner = page.locator('.route-suggest-banner');
			await expect(banner).toBeVisible({ timeout: 15_000 });
			await expect(banner).toContainText(name);
			await expect(page.getByTestId('run-route-choice')).toHaveCount(0);

			await page.goto(`/runs/${abandoned}`);
			await expect(page.locator('section h2', { hasText: /^Segments$/ })).toBeVisible({ timeout: 15_000 });
			await expect(page.locator('.route-suggest-banner')).toHaveCount(0);
		} finally {
			for (const id of runIds) await deleteRun(id).catch(() => {});
			if (routeId) await deleteRoute(routeId).catch(() => {});
		}
	});
});
