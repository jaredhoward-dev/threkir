import type { Page } from '@playwright/test';

import { expect } from './test';

/**
 * The head tags a page owns for search engines and unfurlers -- the set
 * `SeoHead.svelte` writes, and every share page's inline `<svelte:head>` with
 * it. Each must appear at most once in the live document, whatever wrote it:
 * a second `<link rel="canonical">` is a conflicting signal a crawler may
 * resolve by ignoring both (decisions § 2710).
 */
const OWNED: readonly string[] = [
	'link[rel="canonical"]',
	'meta[name="description"]',
	'meta[property="og:title"]',
	'meta[property="og:description"]',
	'meta[property="og:type"]',
	'meta[property="og:url"]',
	'meta[property="og:image"]',
	'meta[property="og:site_name"]',
	'meta[name="twitter:card"]',
	'meta[name="twitter:title"]',
	'meta[name="twitter:description"]',
	'meta[name="twitter:image"]',
];

async function headCounts(page: Page): Promise<{ counts: Record<string, number>; jsonLd: string[] }> {
	return page.evaluate((selectors) => {
		const counts: Record<string, number> = {};
		for (const s of selectors) counts[s] = document.head.querySelectorAll(s).length;
		const jsonLd = [...document.head.querySelectorAll('script[type="application/ld+json"]')].map(
			(el) => el.textContent ?? ''
		);
		return { counts, jsonLd };
	}, OWNED);
}

/**
 * Asserts no owned tag appears twice, no JSON-LD payload appears twice, and
 * each of `required` appears exactly once. Call it only once the page has
 * rendered its own head (a visible heading, a settled title): the server's
 * copy is already there before the app starts, so a count taken earlier
 * passes on exactly the document this exists to catch.
 */
export async function expectHeadTagsUnique(
	page: Page,
	required: readonly string[] = ['link[rel="canonical"]', 'meta[property="og:url"]']
): Promise<void> {
	const { counts, jsonLd } = await headCounts(page);
	for (const selector of required) {
		expect(counts[selector], `${page.url()}: exactly one ${selector}`).toBe(1);
	}
	for (const selector of OWNED) {
		expect(counts[selector], `${page.url()}: at most one ${selector}`).toBeLessThanOrEqual(1);
	}
	expect(jsonLd.length, `${page.url()}: a JSON-LD payload appears twice`).toBe(new Set(jsonLd).size);
}
