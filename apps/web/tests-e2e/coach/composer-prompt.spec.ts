import { acceptCookieConsent, setStorageOnLoad } from '../fixtures/helpers';
import { expect, test } from '../fixtures/test';
import { USER_A } from '../fixtures/users';

/**
 * The composer is one line until the runner types. Where its question does not
 * fit that line the short "Message…" stands in for it, and the plan chip above
 * counts its weeks in the reader's language.
 */
test.use({ storageState: USER_A.storageStatePath });

const WORDS = {
	en: { long: /^Ask about today/, short: 'Message…', weeks: /· \d+w$/ },
	de: { long: /^Frag nach heute/, short: 'Nachricht…', weeks: /· \d+ Wo\.$/ },
	ja: { long: /^今日のこと/, short: 'メッセージ…', weeks: /· \d+週$/ },
} as const;

for (const [locale, words] of Object.entries(WORDS)) {
	test(`the composer's prompt is whole at every width, in ${locale}`, async ({ page, context }) => {
		await acceptCookieConsent(context);
		await setStorageOnLoad(page, { local: { locale } });
		await page.setViewportSize({ width: 390, height: 844 });
		await page.goto('/messages/coach');
		const composer = page.locator('form.composer textarea');
		const cut = () => composer.evaluate((el) => el.scrollHeight - el.clientHeight);

		await expect(composer).toBeVisible({ timeout: 15_000 });
		await expect(composer).toHaveAttribute('placeholder', words.short);
		expect(await cut()).toBeLessThanOrEqual(1);
		await expect(page.locator('.context-strip .chip-meta').first()).toHaveText(words.weeks);

		await page.setViewportSize({ width: 1600, height: 900 });
		await expect(composer).toHaveAttribute('placeholder', words.long);
		expect(await cut()).toBeLessThanOrEqual(1);

		await page.setViewportSize({ width: 320, height: 640 });
		await expect(composer).toHaveAttribute('placeholder', words.short);
		expect(await cut()).toBeLessThanOrEqual(1);
	});
}
