import { expect, test } from '../fixtures/test';

import { getAdminClient } from '../fixtures/local-supabase';
import { USER_A } from '../fixtures/users';
import { insertRun } from '../fixtures/simulate';

/**
 * Park collections on the web (issue #1586 S4, decisions § 2890): the list,
 * the checklist, the strip on Races & courses and the "Part of" line on the
 * park page, for a reader who has run none of it. The collection is planted
 * by rule over one park slug, so no committed catalogue is needed; the
 * reader's ticks come from the owner-only RPC, so USER_A reads "0 of 1" until
 * the last case plants a counted effort on the park's course and reads "1 of 1".
 * The cases run in file order (`workers: 1`, `fullyParallel: false`), so the
 * effort lands after every "0 of 1" read.
 *
 * Fixtures sit at (37.33, -78.2), which no seed row or other spec touches.
 */

const uniq = () => `${Date.now()}-${Math.random().toString(36).slice(2, 6)}`;

test.describe('park collections pages (web)', () => {
	test.use({ storageState: USER_A.storageStatePath });

	const tag = uniq();
	const parkSlug = `e2e-coll-page-${tag}`;
	const collectionSlug = `e2e-coll-${tag}`.slice(0, 48);
	const title = `E2E collection ${tag}`;
	let parkId: string | null = null;
	let segmentId: string | null = null;
	let collectionId: string | null = null;
	let runId: string | null = null;
	const specStartedAt = new Date().toISOString();

	test.beforeAll(async () => {
		const admin = getAdminClient();
		const { data: seg, error: segErr } = await admin
			.from('global_segments')
			.insert({
				name: `E2E collection page loop ${tag}`,
				waypoints: [
					{ lat: 37.33, lng: -78.2 },
					{ lat: 37.339, lng: -78.2 },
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
				name: `E2E Collection Page Park ${tag}`,
				agency: 'state',
				region_code: 'US-VA',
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
		const { data: collection, error: collErr } = await admin
			.from('park_collections')
			.insert({ slug: collectionSlug, title, description: 'One park, planted by this spec.', rule_park_slugs: [parkSlug] })
			.select('id')
			.single();
		if (collErr) throw collErr;
		collectionId = collection.id;
	});

	test.afterAll(async () => {
		const admin = getAdminClient();
		// The effort awards durable park badges to USER_A; a sibling spec reads
		// that account's achievements, so the run (its effort cascades) and the
		// badges this spec earned go with the fixtures.
		if (runId) await admin.from('runs').delete().eq('id', runId).then(() => {}, () => {});
		await admin
			.from('achievements')
			.delete()
			.eq('user_id', USER_A.id)
			.in('badge_key', ['park_courses', 'park_complete', 'park_passport', 'park_months'])
			.gte('earned_at', specStartedAt)
			.then(() => {}, () => {});
		if (collectionId) await admin.from('park_collections').delete().eq('id', collectionId).then(() => {}, () => {});
		if (parkId) await admin.from('parks').delete().eq('id', parkId).then(() => {}, () => {});
		if (segmentId) await admin.from('global_segments').delete().eq('id', segmentId).then(() => {}, () => {});
	});

	test('the list shows the collection with the reader progress and opens its checklist', async ({ page }) => {
		await page.goto('/collections');
		await expect(page.getByRole('heading', { level: 1, name: 'Park collections' })).toBeVisible();
		const card = page.getByTestId('collection-card').filter({ hasText: title });
		await expect(card).toBeVisible();
		await expect(card.getByTestId('collection-card-facts')).toHaveText('0 of 1');
		await card.click();
		await expect(page).toHaveURL(new RegExp(`/collections/${collectionSlug}$`));
		await expect(page.getByTestId('collection-title')).toHaveText(title);
		const unit = page.getByTestId('collection-unit');
		await expect(unit).toHaveCount(1);
		await expect(unit).toHaveAttribute('data-done', 'false');
		await expect(unit.getByTestId('collection-unit-link')).toHaveAttribute('href', `/parks/us-va/${parkSlug}`);
	});

	test('the park page says which collection it is part of', async ({ page }) => {
		await page.goto(`/parks/us-va/${parkSlug}`);
		const partOf = page.getByTestId('park-part-of');
		await expect(partOf).toContainText('Part of');
		const link = partOf.getByTestId('park-part-of-link').filter({ hasText: title });
		await expect(link).toHaveText(`${title}, 0 of 1`);
		await expect(link).toHaveAttribute('href', `/collections/${collectionSlug}`);
	});

	test('the course page carries the same Part of line', async ({ page }) => {
		await page.goto(`/parks/us-va/${parkSlug}/loop`);
		const link = page.getByTestId('park-part-of').getByTestId('park-part-of-link').filter({ hasText: title });
		await expect(link).toHaveText(`${title}, 0 of 1`);
	});

	test('a park card carries no tick for a reader who has run none of it', async ({ page }) => {
		await page.goto('/parks?view=list');
		const card = page.getByTestId('park-card').filter({ hasText: `E2E Collection Page Park ${tag}` });
		await expect(card).toBeVisible();
		await expect(card.getByTestId('park-card-done')).toHaveCount(0);
	});

	test('Races & courses carries a strip with the collection and its progress', async ({ page }) => {
		await page.goto('/races?show=courses');
		const chip = page.getByTestId('races-collection-chip').filter({ hasText: title });
		await expect(chip).toBeVisible();
		await expect(chip).toContainText('0 of 1');
		await expect(chip).toHaveAttribute('href', `/collections/${collectionSlug}`);
		await expect(page.getByTestId('races-collections-all')).toHaveAttribute('href', '/collections');
	});

	test('an unknown collection is a not-found state, not a broken page', async ({ page }) => {
		await page.goto('/collections/no-such-collection');
		await expect(page.getByTestId('collection-not-found')).toBeVisible();
	});

	test('a collection that could not be read names the one collection', async ({ page }) => {
		await page.route('**/rest/v1/park_collections*', (route) =>
			route.fulfill({ status: 500, contentType: 'application/json', body: '{"message":"down"}' })
		);
		await page.goto(`/collections/${collectionSlug}`);
		await expect(page.getByText("Couldn't load this collection.")).toBeVisible();
		await expect(page.getByText("Couldn't load collections.")).toHaveCount(0);
		const inset = await page.locator('.page').evaluate((el) => parseFloat(getComputedStyle(el).paddingLeft));
		expect(inset).toBeGreaterThan(0);
	});

	test('a counted effort on a course in the collection ticks the unit, the park card and the progress', async ({
		page
	}) => {
		const admin = getAdminClient();
		const startedAt = new Date(Date.now() - 60 * 60 * 1000).toISOString();
		runId = await insertRun({
			user_id: USER_A.id,
			started_at: startedAt,
			duration_s: 900,
			distance_m: 1000,
			is_public: true
		});
		const { error: effortErr } = await admin.from('global_segment_efforts').insert({
			global_segment_id: segmentId!,
			run_id: runId,
			user_id: USER_A.id,
			time_seconds: 840,
			started_at: startedAt
		});
		if (effortErr) throw effortErr;

		await page.goto(`/collections/${collectionSlug}`);
		await expect(page.getByTestId('collection-title')).toHaveText(title);
		await expect(page.getByTestId('page-header')).toContainText('1 of 1');
		const unit = page.getByTestId('collection-unit');
		await expect(unit).toHaveCount(1);
		await expect(unit).toHaveAttribute('data-done', 'true');

		await page.goto('/collections');
		const card = page.getByTestId('collection-card').filter({ hasText: title });
		await expect(card.getByTestId('collection-card-facts')).toHaveText('1 of 1');

		await page.goto('/parks?view=list');
		const parkCard = page.getByTestId('park-card').filter({ hasText: `E2E Collection Page Park ${tag}` });
		await expect(parkCard).toBeVisible();
		await expect(parkCard.getByTestId('park-card-done')).toHaveCount(1);
	});
});
