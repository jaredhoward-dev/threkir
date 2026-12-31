import { expect, test } from '../fixtures/test';

import { USER_A } from '../fixtures/users';
import { chooseRunsList, chooseEverything, openOtherFormats } from '../fixtures/download-my-data';

/**
 * /settings/account/data — Download my data, and its Other formats.
 *
 * Two client-side download paths live on this page: "Export All Runs
 * (CSV)" and "Export All Runs (JSON)". Both fetch the user's runs
 * via supabase-js (no Edge Function), serialise them in the browser,
 * and trigger an `<a download>` click via the data-layer helper
 * `downloadFile`. This pins both:
 *   - the click ends up as a real download event from Playwright's
 *     perspective (`page.waitForEvent('download')` resolves)
 *   - the saved file's filename matches the contract documented in
 *     handleExportCsv / handleExportJson (`threkir-runs-<date>.csv` and
 *     `.json`)
 *   - the body actually contains the seeded runs, not just an empty
 *     header line
 */

test.describe('/settings/account/data — data export', () => {
	test.use({ storageState: USER_A.storageStatePath });

	test('Your data lists Import runs, where restoring lives, Download my data, and what apps asked for or deleted', async ({
		page
	}) => {
		await page.goto('/settings/account');
		// The last two follow their own reads, so wait for each before counting.
		await expect(page.getByTestId('your-data-waiting')).toBeVisible();
		await expect(page.getByTestId('your-data-deleted')).toBeVisible();
		await expect(page.getByTestId('your-data').getByRole('link')).toHaveCount(4);
		await expect(page.getByTestId('your-data-import')).toContainText('Import runs');
		await expect(page.getByTestId('your-data-import')).toHaveAttribute('href', '/settings/integrations');

		await page.getByTestId('your-data-download').click();
		await expect(page).toHaveURL(/\/settings\/account\/data$/);
		await expect(page.getByTestId('download-everything')).toBeChecked();
		await expect(page.getByTestId('download-my-data-button')).toHaveClass(/btn-primary/);
		await expect(page.getByTestId('export-job-state')).toHaveCount(0);

		await page.goto('/settings/integrations');
		await expect(page.locator('input[type="file"][accept=".zip"]')).toBeAttached();
	});

	test('Export All Runs (CSV) downloads a dated CSV with seed rows', async ({
		page
	}) => {
		await page.goto('/settings/account/data');

		const downloadPromise = page.waitForEvent('download');
		await chooseRunsList(page);
		const download = await downloadPromise;
		expect(download.suggestedFilename()).toMatch(/^threkir-runs-\d{4}-\d{2}-\d{2}\.csv$/);

		// Read the body and check the header + at least one data row.
		const stream = await download.createReadStream();
		const chunks: Buffer[] = [];
		for await (const chunk of stream) {
			chunks.push(Buffer.from(chunk));
		}
		const body = Buffer.concat(chunks).toString('utf-8');
		expect(body.split('\n')[0]).toBe(
			'\uFEFFdate,distance_m,duration_s,pace_s_per_km,source,activity_type,' +
				'title,elevation_gain_m,avg_bpm,run_id,external_id,' +
				'local_date,local_time,distance,unit,time,pace'
		);
		// Runner has 12+ seeded runs → at least one body row.
		expect(body.split('\n').length).toBeGreaterThan(1);
	});

	test('Backup ZIP contains runs.json + manifest.json + profile.json (interior shape)', async ({
		page
	}) => {
		// The magic-bytes test below pins the wrapper. This pins the
		// CONTENT — every entry the backup needs to be re-importable
		// must be inside. createBackup writes:
		//   - manifest.json (versioning)
		//   - profile.json
		//   - runs.json (one row per run, no track inline)
		//   - tracks/<run_id>.json.gz (per-run gzipped tracks)
		//   - routes.json
		// A regression that dropped any of these would silently break
		// restore on another device; magic-bytes alone wouldn't catch
		// it.
		const JSZip = (await import('jszip')).default;

		await page.goto('/settings/account/data');
		const downloadPromise = page.waitForEvent('download');
		await openOtherFormats(page);
		await page.getByRole('button', { name: /Download full backup/ }).click();
		const download = await downloadPromise;

		const stream = await download.createReadStream();
		const chunks: Buffer[] = [];
		for await (const chunk of stream) {
			chunks.push(Buffer.from(chunk));
		}
		const zip = await JSZip.loadAsync(Buffer.concat(chunks));

		// Required top-level entries.
		expect(zip.file('manifest.json'), 'manifest.json must exist')
			.not.toBeNull();
		expect(zip.file('profile.json'), 'profile.json must exist')
			.not.toBeNull();
		expect(zip.file('runs.json'), 'runs.json must exist').not.toBeNull();
		expect(zip.file('routes.json'), 'routes.json must exist').not.toBeNull();

		// runs.json must parse + carry the seeded rows.
		const runsTxt = await zip.file('runs.json')!.async('string');
		const runs = JSON.parse(runsTxt) as Array<Record<string, unknown>>;
		expect(Array.isArray(runs)).toBe(true);
		expect(runs.length).toBeGreaterThan(0);

		// Manifest carries a version key so future restore paths can
		// version-gate.
		const manifestTxt = await zip.file('manifest.json')!.async('string');
		const manifest = JSON.parse(manifestTxt) as Record<string, unknown>;
		expect(manifest).toHaveProperty('version');
	});

	test('Download full backup → emits a non-empty .zip with the timestamped filename', async ({
		page
	}) => {
		// "Download full backup" sits under Other formats. Clicking it calls createBackup() which builds a zip
		// (runs.json + per-run track json.gz files + routes/profile/
		// settings) entirely client-side. Pin the file shape: filename
		// matches `threkir-full-backup-<date>.zip` and the body has the ZIP
		// magic bytes (PK\x03\x04 == 0x504b0304). A regression that
		// returned an empty Blob or a non-ZIP buffer would fail here.
		await page.goto('/settings/account/data');

		const downloadPromise = page.waitForEvent('download');
		await openOtherFormats(page);
		await page.getByRole('button', { name: /Download full backup/ }).click();
		const download = await downloadPromise;
		expect(download.suggestedFilename()).toMatch(/^threkir-full-backup-\d{4}-\d{2}-\d{2}\.zip$/);

		const stream = await download.createReadStream();
		const chunks: Buffer[] = [];
		for await (const chunk of stream) {
			chunks.push(Buffer.from(chunk));
		}
		const body = Buffer.concat(chunks);
		// ZIP local file header = "PK\x03\x04".
		expect(body.length).toBeGreaterThan(64);
		expect(body.subarray(0, 4)).toEqual(Buffer.from([0x50, 0x4b, 0x03, 0x04]));
	});

	test('Export All Runs (JSON) downloads a threkir-runs-<day>.json with seed rows + no user_id leak', async ({
		page
	}) => {
		await page.goto('/settings/account/data');

		const downloadPromise = page.waitForEvent('download');
		await openOtherFormats(page);
		await page.getByRole('button', { name: /Export All Runs \(JSON\)/ }).click();
		const download = await downloadPromise;
		expect(download.suggestedFilename()).toMatch(/^threkir-runs-\d{4}-\d{2}-\d{2}\.json$/);

		const stream = await download.createReadStream();
		const chunks: Buffer[] = [];
		for await (const chunk of stream) {
			chunks.push(Buffer.from(chunk));
		}
		const body = Buffer.concat(chunks).toString('utf-8');
		const rows = JSON.parse(body) as Array<Record<string, unknown>>;
		expect(rows.length).toBeGreaterThan(0);

		// Contract: every row carries the run-row columns (id, source,
		// distance_m, duration_s, started_at, ...) and NONE carries
		// user_id (handleExportJson strips it so the file is
		// re-homeable).
		for (const r of rows) {
			expect(r).toHaveProperty('id');
			expect(r).toHaveProperty('distance_m');
			expect(r).toHaveProperty('duration_s');
			expect(r).toHaveProperty('source');
			expect(r).not.toHaveProperty('user_id');
		}
	});

	test('Cloud export (GPX zip) calls the server endpoint and opens the signed URL', async ({
		page,
		context,
		mockRoute
	}) => {
		// PUBLIC_EXPORT_HUB_URL is unset in the dev `.env`, so the
		// button takes the fallback path: `supabase.functions.invoke
		// ('export-data', ...)`. supabase-js targets that EF at
		// `${PUBLIC_SUPABASE_URL}/functions/v1/export-data`, which the
		// dev stack actually has running. We don't want to exercise
		// the real EF (it touches Storage + the rate-limit RPC and
		// produces a real signed URL we'd then download), so route-
		// intercept the call and fulfil with a fake-but-correctly-shaped
		// response. That pins both the wire shape AND the UI's
		// behaviour after success.
		const fakeSignedUrl =
			'https://signed.example/runs/exports/abc?token=fake';
		await mockRoute(page, '**/functions/v1/export-data', (route) =>
			route.fulfill({
				status: 200,
				contentType: 'application/json',
				body: JSON.stringify({
					url: fakeSignedUrl,
					expires_in: 600,
					count: 12,
					format: 'gpx'
				})
			})
		);
		// Fulfil the popup navigation with a tiny 200 so we can read
		// the URL after the navigation completes (signed.example
		// doesn't resolve, which would leave the popup on
		// chrome-error://chromewebdata/ and lose the requested URL).
		await context.route('**/runs/exports/**', (route) =>
			route.fulfill({
				status: 200,
				contentType: 'text/plain',
				body: 'fake-export'
			})
		);

		await page.goto('/settings/account/data');

		const popupPromise = context.waitForEvent('page');
		await openOtherFormats(page);
		await page.getByRole('button', { name: /Cloud export \(GPX zip\)/ }).click();
		const popup = await popupPromise;
		await popup.waitForLoadState('domcontentloaded');
		expect(popup.url()).toBe(fakeSignedUrl);
		// Success toast must mention the seeded run count from the
		// mocked response.
		await expect(page.getByText(/Export ready \(12 runs\)/)).toBeVisible({
			timeout: 5_000
		});
	});

	test('A list of my runs that fails stays on the page with Try again, and a retry that works clears it', async ({
		page,
		mockRoute
	}) => {
		// `fetchRuns` returns [] on a read failure, so the CSV path used to
		// hand the user a header-only CSV and no error at all. The failure
		// then showed only as a toast, gone in seconds, while a failed
		// Everything kept a card: both now use that card.
		let failing = true;
		await mockRoute(page, '**/rest/v1/runs*', async (route) => {
			if (failing && route.request().method() === 'GET') {
				await route.fulfill({
					status: 500,
					contentType: 'application/json',
					body: JSON.stringify({ message: 'simulated runs read failure' })
				});
				return;
			}
			await route.fallback();
		});

		await page.goto('/settings/account/data');
		await expect(page.getByTestId('export-job-state')).toHaveCount(0);
		// The live region is on the page before it has anything to say, so the
		// failed card is a change inside it and is announced (decisions § 736).
		const live = page.getByTestId('download-live');
		await expect(live).toHaveAttribute('aria-live', 'polite');
		await expect(live).toBeEmpty();

		let downloads = 0;
		page.on('download', () => {
			downloads += 1;
		});
		await chooseRunsList(page);

		const state = page.getByTestId('export-job-state');
		await expect(state).toHaveAttribute('data-state', 'failed', { timeout: 5_000 });
		await expect(live.getByTestId('export-job-state')).toHaveCount(1);
		await expect(page.getByTestId('export-job-failed')).toContainText(/Export failed:/);
		await expect(page.getByTestId('export-job-retry')).toHaveClass(/btn-primary/);
		await expect(page.getByTestId('download-my-data-button')).toHaveClass(/btn-outline/);
		await expect(page.getByTestId('download-my-data-button')).toHaveText(/Download/);
		// The card is the one announcement: no toast repeats it.
		await expect(page.locator('.toast-error')).toHaveCount(0);
		expect(downloads).toBe(0);

		// Still failing: Try again brings the same card back, with the focus.
		await page.getByTestId('export-job-retry').click();
		await expect(state).toHaveAttribute('data-state', 'failed', { timeout: 5_000 });
		await expect(page.getByTestId('export-job-retry')).toBeFocused();
		expect(downloads).toBe(0);

		failing = false;
		const downloadPromise = page.waitForEvent('download');
		await page.getByTestId('export-job-retry').click();
		const download = await downloadPromise;
		expect(download.suggestedFilename()).toMatch(/^threkir-runs-\d{4}-\d{2}-\d{2}\.csv$/);
		await expect(state).toHaveCount(0);
		await expect(page.getByTestId('download-my-data-button')).toBeFocused();
		await expect(page.getByTestId('download-my-data-button')).toHaveClass(/btn-primary/);
	});

	test('A failed list of my runs is cleared by asking for Everything', async ({
		page,
		context,
		mockRoute
	}) => {
		await mockRoute(page, '**/rest/v1/runs*', async (route) => {
			if (route.request().method() === 'GET') {
				await route.fulfill({
					status: 500,
					contentType: 'application/json',
					body: JSON.stringify({ message: 'simulated runs read failure' })
				});
				return;
			}
			await route.fallback();
		});
		const fakeSignedUrl = 'https://signed.example/runs/exports/after-list-failure?token=fake';
		await mockRoute(page, '**/functions/v1/export-data', (route) =>
			route.fulfill({
				status: 200,
				contentType: 'application/json',
				body: JSON.stringify({ url: fakeSignedUrl, expires_in: 600, count: 12, format: 'backup' })
			})
		);
		await context.route('**/runs/exports/**', (route) =>
			route.fulfill({ status: 200, contentType: 'text/plain', body: 'fake-archive' })
		);

		await page.goto('/settings/account/data');
		await chooseRunsList(page);
		await expect(page.getByTestId('export-job-state')).toHaveAttribute('data-state', 'failed', {
			timeout: 5_000
		});

		const popupPromise = context.waitForEvent('page');
		await chooseEverything(page);
		await popupPromise;
		await expect(page.getByTestId('export-job-state')).toHaveCount(0);
	});

	test('Cloud export (GPX zip) surfaces a server-side failure that stays with Try again', async ({
		page
	}) => {
		// A 500 from the EF must surface as a readable failure that
		// stays on the page with Try again (decisions § 3099), otherwise
		// a user staring at a stuck "Building zip…" button has no idea
		// why nothing happens.
		await page.route('**/functions/v1/export-data', (route) =>
			route.fulfill({
				status: 500,
				contentType: 'application/json',
				body: JSON.stringify({ error: 'fetch_failed' })
			})
		);

		await page.goto('/settings/account/data');
		await openOtherFormats(page);
		await page.getByRole('button', { name: /Cloud export \(GPX zip\)/ }).click();
		await expect(page.getByTestId('export-job-state')).toHaveAttribute('data-state', 'failed', {
			timeout: 5_000
		});
		await expect(page.getByTestId('export-job-failed')).toContainText(/Export failed:/);
		await expect(page.getByTestId('export-job-retry')).toBeVisible();
		// The card is the one announcement: no toast repeats it.
		await expect(page.locator('.toast-error')).toHaveCount(0);
	});

	test('Full account archive posts {format:"backup"} and opens the signed URL', async ({
		page,
		context,
		mockRoute
	}) => {
		// The comprehensive GDPR Art. 20 export. Unlike the runs-only
		// CSV / JSON / GPX buttons, this is the server-built
		// `run-app-backup` zip covering every personal-data table —
		// the same `{format:'backup'}` contract the mobile
		// `backup_server_client.dart` uses. Pin that the button
		// actually requests `backup` (not `gpx`), and that a success
		// response opens the signed URL + toasts the count.
		const fakeSignedUrl =
			'https://signed.example/runs/exports/full-archive?token=fake';
		let requestedFormat: string | null = null;
		await mockRoute(page, '**/functions/v1/export-data', (route) => {
			requestedFormat =
				(route.request().postDataJSON() as { format?: string })?.format ??
				null;
			return route.fulfill({
				status: 200,
				contentType: 'application/json',
				body: JSON.stringify({
					url: fakeSignedUrl,
					expires_in: 600,
					count: 12,
					format: 'backup'
				})
			});
		});
		await context.route('**/runs/exports/**', (route) =>
			route.fulfill({
				status: 200,
				contentType: 'text/plain',
				body: 'fake-archive'
			})
		);

		await page.goto('/settings/account/data');

		const popupPromise = context.waitForEvent('page');
		await chooseEverything(page);
		const popup = await popupPromise;
		await popup.waitForLoadState('domcontentloaded');

		expect(requestedFormat).toBe('backup');
		expect(popup.url()).toBe(fakeSignedUrl);
		await expect(page.getByText(/Export ready \(12 runs\)/)).toBeVisible({
			timeout: 5_000
		});
	});

	test('Full account archive surfaces a server-side failure that stays with Try again', async ({
		page
	}) => {
		// Fail-closed: a 500 must not leave the button stuck on
		// "Building zip…" with no explanation.
		await page.route('**/functions/v1/export-data', (route) =>
			route.fulfill({
				status: 500,
				contentType: 'application/json',
				body: JSON.stringify({ error: 'fetch_failed' })
			})
		);

		await page.goto('/settings/account/data');
		await chooseEverything(page);
		await expect(page.getByTestId('export-job-state')).toHaveAttribute('data-state', 'failed', {
			timeout: 5_000
		});
		await expect(page.getByTestId('export-job-failed')).toContainText(/Export failed:/);
		await expect(page.getByTestId('export-job-retry')).toBeVisible();
		// The card is the one announcement: no toast repeats it.
		await expect(page.locator('.toast-error')).toHaveCount(0);
	});

	test('a truncated cloud export says so instead of "Export ready"', async ({
		page,
		context,
		mockRoute
	}) => {
		// The endpoint pages the runs and reports `complete: false` when
		// the archive is short of the account (the 5000-run ceiling, or a
		// page that failed to read). Before this, both clients said only
		// "Export ready" and the shortfall was visible nowhere but inside
		// manifest.json — a runner had no way to know their Art. 20
		// archive was missing half their history.
		const fakeSignedUrl = 'https://signed.example/runs/exports/short?token=fake';
		await mockRoute(page, '**/functions/v1/export-data', (route) =>
			route.fulfill({
				status: 200,
				contentType: 'application/json',
				body: JSON.stringify({
					url: fakeSignedUrl,
					expires_in: 600,
					count: 5000,
					total: 7412,
					complete: false,
					format: 'gpx'
				})
			})
		);
		await context.route('**/runs/exports/**', (route) =>
			route.fulfill({
				status: 200,
				contentType: 'text/plain',
				body: 'fake-export'
			})
		);

		await page.goto('/settings/account/data');
		const popupPromise = context.waitForEvent('page');
		await openOtherFormats(page);
		await page.getByRole('button', { name: /Cloud export \(GPX zip\)/ }).click();
		const popup = await popupPromise;
		await popup.waitForLoadState('domcontentloaded');

		await expect(
			page.getByText(/Export ready, but partial — 5000 runs of 7412/)
		).toBeVisible({ timeout: 5_000 });
		// And the unqualified success wording must NOT appear.
		await expect(page.getByText(/^Export ready \(/)).toHaveCount(0);

		// The toast expires; the notice on the page does not.
		const notice = page.getByTestId('export-shortfall');
		await expect(notice).toBeVisible();
		await expect(notice).toContainText('5000');
		await expect(notice).toContainText('7412');
		await expect(notice).toContainText('manifest.json');
	});

	test('a truncated full account archive surfaces the same notice', async ({
		page,
		context,
		mockRoute
	}) => {
		const fakeSignedUrl =
			'https://signed.example/runs/exports/short-archive?token=fake';
		await mockRoute(page, '**/functions/v1/export-data', (route) =>
			route.fulfill({
				status: 200,
				contentType: 'application/json',
				body: JSON.stringify({
					url: fakeSignedUrl,
					expires_in: 600,
					count: 5000,
					total: 6001,
					complete: false,
					format: 'backup'
				})
			})
		);
		await context.route('**/runs/exports/**', (route) =>
			route.fulfill({
				status: 200,
				contentType: 'text/plain',
				body: 'fake-archive'
			})
		);

		await page.goto('/settings/account/data');
		const popupPromise = context.waitForEvent('page');
		await chooseEverything(page);
		const popup = await popupPromise;
		await popup.waitForLoadState('domcontentloaded');

		const notice = page.getByTestId('export-shortfall');
		await expect(notice).toBeVisible({ timeout: 5_000 });
		await expect(notice).toContainText('6001');
	});

	test('a complete export leaves no shortfall notice on the page', async ({
		page,
		context,
		mockRoute
	}) => {
		// The other half of the honesty contract: a whole archive must
		// not be labelled partial, so `complete: true` renders nothing.
		const fakeSignedUrl = 'https://signed.example/runs/exports/whole?token=fake';
		await mockRoute(page, '**/functions/v1/export-data', (route) =>
			route.fulfill({
				status: 200,
				contentType: 'application/json',
				body: JSON.stringify({
					url: fakeSignedUrl,
					expires_in: 600,
					count: 12,
					total: 12,
					complete: true,
					format: 'gpx'
				})
			})
		);
		await context.route('**/runs/exports/**', (route) =>
			route.fulfill({
				status: 200,
				contentType: 'text/plain',
				body: 'fake-export'
			})
		);

		await page.goto('/settings/account/data');
		const popupPromise = context.waitForEvent('page');
		await openOtherFormats(page);
		await page.getByRole('button', { name: /Cloud export \(GPX zip\)/ }).click();
		const popup = await popupPromise;
		await popup.waitForLoadState('domcontentloaded');

		await expect(page.getByText(/Export ready \(12 runs\)/)).toBeVisible({
			timeout: 5_000
		});
		await expect(page.getByTestId('export-shortfall')).toHaveCount(0);
	});
});
