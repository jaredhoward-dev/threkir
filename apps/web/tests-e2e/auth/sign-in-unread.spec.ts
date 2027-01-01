import { expireSignIn } from '../fixtures/expired-sign-in';
import { expect, test } from '../fixtures/test';
import { USER_A } from '../fixtures/users';

/**
 * A page opened while the stored sign-in has expired and cannot be refreshed
 * (decisions § 3506), one opened inside a running app (§ 3527), and one a visitor
 * may open (§ 3535). The runner is still signed in, so the page waits with a
 * Retry; only a refused refresh goes to /login.
 *
 * Every token request is answered here. None reaches the server, so the shared
 * user's refresh token is never rotated.
 */

test.describe('a sign-in that cannot be refreshed', () => {
	test.use({ storageState: USER_A.storageStatePath });
	// supabase-js retries an unreachable server for up to 30 s before giving up.
	test.setTimeout(120_000);

	test('holds the page with a Retry, which brings it back', async ({ page, context, mockRoute }) => {
		const signIn = await expireSignIn(context);
		let reachable = false;
		await mockRoute(page, '**/auth/v1/token**', (route) =>
			reachable
				? route.fulfill({ status: 200, contentType: 'application/json', body: signIn })
				: route.fulfill({ status: 503, contentType: 'application/json', body: '{}' })
		);

		await page.goto('/runs');
		const held = page.getByTestId('sign-in-unread');
		await expect(held).toBeVisible({ timeout: 60_000 });
		await expect(page).toHaveURL(/\/runs$/);
		await expect(held.getByRole('link', { name: 'Sign In' })).toHaveAttribute(
			'href',
			'/login?return_to=%2Fruns'
		);

		reachable = true;
		await held.getByRole('button', { name: 'Try again' }).click();
		await expect(page.locator('nav.sidebar')).toBeVisible({ timeout: 20_000 });
		await expect(page).toHaveURL(/\/runs$/);
	});

	test('under an open app, a page says so and nothing is asked as a visitor', async ({ page, context, mockRoute }) => {
		await page.goto('/social');
		await expect(page.locator('nav.sidebar')).toBeVisible({ timeout: 20_000 });

		let reachable = false;
		await mockRoute(page, '**/auth/v1/token**', (route) =>
			reachable
				? route.fulfill({ status: 200, contentType: 'application/json', body: signIn })
				: route.fulfill({ status: 503, contentType: 'application/json', body: '{}' })
		);
		const signIn = await expireSignIn(context);
		const asVisitor: string[] = [];
		page.on('request', (request) => {
			const { apikey, authorization } = request.headers();
			if (/\/(rest|storage|functions)\/v1\//.test(request.url()) && apikey && authorization === `Bearer ${apikey}`) {
				asVisitor.push(request.url());
			}
		});

		await page.locator('nav.sidebar a[href="/runs"]').click();
		const failed = page.getByTestId('runs-load-error');
		await expect(failed).toContainText("Couldn't check your sign-in", { timeout: 60_000 });
		await expect(page).toHaveURL(/\/runs$/);
		expect(asVisitor).toEqual([]);

		reachable = true;
		await page.reload();
		await expect(page.locator('nav.sidebar')).toBeVisible({ timeout: 20_000 });
		await expect(failed).toHaveCount(0);
	});

	test('a club address waits too, rather than offering Join or "not found"', async ({ page, context, mockRoute }) => {
		await expireSignIn(context);
		await mockRoute(page, '**/auth/v1/token**', (route) =>
			route.fulfill({ status: 503, contentType: 'application/json', body: '{}' })
		);

		await page.goto('/clubs/a-private-club');
		await expect(page.getByTestId('sign-in-unread')).toBeVisible({ timeout: 60_000 });
		await expect(page).toHaveURL(/\/clubs\/a-private-club$/);
		await expect(page.locator('.not-found')).toHaveCount(0);

		await page.goto('/clubs/join/some-token');
		await expect(page.getByTestId('sign-in-unread')).toBeVisible({ timeout: 60_000 });
	});

	test('goes to /login once the refresh is refused', async ({ page, context, mockRoute }) => {
		await expireSignIn(context);
		await mockRoute(page, '**/auth/v1/token**', (route) =>
			route.fulfill({
				status: 400,
				contentType: 'application/json',
				body: JSON.stringify({ error_code: 'refresh_token_not_found', msg: 'Invalid Refresh Token' })
			})
		);

		await page.goto('/runs');
		await expect(page).toHaveURL(/\/login\?return_to=%2Fruns$/, { timeout: 20_000 });
		await expect(page.getByTestId('sign-in-unread')).toHaveCount(0);
	});
});
