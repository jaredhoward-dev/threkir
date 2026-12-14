import { expect, test } from '../fixtures/test';

import { getAdminClient } from '../fixtures/local-supabase';
import { USER_A } from '../fixtures/users';
import { insertRun } from '../fixtures/simulate';

/**
 * A park card's done tick reads `park_ticks()`, not the collection ticks
 * (issue #1629, decisions § 2986): a trail in no collection ticks once the
 * reader holds a course time on it that counts on the boards. The park is a
 * West Virginia trail, which no collection's rule names; the first case
 * checks that rather than assuming it. The cases run in file order
 * (`workers: 1`, `fullyParallel: false`), so the effort lands after the
 * "no tick" read.
 *
 * Fixtures sit at (37.36, -78.24), which no seed row or other spec touches.
 */

const uniq = () => `${Date.now()}-${Math.random().toString(36).slice(2, 6)}`;

test.describe('park done tick outside any collection (web)', () => {
	test.use({ storageState: USER_A.storageStatePath });

	const tag = uniq();
	const parkSlug = `e2e-done-trail-${tag}`;
	const parkName = `E2E Done Tick Trail ${tag}`;
	let parkId: string | null = null;
	let segmentId: string | null = null;
	let runId: string | null = null;
	const specStartedAt = new Date().toISOString();

	test.beforeAll(async () => {
		const admin = getAdminClient();
		const { data: seg, error: segErr } = await admin
			.from('global_segments')
			.insert({
				name: `E2E done tick loop ${tag}`,
				waypoints: [
					{ lat: 37.36, lng: -78.24 },
					{ lat: 37.369, lng: -78.24 },
				],
				distance_m: 1000,
				surface: 'trail',
				country_code: 'US',
			})
			.select('id')
			.single();
		if (segErr) throw segErr;
		segmentId = seg.id;
		const { data: park, error: parkErr } = await admin
			.from('parks')
			.insert({
				slug: parkSlug,
				name: parkName,
				agency: 'other',
				kind: 'trail',
				region_code: 'US-WV',
				country_code: 'US',
				timezone: 'America/New_York',
			})
			.select('id')
			.single();
		if (parkErr) throw parkErr;
		parkId = park.id;
		const { error: courseErr } = await admin.from('park_courses').insert({
			park_id: park.id,
			global_segment_id: seg.id,
			slug: 'loop',
			course_shape: 'loop',
			geometry_source: 'osm',
		});
		if (courseErr) throw courseErr;
	});

	test.afterAll(async () => {
		const admin = getAdminClient();
		// The effort awards durable park badges to USER_A; a sibling spec reads
		// that account's achievements, so they go with the fixtures.
		if (runId) await admin.from('runs').delete().eq('id', runId).then(() => {}, () => {});
		await admin
			.from('achievements')
			.delete()
			.eq('user_id', USER_A.id)
			.in('badge_key', ['park_courses', 'park_complete', 'park_passport', 'park_months'])
			.gte('earned_at', specStartedAt)
			.then(() => {}, () => {});
		if (parkId) await admin.from('parks').delete().eq('id', parkId).then(() => {}, () => {});
		if (segmentId) await admin.from('global_segments').delete().eq('id', segmentId).then(() => {}, () => {});
	});

	test('the trail is in no collection and its card carries no tick yet', async ({ page }) => {
		const { data: units, error } = await getAdminClient()
			.from('park_collection_units')
			.select('collection_id')
			.eq('park_id', parkId!);
		if (error) throw error;
		expect(units).toEqual([]);

		await page.goto(`/parks?view=list&q=${encodeURIComponent(parkName)}`);
		const card = page.getByTestId('park-card').filter({ hasText: parkName });
		await expect(card).toBeVisible();
		await expect(card.getByTestId('park-card-done')).toHaveCount(0);
	});

	test('a counted effort on its course ticks the card', async ({ page }) => {
		const admin = getAdminClient();
		const startedAt = new Date(Date.now() - 60 * 60 * 1000).toISOString();
		runId = await insertRun({
			user_id: USER_A.id,
			started_at: startedAt,
			duration_s: 900,
			distance_m: 1000,
			is_public: true,
		});
		const { error: effortErr } = await admin.from('global_segment_efforts').insert({
			global_segment_id: segmentId!,
			run_id: runId,
			user_id: USER_A.id,
			time_seconds: 840,
			started_at: startedAt,
		});
		if (effortErr) throw effortErr;

		await page.goto(`/parks?view=list&q=${encodeURIComponent(parkName)}`);
		const card = page.getByTestId('park-card').filter({ hasText: parkName });
		await expect(card).toBeVisible();
		await expect(card.getByTestId('park-card-done')).toHaveCount(1);
	});
});
