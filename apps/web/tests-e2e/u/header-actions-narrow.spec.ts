import { acceptCookieConsent, setStorageOnLoad } from '../fixtures/helpers';
import { brokenIcons, openAtTextSize } from '../fixtures/large-text';
import { expect, test } from '../fixtures/test';
import { USER_A, USER_B } from '../fixtures/users';

/**
 * The buttons in a profile's header (Follow, Message, Share, Report, Block) on
 * phone widths at the browser's own text sizes. Five buttons in one line are
 * wider than a phone, so the line has to break rather than run off the edge.
 * The profile answers as a private one: "Request to follow" is the widest label.
 */
test.use({ storageState: USER_A.storageStatePath });

const WIDTHS = [320, 360, 390, 412];

for (const locale of ['en', 'de'] as const) {
	for (const px of [16, 24, 32]) {
		test(`every header button is whole at ${px / 0.16} % text, in ${locale}`, async ({
			page,
			context
		}) => {
			await acceptCookieConsent(context);
			await setStorageOnLoad(page, { local: { locale } });
			await page.route('**/rest/v1/rpc/profile_follow_summary**', async (route) => {
				const response = await route.fetch();
				const body = await response.json();
				const asPrivate = (row: object) => ({
					...row,
					viewer_follows: false,
					viewer_requested: false,
					profile_private: true,
				});
				await route.fulfill({
					response,
					json: Array.isArray(body) ? body.map(asPrivate) : asPrivate(body),
				});
			});
			await page.setViewportSize({ width: WIDTHS[0], height: 844 });
			await openAtTextSize(page, `/u/${USER_B.id}`, px);
			const head = page.locator('.profile-head');
			await expect(page.getByTestId('profile-block-toggle')).toBeVisible({ timeout: 15_000 });
			await expect(head.locator('.head-actions .btn')).toHaveCount(5);

			for (const width of WIDTHS) {
				await page.setViewportSize({ width, height: 844 });
				const faults = await head.evaluate((el) => {
					const box = el.getBoundingClientRect();
					const out: string[] = [];
					for (const b of el.querySelectorAll('h1, .count, .head-actions .btn')) {
						const r = b.getBoundingClientRect();
						const name = b.getAttribute('aria-label') ?? b.textContent?.trim();
						if (r.left < box.left - 0.5 || r.right > box.right + 0.5)
							out.push(`${name}: ${r.left.toFixed(0)}..${r.right.toFixed(0)} outside ${box.left.toFixed(0)}..${box.right.toFixed(0)}`);
						if (b.scrollWidth > b.clientWidth + 1) out.push(`${name}: its words are cut`);
					}
					return out;
				});
				expect.soft(faults, `${width} px`).toEqual([]);
			}
			expect(await brokenIcons(page)).toEqual([]);
		});
	}
}
