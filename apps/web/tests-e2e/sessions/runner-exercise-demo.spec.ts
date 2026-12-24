import type { Page } from '@playwright/test';
import { expect, test } from '../fixtures/test';

import { getAdminClient } from '../fixtures/local-supabase';
import { USER_A } from '../fixtures/users';

/**
 * The moving figure and how-to text in the session player (issue #1692). The
 * gate's read is stubbed, so the flag is whichever the test says. With it off,
 * or on for a movement no how-to file names, the player has no figure and no
 * box where one would go; with it on for a named movement the figure and its
 * text are there, and reduced motion leaves the figure still.
 */
test.describe('/sessions/[id] - exercise demonstration', () => {
	test.use({ storageState: USER_A.storageStatePath });

	const planIds: string[] = [];
	const json = (body: string) => ({ status: 200, contentType: 'application/json', body });
	const GATE = '**/rest/v1/rpc/exercise_demos_enabled*';

	test.afterEach(async () => {
		const admin = getAdminClient();
		for (const id of planIds.splice(0)) {
			await admin.from('session_plans').delete().eq('id', id);
		}
	});

	async function seedPlan(...movementNames: string[]): Promise<{ id: string; title: string }> {
		const admin = getAdminClient();
		const title = `e2e-demo ${Date.now()}-${Math.random().toString(36).slice(2, 7)}`;
		const { data, error } = await admin
			.from('session_plans')
			.insert({ author_id: USER_A.id, wait_between_steps: true, title })
			.select('id')
			.single();
		if (error) throw error;
		const id = data.id as string;
		planIds.push(id);
		const { error: itemError } = await admin.from('session_plan_items').insert(
			movementNames.map((movement_name, position) => ({
				plan_id: id,
				position,
				movement_name,
				kind: 'hold',
				duration_s: 30
			}))
		);
		if (itemError) throw itemError;
		return { id, title };
	}

	async function openRunner(page: Page, plan: { id: string; title: string }) {
		const gateRead = page.waitForResponse((r) => r.url().includes('/rest/v1/rpc/exercise_demos_enabled'), {
			timeout: 15_000
		});
		await page.goto(`/sessions/${plan.id}`);
		await expect(page.getByRole('heading', { name: plan.title })).toBeVisible({ timeout: 10_000 });
		await page.getByTestId('session-start').click();
		const runner = page.getByTestId('session-runner');
		await expect(runner.getByTestId('session-step-name')).toBeVisible();
		await gateRead;
		return runner;
	}

	test('gate off: the player has no figure and no box for one', async ({ page, mockRoute }) => {
		await mockRoute(page, GATE, (route) => route.fulfill(json('false')));
		const runner = await openRunner(page, await seedPlan('Plank'));
		await expect(runner.getByTestId('session-step-name')).toHaveText('Plank');
		await expect(runner.getByTestId('session-start-step')).toBeVisible();
		await expect(runner.getByTestId('session-demonstration')).toHaveCount(0);
		await expect(runner.getByTestId('exercise-demo')).toHaveCount(0);
	});

	test('gate on, a named movement: the figure and its how-to text', async ({ page, mockRoute }) => {
		await page.emulateMedia({ reducedMotion: 'reduce' });
		await mockRoute(page, GATE, (route) => route.fulfill(json('true')));
		const runner = await openRunner(page, await seedPlan('  plank '));

		const demo = runner.getByTestId('exercise-demo');
		await expect(demo).toBeVisible({ timeout: 10_000 });
		await expect(demo).toHaveAttribute('data-demo', 'plank');
		const figure = demo.getByRole('img');
		await expect(figure).toBeVisible();
		await expect(figure).toHaveAttribute('aria-label', /\S/);

		await expect(demo).toHaveAttribute('data-moving', 'false');
		const stillAt = await figure.getAttribute('data-at');
		await page.evaluate(
			() => new Promise((done) => requestAnimationFrame(() => requestAnimationFrame(done)))
		);
		await expect(figure).toHaveAttribute('data-at', stillAt ?? '');

		const howto = demo.getByTestId('exercise-demo-howto');
		await howto.locator('summary').click();
		for (const heading of ['Set up', 'Steps', 'You should feel', 'Avoid', 'Easier', 'Sides']) {
			await expect(howto.getByText(heading, { exact: true })).toBeVisible();
		}
		await expect(howto.getByRole('listitem').first()).toBeVisible();
		await expect(howto.getByTestId('exercise-demo-unchecked')).toHaveText(
			'Not yet checked by someone qualified'
		);

		await expect(runner.getByTestId('session-start-step')).toBeVisible();
	});

	// The second movement is a named one: its figure appearing proves the
	// library had loaded, so the first step's empty layout was a real no-match.
	test('gate on, a movement no how-to names: the usual layout', async ({ page, mockRoute }) => {
		await mockRoute(page, GATE, (route) => route.fulfill(json('true')));
		const runner = await openRunner(
			page,
			await seedPlan('Plank with a twist nobody wrote up', 'Plank')
		);
		const band = runner.getByTestId('session-execution-band');
		const name = runner.getByTestId('session-step-name');

		await expect(name).toHaveText('Plank with a twist nobody wrote up');
		await expect(runner.getByTestId('session-start-step')).toBeVisible();
		await expect(runner.getByTestId('session-demonstration')).toHaveCount(0);
		await expect(runner.getByTestId('exercise-demo')).toHaveCount(0);

		// A tap within 0.7 s of a step becoming current is ignored, so retry,
		// and never tap once the step has moved.
		await expect(async () => {
			if ((await band.getAttribute('data-step')) !== '0') return;
			await band.getByTestId('session-skip').click({ timeout: 1_000 });
			await expect(band).toHaveAttribute('data-step', '1', { timeout: 400 });
		}).toPass({ timeout: 10_000 });

		await expect(name).toHaveText('Plank');
		await expect(runner.getByTestId('exercise-demo')).toBeVisible({ timeout: 10_000 });
		await expect(runner.getByTestId('exercise-demo')).toHaveAttribute('data-demo', 'plank');
	});
});
