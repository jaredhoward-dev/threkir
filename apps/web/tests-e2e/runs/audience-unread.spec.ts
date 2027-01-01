import { expect, test } from '../fixtures/test';

import { getAdminClient } from '../fixtures/local-supabase';
import { openRunActions, pickRunAction } from '../fixtures/run-actions';
import { deleteRun, insertRun } from '../fixtures/simulate';
import { USER_A } from '../fixtures/users';

/**
 * /runs/[id]: a run that is not public may be shared with followers or named
 * people, so until that is read it is not called Private and making it public
 * is not offered.
 */
test.describe('/runs/[id] audience', () => {
	test.use({ storageState: USER_A.storageStatePath });

	let runId = '';

	test.beforeEach(async () => {
		runId = await insertRun({
			user_id: USER_A.id,
			started_at: '2026-05-02T11:00:00Z',
			duration_s: 1800,
			distance_m: 5000,
			is_public: false,
			metadata: { activity_type: 'run', title: 'e2e audience' },
		});
	});

	test.afterEach(async () => {
		await deleteRun(runId);
	});

	test('a run is not called Private before its audience is read', async ({ page, mockRoute }) => {
		let release = () => {};
		const held = new Promise<void>((resolve) => (release = resolve));
		await mockRoute(page, '**/rest/v1/rpc/audience_sharing_enabled*', async (r) => {
			await held;
			await r.fulfill({ status: 200, contentType: 'application/json', body: 'false' });
		});
		await page.goto(`/runs/${runId}`);
		const chip = page.getByTestId('run-visibility-chip');
		await expect(chip).toHaveAccessibleName('Who can see this, Loading…');
		await expect(chip).toHaveAttribute('aria-disabled', 'true');
		const menu = await openRunActions(page);
		for (const row of ['run-share-btn', 'run-audience-btn']) {
			await expect(menu.getByTestId(row)).toHaveAccessibleDescription('Loading…');
			await expect(menu.getByTestId(row)).toHaveAttribute('aria-disabled', 'true');
		}
		release();
		await expect(chip).toContainText('Private');
		await expect(chip).not.toHaveAttribute('aria-disabled', 'true');
		await expect(menu.getByTestId('run-audience-btn')).toHaveCount(0);
		await expect(menu.getByTestId('run-share-btn')).not.toHaveAttribute('aria-disabled', 'true');
	});

	test('Make private promises nothing before the named people are read', async ({ page, mockRoute }) => {
		const { error } = await getAdminClient().from('runs').update({ is_public: true }).eq('id', runId);
		expect(error).toBeNull();
		let release = () => {};
		const held = new Promise<void>((resolve) => (release = resolve));
		await mockRoute(page, '**/rest/v1/rpc/audience_sharing_enabled*', async (r) => {
			await held;
			await r.fulfill({ status: 200, contentType: 'application/json', body: 'false' });
		});
		await page.goto(`/runs/${runId}`);
		const chip = page.getByTestId('run-visibility-chip');
		await expect(chip).toHaveAccessibleName('Public, Loading…');
		await expect(chip).toHaveAttribute('aria-disabled', 'true');
		const item = (await openRunActions(page)).getByTestId('run-make-private');
		await expect(item).toHaveAccessibleDescription('Loading…');
		await expect(item).toHaveAttribute('aria-disabled', 'true');
		release();
		await expect(item).toHaveAccessibleDescription(/^Only you/);
		await expect(item).not.toHaveAttribute('aria-disabled', 'true');
	});

	test('Copy share link copies after the chip made the run public', async ({ page, context, mockRoute }) => {
		await context.grantPermissions(['clipboard-read', 'clipboard-write']);
		await mockRoute(page, '**/rest/v1/rpc/audience_sharing_enabled*', (r) =>
			r.fulfill({ status: 200, contentType: 'application/json', body: 'false' }),
		);
		await page.goto(`/runs/${runId}`);
		const chip = page.getByTestId('run-visibility-chip');
		await expect(chip).toContainText('Private');
		await chip.click();
		await page.getByRole('dialog').getByRole('button', { name: 'Make public', exact: true }).click();
		await expect(chip).toContainText('Public');
		await page.evaluate(() => navigator.clipboard.writeText('before'));
		await pickRunAction(page, 'run-share-btn');
		await expect.poll(() => page.evaluate(() => navigator.clipboard.readText())).toContain(`/share/run/${runId}`);
	});
});
