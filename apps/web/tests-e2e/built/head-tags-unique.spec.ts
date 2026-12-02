import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';

import type { Page } from '@playwright/test';

import { originOf } from '../fixtures/base-url';
import { expectHeadTagsUnique } from '../fixtures/head-tags';
import type { MockRoute } from '../fixtures/mock-route';
import { expect, test } from '../fixtures/test';
import { injectEntityHead } from '../../src/lib/share/entity_spa_shell';
import { buildShareClubHead, renderShareClubHeadTags } from '../../src/lib/share/share_club_meta';

/**
 * One canonical, one og:url and one of every other owned head tag, in each
 * way production serves a page (decisions § 2710):
 *
 * - prerendered (`/`, `/learn`): the build wrote the head, and the client
 *   hydrates it in place;
 * - Lambda-SSR (`/share/*`): the share Lambda splices the entity's head into
 *   the SPA shell for crawlers and unfurlers, then the app boots from that
 *   shell and renders the same head itself. Before the hand-off the reader
 *   ended up with both copies;
 * - shell-booted (`/clubs/[slug]`): CloudFront answers the SPA shell and the
 *   app renders the head.
 *
 * The Lambda answer is built here with the Lambda's own code path
 * (`injectEntityHead` over the built `200.html`, with the club head the
 * share-entity Lambda renders), and served in place of the shell CloudFront
 * would otherwise route to it.
 */

const BUILD_SHELL = resolve(import.meta.dirname, '..', '..', 'build', '200.html');
const SITE_URL = 'https://threkir.com';

const CLUB = {
	id: 'c1111111-0000-0000-0000-000000000001',
	slug: 'richmond-run-club',
	name: 'Richmond Run Club',
	description: 'Weekly runs along the James River.',
	avatar_url: null,
	location_label: 'Richmond, VA',
};

async function isolate(mockRoute: MockRoute, page: Page, origin: string): Promise<void> {
	await mockRoute(page, '**/*', async (route) => {
		const url = new URL(route.request().url());
		if (url.origin === origin) return route.continue();
		// The share page's own client-side lookup of the same public club.
		if (url.pathname === '/rest/v1/clubs') {
			return route.fulfill({
				status: 200,
				contentType: 'application/json',
				body: JSON.stringify([{ ...CLUB, is_public: true }]),
			});
		}
		return route.abort('blockedbyclient');
	});
}

test.describe('built app: one of each head tag', () => {
	test('a prerendered page keeps the head it was built with', async ({ page, baseURL, mockRoute }) => {
		await isolate(mockRoute, page, originOf(baseURL));
		for (const path of ['/', '/learn']) {
			await page.goto(path);
			await expect(page.getByRole('heading', { level: 1 }).first()).toBeVisible();
			await expectHeadTagsUnique(page);
		}
	});

	test('a Lambda-SSR share page hands its injected head to the app', async ({
		page,
		baseURL,
		mockRoute,
	}) => {
		const origin = originOf(baseURL);
		await isolate(mockRoute, page, origin);
		const lambdaHtml = injectEntityHead(
			readFileSync(BUILD_SHELL, 'utf8'),
			renderShareClubHeadTags(buildShareClubHead({ slug: CLUB.slug, club: CLUB, siteUrl: SITE_URL })),
		);
		await mockRoute(page, `${origin}/share/club/${CLUB.slug}`, (route) =>
			route.fulfill({ status: 200, contentType: 'text/html; charset=utf-8', body: lambdaHtml }),
		);

		await page.goto(`/share/club/${CLUB.slug}`);
		await expect(page.getByRole('heading', { level: 1, name: CLUB.name })).toBeVisible();
		await expectHeadTagsUnique(page);
		await expect(page.locator('link[rel="canonical"]')).toHaveAttribute(
			'href',
			/\/share\/club\/richmond-run-club$/,
		);
	});

	test('a shell-booted page renders its one canonical', async ({ page, baseURL, mockRoute }) => {
		await isolate(mockRoute, page, originOf(baseURL));
		await page.goto(`/clubs/${CLUB.slug}`);
		await expect(page.getByRole('main').first()).toBeVisible();
		await expect(page.locator('link[rel="canonical"]')).toHaveCount(1);
		await expectHeadTagsUnique(page, ['link[rel="canonical"]']);
	});
});
