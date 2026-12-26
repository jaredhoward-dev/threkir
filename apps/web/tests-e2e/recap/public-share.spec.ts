import { expect, test } from '../fixtures/test';

import { originOf } from '../fixtures/base-url';
import { browserYear } from '../fixtures/dates';
import { getAdminClient } from '../fixtures/local-supabase';
import { USER_A } from '../fixtures/users';
import { acceptCookieConsent } from '../fixtures/helpers';

const CURRENT_YEAR = browserYear();
// A random, never-published uuid — the private-by-default / revoked case.
const UNKNOWN_ID = '00000000-0000-4000-8000-00000000dead';

test.describe('/recap/share/[id] — anon visitor', () => {
	test.use({ storageState: { cookies: [], origins: [] } });

	test.beforeEach(async ({ context }) => {
		await acceptCookieConsent(context);
	});

	test('an unpublished id renders the not-found fallback, not a 500', async ({ page }) => {
		const response = await page.goto(`/recap/share/${UNKNOWN_ID}`);
		expect(response?.status() ?? 0).toBeLessThan(500);
		await expect(page.getByText(/isn't available/)).toBeVisible({ timeout: 10_000 });
	});

	test('the og:image endpoint always returns a 200 PNG (never a broken unfurl)', async ({
		request
	}) => {
		const res = await request.get(`/og/recap/${UNKNOWN_ID}.png`);
		expect(res.status()).toBe(200);
		expect(res.headers()['content-type']).toBe('image/png');
		const body = await res.body();
		expect(body.length).toBeGreaterThan(0);
	});
});

test.describe('/recap/share/[id] — a month published by an older client', () => {
	test.use({ storageState: { cookies: [], origins: [] } });

	test("its year-wide photo and record counts are left out, a month's own are shown", async ({ page, context }) => {
		await acceptCookieConsent(context);
		const admin = getAdminClient();
		const key = { user_id: USER_A.id, period_kind: 'month', period_key: '2019-03' };
		const snapshot = {
			year: 2019,
			month: 3,
			runCount: 4,
			totalDistanceM: 20000,
			photoCount: 41,
			personalRecordCount: 6,
			badges: [{ id: 'pr-5', icon: 'trophy', value: 6 }],
		};
		const publish = async (body: object) => {
			const { data, error } = await admin
				.from('public_recaps')
				.upsert({ ...key, snapshot: body }, { onConflict: 'user_id,period_kind,period_key' })
				.select('id')
				.single();
			if (error) throw error;
			await page.goto(`/recap/share/${data.id}`);
			await expect(page.getByText('Longest run').first()).toBeVisible({ timeout: 10_000 });
		};
		try {
			await publish(snapshot);
			await expect(page.locator('#recap-records-card')).toHaveCount(0);
			await expect(page.locator('#recap-photos-card')).toHaveCount(0);
			await expect(page.getByText('Record breaker')).toHaveCount(0);

			await publish({ ...snapshot, countsPeriod: 'month', photoCount: 2, personalRecordCount: 1, badges: [{ id: 'pr-1', icon: 'trophy', value: 1 }] });
			await expect(page.locator('#recap-photos-card')).toContainText('2');
			await expect(page.locator('#recap-records-card')).toContainText('set that month, even if beaten since');
			await expect(page.getByText('1 earned in March 2019')).toBeVisible();
		} finally {
			await admin.from('public_recaps').delete().match(key);
		}
	});
});

test.describe('/recap/share/[id] — publish round-trip (seed user)', () => {
	test.use({ storageState: USER_A.storageStatePath });

	test.beforeEach(async ({ context }) => {
		await acceptCookieConsent(context);
	});

	test('publish from /recap/[year] then load the public link with OG tags', async ({
		page,
		context,
		baseURL
	}) => {
		// Stub the share sheet + clipboard so "Publish & copy link" resolves
		// deterministically and we can read the minted URL back.
		await context.grantPermissions(['clipboard-read', 'clipboard-write'], {
			origin: originOf(baseURL)
		});
		await page.addInitScript(() => {
			Object.defineProperty(navigator, 'share', { value: undefined, configurable: true });
		});

		await page.goto(`/recap/${CURRENT_YEAR}`);
		await expect(page.getByText(`My ${CURRENT_YEAR} in running`).first()).toBeVisible({
			timeout: 10_000
		});

		const publishBtn = page.getByRole('button', { name: 'Publish & copy link' });
		await expect(publishBtn).toBeVisible();
		await publishBtn.click();

		// The copied link is /recap/share/<uuid>.
		const link = await expect
			.poll(async () => page.evaluate(() => navigator.clipboard.readText()), { timeout: 8_000 })
			.toMatch(/\/recap\/share\/[0-9a-f-]{36}$/);
		void link;
		const url = await page.evaluate(() => navigator.clipboard.readText());
		const id = url.split('/').pop()!;

		// Load the public share page as the same session and assert OG tags +
		// the rendered card.
		await page.goto(`/recap/share/${id}`);
		// The unfurl image is ABSOLUTE (§ 546): a remote crawler fetches it
		// off-site, so a root-relative value has no origin to resolve against.
		// Asserted as a derivation rather than a literal — `PUBLIC_SITE_URL` is
		// unset locally and set on preview / prod, so the host is env-dependent
		// while "absolute, and ends at this entity's path" is not (§ 500).
		const ogImage = await page
			.locator('meta[property="og:image"]')
			.getAttribute('content');
		expect(ogImage).toMatch(/^https?:\/\//);
		expect(ogImage!.endsWith(`/og/recap/${id}.png`)).toBe(true);
		await expect(page.locator('meta[name="twitter:card"]')).toHaveAttribute(
			'content',
			'summary_large_image'
		);
		await expect(page.getByText(/in running/).first()).toBeVisible({ timeout: 10_000 });
	});
});
