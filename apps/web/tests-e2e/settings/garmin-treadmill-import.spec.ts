import type { Page } from '@playwright/test';

import { getAdminClient, getUserClient } from '../fixtures/local-supabase';
import { acceptCookieConsent } from '../fixtures/helpers';
import { readRows } from '../fixtures/db-read';
import { createSagaUsers, deleteSagaUsers, type SagaUser } from '../fixtures/saga-users';
import { newStravaId, stravaTcx } from '../fixtures/strava-archive';
import { expect, test } from '../fixtures/test';

/**
 * A Garmin "Request your data" zip whose treadmill run is a TCX with no
 * positions, loose and wrapped in its own per-activity zip (issue #1638, gap
 * 7). The lap totals are unit-tested in tcx_indoor_summary.test.ts; this
 * holds the browser's XML read and the row it writes.
 *
 * And a run already in Recently deleted is not added again (decisions § 3237).
 * That needs a `.fit`: a TCX has no external id for the database to know it by.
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

function fitCrc(bytes: Uint8Array): number {
	let crc = 0;
	for (const byte of bytes) {
		crc ^= byte;
		for (let bit = 0; bit < 8; bit++) crc = crc & 1 ? (crc >>> 1) ^ 0xa001 : crc >>> 1;
	}
	return crc;
}

/** A trackless 2 km, 10 minute run: a `file_id` and a `session`, no records. */
function fitRun(): Buffer {
	const startedAt = 1_000_000_000; // FIT seconds, September 2021
	const definition = (local: number, global: number, fields: [number, number, number][]) =>
		Buffer.from([0x40 | local, 0, 0, global, 0, fields.length, ...fields.flat()]);
	const data = (local: number, ...values: [number, 1 | 4][]) => {
		const out = Buffer.alloc(1 + values.reduce((n, [, size]) => n + size, 0));
		out[0] = local;
		let at = 1;
		for (const [value, size] of values) {
			out.writeUIntLE(value, at, size);
			at += size;
		}
		return out;
	};
	const body = Buffer.concat([
		// file_id: type, time_created, serial_number
		definition(0, 0, [[0, 1, 0x00], [4, 4, 0x86], [3, 4, 0x8c]]),
		data(0, [4, 1], [startedAt, 4], [4242, 4]),
		// session: start_time, sport (running), elapsed ms, distance cm
		definition(1, 18, [[2, 4, 0x86], [5, 1, 0x00], [7, 4, 0x86], [9, 4, 0x86]]),
		data(1, [startedAt, 4], [1, 1], [600_000, 4], [200_000, 4])
	]);
	const header = Buffer.alloc(14);
	header[0] = 14;
	header[1] = 0x10;
	header.writeUInt16LE(2140, 2);
	header.writeUInt32LE(body.length, 4);
	header.write('.FIT', 8, 'ascii');
	header.writeUInt16LE(fitCrc(header.subarray(0, 12)), 12);
	const file = Buffer.concat([header, body]);
	const crc = Buffer.alloc(2);
	crc.writeUInt16LE(fitCrc(file));
	return Buffer.concat([file, crc]);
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

	test('a treadmill run comes in from its laps, private under a public default, and an indoor ride as a ride', async () => {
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
		await expect(page.getByText('Garmin import: 3 new, 0 already present.')).toBeVisible({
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
			[3000, 900, 'run', null],
			[9000, 900, 'cycle', null]
		]);
		for (const r of rows) {
			expect((r.metadata as Record<string, unknown>).indoor).toBe(true);
			expect([r.is_public, r.followers_only]).toEqual([false, false]);
		}
	});

	test('a run in Recently deleted is not added again, and the import says so', async () => {
		const archive = await garminZip({ 'DI_CONNECT/DI-Connect-Fitness/activity_1.fit': fitRun() });
		const runs = () =>
			readRows('runs by user_id', getAdminClient().from('runs').select('id').eq('user_id', saga.id));
		const importArchive = async (result: string) => {
			await page.goto('/settings/integrations');
			const card = page
				.locator('section.bulk-import')
				.filter({ hasText: 'Bulk import from a Garmin export' });
			await expect(card).toBeVisible({ timeout: 10_000 });
			await card.locator('input[type="file"]').setInputFiles(archive);
			await expect(page.getByText(result)).toBeVisible({ timeout: 20_000 });
		};

		await importArchive('Garmin import: 1 new, 0 already present.');
		const [imported] = await runs();
		const { data: moved, error: moveError } = await (await getUserClient(saga)).rpc('move_to_trash', {
			p_kind: 'run',
			p_id: imported.id
		});
		expect(moveError).toBeNull();
		expect(moved).toBe('moved');

		await importArchive('Garmin import: 0 new, 0 already present.');
		const note = page.getByTestId('runs-in-trash');
		await expect(note).toContainText('1 run was not added, because you deleted it.');
		await expect(note.getByRole('link')).toHaveAttribute('href', '/settings/account/deleted');
		expect(await runs()).toEqual([]);
	});

	test('a map that did not upload is named, and choosing the same file again adds it', async ({
		mockRoute
	}) => {
		const archive = await garminZip({
			'DI_CONNECT/DI-Connect-Uploaded-Files/activity_1.tcx': stravaTcx(daysAgo(3), { gps: true })
		});
		const importArchive = async (result: string) => {
			await page.goto('/settings/integrations');
			const card = page
				.locator('section.bulk-import')
				.filter({ hasText: 'Bulk import from a Garmin export' });
			await expect(card).toBeVisible({ timeout: 10_000 });
			await card.locator('input[type="file"]').setInputFiles(archive);
			await expect(page.getByText(result)).toBeVisible({ timeout: 20_000 });
			return card.getByTestId('garmin-import-maps');
		};
		const refuse = (statusCode: string) =>
			mockRoute(
				page,
				'**/storage/v1/object/runs/**',
				(route) =>
					route.fulfill({
						status: 400,
						contentType: 'application/json',
						body: JSON.stringify({ statusCode, error: 'refused', message: 'refused' })
					}),
				{ times: 1 }
			);
		const trackUrl = async () => {
			const [run] = await readRows(
				'runs by user_id',
				getAdminClient().from('runs').select('track_url').eq('user_id', saga.id)
			);
			return run.track_url;
		};

		await refuse('500');
		let maps = await importArchive('Garmin import: 1 new, 0 already present.');
		await expect(maps.getByTestId('garmin-import-missing-maps')).toContainText(
			'1 run is here without its map. Choose the same file again to add it.'
		);
		expect(await trackUrl()).toBeNull();

		await refuse('413');
		maps = await importArchive('Garmin import: 0 new, 1 already present.');
		await expect(maps.getByTestId('garmin-import-too-large-maps')).toContainText(
			'1 run is here, but its map is too large'
		);
		await expect(maps.getByTestId('garmin-import-missing-maps')).toHaveCount(0);

		maps = await importArchive('Garmin import: 0 new, 1 already present.');
		await expect(maps).toContainText('Map added to 1 run');
		expect(await trackUrl()).toContain(`${saga.id}/`);
	});

	test('a map that is not the one of the run already here is refused, and the import says so', async () => {
		const startedAt = daysAgo(3);
		const { data: planted, error } = await getAdminClient()
			.from('runs')
			.insert({
				user_id: saga.id,
				started_at: startedAt.toISOString(),
				distance_m: 318,
				duration_s: 60,
				source: 'strava',
				external_id: `strava:${newStravaId()}`
			})
			.select('id')
			.single();
		expect(error).toBeNull();
		const archive = await garminZip({
			'DI_CONNECT/DI-Connect-Uploaded-Files/activity_1.tcx': stravaTcx(startedAt, { gps: true })
		});

		await page.goto('/settings/integrations');
		const card = page
			.locator('section.bulk-import')
			.filter({ hasText: 'Bulk import from a Garmin export' });
		await expect(card).toBeVisible({ timeout: 10_000 });
		await card.locator('input[type="file"]').setInputFiles(archive);
		await expect(page.getByText('Garmin import: 0 new, 1 already present.')).toBeVisible({
			timeout: 20_000
		});

		const maps = card.getByTestId('garmin-import-maps');
		await expect(maps.getByTestId('garmin-import-unfit-maps')).toHaveText(
			"1 run is here without its map, because the track in the file did not match the run's time or distance."
		);
		await expect(maps.getByTestId('garmin-import-missing-maps')).toHaveCount(0);
		await expect(maps.getByTestId('garmin-import-too-large-maps')).toHaveCount(0);
		await expect(maps).not.toContainText('Map added');
		const rows = await readRows(
			'runs by user_id',
			getAdminClient().from('runs').select('id, track_url').eq('user_id', saga.id)
		);
		expect(rows).toEqual([{ id: planted!.id, track_url: null }]);
	});
});
