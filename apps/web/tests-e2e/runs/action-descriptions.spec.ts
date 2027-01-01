import { expect, test } from '../fixtures/test';

import { readRows } from '../fixtures/db-read';
import { getAdminClient } from '../fixtures/local-supabase';
import { openRunActions, pickRunAction, runAction } from '../fixtures/run-actions';
import { deleteRun, insertRun } from '../fixtures/simulate';
import { USER_A, USER_B } from '../fixtures/users';

/**
 * /runs/[id]: the line under each row of the actions menu is true in the state
 * it is shown in, and under a row that can't be used it says why.
 */

const SHARING = '**/rest/v1/rpc/audience_sharing_enabled*';
const TRACK = Array.from({ length: 12 }, (_, i) => ({ lat: 38.9 + i * 0.001, lng: -77.05, ele: 20 }));

test.describe('/runs/[id] action descriptions', () => {
	test.use({ storageState: USER_A.storageStatePath });

	let runId = '';

	async function plant(isPublic: boolean) {
		runId = await insertRun({
			user_id: USER_A.id,
			distance_m: 1_200,
			duration_s: 400,
			is_public: isPublic,
			track: TRACK,
		});
	}

	test.afterEach(async () => {
		if (runId) await deleteRun(runId);
		runId = '';
	});

	test('a private run with audience sharing on says nobody else can open it', async ({ page, mockRoute }) => {
		await mockRoute(page, SHARING, (r) => r.fulfill({ status: 200, contentType: 'application/json', body: 'true' }));
		await plant(false);
		await page.goto(`/runs/${runId}`);
		const menu = await openRunActions(page);
		await expect(menu.getByTestId('run-audience-btn')).toBeVisible({ timeout: 15_000 });
		await expect(menu.getByTestId('run-share-btn')).toHaveAccessibleDescription('Nobody else can open it. Your coach, if you have one, can still open your runs.');
	});

	test('with audience sharing off, making a run public or private is described as what it will do', async ({
		page,
		mockRoute,
	}) => {
		await mockRoute(page, SHARING, (r) => r.fulfill({ status: 200, contentType: 'application/json', body: 'false' }));
		await plant(false);
		await page.goto(`/runs/${runId}`);
		const share = await runAction(page, 'run-share-btn');
		await expect(share).toHaveAccessibleName('Make public and copy share link');
		await expect(share).toHaveAccessibleDescription('Others will be able to see this run');
		await page.keyboard.press('Escape');

		let release = () => {};
		const held = new Promise<void>((done) => (release = done));
		await mockRoute(page, '**/rest/v1/runs?*', async (r) => {
			if (r.request().method() === 'PATCH') await held;
			await r.fallback();
		});
		await pickRunAction(page, 'run-share-btn');
		await page
			.getByTestId('share-confirm-dialog')
			.getByRole('button', { name: /^Make public/ })
			.click();
		try {
			const busy = await runAction(page, 'run-share-btn');
			await expect(busy).toHaveAttribute('aria-disabled', 'true');
			await expect(busy).toHaveAccessibleDescription('Saving…');
		} finally {
			release();
		}
		await expect(await runAction(page, 'run-make-private')).toHaveAccessibleDescription(
			'Only you, and your coach if you have one, will be able to see this run',
		);
		await expect(await runAction(page, 'run-share-btn')).toHaveAccessibleDescription('A link anyone can open');
	});

	test('Make private and Share image say they are working while they are', async ({ page, mockRoute }) => {
		await plant(true);
		let release = () => {};
		const held = new Promise<void>((done) => (release = done));
		await mockRoute(page, '**/rest/v1/user_settings?*', async (r) => {
			await held;
			await r.fallback();
		});
		await mockRoute(page, '**/rest/v1/runs?*', async (r) => {
			if (r.request().method() === 'PATCH') await held;
			await r.fallback();
		});
		await page.goto(`/runs/${runId}`);
		try {
			await expect(await runAction(page, 'run-share-image')).toHaveAccessibleDescription(
				'A picture of your run\'s stats, with the map if it has one',
			);
			await pickRunAction(page, 'run-share-image');
			const image = await runAction(page, 'run-share-image');
			await expect(image).toHaveAttribute('aria-disabled', 'true');
			await expect(image).toHaveAccessibleDescription('Preparing the image…');

			await (await runAction(page, 'run-make-private')).click();
			await page
				.getByTestId('make-private-confirm-dialog')
				.getByRole('button', { name: 'Make private', exact: true })
				.click();
			for (const id of ['run-make-private', 'run-share-btn'] as const) {
				const row = await runAction(page, id);
				await expect(row).toHaveAttribute('aria-disabled', 'true');
				await expect(row).toHaveAccessibleDescription('Saving…');
			}
		} finally {
			release();
		}
		await expect(page.getByTestId('run-share-image-dialog')).toBeVisible({ timeout: 15_000 });
	});

	test('a track that failed to download is said to be unloaded, not missing', async ({ page, mockRoute }) => {
		await mockRoute(page, /\/storage\/v1\/object\/.*\/runs\/|\/storage\/v1\/object\/runs\//, (r) =>
			r.fulfill({ status: 503, contentType: 'application/json', body: '{"message":"unavailable"}' }),
		);
		await plant(false);
		await page.goto(`/runs/${runId}`);
		const unread = 'Couldn’t load the route line. Check your connection and try again.';
		await expect(page.locator('.map-empty')).toHaveText(new RegExp(unread), { timeout: 15_000 });
		await expect(page.getByText('No GPS track for this run')).toHaveCount(0);
		for (const id of ['run-save-as-route', 'run-download-gpx'] as const) {
			const row = await runAction(page, id);
			await expect(row).toHaveAttribute('aria-disabled', 'true');
			await expect(row).toHaveAccessibleDescription(unread);
		}
	});

	const UNREAD = "Couldn't load who this is shared with.";
	const PICKED = 'Only the people you pick can open it. You can stop sharing with anyone at any time.';

	test('Make private on a run that also names a person says they keep access', async ({ page, mockRoute }) => {
		await mockRoute(page, SHARING, (r) => r.fulfill({ status: 200, contentType: 'application/json', body: 'true' }));
		await plant(true);
		const admin = await getAdminClient();
		const { error } = await admin
			.from('run_shares')
			.insert({ run_id: runId, owner_id: USER_A.id, recipient_id: USER_B.id });
		expect(error).toBeNull();

		await page.goto(`/runs/${runId}`);
		await expect(page.getByTestId('run-visibility-chip')).toBeVisible({ timeout: 15_000 });
		await expect(await runAction(page, 'run-make-private')).toHaveAccessibleDescription(PICKED);
		await page.keyboard.press('Escape');
		await pickRunAction(page, 'run-make-private');
		const dialog = page.getByTestId('make-private-confirm-dialog');
		await expect(dialog).toContainText(PICKED);
		await expect(dialog).not.toContainText('will no longer see this run');
		await dialog.getByRole('button', { name: 'Make private', exact: true }).click();
		await expect(page.getByText('Updated who can see this.')).toBeVisible();
		await expect(page.getByText('Run is now private')).toHaveCount(0);
		await expect(page.getByTestId('run-visibility-chip')).toContainText('Shared');
		const shares = await readRows(
			'the run shares kept',
			admin.from('run_shares').select('recipient_id').eq('run_id', runId),
		);
		expect(shares).toEqual([{ recipient_id: USER_B.id }]);
	});

	test('a share list that could not be read is never described as private', async ({ page, mockRoute }) => {
		await mockRoute(page, SHARING, (r) => r.fulfill({ status: 200, contentType: 'application/json', body: 'true' }));
		await mockRoute(page, '**/rest/v1/run_shares?*', (r) =>
			r.fulfill({ status: 500, contentType: 'application/json', body: '{"message":"down"}' }),
		);
		await plant(false);
		await page.goto(`/runs/${runId}`);
		const chip = page.getByTestId('run-visibility-chip');
		await expect(chip).toContainText('Who can see this', { timeout: 15_000 });
		await expect(chip).not.toContainText('Private');
		for (const id of ['run-share-btn', 'run-audience-btn'] as const) {
			await expect(await runAction(page, id)).toHaveAccessibleDescription(UNREAD);
		}
		await page.keyboard.press('Escape');

		await chip.click();
		const sheet = page.getByTestId('audience-dialog');
		await expect(sheet).toContainText(UNREAD);
		const onlyMe = page.getByTestId('audience-level-private');
		await expect(onlyMe).toHaveAttribute('aria-pressed', 'false');
		await onlyMe.click();
		await expect(page.getByText('Stop sharing with everyone?')).toBeVisible();
	});

	test('a failed check of whether sharing is on is not read as private', async ({ page, mockRoute }) => {
		await mockRoute(page, SHARING, (r) =>
			r.fulfill({ status: 500, contentType: 'application/json', body: '{"message":"down"}' }),
		);
		await plant(false);
		await page.goto(`/runs/${runId}`);
		const chip = page.getByTestId('run-visibility-chip');
		await expect(chip).toContainText('Who can see this', { timeout: 15_000 });
		await expect(chip).not.toContainText('Private');
		await expect(await runAction(page, 'run-share-btn')).toHaveAccessibleDescription(UNREAD);
		await page.keyboard.press('Escape');
		await chip.click();
		await expect(page.getByTestId('audience-dialog')).toBeVisible();
	});

	test('Make private says so when who it is shared with could not be read', async ({ page, mockRoute }) => {
		await mockRoute(page, SHARING, (r) => r.fulfill({ status: 200, contentType: 'application/json', body: 'true' }));
		await mockRoute(page, '**/rest/v1/run_shares?*', (r) =>
			r.fulfill({ status: 500, contentType: 'application/json', body: '{"message":"down"}' }),
		);
		const read = page.waitForResponse((r) => r.url().includes('/rest/v1/run_shares?'));
		await plant(true);
		await page.goto(`/runs/${runId}`);
		await read;
		await expect(await runAction(page, 'run-make-private')).toHaveAccessibleDescription(UNREAD);
		await page.keyboard.press('Escape');
		await pickRunAction(page, 'run-make-private');
		const dialog = page.getByTestId('make-private-confirm-dialog');
		await expect(dialog).toContainText('The public share link and the live spectator page will stop working.');
		await expect(dialog).toContainText(UNREAD);
	});

	test('making a run public without its line does not claim the privacy zones were checked', async ({
		page,
		mockRoute,
	}) => {
		await mockRoute(page, SHARING, (r) => r.fulfill({ status: 200, contentType: 'application/json', body: 'false' }));
		await mockRoute(page, /\/storage\/v1\/object\/.*\/runs\/|\/storage\/v1\/object\/runs\//, (r) =>
			r.fulfill({ status: 503, contentType: 'application/json', body: '{"message":"unavailable"}' }),
		);
		await plant(false);
		await page.goto(`/runs/${runId}`);
		await expect(page.locator('.map-empty')).toBeVisible({ timeout: 15_000 });
		await pickRunAction(page, 'run-share-btn');
		const dialog = page.getByTestId('share-confirm-dialog');
		await expect(dialog).toContainText('Couldn’t load the route line.');
		await expect(dialog).toContainText('Everyone but you sees the map with your privacy zones trimmed off.');
		await expect(dialog).not.toContainText('None of your privacy zones intersect');
	});
});
