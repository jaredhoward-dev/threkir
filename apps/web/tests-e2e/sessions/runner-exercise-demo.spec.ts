import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';

import type { Page } from '@playwright/test';
import { expect, test } from '../fixtures/test';

import { setStorageOnLoad } from '../fixtures/helpers';
import { getAdminClient } from '../fixtures/local-supabase';
import { pressDone } from '../fixtures/session-runner';
import { USER_A } from '../fixtures/users';

const LIBRARY_DIR = resolve(import.meta.dirname, '..', '..', 'src', 'lib', 'exercise_demos');

function libraryFile<T>(...path: string[]): T {
	return JSON.parse(readFileSync(resolve(LIBRARY_DIR, ...path), 'utf8')) as T;
}

const howto = (id: string) =>
	libraryFile<{ title: string; figure_label: string }>('howto', 'en', `${id}.json`);
const stillAt = (id: string) => libraryFile<{ still_at: number }>('movements', `${id}.json`).still_at;

/**
 * The moving figure and how-to text in the session player (issue #1692). The
 * gate's read is stubbed, so the flag is whichever the test says. With it off,
 * or on for a movement no how-to file names, the player has no figure and no
 * box where one would go; with it on for a named movement the figure and its
 * text are there, it moves unless reduced motion is on, and a rest shows the
 * movement it leads to. A read that fails falls back to the last answer the
 * server gave this user in this browser.
 */
test.describe('/sessions/[id] - exercise demonstration', () => {
	test.use({ storageState: USER_A.storageStatePath });

	const planIds: string[] = [];
	const json = (body: string) => ({ status: 200, contentType: 'application/json', body });
	const GATE = '**/rest/v1/rpc/exercise_demos_enabled*';
	const GATE_KEY = `run_app.exercise_demos_gate_v1:${USER_A.id}`;
	const storedGate = (page: Page) => page.evaluate((key) => localStorage.getItem(key), GATE_KEY);
	const twoFrames = (page: Page) =>
		page.evaluate(
			() => new Promise((done) => requestAnimationFrame(() => requestAnimationFrame(done)))
		);

	/**
	 * Every request for the pose and how-to files from here on. The dev server
	 * serves them under their source paths; a built bundle puts them in one
	 * chunk with a hashed name, which is known by a how-to sentence only that
	 * chunk carries.
	 */
	function watchLibrary(page: Page): () => Promise<string[]> {
		const SOURCE = /\/exercise_demos\/(?:library\.|howto\/|movements\/)/;
		const marker = howto('plank').figure_label;
		const seen = new Set<string>();
		const bodies: Promise<void>[] = [];
		page.on('request', (request) => {
			if (SOURCE.test(request.url())) seen.add(request.url());
		});
		page.on('response', (response) => {
			if (response.request().resourceType() !== 'script') return;
			bodies.push(
				response.text().then(
					(text) => {
						if (text.includes(marker)) seen.add(response.url());
					},
					() => {}
				)
			);
		});
		return async () => {
			await Promise.all(bodies);
			return [...seen];
		};
	}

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

	async function openRunner(
		page: Page,
		plan: { id: string; title: string },
		gate: 'answered' | 'failed' = 'answered'
	) {
		const isGate = (r: { url(): string }) => r.url().includes('/rest/v1/rpc/exercise_demos_enabled');
		const gateRead =
			gate === 'answered'
				? page.waitForResponse(isGate, { timeout: 15_000 })
				: page.waitForEvent('requestfailed', { predicate: isGate, timeout: 15_000 });
		await page.goto(`/sessions/${plan.id}`);
		await expect(page.getByRole('heading', { name: plan.title })).toBeVisible({ timeout: 10_000 });
		await page.getByTestId('session-start').click();
		const runner = page.getByTestId('session-runner');
		await expect(runner.getByTestId('session-step-name')).toBeVisible();
		await gateRead;
		return runner;
	}

	// The stored answer is planted as on, and the player takes it away only once
	// it has the server's off in hand, so its going is the sign the gate settled.
	test('gate off: no figure, no how-to and no library download once the gate has settled', async ({
		page,
		mockRoute
	}) => {
		const library = watchLibrary(page);
		await setStorageOnLoad(page, { local: { [GATE_KEY]: '1' } });
		await mockRoute(page, GATE, (route) => route.fulfill(json('false')));
		const runner = await openRunner(page, await seedPlan('Plank'));
		await expect(runner.getByTestId('session-step-name')).toHaveText('Plank');
		await expect(runner.getByTestId('session-start-step')).toBeVisible();

		await expect.poll(() => storedGate(page)).toBeNull();
		await twoFrames(page);

		await expect(runner.getByTestId('session-demonstration')).toHaveCount(0);
		await expect(runner.getByTestId('exercise-demo')).toHaveCount(0);
		await expect(runner.getByTestId('exercise-demo-howto')).toHaveCount(0);
		expect(await library()).toEqual([]);
	});

	test('gate on, motion allowed: the figure moves, and stops when reduced motion turns on', async ({
		page,
		mockRoute
	}) => {
		await page.emulateMedia({ reducedMotion: 'no-preference' });
		const library = watchLibrary(page);
		await mockRoute(page, GATE, (route) => route.fulfill(json('true')));
		const runner = await openRunner(page, await seedPlan('Plank'));

		const demo = runner.getByTestId('exercise-demo');
		const figure = demo.getByTestId('exercise-demo-figure');
		await expect(demo).toHaveAttribute('data-moving', 'true', { timeout: 10_000 });
		const first = await figure.getAttribute('data-at');
		await expect.poll(() => figure.getAttribute('data-at')).not.toBe(first);

		// The watcher the gate-off test trusts does see the library when it loads.
		expect(await library()).not.toEqual([]);

		await page.emulateMedia({ reducedMotion: 'reduce' });
		await expect(demo).toHaveAttribute('data-moving', 'false');
		await expect(figure).toHaveAttribute('data-at', String(stillAt('plank')));
		await twoFrames(page);
		await expect(figure).toHaveAttribute('data-at', String(stillAt('plank')));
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
		const restingAt = await figure.getAttribute('data-at');
		await twoFrames(page);
		await expect(figure).toHaveAttribute('data-at', restingAt ?? '');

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

	// Only the flag read is cut off; the library still comes from the server.
	test('a failed gate read falls back to the last on the server gave this user', async ({
		page,
		mockRoute
	}) => {
		await page.emulateMedia({ reducedMotion: 'reduce' });
		const plan = await seedPlan('Plank');

		await mockRoute(page, GATE, (route) => route.fulfill(json('true')));
		const online = await openRunner(page, plan);
		await expect(online.getByTestId('exercise-demo')).toBeVisible({ timeout: 10_000 });
		expect(await storedGate(page)).toBe('1');

		await mockRoute(page, GATE, (route) => route.abort());
		const cutOff = await openRunner(page, plan, 'failed');
		await expect(cutOff.getByTestId('exercise-demo')).toBeVisible();
		await expect(cutOff.getByTestId('exercise-demo')).toHaveAttribute('data-demo', 'plank');
		expect(await storedGate(page)).toBe('1');
	});

	test('a rest shows the figure of the movement it leads to', async ({ page, mockRoute }) => {
		await page.emulateMedia({ reducedMotion: 'reduce' });
		await mockRoute(page, GATE, (route) => route.fulfill(json('true')));

		const admin = getAdminClient();
		const title = `e2e-demo-rest ${Date.now()}-${Math.random().toString(36).slice(2, 7)}`;
		const { data: planRow, error } = await admin
			.from('session_plans')
			.insert({ author_id: USER_A.id, wait_between_steps: false, title })
			.select('id')
			.single();
		if (error) throw error;
		const id = planRow.id as string;
		planIds.push(id);
		const { data: blockRow, error: blockError } = await admin
			.from('session_plan_blocks')
			.insert({ plan_id: id, position: 0, name: 'Circuit', rounds: 1, rest_between_s: 30 })
			.select('id')
			.single();
		if (blockError) throw blockError;
		const { error: itemsError } = await admin.from('session_plan_items').insert(
			['Squat', 'Push-up'].map((movement_name, position) => ({
				plan_id: id,
				block_id: blockRow.id as string,
				position,
				movement_name,
				kind: 'reps',
				reps: 10,
				per_side: false
			}))
		);
		if (itemsError) throw itemsError;

		const runner = await openRunner(page, { id, title });
		const band = runner.getByTestId('session-execution-band');
		const name = band.getByTestId('session-step-name');
		const demo = runner.getByTestId('exercise-demo');
		const figure = demo.getByTestId('exercise-demo-figure');

		await expect(name).toHaveText('Squat');
		await expect(demo).toHaveAttribute('data-demo', 'squat', { timeout: 10_000 });
		await expect(figure).toHaveAttribute('aria-label', howto('squat').figure_label);
		await pressDone(runner);

		await expect(name).toHaveText('Rest');
		await expect(band.getByText('Then Push-up', { exact: true })).toBeVisible();
		await expect(demo).toHaveAttribute('data-demo', 'push-up');
		await expect(figure).toHaveAttribute('aria-label', howto('push-up').figure_label);
		await expect(demo.getByTestId('exercise-demo-howto')).toContainText(howto('push-up').title);
		await pressDone(runner);

		await expect(name).toHaveText('Push-up');
		await expect(demo).toHaveAttribute('data-demo', 'push-up');
	});

	async function openPlan(page: Page, plan: { id: string; title: string }) {
		const gateRead = page.waitForResponse(
			(r) => r.url().includes('/rest/v1/rpc/exercise_demos_enabled'),
			{ timeout: 15_000 }
		);
		await page.goto(`/sessions/${plan.id}`);
		await expect(page.getByRole('heading', { name: plan.title })).toBeVisible({ timeout: 10_000 });
		await gateRead;
	}

	test('the plan page, gate on: a named movement opens its figure and text, and no other does', async ({
		page,
		mockRoute
	}) => {
		await page.emulateMedia({ reducedMotion: 'reduce' });
		await mockRoute(page, GATE, (route) => route.fulfill(json('true')));
		await openPlan(page, await seedPlan('Plank', 'Plank with a twist nobody wrote up'));

		const link = page.getByTestId('exercise-demo-link');
		await expect(link).toHaveCount(1, { timeout: 10_000 });
		await expect(link).toHaveAccessibleName(`How to do it: ${howto('plank').title}`);
		await expect(page.getByTestId('exercise-demo')).toHaveCount(0);

		await link.click();
		const dialog = page.getByTestId('exercise-demo-dialog');
		await expect(dialog).toBeVisible();
		const demo = dialog.getByTestId('exercise-demo');
		await expect(demo).toHaveAttribute('data-demo', 'plank');
		await expect(demo).toHaveAttribute('data-moving', 'false');
		await expect(demo.getByRole('img')).toHaveAttribute('aria-label', howto('plank').figure_label);
		await expect(demo.getByText('Set up', { exact: true })).toBeVisible();
		await expect(demo.getByTestId('exercise-demo-unchecked')).toBeVisible();

		await page.keyboard.press('Escape');
		await expect(dialog).toHaveCount(0);
		await expect(page.getByTestId('exercise-demo')).toHaveCount(0);
		await expect(link).toBeVisible();
	});

	test('the plan page, gate off: no way to a how-to and no library download', async ({
		page,
		mockRoute
	}) => {
		const library = watchLibrary(page);
		await setStorageOnLoad(page, { local: { [GATE_KEY]: '1' } });
		await mockRoute(page, GATE, (route) => route.fulfill(json('false')));
		await openPlan(page, await seedPlan('Plank'));

		await expect.poll(() => storedGate(page)).toBeNull();
		await twoFrames(page);

		await expect(page.getByTestId('exercise-demo-link')).toHaveCount(0);
		await expect(page.getByTestId('exercise-demo')).toHaveCount(0);
		expect(await library()).toEqual([]);
	});
});
