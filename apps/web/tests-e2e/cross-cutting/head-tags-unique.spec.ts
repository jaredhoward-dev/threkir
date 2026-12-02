import { expect, test } from '../fixtures/test';

import { expectHeadTagsUnique } from '../fixtures/head-tags';
import { USER_A } from '../fixtures/users';

/**
 * One canonical, one og:url and one of every other owned head tag per page,
 * on the dev server this lane runs (decisions § 2710).
 *
 * The dev server renders every route on the server, with no session, so an
 * anon-reachable page sits in the root layout's signed-out branch. For a
 * signed-in reader whose session resolved before hydration, the client used to
 * pick the shell branch instead; Svelte renders that branch from scratch and
 * leaves the server's `<svelte:head>` nodes in place, so the page's own mount
 * added a second canonical beside them. The layout now keeps the server's
 * branch while it hydrates and switches once mounted.
 *
 * The built lane (tests-e2e/built/head-tags-unique.spec.ts) covers the
 * production shapes: a prerendered page, a Lambda-SSR share page and a
 * shell-booted page.
 */

test.describe('signed in: an anon-reachable page in the app shell', () => {
	test.use({ storageState: USER_A.storageStatePath });

	test('/clubs/[slug] carries one canonical', async ({ page }) => {
		await page.goto('/clubs/richmond-run-club');
		// Inside the signed-in shell: the server's anonymous render of the same
		// page shows these elements before the client takes over.
		await expect(page.locator('.app-shell main')).toBeVisible();
		await expect(page).toHaveTitle('Richmond Run Club — Threkir');
		await expectHeadTagsUnique(page, ['link[rel="canonical"]']);
	});

	test('/parks/[region]/[park]/[course] carries one canonical', async ({ page }) => {
		await page.goto('/parks/us-va/fixture-state-park/lake-loop');
		await expect(page.locator('.app-shell').getByTestId('park-course-back')).toBeVisible();
		await expectHeadTagsUnique(page, ['link[rel="canonical"]']);
	});
});

test.describe('signed out', () => {
	test.use({ storageState: { cookies: [], origins: [] } });

	test('the prerendered landing page carries one of each', async ({ page }) => {
		await page.goto('/');
		await expect(page.getByRole('heading', { level: 1 }).first()).toBeVisible();
		await expectHeadTagsUnique(page);
	});

	test('a prerendered Learn page carries one of each', async ({ page }) => {
		await page.goto('/learn');
		await expect(page.getByRole('heading', { level: 1 }).first()).toBeVisible();
		await expectHeadTagsUnique(page);
	});

	test('a share page carries one of each', async ({ page }) => {
		await page.goto('/share/club/richmond-run-club');
		await expect(page.getByRole('heading', { level: 1, name: 'Richmond Run Club' })).toBeVisible();
		await expectHeadTagsUnique(page);
	});
});
