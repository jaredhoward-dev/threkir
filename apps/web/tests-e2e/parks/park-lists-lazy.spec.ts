import type { Locator, Page } from '@playwright/test';
import { expect, test } from '../fixtures/test';

import { getAdminClient } from '../fixtures/local-supabase';
import { USER_A } from '../fixtures/users';

/**
 * The park lists draw each card's course lines only as the card nears the
 * viewport, while every card's link and name are in the page from the start
 * (decisions § 2733): the parks list and Races & courses' Courses view.
 *
 * Planted (service role): twenty parks under one tag, each with a course whose
 * stored preview has a line, in the `ZZ-ZZZ` region no seed row uses, so a
 * search for the tag lists exactly these. Removed afterwards.
 */

const PARKS = 20;
const TAG = `lazylist${Date.now()}${Math.random().toString(36).slice(2, 6)}`;
const name = (i: number) => `Lazy List Park ${String(i).padStart(2, '0')} ${TAG}`;

const parkIds: string[] = [];
const segmentIds: string[] = [];

test.beforeAll(async () => {
	const admin = getAdminClient();
	const { data: parks, error: parkErr } = await admin
		.from('parks')
		.insert(
			Array.from({ length: PARKS }, (_, i) => ({
				slug: `e2e-${TAG}-${i}`,
				name: name(i),
				agency: 'state',
				region_code: 'ZZ-ZZZ',
				country_code: 'ZZ',
				timezone: 'Etc/UTC',
			})),
		)
		.select('id, name');
	if (parkErr) throw parkErr;
	parkIds.push(...parks.map((p) => p.id));
	const { data: segs, error: segErr } = await admin
		.from('global_segments')
		.insert(
			parks.map((_, i) => ({
				name: `Lazy List Loop ${i} ${TAG}`,
				waypoints: [
					{ lat: 20 + i / 100, lng: 20 },
					{ lat: 20 + i / 100 + 0.01, lng: 20.01 },
				],
				distance_m: 1500,
				surface: 'trail',
				country_code: 'ZZ',
			})),
		)
		.select('id');
	if (segErr) throw segErr;
	segmentIds.push(...segs.map((s) => s.id));
	const { error: courseErr } = await admin.from('park_courses').insert(
		parks.map((p, i) => ({
			park_id: p.id,
			global_segment_id: segs[i].id,
			slug: 'loop',
			course_shape: 'loop',
			geometry_source: 'osm',
		})),
	);
	if (courseErr) throw courseErr;
});

test.afterAll(async () => {
	const admin = getAdminClient();
	if (parkIds.length) await admin.from('parks').delete().in('id', parkIds).then(() => {}, () => {});
	if (segmentIds.length) await admin.from('global_segments').delete().in('id', segmentIds).then(() => {}, () => {});
});

/// `cards` are the park cards' links. Every planted card is in the page at once; the first draws
/// its lines, the last waits until it is scrolled near, then draws them.
async function expectLazyCards(page: Page, cards: Locator) {
	await expect(cards).toHaveCount(PARKS, { timeout: 30_000 });
	const first = cards.first();
	const last = cards.last();
	await expect(first.getByTestId('park-card-thumb').locator('svg')).toHaveCount(1, { timeout: 10_000 });
	await expect(last).toHaveAttribute('href', /\/parks\/zz-zzz\/e2e-lazylist/);
	await expect(last).toContainText(TAG);
	await expect(last.getByTestId('park-card-thumb').locator('svg')).toHaveCount(0);

	await last.scrollIntoViewIfNeeded();
	await expect(last.getByTestId('park-card-thumb').locator('svg')).toHaveCount(1);
	// Scrolling away again keeps what was drawn.
	await first.scrollIntoViewIfNeeded();
	await expect(last.getByTestId('park-card-thumb').locator('svg')).toHaveCount(1);
	await expect(page.getByTestId('park-card-facts').first()).toBeVisible();
}

test.describe('park lists build their thumbnails lazily', () => {
	test.use({ storageState: USER_A.storageStatePath, viewport: { width: 390, height: 844 } });

	test('/parks list: every card is listed, and a far card draws when scrolled to', async ({ page }) => {
		await page.goto(`/parks?view=list&q=${encodeURIComponent(TAG)}`);
		await expectLazyCards(page, page.getByTestId('park-card').filter({ hasText: TAG }));
	});

	test('Races & courses: every park card is listed, and a far card draws when scrolled to', async ({ page }) => {
		await page.goto('/races?show=courses');
		await page.getByTestId('races-search').fill(TAG);
		await expectLazyCards(
			page,
			page.getByTestId('races-any-time-parks').getByTestId('park-card').filter({ hasText: TAG }),
		);
	});
});
