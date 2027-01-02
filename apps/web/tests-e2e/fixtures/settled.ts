import { expect, type Locator, type Page } from '@playwright/test';

/** Half a second of an unchanged page at 60 frames a second; longer on a busy runner. */
const STILL_FRAMES = 30;
const LIMIT_MS = 10_000;

/**
 * Resolve once `shows` is on screen and the page has stopped changing shape, so
 * a measurement reads the finished layout.
 *
 * `shows` is something the page draws only after its own read lands: never the
 * shell, a heading that is there from the start, or a loading state. Still
 * means fonts in, and the same page height and number of elements for
 * `STILL_FRAMES` frames in a row. The network is not asked: a page that polls
 * or loads map tiles may never go quiet (issue #1780).
 */
export async function pageSettled(page: Page, shows: string | Locator, what = page.url()) {
	const own = typeof shows === 'string' ? page.locator(shows) : shows;
	await expect(own.first(), `${what} never showed its own content`).toBeVisible({ timeout: 15_000 });
	const last = await page.evaluate(
		({ frames, limit }) =>
			new Promise<string | null>((resolve) => {
				const end = performance.now() + limit;
				let seen = '';
				let still = 0;
				const look = () => {
					const now = `${document.documentElement.scrollHeight} px, ${document.querySelectorAll('*').length} elements, fonts ${document.fonts.status}`;
					still = now === seen && document.fonts.status === 'loaded' ? still + 1 : 0;
					seen = now;
					if (still >= frames) resolve(null);
					else if (performance.now() > end) resolve(now);
					else requestAnimationFrame(look);
				};
				look();
			}),
		{ frames: STILL_FRAMES, limit: LIMIT_MS }
	);
	expect(last, `${what} was still changing shape after ${LIMIT_MS / 1000} s`).toBeNull();
}
