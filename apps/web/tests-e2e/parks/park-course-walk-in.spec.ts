import type { Page } from '@playwright/test';

import { expect, test } from '../fixtures/test';

import { getAdminClient } from '../fixtures/local-supabase';
import { USER_A } from '../fixtures/users';

/**
 * The walk to a course's start on the park course page (issue #1584,
 * decisions § 2928): the sentence in Getting there, where the directions
 * button ends, and the map key entry, for a course whose walk begins at a car
 * park, one whose walk begins where the trail does, and one with no walk.
 *
 * Every row is planted (service role) in one park under a unique slug, at
 * (38.7, -78.9), which no seed row or other spec uses, and removed afterwards.
 */

const TAG = `${Date.now()}-${Math.random().toString(36).slice(2, 6)}`;
const PARK_SLUG = `e2e-walk-park-${TAG}`;
const PARK_PATH = `/parks/us-va/${PARK_SLUG}`;

interface Planted {
	slug: string;
	name: string;
	lng: number;
	walkIn: { line: [number, number][]; distance_m: number; car_park: { lat: number; lng: number } | null } | null;
}

const FROM_CAR_PARK: Planted = {
	slug: 'from-car-park',
	name: `Lot Trail ${TAG}`,
	lng: -78.9,
	walkIn: {
		line: [
			[-78.903, 38.7],
			[-78.9, 38.7],
		],
		distance_m: 260,
		car_park: { lat: 38.6995, lng: -78.903 },
	},
};

const FROM_TRAIL: Planted = {
	slug: 'from-trail',
	name: `Gate Trail ${TAG}`,
	lng: -78.88,
	walkIn: {
		line: [
			[-78.883, 38.7],
			[-78.88, 38.7],
		],
		distance_m: 260,
		car_park: null,
	},
};

const NO_WALK: Planted = {
	slug: 'no-walk',
	name: `Roadside Trail ${TAG}`,
	lng: -78.86,
	walkIn: null,
};

let parkId: string | null = null;
const segmentIds: string[] = [];

test.beforeAll(async () => {
	const admin = getAdminClient();
	const park = await admin
		.from('parks')
		.insert({
			slug: PARK_SLUG,
			name: `E2E Walk State Park ${TAG}`,
			kind: 'park',
			agency: 'state',
			region_code: 'US-VA',
			country_code: 'US',
			timezone: 'America/New_York',
			website_url: 'https://example.gov/e2e-walk-park',
		})
		.select('id')
		.single();
	if (park.error) throw park.error;
	parkId = park.data.id;
	for (const c of [FROM_CAR_PARK, FROM_TRAIL, NO_WALK]) {
		const seg = await admin
			.from('global_segments')
			.insert({
				name: c.name,
				waypoints: [
					{ lat: 38.7, lng: c.lng },
					{ lat: 38.705, lng: c.lng },
				],
				distance_m: 556,
				surface: 'trail',
				country_code: 'US',
			})
			.select('id')
			.single();
		if (seg.error) throw seg.error;
		segmentIds.push(seg.data.id);
		const course = await admin.from('park_courses').insert({
			park_id: parkId,
			global_segment_id: seg.data.id,
			slug: c.slug,
			course_shape: 'point_to_point',
			geometry_source: 'osm',
			checkpoints: [{ lat: 38.7025, lng: c.lng }],
			laps: null,
			walk_in: c.walkIn,
		});
		if (course.error) throw course.error;
	}
});

test.afterAll(async () => {
	const admin = getAdminClient();
	if (parkId) await admin.from('parks').delete().eq('id', parkId);
	if (segmentIds.length) await admin.from('global_segments').delete().in('id', segmentIds);
});

async function openCourse(page: Page, c: Planted) {
	await page.goto(`${PARK_PATH}/${c.slug}`);
	await expect(page.getByRole('heading', { level: 1, name: c.name })).toBeVisible({ timeout: 15_000 });
}

test.describe('the walk to a course start: the park course page', () => {
	test.use({ storageState: USER_A.storageStatePath });

	test('a walk from a car park says so, sends directions to the car park and is in the map key', async ({ page }) => {
		await openCourse(page, FROM_CAR_PARK);
		const ends = page.getByTestId('park-course-ends');
		await expect(ends.getByTestId('park-course-ends-walk-in')).toHaveText(
			/^Park in the car park, then walk \S+ \S+ along the trail from where it begins to the start\.$/,
		);
		await expect(ends.getByRole('link', { name: 'Get directions to the car park', exact: true })).toHaveAttribute(
			'href',
			/destination=38\.69950%2C-78\.90300/,
		);
		await expect(ends.getByRole('link', { name: 'Get directions to the start', exact: true })).toHaveCount(0);
		await expect(page.getByTestId('park-course-legend').locator('li[data-kind="walkIn"]')).toHaveText(
			'Walk to the start',
		);
	});

	test('a walk with no car park starts where the trail begins and sends directions there', async ({ page }) => {
		await openCourse(page, FROM_TRAIL);
		const ends = page.getByTestId('park-course-ends');
		await expect(ends.getByTestId('park-course-ends-walk-in')).toHaveText(
			/^From where the trail begins, walk \S+ \S+ along it to the start\.$/,
		);
		await expect(ends.getByRole('link', { name: 'Get directions to the trail', exact: true })).toHaveAttribute(
			'href',
			/destination=38\.70000%2C-78\.88300/,
		);
		await expect(page.getByTestId('park-course-legend').locator('li[data-kind="walkIn"]')).toHaveText(
			'Walk to the start',
		);
	});

	test('a course with no walk shows no walk sentence, no key entry and directions to the start', async ({ page }) => {
		await openCourse(page, NO_WALK);
		const ends = page.getByTestId('park-course-ends');
		await expect(ends.getByRole('heading', { name: 'Getting there' })).toBeVisible();
		await expect(ends.getByTestId('park-course-ends-walk-in')).toHaveCount(0);
		await expect(ends.getByRole('link', { name: 'Get directions to the start', exact: true })).toHaveAttribute(
			'href',
			/destination=38\.70000%2C-78\.86000/,
		);
		await expect(page.getByTestId('park-course-legend').locator('li[data-kind="walkIn"]')).toHaveCount(0);
	});
});
