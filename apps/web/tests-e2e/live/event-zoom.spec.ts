import { expect, test } from '../fixtures/test';

import { getAdminClient } from '../fixtures/local-supabase';
import { insertEvent, insertRacePings, insertRaceSession } from '../fixtures/simulate';
import { USER_A, USER_B } from '../fixtures/users';
import { acceptCookieConsent } from '../fixtures/helpers';
import { expectStackSeat } from '../fixtures/map-seat';

const SYDNEY_RUN_CLUB_ID = 'c1111111-0000-0000-0000-000000000001';

async function deleteRaceState(eventId: string, instanceStart: string) {
	const admin = getAdminClient();
	await admin.from('race_pings').delete().eq('event_id', eventId).eq('instance_start', instanceStart);
	await admin.from('race_sessions').delete().eq('event_id', eventId).eq('instance_start', instanceStart);
	await admin.from('events').delete().eq('id', eventId);
}

// Decisions § 2887: the race map's zoom pair is the shared control stack's,
// with no MapLibre NavigationControl beside it. Modelled on recenter.spec.ts;
// the map mounts from pre-stored consent alone.
test.describe('/live/event/[id]/[instance] — the zoom pair is the control stack', () => {
	test.use({ storageState: { cookies: [], origins: [] } });

	test.beforeEach(async ({ context }) => {
		await acceptCookieConsent(context);
	});

	test('zoom in and zoom out are the stack buttons, and Show everyone comes once the map has moved', async ({ page }) => {
		const startsAt = new Date(Date.now() + 60 * 60 * 1000).toISOString();
		const eventId = await insertEvent({
			club_id: SYDNEY_RUN_CLUB_ID,
			author_id: USER_A.id,
			title: `e2e live-event zoom ${Date.now()}`,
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
						points: [{ lat: -37.82, lng: 144.98, distance_m: 3_500, elapsed_s: 600 }]
					}
				]
			});

			await page.goto(`/live/event/${eventId}/${encodeURIComponent(startsAt)}`);
			await expect(page.locator('.race-map .maplibregl-canvas')).toBeVisible({ timeout: 10_000 });

			const zoomIn = page.getByTestId('live-event-zoom-in');
			const zoomOut = page.getByTestId('live-event-zoom-out');
			await expect(zoomIn).toBeVisible();
			await expect(zoomOut).toBeVisible();
			await expect(page.locator('.race-map .maplibregl-ctrl-zoom-in')).toHaveCount(0);
			await expect(page.locator('.race-map .maplibregl-ctrl-compass')).toHaveCount(0);
			await expectStackSeat(page.getByTestId('live-event-controls'));
			// Nothing but the stack stands on the map, and with the map loaded the
			// page fills no button (issue #1631 rules 3 and 6).
			const card = page.locator('.race-map').locator('..');
			await expect(card.locator('button:visible, a.btn:visible')).toHaveCount(
				await page.getByTestId('live-event-controls').locator('button:visible').count()
			);
			await expect(page.locator('.btn-primary:visible')).toHaveCount(0);

			// Show everyone is the stack's round button, at its top, shown once the
			// reader has moved the map (issue #1631 rule 3).
			const everyone = page.getByTestId('live-event-controls').getByTestId('live-event-whole');
			await expect(everyone).toBeHidden();
			await zoomIn.click();
			await expect(everyone).toBeVisible();
			await expect(everyone).toHaveAccessibleName('Show everyone');
			await zoomOut.click();
			await everyone.click();
			await expect(everyone).toBeHidden();
			await expect(page.locator('.race-map .maplibregl-canvas')).toBeVisible();
			await expect(zoomIn).toBeEnabled();
			await expect(zoomOut).toBeEnabled();
		} finally {
			await deleteRaceState(eventId, startsAt);
		}
	});
});
