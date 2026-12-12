import type { Page } from '@playwright/test';

import { expect, test } from '../fixtures/test';

import { getAdminClient } from '../fixtures/local-supabase';
import { USER_A } from '../fixtures/users';

/**
 * The picked-course card on a park page sends directions where the course
 * page does (issue #1584, decisions § 2937): to the car park or to where the
 * trail begins when the course stores a walk to its start, and says which; to
 * the start line for a course with no walk; nowhere for a closed course.
 *
 * Every row is planted (service role) in one park under a unique slug, at
 * (38.6, -78.9), which no seed row or other spec uses, and removed afterwards.
 */

const TAG = `${Date.now()}-${Math.random().toString(36).slice(2, 6)}`;
const PARK_SLUG = `e2e-card-walk-park-${TAG}`;
const PARK_PATH = `/parks/us-va/${PARK_SLUG}`;

interface Planted {
	slug: string;
	name: string;
	lng: number;
	status?: 'closed';
	walkIn: { line: [number, number][]; distance_m: number; car_park: { lat: number; lng: number } | null } | null;
}

const FROM_CAR_PARK: Planted = {
	slug: 'from-car-park',
	name: `Lot Trail ${TAG}`,
	lng: -78.9,
	walkIn: {
		line: [
			[-78.903, 38.6],
			[-78.9, 38.6],
		],
		distance_m: 260,
		car_park: { lat: 38.5995, lng: -78.903 },
	},
};

const FROM_TRAIL: Planted = {
	slug: 'from-trail',
	name: `Gate Trail ${TAG}`,
	lng: -78.88,
	walkIn: {
		line: [
			[-78.883, 38.6],
			[-78.88, 38.6],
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

const CLOSED: Planted = {
	slug: 'closed-walk',
	name: `Shut Trail ${TAG}`,
	lng: -78.84,
	status: 'closed',
	walkIn: {
		line: [
			[-78.843, 38.6],
			[-78.84, 38.6],
		],
		distance_m: 260,
		car_park: { lat: 38.5995, lng: -78.843 },
	},
};

let parkId: string | null = null;
const segmentIds: string[] = [];

test.beforeAll(async () => {
	const admin = getAdminClient();
	const park = await admin
		.from('parks')
		.insert({
			slug: PARK_SLUG,
			name: `E2E Card Walk State Park ${TAG}`,
			kind: 'park',
			agency: 'state',
			region_code: 'US-VA',
			country_code: 'US',
			timezone: 'America/New_York',
			website_url: 'https://example.gov/e2e-card-walk-park',
		})
		.select('id')
		.single();
	if (park.error) throw park.error;
	parkId = park.data.id;
	for (const c of [FROM_CAR_PARK, FROM_TRAIL, NO_WALK, CLOSED]) {
		const seg = await admin
			.from('global_segments')
			.insert({
				name: c.name,
				waypoints: [
					{ lat: 38.6, lng: c.lng },
					{ lat: 38.605, lng: c.lng },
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
			checkpoints: [{ lat: 38.6025, lng: c.lng }],
			laps: null,
			walk_in: c.walkIn,
			...(c.status ? { status: c.status } : {}),
		});
		if (course.error) throw course.error;
	}
});

test.afterAll(async () => {
	const admin = getAdminClient();
	if (parkId) await admin.from('parks').delete().eq('id', parkId);
	if (segmentIds.length) await admin.from('global_segments').delete().in('id', segmentIds);
});

async function pick(page: Page, c: Planted) {
	await page.goto(`${PARK_PATH}?course=${c.slug}`);
	const preview = page.getByTestId('park-course-preview');
	await expect(preview.getByRole('heading', { level: 2 })).toHaveText(/\S/, { timeout: 15_000 });
	return preview;
}

test.describe('the picked-course card on a park page: where directions go', () => {
	test.use({ storageState: USER_A.storageStatePath });

	test('a walk from a car park: the card says so and sends directions to the car park', async ({ page }) => {
		const preview = await pick(page, FROM_CAR_PARK);
		await expect(preview.getByRole('link', { name: 'Get directions to the car park', exact: true })).toHaveAttribute(
			'href',
			/destination=38\.59950%2C-78\.90300/,
		);
		await expect(preview.getByRole('link', { name: 'Directions to the start', exact: true })).toHaveCount(0);
	});

	test('a walk with no car park: the card sends directions to where the trail begins', async ({ page }) => {
		const preview = await pick(page, FROM_TRAIL);
		await expect(preview.getByRole('link', { name: 'Get directions to the trail', exact: true })).toHaveAttribute(
			'href',
			/destination=38\.60000%2C-78\.88300/,
		);
	});

	test('a course with no walk: directions to the start line, as before', async ({ page }) => {
		const preview = await pick(page, NO_WALK);
		await expect(preview.getByRole('link', { name: 'Directions to the start', exact: true })).toHaveAttribute(
			'href',
			/destination=38\.60000%2C-78\.86000/,
		);
	});

	test('the card and the course page agree on where directions end', async ({ page }) => {
		const preview = await pick(page, FROM_CAR_PARK);
		const fromCard = await preview.getByTestId('park-course-preview-directions').getAttribute('href');
		await preview.getByTestId('park-course-preview-open').click();
		const onPage = page.getByTestId('park-course-ends').getByTestId('park-course-ends-get-directions');
		// The link carries an aria-hidden icon ligature, so its accessible name is
		// the label, as the card's links are matched above.
		await expect(onPage).toHaveAccessibleName('Get directions to the car park', { timeout: 15_000 });
		expect(await onPage.getAttribute('href')).toBe(fromCard);
	});

	test('a closed course with a stored walk offers no directions', async ({ page }) => {
		const preview = await pick(page, CLOSED);
		await expect(preview.getByTestId('park-course-preview-closed')).toBeVisible();
		await expect(preview.getByTestId('park-course-preview-directions')).toHaveCount(0);
		await expect(preview.getByTestId('park-course-preview-open')).toBeVisible();
	});
});
