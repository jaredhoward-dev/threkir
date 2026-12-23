import type { Page } from '@playwright/test';

import { getAdminClient } from '../fixtures/local-supabase';
import { acceptCookieConsent } from '../fixtures/helpers';
import { readRows } from '../fixtures/db-read';
import { createSagaUsers, deleteSagaUsers, type SagaUser } from '../fixtures/saga-users';
import { expect, test } from '../fixtures/test';

/**
 * A Garmin "Request your data" zip whose treadmill run is a TCX with no
 * positions, loose and wrapped in its own per-activity zip (issue #1638, gap
 * 7). The lap totals are unit-tested in tcx_indoor_summary.test.ts; this
 * holds the browser's XML read and the row it writes.
 */

const DAY_MS = 86_400_000;
const daysAgo = (n: number) => new Date(Math.floor(Date.now() / 1000) * 1000 - n * DAY_MS);

function treadmillTcx(startedAt: Date, sport: string, metres: number): string {
	const at = (s: number) => new Date(startedAt.getTime() + s * 1000).toISOString();
	const points = Array.from(
		{ length: 4 },
		(_, i) =>
			`<Trackpoint><Time>${at(i * 300)}</Time><DistanceMeters>${(i * metres) / 3}</DistanceMeters><HeartRateBpm><Value>${140 + i}</Value></HeartRateBpm></Trackpoint>`
	).join('');
	return `<?xml version="1.0" encoding="UTF-8"?>
<TrainingCenterDatabase xmlns="http://www.garmin.com/xmlschemas/TrainingCenterDatabase/v2"><Activities><Activity Sport="${sport}"><Id>${at(0)}</Id><Lap StartTime="${at(0)}"><TotalTimeSeconds>900</TotalTimeSeconds><DistanceMeters>${metres}</DistanceMeters><Track>${points}</Track></Lap></Activity></Activities></TrainingCenterDatabase>`;
}

async function garminZip(files: Record<string, string | Uint8Array>) {
	const JSZip = (await import('jszip')).default;
	const zip = new JSZip();
	for (const [path, body] of Object.entries(files)) zip.file(path, body);
	const bytes = await zip.generateAsync({ type: 'uint8array', compression: 'DEFLATE' });
	return { name: 'garmin_export.zip', mimeType: 'application/zip', buffer: Buffer.from(bytes) };
}

test.describe('Garmin export: treadmill TCX', () => {
	let saga: SagaUser;
	let page: Page;

	test.beforeEach(async ({ browser }) => {
		[saga] = await createSagaUsers(1, { displayNames: ['Treadmill Importer'] });
		const ctx = await browser.newContext({ storageState: saga.storageStatePath });
		await acceptCookieConsent(ctx);
		page = await ctx.newPage();
	});

	test.afterEach(async () => {
		await page.context().close();
		await deleteSagaUsers([saga]);
	});

	test('a treadmill run comes in from its laps, private under a public default; an indoor ride stays out', async () => {
		// Imports never take the runner's default visibility (decisions § 3209).
		const { error } = await getAdminClient()
			.from('user_settings')
			.upsert({ user_id: saga.id, prefs: { privacy_default: 'public' } });
		expect(error).toBeNull();

		const JSZip = (await import('jszip')).default;
		const wrapped = new JSZip();
		wrapped.file('activity_2.tcx', treadmillTcx(daysAgo(4), 'Running', 4000));
		const wrappedBytes = await wrapped.generateAsync({ type: 'uint8array' });
		const archive = await garminZip({
			'DI_CONNECT/DI-Connect-Uploaded-Files/activity_1.tcx': treadmillTcx(daysAgo(5), 'Running', 3000),
			'DI_CONNECT/DI-Connect-Uploaded-Files/activity_2.zip': wrappedBytes,
			'DI_CONNECT/DI-Connect-Uploaded-Files/activity_3.tcx': treadmillTcx(daysAgo(6), 'Biking', 9000)
		});

		await page.goto('/settings/integrations');
		const card = page
			.locator('section.bulk-import')
			.filter({ hasText: 'Bulk import from a Garmin export' });
		await expect(card).toBeVisible({ timeout: 10_000 });
		await card.locator('input[type="file"]').setInputFiles(archive);
		await expect(page.getByText('Garmin import: 2 new, 1 already present.')).toBeVisible({
			timeout: 20_000
		});

		const rows = await readRows(
			'runs by user_id',
			getAdminClient()
				.from('runs')
				.select('distance_m, duration_s, activity_type, track_url, metadata, is_public, followers_only')
				.eq('user_id', saga.id)
				.order('started_at', { ascending: false })
		);
		expect(rows.map((r) => [r.distance_m, r.duration_s, r.activity_type, r.track_url])).toEqual([
			[4000, 900, 'run', null],
			[3000, 900, 'run', null]
		]);
		for (const r of rows) {
			expect((r.metadata as Record<string, unknown>).indoor).toBe(true);
			expect([r.is_public, r.followers_only]).toEqual([false, false]);
		}
	});
});
