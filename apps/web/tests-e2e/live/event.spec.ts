import { expect, test } from '../fixtures/test';

import { getAdminClient } from '../fixtures/local-supabase';
import {
	insertEvent,
	insertRacePings,
	insertRaceSession
} from '../fixtures/simulate';
import { acceptCookieConsent } from '../fixtures/helpers';
import { USER_A, USER_B, USER_C_PRO } from '../fixtures/users';

const SYDNEY_RUN_CLUB_ID = 'c1111111-0000-0000-0000-000000000001';

const OUT_OF_ZONE_LAT = -37.8200;
const OUT_OF_ZONE_LNG = 144.9800;

async function deleteRaceState(eventId: string, instanceStart: string) {
	const admin = getAdminClient();
	await admin
		.from('race_pings')
		.delete()
		.eq('event_id', eventId)
		.eq('instance_start', instanceStart);
	await admin
		.from('race_sessions')
		.delete()
		.eq('event_id', eventId)
		.eq('instance_start', instanceStart);
	await admin.from('events').delete().eq('id', eventId);
}

test.describe('/live/event/[id]/[instance]', () => {
	test.use({ storageState: USER_A.storageStatePath });

	test('mounts the pre-race empty state when no race_session exists for the instance', async ({
		page
	}) => {
		const startsAt = new Date(Date.now() + 60 * 60 * 1000).toISOString();
		const eventId = await insertEvent({
			club_id: SYDNEY_RUN_CLUB_ID,
			author_id: USER_A.id,
			title: `e2e live-event pre-race ${Date.now()}`,
			starts_at: startsAt
		});
		const instance = encodeURIComponent(startsAt);

		try {
			await page.goto(`/live/event/${eventId}/${instance}`);

			await expect(
				page.getByText(/Organiser hasn’t armed the race timer/)
			).toBeVisible({ timeout: 10_000 });
			await expect(page.getByText(/No live position data yet/)).toBeVisible();
		} finally {
			await deleteRaceState(eventId, startsAt);
		}
	});

	test('running race + 3 runners: status pill reads Running and leaderboard sorts distance-desc', async ({
		page
	}) => {
		const startsAt = new Date(Date.now() + 60 * 60 * 1000).toISOString();
		const eventId = await insertEvent({
			club_id: SYDNEY_RUN_CLUB_ID,
			author_id: USER_A.id,
			title: `e2e live-event running ${Date.now()}`,
			starts_at: startsAt
		});

		try {
			await insertRaceSession({
				event_id: eventId,
				instance_start: startsAt,
				status: 'running',
				started_at: new Date(Date.now() - 10 * 60 * 1000).toISOString(),
				started_by: USER_A.id
			});

			await insertRacePings({
				event_id: eventId,
				instance_start: startsAt,
				runners: [
					{
						user_id: USER_B.id,
						points: [
							{
								lat: OUT_OF_ZONE_LAT,
								lng: OUT_OF_ZONE_LNG,
								distance_m: 3_500,
								elapsed_s: 600
							}
						]
					},
					{
						user_id: USER_C_PRO.id,
						points: [
							{
								lat: OUT_OF_ZONE_LAT + 0.001,
								lng: OUT_OF_ZONE_LNG + 0.001,
								distance_m: 5_200,
								elapsed_s: 580
							}
						]
					},
					{
						user_id: USER_A.id,
						points: [
							{
								lat: OUT_OF_ZONE_LAT - 0.05,
								lng: OUT_OF_ZONE_LNG - 0.05,
								distance_m: 1_800,
								elapsed_s: 600
							}
						]
					}
				]
			});

			await page.goto(
				`/live/event/${eventId}/${encodeURIComponent(startsAt)}`
			);

			await expect(page.locator('.status-label')).toContainText(/Running/, {
				timeout: 10_000
			});
			await expect(page.locator('.status-dot.status-running')).toBeVisible();

			const runners = page.locator('.leaderboard .runner');
			await expect(runners).toHaveCount(3);

			await expect(runners.nth(0).locator('.name')).toContainText('Morgan Lee');
			await expect(runners.nth(0).locator('.dist')).toContainText('5.20');
			await expect(runners.nth(1).locator('.name')).toContainText('Alex Chen');
			await expect(runners.nth(1).locator('.dist')).toContainText('3.50');
			await expect(runners.nth(2).locator('.name')).toContainText('Jared Howard');
			await expect(runners.nth(2).locator('.dist')).toContainText('1.80');

			await expect(runners.nth(0).locator('.pos')).toContainText('1');
			await expect(runners.nth(2).locator('.pos')).toContainText('3');

			const computedColors = await Promise.all(
				[0, 1, 2].map((i) =>
					runners
						.nth(i)
						.locator('.avatar')
						.evaluate((el) => getComputedStyle(el).color)
				)
			);
			expect(new Set(computedColors).size).toBe(3);
			for (const c of computedColors) {
				expect(c).toMatch(/rgb/);
			}

			await expect(page.locator('.live-section-head .count').first()).toContainText('3');
		} finally {
			await deleteRaceState(eventId, startsAt);
		}
	});

	test('a race changed to a class shows the class, not the old boards', async ({ page }) => {
		const startsAt = new Date(Date.now() + 60 * 60 * 1000).toISOString();
		const title = `e2e live-event class ${Date.now()}`;
		const eventId = await insertEvent({
			club_id: SYDNEY_RUN_CLUB_ID,
			author_id: USER_A.id,
			title,
			starts_at: startsAt
		});
		const admin = getAdminClient();
		const setType = async (patch: { category: string; discipline: string | null }) => {
			const { error } = await admin.from('events').update(patch).eq('id', eventId);
			if (error) throw new Error(`event update failed: ${error.message}`);
		};

		try {
			await insertRaceSession({
				event_id: eventId,
				instance_start: startsAt,
				status: 'running',
				started_at: new Date(Date.now() - 10 * 60 * 1000).toISOString(),
				started_by: USER_A.id
			});
			await insertRacePings({
				event_id: eventId,
				instance_start: startsAt,
				runners: [
					{
						user_id: USER_B.id,
						points: [
							{ lat: OUT_OF_ZONE_LAT, lng: OUT_OF_ZONE_LNG, distance_m: 3_500, elapsed_s: 600 }
						]
					}
				]
			});
			const { error: resultErr } = await admin.from('event_results').insert({
				event_id: eventId,
				instance_start: startsAt,
				user_id: USER_C_PRO.id,
				duration_s: 1500,
				distance_m: 5000,
				finisher_status: 'finished'
			});
			if (resultErr) throw new Error(`result insert failed: ${resultErr.message}`);

			await setType({ category: 'class', discipline: 'Yoga' });
			await page.goto(`/live/event/${eventId}/${encodeURIComponent(startsAt)}`);
			await expect(page.getByTestId('live-event-no-race')).toContainText('Yoga', {
				timeout: 10_000
			});
			await expect(page.getByRole('heading', { level: 1, name: title })).toBeVisible();
			await expect(page).toHaveTitle(title);
			await expect(page.getByTestId('live-oncourse-board')).toHaveCount(0);
			await expect(page.getByTestId('live-course-board')).toHaveCount(0);
			await expect(page.locator('.status-label')).toHaveCount(0);

			await setType({ category: 'run', discipline: null });
			await page.reload();
			await expect(page.getByTestId('live-oncourse-board')).toBeVisible({ timeout: 10_000 });
			await expect(page.getByTestId('live-course-board')).toBeVisible();
			await expect(page.getByTestId('live-event-no-race')).toHaveCount(0);
		} finally {
			await deleteRaceState(eventId, startsAt);
		}
	});

	// A runner whose last ping aged past the stale window (signal loss in a
	// backcountry race) must read DELAYED + "Updated N min ago", never a
	// fresh-looking row — the staleness-honesty contract mirrored from
	// /live/[id].
	test('a runner whose last ping is old is flagged DELAYED on the leaderboard', async ({
		page
	}) => {
		const startsAt = new Date(Date.now() + 60 * 60 * 1000).toISOString();
		const eventId = await insertEvent({
			club_id: SYDNEY_RUN_CLUB_ID,
			author_id: USER_A.id,
			title: `e2e live-event stale ${Date.now()}`,
			starts_at: startsAt
		});

		try {
			await insertRaceSession({
				event_id: eventId,
				instance_start: startsAt,
				status: 'running',
				started_at: new Date(Date.now() - 30 * 60 * 1000).toISOString(),
				started_by: USER_A.id
			});

			const staleAt = new Date(Date.now() - 12 * 60 * 1000).toISOString();
			const freshAt = new Date(Date.now() - 5 * 1000).toISOString();
			await insertRacePings({
				event_id: eventId,
				instance_start: startsAt,
				runners: [
					{
						user_id: USER_C_PRO.id,
						points: [
							{
								lat: OUT_OF_ZONE_LAT + 0.001,
								lng: OUT_OF_ZONE_LNG + 0.001,
								distance_m: 5_200,
								elapsed_s: 580,
								at: freshAt
							}
						]
					},
					{
						user_id: USER_B.id,
						points: [
							{
								lat: OUT_OF_ZONE_LAT,
								lng: OUT_OF_ZONE_LNG,
								distance_m: 3_500,
								elapsed_s: 600,
								at: staleAt
							}
						]
					}
				]
			});

			await page.goto(`/live/event/${eventId}/${encodeURIComponent(startsAt)}`);

			const runners = page.locator('.leaderboard .runner');
			await expect(runners).toHaveCount(2, { timeout: 10_000 });

			// The leader's ping is fresh -> no stale class, no DELAYED badge.
			await expect(runners.nth(0)).not.toHaveClass(/stale/);
			await expect(runners.nth(0).locator('.stale-badge')).toHaveCount(0);

			// The back-of-pack runner's ping is 12 min old -> stale row +
			// DELAYED badge + an honest "Updated N min ago" readout.
			await expect(runners.nth(1)).toHaveClass(/stale/);
			await expect(runners.nth(1).locator('.stale-badge')).toContainText('DELAYED');
			await expect(runners.nth(1).locator('.freshness')).toContainText(/Updated \d+ min ago/);
		} finally {
			await deleteRaceState(eventId, startsAt);
		}
	});

	// The privacy-zone last-seen carve-out (migration 20270309_001): an
	// in-zone race ping is retained coarsened + flagged `coarse=true`
	// rather than dropped. The leaderboard row must label it as an
	// approximate "last seen near here" cell, never a precise position —
	// the event-live counterpart of the /live/[id] coarse-badge pin.
	test('a coarse last-seen ping renders the approximate badge + approximate sub-line on the leaderboard', async ({
		page
	}) => {
		const startsAt = new Date(Date.now() + 60 * 60 * 1000).toISOString();
		const eventId = await insertEvent({
			club_id: SYDNEY_RUN_CLUB_ID,
			author_id: USER_A.id,
			title: `e2e live-event coarse ${Date.now()}`,
			starts_at: startsAt
		});

		try {
			await insertRaceSession({
				event_id: eventId,
				instance_start: startsAt,
				status: 'running',
				started_at: new Date(Date.now() - 10 * 60 * 1000).toISOString(),
				started_by: USER_A.id
			});

			await insertRacePings({
				event_id: eventId,
				instance_start: startsAt,
				runners: [
					{
						user_id: USER_B.id,
						points: [
							{
								lat: OUT_OF_ZONE_LAT,
								lng: OUT_OF_ZONE_LNG,
								distance_m: 3_500,
								elapsed_s: 600,
								at: new Date(Date.now() - 5 * 1000).toISOString(),
								coarse: true
							}
						]
					}
				]
			});

			await page.goto(`/live/event/${eventId}/${encodeURIComponent(startsAt)}`);

			const runners = page.locator('.leaderboard .runner');
			await expect(runners).toHaveCount(1, { timeout: 10_000 });

			// The coarse row carries the amber approximate chip + the
			// "approximate — last seen near a privacy zone" sub-line, and the
			// row itself is flagged coarse (not the plain freshness readout).
			await expect(runners.nth(0)).toHaveClass(/coarse/);
			await expect(runners.nth(0).getByTestId('coarse-badge')).toBeVisible();
			await expect(runners.nth(0).getByTestId('coarse-badge')).toContainText(
				/approximate/i
			);
			await expect(runners.nth(0).locator('.freshness')).toContainText(
				/Approximate/i
			);
		} finally {
			await deleteRaceState(eventId, startsAt);
		}
	});

	// The per-row DNF/DNS status renders a localized label, not the raw DB
	// enum uppercased.
	test('a DNF result row shows a localized status label', async ({ page }) => {
		const startsAt = new Date(Date.now() + 60 * 60 * 1000).toISOString();
		const eventId = await insertEvent({
			club_id: SYDNEY_RUN_CLUB_ID,
			author_id: USER_A.id,
			title: `e2e live-event dnf ${Date.now()}`,
			starts_at: startsAt
		});

		try {
			await insertRaceSession({
				event_id: eventId,
				instance_start: startsAt,
				status: 'finished',
				started_at: new Date(Date.now() - 60 * 60 * 1000).toISOString(),
				finished_at: new Date(Date.now() - 10 * 60 * 1000).toISOString(),
				started_by: USER_A.id
			});
			await getAdminClient().from('event_results').insert({
				id: crypto.randomUUID(),
				event_id: eventId,
				instance_start: startsAt,
				user_id: USER_A.id,
				duration_s: 0,
				distance_m: 0,
				finisher_status: 'dnf'
			});

			await page.goto(`/live/event/${eventId}/${encodeURIComponent(startsAt)}`);

			const dnfRow = page.locator('.results .runner.dnf-row');
			await expect(dnfRow).toHaveCount(1, { timeout: 10_000 });
			await expect(dnfRow.locator('.dnf')).toHaveText('DNF');
		} finally {
			await deleteRaceState(eventId, startsAt);
		}
	});
});

// CRITICAL privacy: the event live-leaderboard is anon-accessible and the
// URL is shareable, so an anonymous worldwide viewer must NOT see any
// runner's real display_name — only the anonymous `Runner #XXXX` handle,
// mirroring the /live/[id] solo-page contract. Run as an anon visitor.
test.describe('/live/event/[id]/[instance] — anon leaderboard privacy', () => {
	test.use({ storageState: { cookies: [], origins: [] } });

	test('anon viewer sees Runner #XXXX handles on the leaderboard, never a real display_name', async ({
		page
	}) => {
		const startsAt = new Date(Date.now() + 60 * 60 * 1000).toISOString();
		const eventId = await insertEvent({
			club_id: SYDNEY_RUN_CLUB_ID,
			author_id: USER_A.id,
			title: `e2e live-event anon-privacy ${Date.now()}`,
			starts_at: startsAt
		});

		try {
			await insertRaceSession({
				event_id: eventId,
				instance_start: startsAt,
				status: 'running',
				started_at: new Date(Date.now() - 10 * 60 * 1000).toISOString(),
				started_by: USER_A.id
			});
			await insertRacePings({
				event_id: eventId,
				instance_start: startsAt,
				runners: [
					{
						user_id: USER_B.id,
						points: [
							{ lat: OUT_OF_ZONE_LAT, lng: OUT_OF_ZONE_LNG, distance_m: 3_500, elapsed_s: 600 }
						]
					},
					{
						user_id: USER_C_PRO.id,
						points: [
							{
								lat: OUT_OF_ZONE_LAT + 0.001,
								lng: OUT_OF_ZONE_LNG + 0.001,
								distance_m: 5_200,
								elapsed_s: 580
							}
						]
					}
				]
			});

			await page.goto(`/live/event/${eventId}/${encodeURIComponent(startsAt)}`);

			const runners = page.locator('.leaderboard .runner');
			await expect(runners).toHaveCount(2, { timeout: 10_000 });

			// USER_C (morgan, b…→ uuid c3d4…) leads at 5.20 km, USER_B
			// (alex, uuid b2c3…) second at 3.50 km. The anon viewer follows
			// no one, so each row must read its `Runner #XXXX` handle (first
			// 4 hex chars of the uuid, upper-cased), NOT the seeded name.
			await expect(runners.nth(0).locator('.name')).toContainText('Runner #C3D4');
			await expect(runners.nth(1).locator('.name')).toContainText('Runner #B2C3');

			// The negative pins are the actual leak guard: a regression that
			// surfaced the real names to anon would re-open the critical bug.
			await expect(page.locator('.leaderboard')).not.toContainText('Morgan Lee');
			await expect(page.locator('.leaderboard')).not.toContainText('Alex Chen');
		} finally {
			await deleteRaceState(eventId, startsAt);
		}
	});
});

// audit-findings 2026-05-30 High [cookie-consent]: this event spectator
// page is anon-accessible and MapTiler logs the requester IP per tile
// fetch, so the map must NOT mount before consent — mirroring the
// already-gated /live/[id] sibling. Run as an anon visitor with no prior
// consent stored so the per-page "Load map" veil is the only path.
test.describe('/live/event/[id]/[instance] — MapTiler consent gate', () => {
	test.use({ storageState: { cookies: [], origins: [] } });

	test('anon visitor sees a Load-map veil; map only mounts after opting in', async ({
		page
	}) => {
		const startsAt = new Date(Date.now() + 60 * 60 * 1000).toISOString();
		const eventId = await insertEvent({
			club_id: SYDNEY_RUN_CLUB_ID,
			author_id: USER_A.id,
			title: `e2e live-event consent ${Date.now()}`,
			starts_at: startsAt
		});

		try {
			await insertRaceSession({
				event_id: eventId,
				instance_start: startsAt,
				status: 'running',
				started_at: new Date(Date.now() - 10 * 60 * 1000).toISOString(),
				started_by: USER_A.id
			});
			await insertRacePings({
				event_id: eventId,
				instance_start: startsAt,
				runners: [
					{
						user_id: USER_B.id,
						points: [
							{ lat: OUT_OF_ZONE_LAT, lng: OUT_OF_ZONE_LNG, distance_m: 3_500, elapsed_s: 600 }
						]
					}
				]
			});

			await page.goto(`/live/event/${eventId}/${encodeURIComponent(startsAt)}`);

			// Pings exist, so the map WOULD render — but without consent the
			// veil shows and the MapLibre container is never mounted (no
			// MapTiler tile fetch, hence no IP leak).
			const loadMap = page.getByRole('button', { name: 'Load map' });
			await expect(loadMap).toBeVisible({ timeout: 10_000 });
			await expect(page.locator('.race-map')).toHaveCount(0);

			// Opting in mounts the map.
			await loadMap.click();
			await expect(page.locator('.race-map')).toHaveCount(1);
		} finally {
			await deleteRaceState(eventId, startsAt);
		}
	});
});

test.describe('/live/event/[id]/[instance] — no realtime', () => {
	test.use({ storageState: { cookies: [], origins: [] } });

	test('a ping reaches the board within one poll, and no ping is subscribed to', async ({ page }) => {
		const startsAt = new Date(Date.now() + 60 * 60 * 1000).toISOString();
		const eventId = await insertEvent({
			club_id: SYDNEY_RUN_CLUB_ID,
			author_id: USER_A.id,
			title: `e2e live-event realtime ${Date.now()}`,
			starts_at: startsAt
		});
		try {
			await insertRaceSession({
				event_id: eventId,
				instance_start: startsAt,
				status: 'running',
				started_at: new Date(Date.now() - 10 * 60 * 1000).toISOString(),
				started_by: USER_A.id
			});
			const sent: string[] = [];
			const joined = page.waitForEvent('websocket', (ws) => ws.url().includes('/realtime/')).then((ws) => {
				ws.on('framesent', ({ payload }) => sent.push(String(payload)));
				return ws.waitForEvent('framereceived', {
					predicate: ({ payload }) => String(payload).includes('Subscribed to PostgreSQL')
				});
			});
			await page.goto(`/live/event/${eventId}/${encodeURIComponent(startsAt)}`);
			await expect(page.getByText(/No live position data yet/)).toBeVisible({ timeout: 10_000 });
			await joined;
			expect(sent.join('\n')).toContain('race_sessions');
			expect(sent.join('\n')).not.toContain('race_pings');

			await insertRacePings({
				event_id: eventId,
				instance_start: startsAt,
				runners: [
					{
						user_id: USER_B.id,
						points: [{ lat: OUT_OF_ZONE_LAT, lng: OUT_OF_ZONE_LNG, distance_m: 3_500, elapsed_s: 600 }]
					}
				]
			});
			await expect(page.locator('.leaderboard .runner')).toHaveCount(1, { timeout: 14_000 });
		} finally {
			await deleteRaceState(eventId, startsAt);
		}
	});

	for (const older of [false, true]) {
		const on = older ? 'a database without the read of changes' : 'this database';
		test(`a runner moves with a new ping and not with a late one, on ${on}`, async ({ page, mockRoute }) => {
			test.setTimeout(60_000);
			const startsAt = new Date(Date.now() + 60 * 60 * 1000).toISOString();
			const eventId = await insertEvent({
				club_id: SYDNEY_RUN_CLUB_ID,
				author_id: USER_A.id,
				title: `e2e live-event changes ${Date.now()}`,
				starts_at: startsAt
			});
			const send = (user_id: string, distance_m: number, agoS: number) =>
				insertRacePings({
					event_id: eventId,
					instance_start: startsAt,
					runners: [
						{
							user_id,
							points: [
								{
									lat: OUT_OF_ZONE_LAT,
									lng: OUT_OF_ZONE_LNG,
									distance_m,
									elapsed_s: 600,
									at: new Date(Date.now() - agoS * 1000).toISOString()
								}
							]
						}
					]
				});
			let whole = 0;
			let changes = 0;
			page.on('response', (r) => {
				if (r.url().includes('/rpc/latest_race_pings')) whole++;
				if (r.url().includes('/rpc/race_board_changes') && r.url().includes('p_since')) changes++;
			});
			try {
				await insertRaceSession({
					event_id: eventId,
					instance_start: startsAt,
					status: 'running',
					started_at: new Date(Date.now() - 10 * 60 * 1000).toISOString(),
					started_by: USER_A.id
				});
				await send(USER_B.id, 3_500, 20);
				await send(USER_C_PRO.id, 3_000, 20);
				if (older) {
					await mockRoute(page, '**/rest/v1/rpc/race_board_changes*', (route) =>
						route.fulfill({
							status: 404,
							contentType: 'application/json',
							body: JSON.stringify({ code: 'PGRST202', message: 'not in the schema cache' })
						})
					);
				}
				await page.goto(`/live/event/${eventId}/${encodeURIComponent(startsAt)}`);
				const runners = page.locator('.leaderboard .runner');
				await expect(runners).toHaveCount(2, { timeout: 10_000 });
				await expect(runners.nth(0).locator('.dist')).toContainText('3.50');
				await expect.poll(() => whole, { timeout: 15_000 }).toBeGreaterThanOrEqual(2);

				const wholeBefore = whole;
				await send(USER_C_PRO.id, 4_200, 0);
				await send(USER_B.id, 2_000, 120);
				await expect(runners.nth(0).locator('.dist')).toContainText('4.20', { timeout: 20_000 });
				await expect(runners.nth(1).locator('.dist')).toContainText('3.50');
				await expect(runners).toHaveCount(2);
				if (older) {
					expect(changes).toBe(0);
					expect(whole).toBeGreaterThan(wholeBefore);
				} else {
					expect(changes).toBeGreaterThan(0);
					expect(whole).toBe(wholeBefore);
				}
			} finally {
				await deleteRaceState(eventId, startsAt);
			}
		});
	}

	test('a field past the server row cap is on the board whole, and the page says when trails are cut', async ({
		page,
		context,
		mockRoute
	}) => {
		await acceptCookieConsent(context);
		const startsAt = new Date(Date.now() + 60 * 60 * 1000).toISOString();
		const eventId = await insertEvent({
			club_id: SYDNEY_RUN_CLUB_ID,
			author_id: USER_A.id,
			title: `e2e live-event big field ${Date.now()}`,
			starts_at: startsAt
		});
		const runner = (i: number) => `00000000-0000-4000-8000-${String(i).padStart(12, '0')}`;
		const field = Array.from({ length: 1005 }, (_, i) => ({
			user_id: runner(i + 1),
			at: new Date().toISOString(),
			lat: OUT_OF_ZONE_LAT,
			lng: OUT_OF_ZONE_LNG,
			distance_m: 1_000 + i,
			elapsed_s: 600,
			coarse: false,
			since_start_line_s: null
		}));
		const json = (body: unknown) => ({
			status: 200,
			contentType: 'application/json',
			body: JSON.stringify(body)
		});
		try {
			await insertRaceSession({
				event_id: eventId,
				instance_start: startsAt,
				status: 'running',
				started_at: new Date(Date.now() - 10 * 60 * 1000).toISOString(),
				started_by: USER_A.id
			});
			await mockRoute(page, '**/rest/v1/rpc/latest_race_pings*', (route) => {
				const after = new URL(route.request().url()).searchParams.get('p_after') ?? '';
				return route.fulfill(json(field.filter((p) => p.user_id > after).slice(0, 1000)));
			});
			await mockRoute(page, '**/rest/v1/race_pings*', (route) =>
				route.fulfill(json(field.slice(0, 1000).map(({ user_id, lat, lng }) => ({ user_id, lat, lng }))))
			);
			await page.goto(`/live/event/${eventId}/${encodeURIComponent(startsAt)}`);
			await expect(page.locator('.leaderboard .count')).toHaveText('1005', { timeout: 15_000 });
			await expect(page.getByTestId('live-trails-cut')).toBeVisible();
		} finally {
			await deleteRaceState(eventId, startsAt);
		}
	});

	test('a result filed after the finish appears, a failed read is said, and so is the end', async ({
		page,
		mockRoute
	}) => {
		const startsAt = new Date(Date.now() + 60 * 60 * 1000).toISOString();
		const eventId = await insertEvent({
			club_id: SYDNEY_RUN_CLUB_ID,
			author_id: USER_A.id,
			title: `e2e live-event late result ${Date.now()}`,
			starts_at: startsAt
		});
		let fail = false;
		try {
			await insertRaceSession({
				event_id: eventId,
				instance_start: startsAt,
				status: 'finished',
				started_at: new Date(Date.now() - 60 * 60 * 1000).toISOString(),
				finished_at: new Date(Date.now() - 60 * 1000).toISOString(),
				started_by: USER_A.id
			});
			await page.clock.install();
			await page.routeWebSocket(/\/realtime\//, (ws) => ws.close());
			await mockRoute(page, '**/rest/v1/event_results_redacted*', (route) =>
				fail ? route.fulfill({ status: 500, contentType: 'application/json', body: '{}' }) : route.fallback()
			);
			await page.goto(`/live/event/${eventId}/${encodeURIComponent(startsAt)}`);
			await expect(page.locator('.status-dot.status-finished')).toBeVisible({ timeout: 10_000 });
			await expect(page.getByText(/No live position data yet/)).toBeVisible({ timeout: 10_000 });
			await expect(page.locator('.results .runner')).toHaveCount(0);

			const { error } = await getAdminClient().from('event_results').insert({
				id: crypto.randomUUID(),
				event_id: eventId,
				instance_start: startsAt,
				user_id: USER_B.id,
				duration_s: 1_500,
				distance_m: 5_000,
				finisher_status: 'finished'
			});
			expect(error).toBeNull();
			await page.clock.fastForward(155_000);
			await expect(page.locator('.results .runner')).toHaveCount(1, { timeout: 10_000 });

			fail = true;
			await page.clock.fastForward(155_000);
			const error500 = page.getByTestId('live-event-results-error');
			await expect(error500).toBeVisible({ timeout: 10_000 });
			await expect(page.locator('.results .runner')).toHaveCount(1);

			fail = false;
			await page.clock.fastForward(2 * 3_600_000);
			const ended = page.getByTestId('live-event-results-ended');
			await expect(ended).toBeVisible({ timeout: 10_000 });
			await expect(error500).toHaveCount(0);
			await ended.getByRole('button', { name: 'Retry' }).click();
			await expect(ended).toHaveCount(0);
		} finally {
			await deleteRaceState(eventId, startsAt);
		}
	});
});

test.describe('/live/event/[id]/[instance] — no realtime, signed in', () => {
	test.use({ storageState: USER_A.storageStatePath });

	test('the board asks on its own, says when it cannot, and recovers', async ({ page, mockRoute }) => {
		test.setTimeout(90_000);
		const startsAt = new Date(Date.now() + 60 * 60 * 1000).toISOString();
		const eventId = await insertEvent({
			club_id: SYDNEY_RUN_CLUB_ID,
			author_id: USER_A.id,
			title: `e2e live-event no-realtime ${Date.now()}`,
			starts_at: startsAt
		});
		let fail = false;
		let asked = 0;
		let resultsAsked = 0;
		let followProbes = 0;
		page.on('request', (r) => {
			if (r.url().includes('/rest/v1/user_follows')) followProbes++;
			if (r.url().includes('/rest/v1/event_results_redacted')) resultsAsked++;
		});
		// In steps: a read still open after 15 s of the page's clock has failed.
		const pollUntil = (done: () => Promise<void>) =>
			expect(async () => {
				await page.clock.runFor(8_000);
				await done();
			}).toPass({ timeout: 40_000 });

		try {
			await insertRaceSession({
				event_id: eventId,
				instance_start: startsAt,
				status: 'running',
				started_at: new Date(Date.now() - 10 * 60 * 1000).toISOString(),
				started_by: USER_A.id
			});
			await page.clock.install();
			await page.routeWebSocket(/\/realtime\//, (ws) => ws.close());
			for (const read of ['latest_race_pings', 'race_board_changes']) {
				await mockRoute(page, `**/rest/v1/rpc/${read}*`, async (route) => {
					asked++;
					if (fail) await route.fulfill({ status: 500, contentType: 'application/json', body: '{}' });
					else await route.fallback();
				});
			}

			await page.goto(`/live/event/${eventId}/${encodeURIComponent(startsAt)}`);
			await expect(page.getByText(/No live position data yet/)).toBeVisible({ timeout: 10_000 });

			await insertRacePings({
				event_id: eventId,
				instance_start: startsAt,
				runners: [
					{
						user_id: USER_B.id,
						points: [{ lat: OUT_OF_ZONE_LAT, lng: OUT_OF_ZONE_LNG, distance_m: 3_500, elapsed_s: 600 }]
					}
				]
			});
			const runners = page.locator('.leaderboard .runner');
			await pollUntil(() => expect(runners).toHaveCount(1, { timeout: 1_000 }));
			const resultsBefore = resultsAsked;
			await pollUntil(() => expect.poll(() => resultsAsked, { timeout: 1_000 }).toBeGreaterThan(resultsBefore));
			const probes = followProbes;
			expect(probes).toBeGreaterThan(0);

			fail = true;
			const stale = page.getByTestId('live-event-stale');
			await pollUntil(() => expect(stale).toBeVisible({ timeout: 1_000 }));
			await expect(runners).toHaveCount(1);

			fail = false;
			await pollUntil(() => expect(stale).toHaveCount(0, { timeout: 1_000 }));
			expect(followProbes).toBe(probes);

			await getAdminClient()
				.from('race_sessions')
				.update({ status: 'finished', finished_at: new Date().toISOString() })
				.eq('event_id', eventId)
				.eq('instance_start', startsAt);
			await pollUntil(() => expect(page.locator('.status-dot.status-finished')).toBeVisible({ timeout: 1_000 }));
			// The board is read once more as the race ends.
			await expect(async () => {
				const n = asked;
				await page.waitForTimeout(500);
				expect(asked).toBe(n);
			}).toPass();
			const before = asked;
			await page.clock.runFor(200_000);
			expect(asked).toBe(before);
		} finally {
			await deleteRaceState(eventId, startsAt);
		}
	});
});
