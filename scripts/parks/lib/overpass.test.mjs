import test from 'node:test';
import assert from 'node:assert/strict';

import { OVERPASS_ENDPOINTS, OVERPASS_URL_ENV, RATE_LIMIT_PAUSE_MS, fetchOverpass, overpassEndpoints } from './overpass.mjs';

const A = 'https://a.example/api/interpreter';
const B = 'https://b.example/api/interpreter';
const ANSWER = { osm3s: { timestamp_osm_base: '2026-11-30T12:00:00Z' }, elements: [{ type: 'node', id: 1 }] };

/**
 * A fake clock and a `fetch` that plays a script per URL: each entry a
 * Response, or an Error to throw. Sleeping advances the clock, so waits are
 * observable as times.
 *
 * @param {Record<string, Array<Response | Error>>} scripts
 */
function harness(scripts) {
	let clock = 1_000_000;
	/** @type {Array<{ url: string, at: number, init: RequestInit | undefined }>} */
	const calls = [];
	/** @type {number[]} */
	const sleeps = [];
	/** @type {typeof fetch} */
	const fetchImpl = async (url, init) => {
		calls.push({ url: String(url), at: clock, init });
		const next = scripts[String(url)]?.shift();
		if (!next) throw new Error(`fake fetch: nothing scripted for ${url}`);
		if (next instanceof Error) throw next;
		return next;
	};
	return {
		calls,
		sleeps,
		opts: {
			userAgent: 'test-agent/1.0',
			fetchImpl,
			now: () => clock,
			sleep: async (/** @type {number} */ ms) => {
				sleeps.push(ms);
				clock += ms;
			},
			random: () => 0,
		},
	};
}

/** @param {unknown} body @param {ResponseInit} [init] */
const json = (body, init) => new Response(JSON.stringify(body), init);

/** undici's shape for a reset: a TypeError whose cause carries the code. */
function connReset() {
	const err = new TypeError('fetch failed');
	/** @type {any} */ (err).cause = Object.assign(new Error('read ECONNRESET'), { code: 'ECONNRESET' });
	return err;
}

test('a 429 from the first instance fails over to the second, which answers', async () => {
	const h = harness({ [A]: [new Response('busy', { status: 429 })], [B]: [json(ANSWER)] });
	const res = await fetchOverpass('node(1);out;', { ...h.opts, endpoints: [A, B] });
	assert.deepEqual(res, { body: ANSWER, endpoint: B, osmBase: '2026-11-30T12:00:00Z' });
	assert.deepEqual(h.calls.map((c) => c.url), [A, B]);
	assert.deepEqual(h.sleeps, [], 'the second instance is asked at once, not after the first one’s pause');
});

test('a 403 from the first instance fails over to the second, and the refusing one is not asked again', async () => {
	const h = harness({
		[A]: [new Response('forbidden', { status: 403 })],
		[B]: [new Response('', { status: 504 }), json(ANSWER)],
	});
	/** @type {Array<{ endpoint: string, next: string, waitMs: number | null }>} */
	const failovers = [];
	const res = await fetchOverpass('q', { ...h.opts, endpoints: [A, B], onFailover: ({ endpoint, next, waitMs }) => failovers.push({ endpoint, next, waitMs }) });
	assert.equal(res.endpoint, B);
	assert.deepEqual(h.calls.map((c) => c.url), [A, B, B], 'pass 2 skips the instance that refused');
	assert.deepEqual(failovers.map(({ endpoint, next }) => [endpoint, next]), [[A, B], [B, B]]);
	assert.equal(failovers[0].waitMs, null, 'a refusing instance has no rest: it is not asked again');
});

test('when every instance refuses (403, 404), the error says so at once rather than after every pass', async () => {
	const h = harness({ [A]: [new Response('', { status: 403 })], [B]: [new Response('', { status: 404 })] });
	await assert.rejects(fetchOverpass('q', { ...h.opts, endpoints: [A, B] }), (err) => {
		assert.ok(err instanceof Error);
		assert.match(err.message, /every instance refused the request/);
		assert.match(err.message, new RegExp(OVERPASS_URL_ENV));
		assert.match(err.message, /a\.example.*HTTP 403/);
		assert.match(err.message, /b\.example.*HTTP 404/);
		return true;
	});
	assert.equal(h.calls.length, 2);
});

test('no failover is announced after the last attempt, and each one names the instance asked next', async () => {
	const h = harness({ [A]: [connReset(), connReset()], [B]: [new Response('', { status: 502 }), new Response('', { status: 502 })] });
	/** @type {string[][]} */
	const failovers = [];
	await assert.rejects(
		fetchOverpass('q', { ...h.opts, endpoints: [A, B], maxPasses: 2, onFailover: ({ endpoint, next }) => failovers.push([endpoint, next]) }),
		/every instance failed after 2 passes/,
	);
	assert.equal(h.calls.length, 4);
	assert.deepEqual(failovers, [[A, B], [B, A], [A, B]], 'three announcements for four failures: none after the last');
});

test('a connection reset fails over too, and the query is POSTed with the User-Agent', async () => {
	const h = harness({ [A]: [connReset()], [B]: [json(ANSWER)] });
	/** @type {string[]} */
	const failovers = [];
	const res = await fetchOverpass('node(1);out;', { ...h.opts, endpoints: [A, B], onFailover: ({ cause }) => failovers.push(cause) });
	assert.equal(res.endpoint, B);
	assert.match(failovers[0], /ECONNRESET/);
	const init = /** @type {RequestInit} */ (h.calls[1].init);
	assert.equal(init.method, 'POST');
	assert.equal(/** @type {Record<string, string>} */ (init.headers)['User-Agent'], 'test-agent/1.0');
	assert.equal(new URLSearchParams(String(init.body)).get('data'), 'node(1);out;');
});

test('Retry-After is honoured before the same instance is asked again', async () => {
	const h = harness({
		[A]: [new Response('busy', { status: 503, headers: { 'Retry-After': '90' } }), json(ANSWER)],
		[B]: [new Response('down', { status: 502 })],
	});
	const res = await fetchOverpass('q', { ...h.opts, endpoints: [A, B] });
	assert.equal(res.endpoint, A);
	const [firstA, , secondA] = h.calls;
	assert.equal(secondA.url, A);
	assert.ok(secondA.at - firstA.at >= 90_000, `asked again after ${secondA.at - firstA.at} ms, not 90 s`);
});

test('a 429 without Retry-After rests that instance the usage policy’s 30 s', async () => {
	const h = harness({ [A]: [new Response('', { status: 429 }), json(ANSWER)] });
	const res = await fetchOverpass('q', { ...h.opts, endpoints: [A] });
	assert.equal(res.endpoint, A);
	assert.ok(h.calls[1].at - h.calls[0].at >= RATE_LIMIT_PAUSE_MS);
});

test('a 200 whose remark reports a runtime error is partial data, so the next instance is asked', async () => {
	const partial = { ...ANSWER, remark: 'runtime error: Query timed out in "query" at line 3 after 181 seconds.' };
	const h = harness({ [A]: [json(partial)], [B]: [json(ANSWER)] });
	const res = await fetchOverpass('q', { ...h.opts, endpoints: [A, B] });
	assert.equal(res.endpoint, B);
});

test('an HTML error page with a 200 fails over; osmBase is null when the answer has none', async () => {
	const h = harness({ [A]: [new Response('<html>Gateway</html>', { status: 200 })], [B]: [json({ elements: [] })] });
	const res = await fetchOverpass('q', { ...h.opts, endpoints: [A, B] });
	assert.deepEqual(res, { body: { elements: [] }, endpoint: B, osmBase: null });
});

test('a 400 (a bad query) is thrown at once: every instance would refuse it', async () => {
	const h = harness({ [A]: [new Response('parse error', { status: 400 })], [B]: [json(ANSWER)] });
	await assert.rejects(fetchOverpass('q', { ...h.opts, endpoints: [A, B] }), /a\.example.*HTTP 400/);
	assert.equal(h.calls.length, 1);
});

test('when every instance fails every pass, the error names each instance’s last cause and the override', async () => {
	const h = harness({
		[A]: [connReset(), connReset()],
		[B]: [new Response('', { status: 504 }), new Response('', { status: 504 })],
	});
	await assert.rejects(fetchOverpass('q', { ...h.opts, endpoints: [A, B], maxPasses: 2 }), (err) => {
		assert.ok(err instanceof Error);
		assert.match(err.message, /every instance failed after 2 passes/);
		assert.match(err.message, new RegExp(OVERPASS_URL_ENV));
		assert.match(err.message, /a\.example.*ECONNRESET/);
		assert.match(err.message, /b\.example.*HTTP 504/);
		return true;
	});
	assert.equal(h.calls.length, 4);
});

test('the endpoint list: defaults, a one-URL or comma-separated override, and a bad URL refused', () => {
	assert.deepEqual(overpassEndpoints({}), [...OVERPASS_ENDPOINTS]);
	assert.deepEqual(overpassEndpoints({ [OVERPASS_URL_ENV]: '  ' }), [...OVERPASS_ENDPOINTS]);
	assert.deepEqual(overpassEndpoints({ [OVERPASS_URL_ENV]: A }), [A]);
	assert.deepEqual(overpassEndpoints({ [OVERPASS_URL_ENV]: `${A}, ${B}` }), [A, B]);
	assert.throws(() => overpassEndpoints({ [OVERPASS_URL_ENV]: 'overpass.example' }), /not an http\(s\) URL/);
	for (const url of OVERPASS_ENDPOINTS) assert.match(url, /^https:\/\/.+\/api\/interpreter$/);
});
