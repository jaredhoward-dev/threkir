import type { Page } from '@playwright/test';

import { getAdminClient, getUserClient } from '../fixtures/local-supabase';
import { acceptCookieConsent } from '../fixtures/helpers';
import { readRow, readRows } from '../fixtures/db-read';
import { createSagaUsers, deleteSagaUsers, type SagaUser } from '../fixtures/saga-users';
import { buildStravaArchive, newStravaId, stravaTcx } from '../fixtures/strava-archive';
import { expect, test } from '../fixtures/test';

/**
 * The Strava archive import through the real page, issue #1638: what comes in,
 * what is left alone because it is here already, an account that is not in
 * English, and an import that is finished by running it again. The rules
 * themselves are unit-tested against an in-memory account in
 * strava_archive_import.test.ts; this holds the parts that need a browser (XML
 * files, the page) and the real tables.
 */

const DAY_MS = 86_400_000;
const daysAgo = (n: number) => new Date(Math.floor(Date.now() / 1000) * 1000 - n * DAY_MS);

type Archive = Awaited<ReturnType<typeof buildStravaArchive>>;

async function importArchive(page: Page, archive: Archive) {
	const card = page
		.locator('section.bulk-import')
		.filter({ hasText: 'Bulk import from a Strava export' });
	await expect(card).toBeVisible({ timeout: 10_000 });
	await card.locator('input[type="file"]').setInputFiles(archive);
	const result = card.getByTestId('strava-import-result');
	await expect(result).toBeVisible({ timeout: 20_000 });
	return result;
}

const storedRuns = (userId: string) =>
	readRows(
		'runs by user_id',
		getAdminClient()
			.from('runs')
			.select(
				'id, external_id, source, started_at, distance_m, activity_type, track_url, is_public, followers_only, metadata'
			)
			.eq('user_id', userId)
			.order('started_at', { ascending: false })
	);

test.describe('Strava archive import', () => {
	let saga: SagaUser;
	let page: Page;

	test.beforeEach(async ({ browser }) => {
		[saga] = await createSagaUsers(1, { displayNames: ['Archive Importer'] });
		const ctx = await browser.newContext({ storageState: saga.storageStatePath });
		await acceptCookieConsent(ctx);
		page = await ctx.newPage();
	});

	test.afterEach(async () => {
		await page.context().close();
		await deleteSagaUsers([saga]);
	});

	test('runs come in with map, notes and shoe, private, and the result stays until dismissed', async () => {
		const admin = getAdminClient();
		const { data: shoe } = await admin
			.from('gear')
			.insert({ owner_id: saga.id, kind: 'shoe', name: 'Pegasus 39' })
			.select('id')
			.single();
		// A runner whose own runs default to public: Strava's file says nothing
		// about who could see a run, so the import must not follow that default.
		await admin
			.from('user_settings')
			.upsert({ user_id: saga.id, prefs: { privacy_default: 'public' } });

		const mapped = newStravaId();
		const treadmill = newStravaId();
		const archive = await buildStravaArchive(
			[
				{
					id: mapped,
					startedAt: daysAgo(3),
					name: 'Lunch run',
					description: 'Windy',
					gear: 'Pegasus 39',
					file: `activities/${mapped}.tcx`
				},
				{
					id: treadmill,
					startedAt: daysAgo(2),
					name: 'Treadmill',
					file: `activities/${treadmill}.tcx`
				},
				{ id: newStravaId(), startedAt: daysAgo(1), name: 'To work', type: 'Ride' }
			],
			{
				[`activities/${mapped}.tcx`]: stravaTcx(daysAgo(3), { gps: true }),
				[`activities/${treadmill}.tcx`]: stravaTcx(daysAgo(2), { gps: false })
			}
		);

		await page.goto('/settings/integrations');
		const result = await importArchive(page, archive);
		await expect(result).toContainText('2 runs added');
		await expect(result.getByTestId('strava-import-left-out')).toContainText('1 activity left out');
		await expect(result.getByTestId('strava-import-left-out')).toContainText('Rides');
		await expect(result.getByTestId('import-failure-report')).toHaveCount(0);

		const rows = await storedRuns(saga.id);
		expect(rows.map((r) => r.external_id)).toEqual([`strava:${treadmill}`, `strava:${mapped}`]);
		const [indoor, outdoor] = rows;
		expect(outdoor.track_url, 'a TCX with spaces ahead of its declaration keeps its map').toBeTruthy();
		expect(indoor.track_url, 'a treadmill file has no map to give').toBeNull();
		expect((outdoor.metadata as Record<string, unknown>).notes).toBe('Windy');
		for (const r of rows) expect([r.is_public, r.followers_only]).toEqual([false, false]);
		const worn = await readRows(
			'run_gear by run',
			admin.from('run_gear').select('run_id, gear_id').in('run_id', rows.map((r) => r.id))
		);
		expect(worn).toEqual([{ run_id: outdoor.id, gear_id: shoe!.id }]);

		// The result is still there after a look at another page.
		await page.getByRole('link', { name: 'See your runs' }).click();
		await expect(page).toHaveURL(/\/runs/);
		await page.goBack();
		await expect(result).toBeVisible({ timeout: 10_000 });
		await result.getByRole('button', { name: 'Dismiss' }).click();
		await expect(result).toHaveCount(0);
	});

	test('a run the runner deleted is not added again, and the page says where it is', async () => {
		const id = newStravaId();
		const archive = await buildStravaArchive([{ id, startedAt: daysAgo(2), name: 'Deleted since' }], {});
		await page.goto('/settings/integrations');
		await expect(await importArchive(page, archive)).toContainText('1 run added');
		const [run] = await storedRuns(saga.id);
		const client = await getUserClient(saga);
		const { error } = await client.rpc('move_to_trash', { p_kind: 'run', p_id: run.id });
		if (error) throw error;

		await page.reload();
		const again = await importArchive(page, archive);
		await expect(again).toContainText('0 runs added');
		await expect(again.getByTestId('runs-in-trash')).toContainText('1 run was not added, because you deleted it.');
		await expect(again.getByTestId('import-failure-report')).toHaveCount(0);
		expect(await storedRuns(saga.id)).toHaveLength(0);
		await again.getByRole('link', { name: 'Recently deleted' }).click();
		await expect(page.getByTestId('deleted-item')).toContainText('Deleted since');
	});

	test('a treadmill file gives the distance when the csv row has none', async () => {
		const treadmill = newStravaId();
		const archive = await buildStravaArchive(
			[
				{
					id: treadmill,
					startedAt: daysAgo(2),
					name: 'Treadmill',
					file: `activities/${treadmill}.tcx`,
					metres: 0
				}
			],
			{ [`activities/${treadmill}.tcx`]: stravaTcx(daysAgo(2), { gps: false }) }
		);

		await page.goto('/settings/integrations');
		const result = await importArchive(page, archive);
		await expect(result).toContainText('1 run added');

		const [run] = await storedRuns(saga.id);
		expect(run.track_url).toBeNull();
		expect(run.distance_m, 'the furthest Trackpoint distance in the file').toBe(333);
	});

	test('a run whose file cannot be unpacked is kept, and named with its date', async () => {
		const damaged = newStravaId();
		const archive = await buildStravaArchive(
			[
				{
					id: damaged,
					startedAt: new Date('2026-03-10T12:00:00Z'),
					name: 'Damaged canal run',
					file: `activities/${damaged}.tcx.gz`
				}
			],
			{ [`activities/${damaged}.tcx.gz`]: 'not gzip' }
		);

		await page.goto('/settings/integrations');
		const result = await importArchive(page, archive);
		await expect(result).toContainText('1 run added');
		await expect(result.getByTestId('strava-import-unreadable-maps')).toContainText(
			'1 run is here without its map'
		);
		const list = result.getByTestId('strava-import-unreadable-maps-list');
		await expect(list.getByText('Damaged canal run')).toBeHidden();
		await list.getByText('Show these runs').click();
		await expect(list.getByText('Damaged canal run')).toBeVisible();
		await expect(list.getByRole('listitem')).toContainText(/Mar 10, 2026|10 Mar 2026/);
	});

	test('a map Storage says is too large is named apart from the maps to try again', async ({
		mockRoute
	}) => {
		const huge = newStravaId();
		const archive = await buildStravaArchive(
			[{ id: huge, startedAt: daysAgo(3), name: 'Ten years', file: `activities/${huge}.tcx` }],
			{ [`activities/${huge}.tcx`]: stravaTcx(daysAgo(3), { gps: true }) }
		);
		await mockRoute(page, '**/storage/v1/object/runs/**', (route) =>
			route.fulfill({
				status: 400,
				contentType: 'application/json',
				body: JSON.stringify({
					statusCode: '413',
					error: 'Payload too large',
					message: 'The object exceeded the maximum allowed size'
				})
			})
		);

		await page.goto('/settings/integrations');
		for (const added of ['1 run added', '0 runs added']) {
			const result = await importArchive(page, archive);
			await expect(result).toContainText(added);
			await expect(result.getByTestId('strava-import-too-large-maps')).toContainText(
				'1 run is here, but its map is too large'
			);
			await expect(result.getByTestId('strava-import-missing-maps')).toHaveCount(0);
			await page.reload();
		}
		const [run] = await storedRuns(saga.id);
		expect(run.track_url).toBeNull();
	});

	test('a file cut off part-way fails its own activity instead of bringing a short run', async () => {
		const cut = newStravaId();
		const whole = newStravaId();
		const tcx = stravaTcx(daysAgo(3), { gps: true });
		const archive = await buildStravaArchive(
			[
				{ id: cut, startedAt: daysAgo(3), name: 'Cut short', file: `activities/${cut}.tcx` },
				{ id: whole, startedAt: daysAgo(2), name: 'Whole', file: `activities/${whole}.tcx` }
			],
			{
				[`activities/${cut}.tcx`]: tcx.slice(0, tcx.lastIndexOf('<Trackpoint>')),
				[`activities/${whole}.tcx`]: stravaTcx(daysAgo(2), { gps: true })
			}
		);

		await page.goto('/settings/integrations');
		const result = await importArchive(page, archive);
		await expect(result).toContainText('1 run added');
		await expect(result.getByTestId('import-failure-report')).toContainText('File could not be read');
		const rows = await storedRuns(saga.id);
		expect(rows.map((r) => r.external_id)).toEqual([`strava:${whole}`]);
	});

	test('a run already here from the app is left alone', async () => {
		const admin = getAdminClient();
		const startedAt = daysAgo(4);
		const { error } = await admin.from('runs').insert({
			user_id: saga.id,
			started_at: new Date(startedAt.getTime() + 2000).toISOString(),
			distance_m: 5007,
			duration_s: 1500,
			source: 'app'
		});
		expect(error).toBeNull();

		await page.goto('/settings/integrations');
		const result = await importArchive(
			page,
			await buildStravaArchive([
				{ id: newStravaId(), startedAt, name: 'Recorded twice' },
				{ id: newStravaId(), startedAt: daysAgo(5), name: 'Only on Strava' }
			])
		);
		await expect(result).toContainText('1 run added');
		await expect(result).toContainText('1 run was already here');
		expect((await storedRuns(saga.id)).map((r) => r.source)).toEqual(['app', 'strava']);
	});

	test('an export from a German account imports', async () => {
		const runId = newStravaId();
		const startedAt = daysAgo(6);
		await page.goto('/settings/integrations');
		const result = await importArchive(
			page,
			await buildStravaArchive(
				[
					{ id: runId, startedAt, name: 'Morgenlauf', type: 'Lauf', metres: 4970 },
					{ id: newStravaId(), startedAt: daysAgo(7), name: 'Zur Arbeit', type: 'Radfahrt' }
				],
				{},
				'de'
			)
		);
		await expect(result).toContainText('1 run added');
		await expect(result.getByTestId('strava-import-left-out')).toContainText('Rides');
		const run = await readRow(
			'run by external_id',
			getAdminClient()
				.from('runs')
				.select('started_at, distance_m, activity_type')
				.eq('user_id', saga.id)
				.eq('external_id', `strava:${runId}`)
				.single()
		);
		expect(new Date(run.started_at).toISOString()).toBe(startedAt.toISOString());
		expect(run.distance_m).toBe(4970);
		expect(run.activity_type).toBe('run');
	});

	test('an import cut short is finished by choosing the same file again', async () => {
		const first = newStravaId();
		const second = newStravaId();
		const archive = await buildStravaArchive(
			[
				{ id: first, startedAt: daysAgo(9), name: 'First', file: `activities/${first}.tcx` },
				{ id: second, startedAt: daysAgo(8), name: 'Second' }
			],
			{ [`activities/${first}.tcx`]: stravaTcx(daysAgo(9), { gps: true }) }
		);

		// The map upload fails and the second run never lands, which is what a
		// connection that drops, or a tab closed, part-way leaves behind.
		await page.route('**/storage/v1/object/runs/**', (route) => route.abort('failed'));
		let inserts = 0;
		await page.route('**/rest/v1/runs*', async (route) => {
			if (route.request().method() === 'POST' && ++inserts > 1) return route.abort('failed');
			return route.fallback();
		});
		await page.goto('/settings/integrations');
		const cut = await importArchive(page, archive);
		await expect(cut).toContainText('1 run added');
		await expect(cut.getByTestId('strava-import-missing-maps')).toContainText(
			'1 run is here without its map'
		);
		await expect(cut.getByTestId('import-failure-report')).toContainText(/1 activity didn.t import/);

		await page.unroute('**/storage/v1/object/runs/**');
		await page.unroute('**/rest/v1/runs*');
		await page.reload();
		const finished = await importArchive(page, archive);
		await expect(finished).toContainText('1 run added');
		await expect(finished).toContainText('Map added to 1 run that was missing it');
		await expect(finished.getByTestId('strava-import-missing-maps')).toHaveCount(0);

		const rows = await storedRuns(saga.id);
		expect(rows.map((r) => r.external_id)).toEqual([`strava:${second}`, `strava:${first}`]);
		expect(rows[1].track_url).toBeTruthy();
	});
});
