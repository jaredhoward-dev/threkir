import assert from 'node:assert/strict';
import { test } from 'node:test';

import { HOST_DELAY_MS, MAX_BYTES, USER_AGENT, createPageClient, isSamePage, parseRobots, robotsAllow } from './page_client.mjs';

const PAGE = 'https://park.example/trails/closures';
const HTML = { 'content-type': 'text/html; charset=utf-8' };

/**
 * A client over canned answers, with a clock that only its own waits move.
 *
 * @param {Record<string, (init: RequestInit) => Response>} answers by address; anything else is a 404
 */
function harness(answers) {
	/** @type {{ url: string, at: number, headers: Record<string, string> }[]} */
	const requests = [];
	let clock = 0;
	const fetch = /** @type {typeof globalThis.fetch} */ (
		async (input, init = {}) => {
			requests.push({ url: String(input), at: clock, headers: /** @type {Record<string, string>} */ (init.headers) });
			assert.equal(init.redirect, 'manual');
			assert.ok(init.signal);
			return answers[String(input)]?.(init) ?? new Response('', { status: 404 });
		}
	);
	const client = createPageClient({ fetch, now: () => clock, sleep: async (ms) => void (clock += ms) });
	return { client, requests };
}

test('robots.txt is read first and once, requests to a host are spaced, and the agent names nobody', async () => {
	const { client, requests } = harness({ [PAGE]: () => new Response('<p>x</p>', { headers: { ...HTML, etag: '"1"' } }) });
	assert.deepEqual(await client.getPage(PAGE), { status: 'ok', html: '<p>x</p>', etag: '"1"', lastModified: null });
	await client.getPage(PAGE);
	assert.deepEqual(requests.map((r) => [r.url, r.at]), [['https://park.example/robots.txt', 0], [PAGE, HOST_DELAY_MS], [PAGE, 2 * HOST_DELAY_MS]]);
	assert.ok(requests.every((r) => r.headers['User-Agent'] === USER_AGENT));
	assert.doesNotMatch(USER_AGENT, /@|https?:|threkir/i);
});

test('a crawl delay longer than ours is kept', async () => {
	const { client, requests } = harness({ 'https://park.example/robots.txt': () => new Response('User-agent: *\nCrawl-delay: 20'), [PAGE]: () => new Response('', { headers: HTML }) });
	await client.getPage(PAGE);
	assert.equal(requests[1].at, 20_000);
});

test('a page robots.txt disallows is never requested, nor any page when robots.txt cannot be had', async () => {
	const blocked = harness({ 'https://park.example/robots.txt': () => new Response('User-agent: *\nDisallow: /trails/') });
	assert.equal((await blocked.client.getPage(PAGE)).status, 'not_checked');
	assert.equal(blocked.requests.length, 1);
	const down = harness({ 'https://park.example/robots.txt': () => new Response('', { status: 503 }) });
	assert.deepEqual(await down.client.getPage(PAGE), { status: 'not_checked', reason: 'failed', detail: 'robots.txt answered HTTP 503' });
	assert.equal(down.requests.length, 1);
});

test('robots rules: own group over *, longest match, a tie allows, wildcards and the end mark', () => {
	const text = 'User-agent: other\nDisallow: /\n\nUser-agent: *\nDisallow: /a\nAllow: /a/b\nDisallow: /*/print$\nDisallow:\n# x\nSitemap: https://park.example/s.xml';
	const robots = parseRobots(text);
	assert.equal(robotsAllow(robots, '/a/x'), false);
	assert.equal(robotsAllow(robots, '/a/b/c'), true);
	assert.equal(robotsAllow(robots, '/t/print'), false);
	assert.equal(robotsAllow(robots, '/t/print/2'), true);
	assert.equal(robotsAllow(robots, '/other'), true);
	assert.equal(robotsAllow(parseRobots('User-agent: *\nAllow: /p\nDisallow: /p'), '/p'), true);
	assert.equal(robotsAllow(parseRobots(`${text}\nUser-agent: Park-Closure-Page-Check\nDisallow: /`), '/'), false);
	assert.equal(robotsAllow(parseRobots(''), '/x'), true);
});

test('validators are sent and a 304 is "not modified"; a 304 nobody asked for is a fault', async () => {
	const { client, requests } = harness({ [PAGE]: () => new Response(null, { status: 304 }) });
	assert.deepEqual(await client.getPage(PAGE, { etag: 'W/"9"', lastModified: 'Tue, 22 Dec 2026 10:00:00 GMT' }), { status: 'not_modified' });
	assert.equal(requests[1].headers['If-None-Match'], 'W/"9"');
	assert.equal(requests[1].headers['If-Modified-Since'], 'Tue, 22 Dec 2026 10:00:00 GMT');
	assert.deepEqual(await client.getPage(PAGE), { status: 'not_checked', reason: 'failed', detail: 'HTTP 304' });
});

test('a redirect to the same page is followed; to any other it is a move, and not followed', async () => {
	const same = harness({
		[PAGE]: () => new Response(null, { status: 301, headers: { location: 'http://www.park.example/trails/Closures/' } }),
		'https://www.park.example/trails/Closures/': () => new Response('ok', { headers: HTML }),
	});
	assert.equal((await same.client.getPage(PAGE)).status, 'ok');
	for (const location of ['/', '/trails/alerts', 'https://169.254.169.254/latest/', 'https://elsewhere.example/trails/closures', 'https://park.example:8443/trails/closures']) {
		const { client, requests } = harness({ [PAGE]: () => new Response(null, { status: 302, headers: { location } }) });
		const result = await client.getPage(PAGE);
		assert.ok(result.status === 'not_checked' && result.reason === 'moved', location);
		assert.equal(requests.length, 2, location);
	}
	const loop = harness({ [PAGE]: () => new Response(null, { status: 302, headers: { location: PAGE } }) });
	assert.deepEqual(await loop.client.getPage(PAGE), { status: 'not_checked', reason: 'failed', detail: 'more than 3 redirects' });
	assert.equal(isSamePage(new URL('https://a.example/p?id=1'), new URL('https://a.example/p?id=2')), false);
});

test('refusals, missing pages, faults, other file types and oversized pages each say so', async () => {
	/** @param {() => Response} answer */
	const reason = async (answer) => {
		const result = await harness({ [PAGE]: answer }).client.getPage(PAGE);
		return result.status === 'not_checked' ? result.reason : result.status;
	};
	assert.equal(await reason(() => new Response('', { status: 401 })), 'refused');
	assert.equal(await reason(() => new Response('', { status: 403 })), 'refused');
	assert.equal(await reason(() => new Response('', { status: 404 })), 'gone');
	assert.equal(await reason(() => new Response('', { status: 429 })), 'failed');
	assert.equal(await reason(() => new Response('', { status: 500 })), 'failed');
	assert.equal(await reason(() => new Response('%PDF', { headers: { 'content-type': 'application/pdf' } })), 'unreadable');
	assert.equal(await reason(() => new Response(new Uint8Array(MAX_BYTES + 1), { headers: HTML })), 'unreadable');
	assert.equal(
		await reason(() => {
			throw new DOMException('late', 'TimeoutError');
		}),
		'failed',
	);
});
