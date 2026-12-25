import { readFile } from 'node:fs/promises';

import { expect, test } from '../fixtures/test';
import { getAdminClient } from '../fixtures/local-supabase';
import { USER_A } from '../fixtures/users';

/**
 * Park course SEO (issue #1313, decisions § 2394): the indexable
 * `/share/course/<region>/<park>/<course>` page, the in-app course page's
 * canonical onto it, and the course GPX carrying its geometry credit.
 *
 * The head shapes are unit-tested in share_course_meta.test.ts; this pins the
 * route wiring against a real row. Every row is planted (service role) under a
 * unique slug and removed afterwards.
 */

const M_PER_DEG_LAT = 111_320;

interface Planted {
	parkId: string;
	parkSlug: string;
	parkName: string;
	segmentId: string;
	courseName: string;
}

interface PlantedWalk {
	line: [number, number][];
	distance_m: number;
	car_park: { lat: number; lng: number } | null;
}

async function plantCourse(
	baseLat: number,
	lng: number,
	lengthM = 1000,
	walkIn: PlantedWalk | null = null,
): Promise<Planted> {
	const admin = getAdminClient();
	const tag = `${Date.now()}-${Math.random().toString(36).slice(2, 6)}`;
	const parkSlug = `e2e-seo-park-${tag}`;
	const parkName = `E2E SEO State Park ${tag}`;
	const courseName = `E2E SEO Loop ${tag}`;
	const { data: seg, error: segErr } = await admin
		.from('global_segments')
		.insert({
			name: courseName,
			waypoints: [
				{ lat: baseLat, lng },
				{ lat: baseLat + lengthM / M_PER_DEG_LAT, lng },
			],
			distance_m: lengthM,
			surface: 'trail',
			country_code: 'US',
		})
		.select('id')
		.single();
	if (segErr) throw segErr;
	const { data: park, error: parkErr } = await admin
		.from('parks')
		.insert({
			slug: parkSlug,
			name: parkName,
			agency: 'state',
			region_code: 'US-VA',
			country_code: 'US',
			timezone: 'America/New_York',
			website_url: 'https://example.gov/e2e-park',
		})
		.select('id')
		.single();
	if (parkErr) throw parkErr;
	const { error: courseErr } = await admin.from('park_courses').insert({
		park_id: park.id,
		global_segment_id: seg.id,
		slug: 'lake-loop',
		course_shape: 'out_and_back',
		geometry_source: 'osm',
		checkpoints: [{ lat: baseLat + 500 / M_PER_DEG_LAT, lng }],
		walk_in: walkIn,
	});
	if (courseErr) throw courseErr;
	return { parkId: park.id, parkSlug, parkName, segmentId: seg.id, courseName };
}

async function teardown(p: Planted | null) {
	if (!p) return;
	const admin = getAdminClient();
	await admin.from('parks').delete().eq('id', p.parkId).then(() => {}, () => {});
	await admin.from('global_segments').delete().eq('id', p.segmentId).then(() => {}, () => {});
}

test.describe('park course SEO', () => {
	test.describe('signed out', () => {
		test.use({ storageState: { cookies: [], origins: [] } });

		test('the share page carries the course head and JSON-LD, and names no runner', async ({
			page,
		}) => {
			let planted: Planted | null = null;
			try {
				planted = await plantCourse(36.6, -77.7);
				const key = `us-va/${planted.parkSlug}/lake-loop`;
				await page.goto(`/share/course/${key}`);

				await expect(page).toHaveTitle(`${planted.courseName} at ${planted.parkName} — Threkir`);
				await expect(page.getByRole('heading', { level: 1, name: planted.courseName })).toBeVisible();
				await expect(page.locator('link[rel="canonical"]')).toHaveAttribute(
					'href',
					new RegExp(`/share/course/${key}$`),
				);
				await expect(page.locator('meta[name="description"]')).toHaveAttribute(
					'content',
					/^1\.0 km out-and-back course at E2E SEO State Park .*, Virginia\./,
				);

				const ld = JSON.parse(
					(await page.locator('script[type="application/ld+json"]').first().textContent()) as string,
				);
				expect(ld['@type']).toBe('SportsActivityLocation');
				expect(ld.name).toBe(planted.courseName);
				expect(ld.containedInPlace['@type']).toBe('Park');
				expect(ld.containedInPlace.name).toBe(planted.parkName);
				expect(ld.geo.latitude).toBe(36.6);

				await expect(page.getByTestId('share-course-attribution')).toContainText('OpenStreetMap');
				await expect(page.getByTestId('share-course-safety')).toBeVisible();
				await expect(page.getByTestId('share-course-not-affiliated')).toContainText(
					'They are not organised, sponsored or endorsed by the park or its managing agency.',
				);
				await expect(page.getByTestId('share-course-long')).toHaveCount(0);
				await expect(page.getByTestId('share-course-boards')).toHaveAttribute(
					'href',
					`/parks/${key}`,
				);
				// Where the course starts, with directions, for a visitor with no account.
				const ends = page.getByTestId('share-course-ends');
				await expect(ends.getByRole('heading', { name: 'Getting there' })).toBeVisible();
				await expect(ends.getByTestId('share-course-ends-get-directions')).toHaveAttribute(
					'href',
					/destination=36\.60000%2C-77\.70000/,
				);
				await expect(ends.getByTestId('share-course-ends-start-coords')).toHaveText('36.60000, -77.70000');
				// A course with no walk to its start says nothing about one.
				await expect(ends.getByRole('link', { name: 'Get directions to the start', exact: true })).toBeVisible();
				await expect(ends.getByTestId('share-course-ends-walk-in')).toHaveCount(0);
				await expect(page.getByTestId('share-course-legend').locator('li[data-kind="walkIn"]')).toHaveCount(0);
				expect(ld.description).not.toMatch(/walk/);
				// The sign-up link names this course as where to come back to.
				await expect(page.getByTestId('share-course-signup')).toHaveAttribute(
					'href',
					`/login?signup=1&return_to=${encodeURIComponent(`/share/course/${key}`)}`,
				);
				// One filled button (issue #1631 rule 6): See the boards leads.
				await expect(page.getByTestId('share-course-boards')).toHaveClass(/btn-primary/);
				await expect(page.getByTestId('share-course-signup')).toHaveClass(/btn-outline/);
				await expect(page.getByTestId('share-course-signup')).not.toHaveClass(/btn-primary/);
				await expect(ends.getByTestId('share-course-ends-get-directions')).toHaveClass(/btn-outline/);
				await expect(ends.getByTestId('share-course-ends-get-directions')).not.toHaveClass(/btn-primary/);
				// The crawler surface is the course: no board and no runner link.
				await expect(page.locator('a[href^="/u/"]')).toHaveCount(0);
			} finally {
				await teardown(planted);
			}
		});

		test('a walk from a car park says so, sends directions to the car park and is in the map key', async ({
			page,
		}) => {
			let planted: Planted | null = null;
			try {
				planted = await plantCourse(36.4, -77.5, 1000, {
					line: [
						[-77.503, 36.4],
						[-77.5, 36.4],
					],
					distance_m: 270,
					car_park: { lat: 36.3995, lng: -77.503 },
				});
				await page.goto(`/share/course/us-va/${planted.parkSlug}/lake-loop`);
				await expect(page.getByRole('heading', { level: 1, name: planted.courseName })).toBeVisible();
				const ends = page.getByTestId('share-course-ends');
				await expect(ends.getByTestId('share-course-ends-walk-in')).toHaveText(
					/^Park in the car park, then walk \S+ \S+ along the trail from where it begins to the start\.$/,
				);
				await expect(ends.getByRole('link', { name: 'Get directions to the car park', exact: true })).toHaveAttribute(
					'href',
					/destination=36\.39950%2C-77\.50300/,
				);
				await expect(ends.getByRole('link', { name: 'Get directions to the start', exact: true })).toHaveCount(0);
				// The start line itself is still given, as coordinates to copy.
				await expect(ends.getByTestId('share-course-ends-start-coords')).toHaveText('36.40000, -77.50000');
				await expect(page.getByTestId('share-course-legend').locator('li[data-kind="walkIn"]')).toHaveText(
					'Walk to the start',
				);
				// The indexable text says it in metric English, and the search snippet does not grow.
				const ld = JSON.parse(
					(await page.locator('script[type="application/ld+json"]').first().textContent()) as string,
				);
				expect(ld.description).toContain(
					'Park in the car park, then walk 270 m along the trail from where it begins to the start.',
				);
				await expect(page.locator('meta[name="description"]')).not.toHaveAttribute('content', /walk/);
			} finally {
				await teardown(planted);
			}
		});

		test('a walk with no car park starts where the trail begins and sends directions there', async ({ page }) => {
			let planted: Planted | null = null;
			try {
				planted = await plantCourse(36.3, -77.4, 1000, {
					line: [
						[-77.403, 36.3],
						[-77.4, 36.3],
					],
					distance_m: 270,
					car_park: null,
				});
				await page.goto(`/share/course/us-va/${planted.parkSlug}/lake-loop`);
				await expect(page.getByRole('heading', { level: 1, name: planted.courseName })).toBeVisible();
				const ends = page.getByTestId('share-course-ends');
				await expect(ends.getByTestId('share-course-ends-walk-in')).toHaveText(
					/^From where the trail begins, walk \S+ \S+ along it to the start\.$/,
				);
				await expect(ends.getByRole('link', { name: 'Get directions to the trail', exact: true })).toHaveAttribute(
					'href',
					/destination=36\.30000%2C-77\.40300/,
				);
				await expect(page.getByTestId('share-course-legend').locator('li[data-kind="walkIn"]')).toHaveText(
					'Walk to the start',
				);
			} finally {
				await teardown(planted);
			}
		});

		test('a closed course with a stored walk shows none of it', async ({ page }) => {
			let planted: Planted | null = null;
			try {
				planted = await plantCourse(36.2, -77.3, 1000, {
					line: [
						[-77.303, 36.2],
						[-77.3, 36.2],
					],
					distance_m: 270,
					car_park: { lat: 36.2003, lng: -77.3033 },
				});
				const { error } = await getAdminClient()
					.from('park_courses')
					.update({ status: 'closed' })
					.eq('park_id', planted.parkId);
				if (error) throw error;
				await page.goto(`/share/course/us-va/${planted.parkSlug}/lake-loop`);
				await expect(page.getByTestId('share-course-closed')).toBeVisible();
				await expect(page.getByTestId('share-course-ends-walk-in')).toHaveCount(0);
				await expect(page.locator('li[data-kind="walkIn"]')).toHaveCount(0);
				await expect(page.getByText(/walk \S+ \S+ along/)).toHaveCount(0);
			} finally {
				await teardown(planted);
			}
		});

		test('names the collections its park is in, as links, with their size and no progress', async ({ page }) => {
			let planted: Planted | null = null;
			let collectionId: string | null = null;
			try {
				planted = await plantCourse(36.1, -77.2);
				const tag = planted.parkSlug.replace('e2e-seo-park-', '');
				const slug = `e2e-share-col-${tag}`;
				const title = `E2E share collection ${tag}`;
				const { data: col, error } = await getAdminClient()
					.from('park_collections')
					.insert({ slug, title, rule_park_slugs: [planted.parkSlug] })
					.select('id')
					.single();
				if (error) throw error;
				collectionId = col.id;
				await page.goto(`/share/course/us-va/${planted.parkSlug}/lake-loop`);
				await expect(page.getByRole('heading', { level: 1, name: planted.courseName })).toBeVisible();
				const partOf = page.getByTestId('share-course-part-of');
				await expect(partOf).toContainText('Part of:');
				// A planted Virginia park may also join an official list, so this
				// finds its own collection rather than counting the line.
				const link = partOf.getByTestId('share-course-part-of-link').filter({ hasText: title });
				await expect(link).toHaveAttribute('href', `/collections/${slug}`);
				await expect(link).toHaveText(`${title}, 1 park`);
				// The indexable head stays the course's own.
				const ld = JSON.parse(
					(await page.locator('script[type="application/ld+json"]').first().textContent()) as string,
				);
				expect(ld.description).not.toContain('Part of');
			} finally {
				if (collectionId) {
					await getAdminClient().from('park_collections').delete().eq('id', collectionId).then(() => {}, () => {});
				}
				await teardown(planted);
			}
		});

		test('a park in no collection shows no "Part of" line', async ({ page }) => {
			let planted: Planted | null = null;
			try {
				planted = await plantCourse(36.05, -77.15);
				// The official Virginia list counts parks, not trails, so a trail is
				// in no collection unless one names it.
				const { error } = await getAdminClient()
					.from('parks')
					.update({ kind: 'trail' })
					.eq('id', planted.parkId);
				if (error) throw error;
				await page.goto(`/share/course/us-va/${planted.parkSlug}/lake-loop`);
				await expect(page.getByRole('heading', { level: 1, name: planted.courseName })).toBeVisible();
				await expect(page.getByTestId('share-course-part-of')).toHaveCount(0);
			} finally {
				await teardown(planted);
			}
		});

		test('a course over 15 km carries the long-course notice', async ({ page }) => {
			let planted: Planted | null = null;
			try {
				planted = await plantCourse(36.5, -77.6, 21_100);
				await page.goto(`/share/course/us-va/${planted.parkSlug}/lake-loop`);
				await expect(page.getByRole('heading', { level: 1, name: planted.courseName })).toBeVisible();
				// A park's long course names its closing time, and nothing about
				// water crossings its data does not hold (decisions § 2582).
				await expect(page.getByTestId('share-course-long')).toHaveText(
					'Long course: start early enough to finish before the park closes.',
				);
				await expect(page.getByTestId('share-course-not-affiliated')).toBeVisible();
			} finally {
				await teardown(planted);
			}
		});

		test('an unknown course renders the branded not-found page with a valid head', async ({
			page,
		}) => {
			await page.goto('/share/course/us-va/no-such-park/no-such-course');
			await expect(page).toHaveTitle('Park course — Threkir');
			await expect(page.getByRole('heading', { name: 'Course not found.' })).toBeVisible();
			await expect(page.locator('link[rel="canonical"]')).toHaveAttribute(
				'href',
				/\/share\/course\/us-va\/no-such-park\/no-such-course$/,
			);
		});

		test('the in-app course page canonicals onto the share page', async ({ page }) => {
			let planted: Planted | null = null;
			try {
				planted = await plantCourse(36.7, -77.8);
				await page.goto(`/parks/us-va/${planted.parkSlug}/lake-loop`);
				await expect(page.getByRole('heading', { level: 1, name: planted.courseName })).toBeVisible();
				await expect(page.locator('link[rel="canonical"]')).toHaveAttribute(
					'href',
					new RegExp(`/share/course/us-va/${planted.parkSlug}/lake-loop$`),
				);
			} finally {
				await teardown(planted);
			}
		});
	});

	test.describe('signed in', () => {
		test.use({ storageState: USER_A.storageStatePath });

		test('the course GPX carries the line, its checkpoint and the OpenStreetMap credit', async ({
			page,
		}) => {
			let planted: Planted | null = null;
			try {
				planted = await plantCourse(36.8, -77.9);
				await page.goto(`/parks/us-va/${planted.parkSlug}/lake-loop`);
				await expect(page.getByRole('heading', { level: 1, name: planted.courseName })).toBeVisible();
				const [download] = await Promise.all([
					page.waitForEvent('download'),
					page.getByTestId('park-course-gpx').click(),
				]);
				const gpx = await readFile((await download.path()) as string, 'utf-8');
				expect(gpx).toContain(`<name>${planted.courseName}</name>`);
				expect(gpx).toContain('<copyright author="OpenStreetMap contributors">');
				expect(gpx).toContain('<link href="https://www.openstreetmap.org/copyright">');
				expect(gpx).toContain('<name>Checkpoint 1</name>');
				expect(gpx.match(/<trkpt /g)?.length).toBe(2);
			} finally {
				await teardown(planted);
			}
		});
	});
});
