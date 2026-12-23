// Reading a cited page politely and safely (issue #1647, decisions § 3206),
// against an injected fetch: nothing here reaches a network.
// Run: node --test scripts/parks/lib/closure_sources.test.mjs

import assert from 'node:assert/strict';
import test from 'node:test';

import { HOST_PAUSE_MS, MAX_BYTES, USER_AGENT, htmlBlocks, pageReader, parseRobots, robotsAllows } from './closure_sources.mjs';

const PAGE = `<title>Closures</title><p>${'The trail is closed for repairs. '.repeat(10)}</p>`;
const HTML = { 'content-type': 'text/html; charset=UTF-8' };

/**
 * @param {Record<string, () => Response | Promise<Response>>} routes
 * @returns {{ read: ReturnType<typeof pageReader>, asked: string[], pauses: number[], inits: any[] }}
 */
function site(routes) {
	/** @type {string[]} */
	const asked = [];
	/** @type {number[]} */
	const pauses = [];
	/** @type {any[]} */
	const inits = [];
	const read = pageReader({
		fetchImpl: async (url, init) => {
			asked.push(String(url));
			inits.push(init);
			return routes[String(url)]?.() ?? new Response('none', { status: 404 });
		},
		sleep: async (ms) => {
			pauses.push(ms);
		},
		now: () => 0,
	});
	return { read, asked, pauses, inits };
}

test('a page is read once, after robots.txt, with a pause and a user agent naming no one', async () => {
	const { read, asked, pauses, inits } = site({ 'https://a.example/x': () => new Response(PAGE, { headers: HTML }) });
	const page = await read('https://a.example/x');
	assert.equal(page.blocks?.[0], 'Closures');
	assert.equal(await read('https://a.example/x'), page);
	assert.deepEqual(asked, ['https://a.example/robots.txt', 'https://a.example/x']);
	assert.deepEqual(pauses, [HOST_PAUSE_MS]);
	assert.equal(inits[1].headers['User-Agent'], USER_AGENT);
	assert.doesNotMatch(USER_AGENT, /@|https?:/);
	assert.ok(inits[1].signal instanceof AbortSignal);
});

test('robots.txt is obeyed, crawl delay included, and unreadable rules mean no request', async () => {
	/** @param {Response} robots */
	const run = async (robots) => {
		const s = site({ 'https://a.example/robots.txt': () => robots, 'https://a.example/x': () => new Response(PAGE, { headers: HTML }) });
		return { page: await s.read('https://a.example/x'), ...s };
	};
	const refused = await run(new Response('User-agent: *\nDisallow: /x'));
	assert.equal(refused.page.error, 'robots.txt does not allow it');
	assert.equal(refused.asked.length, 1);
	assert.deepEqual((await run(new Response('User-agent: *\nCrawl-delay: 9'))).pauses, [9000]);
	assert.match((await run(new Response('User-agent: *\nCrawl-delay: 900'))).page.error ?? '', /longer pause/);
	const down = await run(new Response('', { status: 503 }));
	assert.match(down.page.error ?? '', /robots\.txt answered HTTP 503/);
	assert.equal(down.asked.length, 1);
	assert.equal((await run(new Response('', { status: 403 }))).page.error, null);
});

test('the longest robots rule wins, and our own group replaces the general one', () => {
	const robots = parseRobots('User-agent: *\nDisallow: /a/\nAllow: /a/b\nDisallow: /*.pdf$\nDisallow:\n');
	assert.equal(robotsAllows(robots, '/a/c'), false);
	assert.equal(robotsAllows(robots, '/a/b/c'), true);
	assert.equal(robotsAllows(robots, '/z/map.pdf'), false);
	assert.equal(robotsAllows(robots, '/z/map.pdf?x'), true);
	assert.equal(robotsAllows(parseRobots('User-agent: bingbot\nUser-agent: *\nDisallow: /'), '/x'), false);
	assert.equal(robotsAllows(parseRobots('User-agent: park-closure-dates\nAllow: /\n\nUser-agent: *\nDisallow: /'), '/x'), true);
});

test('a redirect is followed only to a public https host whose robots.txt allows it', async () => {
	/** @param {string} location */
	const to = (location) => () => new Response(null, { status: 301, headers: { location } });
	const ok = site({ 'https://a.example/x': to('https://b.example/y'), 'https://b.example/y': () => new Response(PAGE, { headers: HTML }) });
	assert.equal((await ok.read('https://a.example/x')).error, null);
	assert.ok(ok.asked.includes('https://b.example/robots.txt'));
	for (const bad of ['http://b.example/', 'https://127.0.0.1/', 'https://[::1]/', 'https://localhost/', 'https://meta.internal/', 'https://b.example:8443/', 'https://u:p@b.example/']) {
		const s = site({ 'https://a.example/x': to(bad) });
		assert.match((await s.read('https://a.example/x')).error ?? '', /^redirected to/, bad);
		assert.equal(s.asked.length, 2, bad);
	}
	assert.equal((await site({ 'https://a.example/x': to('/x') }).read('https://a.example/x')).error, 'too many redirects');
});

test('a failure, a file it cannot read, a huge page and an empty one are errors, never text', async () => {
	/** @param {() => Response} answer */
	const error = async (answer) => (await site({ 'https://a.example/x': answer }).read('https://a.example/x')).error;
	assert.equal(await error(() => new Response('', { status: 500 })), 'HTTP 500');
	assert.match((await error(() => new Response('%PDF', { headers: { 'content-type': 'application/pdf' } }))) ?? '', /application\/pdf/);
	assert.match((await error(() => new Response('x'.repeat(MAX_BYTES + 1), { headers: HTML }))) ?? '', /larger than/);
	assert.equal(await error(() => new Response('<p>Loading</p>', { headers: HTML })), 'almost no text on the page');
	assert.match((await error(() => { throw new DOMException('late', 'TimeoutError'); })) ?? '', /no answer within 30 s/);
});

test('a page is reduced to its text, without scripts, comments or markup', () => {
	assert.deepEqual(htmlBlocks('<script>var a = "<p>no</p>"</script><!-- no --><h2>North&nbsp;Rim</h2><p>Closed <b>Nov.&#160;30</b> &ndash; May\n15 &amp;lt;</p><style>p{}'), ['North Rim', 'Closed Nov. 30 \u2013 May 15 &lt;']);
});

test('hostile markup is reduced in linear time', () => {
	const start = Date.now();
	htmlBlocks('<'.repeat(1_000_000));
	htmlBlocks('<script'.repeat(200_000));
	assert.ok(Date.now() - start < 5000);
});
