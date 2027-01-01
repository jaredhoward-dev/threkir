import { expect, test } from '../fixtures/test';

import { openRunActions, pickRunAction, runAction } from '../fixtures/run-actions';
import { deleteRun, insertRun } from '../fixtures/simulate';
import { USER_A } from '../fixtures/users';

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
		await expect(menu.getByTestId('run-share-btn')).toHaveAccessibleDescription('Nobody else can open it.');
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
			'Only you will be able to see this run',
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
				'A picture of the map and its stats',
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
});
