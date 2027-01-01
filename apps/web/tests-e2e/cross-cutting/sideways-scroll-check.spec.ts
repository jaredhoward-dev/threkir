import { expectNoSidewaysScroll, RESERVED_GUTTER } from '../fixtures/reflow';
import { expect, test } from '../fixtures/test';

test.use({ launchOptions: RESERVED_GUTTER, viewport: { width: 320, height: 640 } });

const WIDE = '<div style="height: 20px; width: calc(100% + 5px)">planted</div>';
const SCROLLER = '<div style="overflow-x: auto"><div style="height: 20px; width: 900px">planted</div></div>';

for (const dir of ['ltr', 'rtl']) {
	test(`the shared check catches 5px too many and allows an inner scroller, ${dir}`, async ({ page }) => {
		await page.goto('/cookie-notice');
		await page.waitForLoadState('networkidle');
		await page.evaluate((d) => document.documentElement.setAttribute('dir', d), dir);
		const plant = (html: string) =>
			page.evaluate((h) => {
				document.querySelector('#planted')?.remove();
				const box = document.createElement('div');
				box.id = 'planted';
				box.innerHTML = h;
				document.body.append(box);
			}, html);

		const reserved = await page.evaluate(
			() => window.innerWidth - document.documentElement.getBoundingClientRect().width
		);
		expect(reserved, 'the gutter must be reserved, or nothing could hide in it').toBeGreaterThan(5);

		await plant(SCROLLER);
		await expectNoSidewaysScroll(page, 'an inner scroller');
		await plant(WIDE);
		await expect(expectNoSidewaysScroll(page, 'the planted page')).rejects.toThrow(
			/the planted page scrolls sideways[\s\S]*#planted > div/
		);
	});
}
