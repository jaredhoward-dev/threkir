// Behavioural tests for the `site_router` CloudFront Function.
//
// The function opens with `import cf from 'cloudfront'`, the runtime's only
// module, and declares a top-level async `handler`. The harness removes that
// one import line, hands a fake `cf` in, and pulls `handler` out of the
// evaluated scope, which also pins that the import is spelt exactly as the
// runtime expects.
//
// Run: `node --test infra/modules/web-stack/functions/site_router.test.mjs`
// CI:  the `parity-types` job in .github/workflows/ci.yml.

import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';

const IMPORT_LINE = "import cf from 'cloudfront';";

/** @param {string} file */
function load(file) {
	const src = readFileSync(resolve(import.meta.dirname, file), 'utf8');
	return src;
}

/**
 * @param {Record<string, string> | 'throws'} store
 * @returns {(event: any) => Promise<any>}
 */
function routerWith(store) {
	const src = load('site_router.js');
	assert.ok(src.startsWith(IMPORT_LINE + '\n'), `site_router.js must open with ${IMPORT_LINE}`);
	const body = src.slice(IMPORT_LINE.length);
	const kvs = {
		/** @param {string} k */
		exists: async (k) => {
			if (store === 'throws') throw new Error('kvs down');
			return Object.prototype.hasOwnProperty.call(store, k);
		},
		/** @param {string} k */
		get: async (k) => {
			if (store === 'throws' || !Object.prototype.hasOwnProperty.call(store, k)) throw new Error('missing');
			return store[k];
		},
	};
	const cf = { kvs: () => kvs };
	// eslint-disable-next-line no-new-func
	const fn = new Function('cf', 'console', `${body}\nreturn typeof handler === 'function' ? handler : null;`)(cf, {
		log() {},
	});
	assert.ok(fn, 'site_router.js must declare a top-level `async function handler`');
	return fn;
}

/** @returns {(event: any) => any} */
function wwwRedirectHandler() {
	const src = load('www_redirect.js');
	// eslint-disable-next-line no-new-func
	return new Function(`${src}\nreturn handler;`)();
}

/** @param {{ host?: string, uri?: string, querystring?: Record<string, any>, method?: string }} over */
function req(over = {}) {
	return {
		version: '1.0',
		context: { eventType: 'viewer-request' },
		viewer: { ip: '192.0.2.1' },
		request: {
			method: over.method ?? 'GET',
			uri: over.uri ?? '/',
			querystring: over.querystring ?? {},
			headers: { host: { value: over.host ?? 'threkir.com' } },
			cookies: {},
		},
	};
}

const MANIFEST = {
	_v: '1',
	'p:/learn': 'learn.html',
	'p:/learn/couch-to-5k': 'learn/couch-to-5k.html',
	'p:/.well-known/apple-app-site-association': '.well-known/apple-app-site-association',
	'r:runs': 'runs;runs/*;runs/new',
	'r:messages': 'messages;messages/*',
	'r:docs': 'docs/**',
};

const router = routerWith(MANIFEST);

test('a prerendered page is served from its .html file', async () => {
	assert.equal((await router(req({ uri: '/learn/couch-to-5k' }))).uri, '/learn/couch-to-5k.html');
	assert.equal((await router(req({ uri: '/learn' }))).uri, '/learn.html');
	assert.equal((await router(req({ uri: '/learn/' }))).uri, '/learn.html');
});

test('an app route is served the shell, query string untouched', async () => {
	const out = await router(req({ uri: '/runs/abc', querystring: { tab: { value: 'map' } } }));
	assert.equal(out.uri, '/200.html');
	assert.deepEqual(out.querystring, { tab: { value: 'map' } });
	assert.equal((await router(req({ uri: '/runs' }))).uri, '/200.html');
	assert.equal((await router(req({ uri: '/messages' }))).uri, '/200.html');
	assert.equal((await router(req({ uri: '/messages/x' }))).uri, '/200.html');
	assert.equal((await router(req({ uri: '/docs/a/b' }))).uri, '/200.html');
});

test('an unknown path is a real 404 with a noindex page', async () => {
	for (const uri of ['/no-such-page-xyz', '/runs/a/b', '/learnx', '//runs', '/runs//']) {
		const out = await router(req({ uri }));
		assert.equal(out.statusCode, 404, uri);
		assert.match(out.body, /<title>Page not found — Threkir<\/title>/);
		assert.match(out.body, /<meta name="robots" content="noindex">/);
		assert.equal(out.headers['content-type'].value, 'text/html; charset=utf-8');
	}
});

test('an unknown learn slug is a 404, not the shell', async () => {
	assert.equal((await router(req({ uri: '/learn/no-such-guide' }))).statusCode, 404);
	assert.equal((await router(req({ uri: '/learn/no-such-guide/extra' }))).statusCode, 404);
});

test('files, assets and the root pass through untouched', async () => {
	for (const uri of ['/', '/robots.txt', '/sitemaps/pages.xml', '/_app/immutable/x', '/favicon.ico']) {
		assert.equal((await router(req({ uri }))).uri, uri);
	}
	const aasa = '/.well-known/apple-app-site-association';
	assert.equal((await router(req({ uri: aasa }))).uri, aasa);
});

test('fails open before the first manifest and when the store is unreadable', async () => {
	assert.equal((await routerWith({})(req({ uri: '/no-such-page' }))).uri, '/no-such-page');
	assert.equal((await routerWith('throws')(req({ uri: '/runs/x' }))).uri, '/runs/x');
});

test('the www redirect is the same as www_redirect.js on every case', async () => {
	const www = wwwRedirectHandler();
	const cases = [
		req({ host: 'www.threkir.com', uri: '/learn' }),
		req({ host: 'WWW.Threkir.com', uri: '/x', querystring: { a: { value: '1' }, b: { value: '' } } }),
		req({
			host: 'www.threkir.com',
			uri: '/share/run/1',
			querystring: { t: { value: '1', multiValue: [{ value: '1' }, { value: '2' }] } },
		}),
		req({ host: 'www.threkir.com', uri: '/api/coach', method: 'POST' }),
	];
	for (const event of cases) {
		const expected = www(structuredClone(event));
		assert.deepEqual(await router(structuredClone(event)), expected);
		assert.ok(expected.statusCode === 301 || expected.statusCode === 308);
	}
});
