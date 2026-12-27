import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';

import type { Page } from '@playwright/test';

import { originOf } from '../fixtures/base-url';
import type { MockRoute } from '../fixtures/mock-route';
import { expect, test } from '../fixtures/test';
import { setStorageOnLoad } from '../fixtures/helpers';

/**
 * Accepting error reporting must leave the app rendering (decisions § 1896).
 *
 * web@1.12.0 resolved @sentry/sveltekit's Svelte 4 tracing variant, which
 * subscribes to `$app/stores` — on Kit 3 a stub that throws. The throw only
 * happens once `Sentry.init` runs, and `hooks.client.ts` runs it only in a
 * production build with a DSN and accepted consent, so every reader who
 * accepted got `svelte.dev/e/kit/app_stores_removed` at hydration and a blank
 * page, while every e2e lane (vite dev, no DSN) stayed green.
 *
 * These run against playwright.built.config.ts: a production build with a
 * dummy DSN, served the way CloudFront serves it. Every request off this
 * origin is answered here — Sentry's ingest with an empty 200, everything
 * else aborted — so nothing leaves the runner.
 *
 * Each test also proves Sentry actually initialised, by seeing it send. A
 * green run that never reached `Sentry.init` (consent stored under a key the
 * client no longer reads, a DSN the build dropped) would say nothing about
 * the bug, so that case fails instead of passing.
 *
 * The SDK is its own chunk, downloaded only after consent (decisions § 3410),
 * so it starts after hydration: the error checks wait for it, or they would
 * run before the code they are about.
 */

// The key and shape `consent.set('accepted')` writes
// (src/lib/settings/consent.svelte.ts), and the only thing
// `hasAcceptedConsent()` reads.
const CONSENT_KEY = 'cookie_consent';

interface Observed {
	pageErrors: string[];
	kitErrors: string[];
	sentryRequests: string[];
	sentryBodies: string[];
	paths: string[];
}

/** The SDK chunk's path, read from the build this lane just made. */
function sdkChunkPath(): string {
	const manifest = JSON.parse(
		readFileSync(
			resolve(import.meta.dirname, '../../.svelte-kit/output/client/.vite/manifest.json'),
			'utf8'
		)
	) as Record<string, { file: string }>;
	return `/${manifest['src/lib/sentry/client_sdk.ts'].file}`;
}

function isSentryHost(hostname: string): boolean {
	return hostname === 'sentry.io' || hostname.endsWith('.sentry.io');
}

async function isolate(
	mockRoute: MockRoute,
	page: Page,
	origin: string,
	seen: Observed
): Promise<void> {
	await mockRoute(page, '**/*', async (route) => {
		const url = new URL(route.request().url());
		if (url.origin === origin) {
			seen.paths.push(url.pathname);
			return route.continue();
		}
		if (isSentryHost(url.hostname)) {
			seen.sentryRequests.push(url.pathname);
			seen.sentryBodies.push(route.request().postData() ?? '');
			return route.fulfill({ status: 200, contentType: 'application/json', body: '{}' });
		}
		return route.abort('blockedbyclient');
	});
}

function observe(page: Page, seen: Observed): void {
	page.on('pageerror', (error) => {
		if (error.message.includes(SENTRY_PROBE)) return;
		seen.pageErrors.push(error.stack ?? error.message);
	});
	page.on('console', (message) => {
		if (message.type() === 'error' && message.text().includes('svelte.dev/e/kit')) {
			seen.kitErrors.push(message.text());
		}
	});
}

function fresh(): Observed {
	return { pageErrors: [], kitErrors: [], sentryRequests: [], sentryBodies: [], paths: [] };
}

const SENTRY_PROBE = 'e2e-built: Sentry init probe';

/**
 * Sentry's session envelope goes out at init; a thrown probe error is the
 * second signal, so the check does not depend on session tracking staying on.
 * Called before the error assertions, which must see what the SDK did as it
 * started; `observe` leaves the probe's own throw out of them.
 *
 * Thrown on every call, not only when nothing has been sent yet: the crash net
 * excuses it by name, and an allow entry that excuses nothing fails the test,
 * so a probe that fired only when the envelope was slow would turn this red
 * whenever it was fast. Resolves after the throw, so the net has recorded it
 * before the caller closes the page.
 */
async function expectSentryInitialised(page: Page, seen: Observed): Promise<void> {
	await page.evaluate(
		(message) =>
			new Promise<void>((resolve) => {
				setTimeout(() => {
					setTimeout(resolve);
					throw new Error(message);
				});
			}),
		SENTRY_PROBE
	);
	await expect
		.poll(() => seen.sentryRequests.length, {
			message:
				'Sentry never sent anything, so Sentry.init did not run and this test proved nothing ' +
				'about the consented path — check the consent key and that the build carries the DSN.'
		})
		.toBeGreaterThan(0);
}

function expectNoHydrationErrors(seen: Observed, path: string): void {
	expect(seen.kitErrors, `${path}: a removed SvelteKit API threw`).toEqual([]);
	expect(seen.pageErrors, `${path}: uncaught error on the page`).toEqual([]);
}

test.describe('built app with error reporting accepted', () => {
	test.use({
		crashNet: {
			allow: [{ match: SENTRY_PROBE, reason: 'thrown on purpose to prove Sentry.init ran (expectSentryInitialised)' }]
		}
	});

	test('the landing page, /help and /login render with Sentry initialised', async ({
		context,
		baseURL,
		mockRoute
	}) => {
		const origin = originOf(baseURL);
		await setStorageOnLoad(context, {
			local: { [CONSENT_KEY]: JSON.stringify({ choice: 'accepted', timestamp: Date.now() }) }
		});

		// `/` is prerendered, so its heading is in the HTML whether or not the
		// client starts; the uncaught-error check is what fails there. /help and
		// /login are the SPA shell, which renders nothing until hydration — a
		// throw leaves them blank and the heading never appears.
		for (const [path, heading] of [
			['/', null],
			['/help', 'Help'],
			['/login', null]
		] as const) {
			const page = await context.newPage();
			const seen = fresh();
			await isolate(mockRoute, page, origin, seen);
			observe(page, seen);

			await page.goto(path);
			await expect(page.getByRole('main').first()).toBeVisible();
			await expect(
				page.getByRole('heading', heading ? { level: 1, name: heading } : { level: 1 }).first()
			).toBeVisible();

			await expectSentryInitialised(page, seen);
			expectNoHydrationErrors(seen, path);
			await page.close();
		}
	});

	test('accepting through the consent banner reloads into a page that still renders', async ({
		page,
		baseURL,
		mockRoute
	}) => {
		const seen = fresh();
		await isolate(mockRoute, page, originOf(baseURL), seen);
		observe(page, seen);

		await page.goto('/login');
		await expect(page.getByRole('heading', { level: 1 }).first()).toBeVisible();
		const banner = page.getByRole('dialog', { name: 'Cookies + error monitoring' });
		await expect(banner).toBeVisible();
		expect(seen.sentryRequests, 'Sentry sent before consent was given').toEqual([]);

		// accept() stores the choice and reloads the page itself.
		const reloaded = page.waitForEvent('load');
		await banner.getByRole('button', { name: 'Accept', exact: true }).click();
		await reloaded;

		expect(
			await page.evaluate((key) => JSON.parse(localStorage.getItem(key) ?? 'null')?.choice, CONSENT_KEY)
		).toBe('accepted');
		await expect(page.getByRole('main').first()).toBeVisible();
		await expect(page.getByRole('heading', { level: 1 }).first()).toBeVisible();
		await expect(banner).toHaveCount(0);

		await expectSentryInitialised(page, seen);
		expectNoHydrationErrors(seen, '/login after accepting');
		expect(seen.paths, 'the SDK chunk was not the one this test watches').toContain(sdkChunkPath());
	});

	test('an error thrown while the SDK is still downloading is sent once it arrives', async ({
		page,
		context,
		baseURL,
		mockRoute
	}) => {
		const seen = fresh();
		await setStorageOnLoad(context, {
			local: { [CONSENT_KEY]: JSON.stringify({ choice: 'accepted', timestamp: Date.now() }) }
		});
		await isolate(mockRoute, page, originOf(baseURL), seen);
		observe(page, seen);

		let release!: () => void;
		const held = new Promise<void>((done) => (release = done));
		let requested!: () => void;
		const downloading = new Promise<void>((done) => (requested = done));
		await mockRoute(page, `**${sdkChunkPath()}`, async (route) => {
			requested();
			await held;
			return route.continue();
		});

		await page.goto('/login');
		await downloading;
		await page.evaluate(
			(message) =>
				new Promise<void>((done) => {
					setTimeout(() => {
						setTimeout(done);
						throw new Error(message);
					});
				}),
			SENTRY_PROBE
		);
		expect(seen.sentryRequests).toEqual([]);
		release();
		await expect
			.poll(() => seen.sentryBodies.filter((body) => body.includes(SENTRY_PROBE)).length)
			.toBe(1);
		expectNoHydrationErrors(seen, '/login with a slow SDK');
	});
});

test('a reader who has not accepted, or has refused, never downloads the SDK', async ({
	page,
	baseURL,
	mockRoute
}) => {
	const seen = fresh();
	await isolate(mockRoute, page, originOf(baseURL), seen);

	await page.goto('/login', { waitUntil: 'networkidle' });
	const banner = page.getByRole('dialog', { name: 'Cookies + error monitoring' });
	await banner.getByRole('button', { name: 'Reject', exact: true }).click();
	await expect(banner).toHaveCount(0);
	await page.goto('/help', { waitUntil: 'networkidle' });
	await expect(page.getByRole('heading', { level: 1, name: 'Help' })).toBeVisible();

	expect(seen.paths.some((path) => path.endsWith('.js'))).toBe(true);
	expect(seen.paths).not.toContain(sdkChunkPath());
	expect(seen.sentryRequests).toEqual([]);
});
