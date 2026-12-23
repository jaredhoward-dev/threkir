import assert from 'node:assert/strict';
import http from 'node:http';
import { test } from 'node:test';

import { USER_AGENT as DATES_AGENT } from '../closure_dates.mjs';
import { USER_AGENT as PAGES_AGENT } from '../watch_closure_pages.mjs';
import { HOST_DELAY_MS, MAX_BYTES, createPageClient, isSamePage, parseRobots, robotsAllow } from './page_client.mjs';

const PAGE = 'https://park.example/trails/closures';
const USER_AGENT = 'test-check/1.0';
const HTML = { 'content-type': 'text/html; charset=utf-8' };

/**
 * A client over canned answers, with a clock that only its own waits move.
 *
 * @param {Record<string, (init: RequestInit) => Response>} answers by address; anything else is a 404
 * @param {{ plainText?: boolean }} [opts]
 */
function harness(answers, opts = {}) {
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
	const client = createPageClient({ userAgent: USER_AGENT, ...opts, fetch, now: () => clock, sleep: async (ms) => void (clock += ms) });
	return { client, requests };
}

test('robots.txt is read first and once, requests to a host are spaced, and the agent names nobody', async () => {
	const { client, requests } = harness({ [PAGE]: () => new Response('<p>x</p>', { headers: { ...HTML, etag: '"1"' } }) });
	assert.deepEqual(await client.getPage(PAGE), { status: 'ok', type: 'html', body: '<p>x</p>', etag: '"1"', lastModified: null });
	await client.getPage(PAGE);
	assert.deepEqual(requests.map((r) => [r.url, r.at]), [['https://park.example/robots.txt', 0], [PAGE, HOST_DELAY_MS], [PAGE, 2 * HOST_DELAY_MS]]);
	assert.ok(requests.every((r) => r.headers['User-Agent'] === USER_AGENT));
	for (const agent of [DATES_AGENT, PAGES_AGENT]) assert.match(agent, /^park-closure-[a-z-]+\/\d+\.\d+$/);
	assert.notEqual(DATES_AGENT, PAGES_AGENT);
});

test('a crawl delay longer than ours is kept, and one longer than the job waits means the page is not read', async () => {
	const { client, requests } = harness({ 'https://park.example/robots.txt': () => new Response('User-agent: *\nCrawl-delay: 20'), [PAGE]: () => new Response('', { headers: HTML }) });
	await client.getPage(PAGE);
	assert.equal(requests[1].at, 20_000);
	const slow = harness({ 'https://park.example/robots.txt': () => new Response('User-agent: *\nCrawl-delay: 900'), [PAGE]: () => new Response('', { headers: HTML }) });
	const result = await slow.client.getPage(PAGE);
	assert.ok(result.status === 'not_checked' && result.reason === 'robots');
	assert.match(result.detail, /900 s between requests/);
	assert.equal(slow.requests.length, 1);
});

test('a page robots.txt disallows is never requested, nor any page when robots.txt cannot be had', async () => {
	const blocked = harness({ 'https://park.example/robots.txt': () => new Response('User-agent: *\nDisallow: /trails/') });
	assert.equal((await blocked.client.getPage(PAGE)).status, 'not_checked');
	assert.equal(blocked.requests.length, 1);
	const down = harness({ 'https://park.example/robots.txt': () => new Response('', { status: 503 }) });
	assert.deepEqual(await down.client.getPage(PAGE), { status: 'not_checked', reason: 'failed', detail: 'robots.txt answered HTTP 503' });
	assert.equal(down.requests.length, 1);
	const none = harness({ 'https://park.example/robots.txt': () => new Response('', { status: 403 }), [PAGE]: () => new Response('', { headers: HTML }) });
	assert.equal((await none.client.getPage(PAGE)).status, 'ok', 'no robots.txt to read is no rule');
	const huge = harness({ 'https://park.example/robots.txt': () => new Response('#'.repeat(500_001)), [PAGE]: () => new Response('', { headers: HTML }) });
	assert.deepEqual(await huge.client.getPage(PAGE), { status: 'not_checked', reason: 'failed', detail: 'robots.txt is too large' });
});

test('robots rules: own group over *, longest match, a tie allows, wildcards and the end mark', () => {
	const text = 'User-agent: other\nDisallow: /\n\nUser-agent: *\nDisallow: /a\nAllow: /a/b\nDisallow: /*/print$\nDisallow:\n# x\nSitemap: https://park.example/s.xml';
	const robots = parseRobots(text, 'test-check');
	assert.equal(robotsAllow(robots, '/a/x'), false);
	assert.equal(robotsAllow(robots, '/a/b/c'), true);
	assert.equal(robotsAllow(robots, '/t/print'), false);
	assert.equal(robotsAllow(robots, '/t/print/2'), true);
	assert.equal(robotsAllow(robots, '/other'), true);
	assert.equal(robotsAllow(parseRobots('User-agent: *\nAllow: /p\nDisallow: /p', 'test-check'), '/p'), true);
	assert.equal(robotsAllow(parseRobots(`${text}\nUser-agent: Test-Check\nDisallow: /`, 'test-check'), '/'), false);
	assert.equal(robotsAllow(parseRobots('', 'test-check'), '/x'), true);
	assert.equal(robotsAllow(parseRobots('User-agent: bingbot\nUser-agent: *\nDisallow: /', 'test-check'), '/x'), false);
	assert.equal(robotsAllow(parseRobots('User-agent: test-check\nAllow: /\n\nUser-agent: *\nDisallow: /', 'test-check'), '/x'), true);
	const files = parseRobots('User-agent: *\nDisallow: /*.pdf$', 'test-check');
	assert.equal(robotsAllow(files, '/z/map.pdf'), false);
	assert.equal(robotsAllow(files, '/z/map.pdf?x'), true);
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
	for (const location of ['/', '/trails/alerts', 'https://169.254.169.254/latest/', 'https://elsewhere.example/trails/closures', 'http://elsewhere.example/', 'https://127.0.0.1/', 'https://[::1]/', 'https://localhost/', 'https://meta.internal/', 'https://park.example:8443/trails/closures', 'https://u:p@park.example/trails/closures']) {
		const { client, requests } = harness({ [PAGE]: () => new Response(null, { status: 302, headers: { location } }) });
		const result = await client.getPage(PAGE);
		assert.ok(result.status === 'not_checked' && result.reason === 'moved', location);
		assert.equal(requests.length, 2, location);
	}
	const loop = harness({ [PAGE]: () => new Response(null, { status: 302, headers: { location: PAGE } }) });
	assert.deepEqual(await loop.client.getPage(PAGE), { status: 'not_checked', reason: 'failed', detail: 'more than 3 redirects' });
	assert.equal(isSamePage(new URL('https://a.example/p?id=1'), new URL('https://a.example/p?id=2')), false);
});

test('an address that is not a public https host is never requested', async () => {
	for (const address of ['http://park.example/', 'https://127.0.0.1/', 'https://[::1]/', 'https://localhost/', 'https://meta.internal/', 'https://park.example:8443/', 'https://u:p@park.example/']) {
		const { client, requests } = harness({});
		const result = await client.getPage(address);
		assert.ok(result.status === 'not_checked' && result.reason === 'failed', address);
		assert.equal(requests.length, 0, address);
	}
});

test('plain text is read only by a job that asks for it', async () => {
	const answers = { [PAGE]: () => new Response('Closed', { headers: { 'content-type': 'text/plain' } }) };
	const refused = await harness(answers).client.getPage(PAGE);
	assert.ok(refused.status === 'not_checked' && refused.reason === 'unreadable');
	const read = await harness(answers, { plainText: true }).client.getPage(PAGE);
	assert.ok(read.status === 'ok' && read.type === 'text');
});

test('the deadline covers the body, not only the headers', async (t) => {
	const server = http.createServer((req, res) => {
		if (req.url === '/robots.txt') return void res.writeHead(404).end();
		res.writeHead(200, HTML);
		res.write('<p>Trail closed');
	});
	await new Promise((resolve) => server.listen(0, '127.0.0.1', () => resolve(null)));
	t.after(() => {
		server.closeAllConnections();
		server.close();
	});
	const { port } = /** @type {import('node:net').AddressInfo} */ (server.address());
	const fetch = /** @type {typeof globalThis.fetch} */ ((input, init) => globalThis.fetch(`http://127.0.0.1:${port}${new URL(String(input)).pathname}`, init));
	const client = createPageClient({ userAgent: USER_AGENT, fetch, sleep: async () => {}, timeoutMs: 300 });
	assert.deepEqual(await client.getPage(PAGE), { status: 'not_checked', reason: 'failed', detail: 'no answer in 0.3 s' });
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
