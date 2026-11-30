import test from 'node:test';
import assert from 'node:assert/strict';

import { backoffMs, fetchJsonWithRetry, retryAfterMs, MAX_ATTEMPTS, MAX_BACKOFF_MS, MAX_RETRY_AFTER_MS } from './fetch_retry.mjs';

/**
 * A stub `fetch` that plays `script` in order, one entry per call: a
 * Response, or an Error to throw.
 *
 * @param {Array<Response | Error>} script
 */
function stubFetch(script) {
	/** @type {string[]} */
	const calls = [];
	/** @type {typeof fetch} */
	const fetchImpl = async (url) => {
		calls.push(String(url));
		const next = script.shift();
		if (!next) throw new Error('stub fetch called more times than scripted');
		if (next instanceof Error) throw next;
		return next;
	};
	return { fetchImpl, calls };
}

/** @param {unknown} body @param {ResponseInit} [init] */
function json(body, init) {
	return new Response(JSON.stringify(body), init);
}

function recordSleeps() {
	/** @type {number[]} */
	const waits = [];
	return { waits, sleep: async (/** @type {number} */ ms) => void waits.push(ms) };
}

const URL_ = 'https://epqs.example/v1/json?x=1&y=2';

test('a 500, a reset, a timeout and an empty 200 are each retried, then the answer is returned', async () => {
	const timeout = new DOMException('The operation timed out.', 'TimeoutError');
	const { fetchImpl, calls } = stubFetch([
		new Response('oops', { status: 500 }),
		new TypeError('fetch failed', { cause: new Error('ECONNRESET') }),
		/** @type {any} */ (timeout),
		new Response('   ', { status: 200 }),
		json({ value: 123.4 }),
	]);
	const { waits, sleep } = recordSleeps();
	/** @type {string[]} */
	const causes = [];
	const body = await fetchJsonWithRetry(URL_, {}, { fetchImpl, sleep, random: () => 0, onRetry: ({ cause }) => causes.push(cause) });
	assert.deepEqual(body, { value: 123.4 });
	assert.equal(calls.length, 5);
	assert.deepEqual(waits, [1000, 2000, 4000, 8000], 'exponential, half-step with random() = 0');
	assert.match(causes[0], /HTTP 500/);
	assert.match(causes[2], /no answer within 30 s/);
	assert.match(causes[3], /empty body/);
});

test('429 honours Retry-After when it asks for longer than the backoff', async () => {
	const { fetchImpl } = stubFetch([new Response('', { status: 429, headers: { 'Retry-After': '45' } }), json({ ok: true })]);
	const { waits, sleep } = recordSleeps();
	await fetchJsonWithRetry(URL_, {}, { fetchImpl, sleep, random: () => 0 });
	assert.deepEqual(waits, [45_000]);
});

test('gives up after maxAttempts with an error naming the request and the last cause', async () => {
	const { fetchImpl, calls } = stubFetch(Array.from({ length: 3 }, () => new Response('', { status: 503 })));
	const { waits, sleep } = recordSleeps();
	await assert.rejects(
		fetchJsonWithRetry(URL_, {}, { fetchImpl, sleep, maxAttempts: 3 }),
		(err) => err instanceof Error && err.message === `GET ${URL_} -> gave up after 3 attempts; last: HTTP 503`,
	);
	assert.equal(calls.length, 3);
	assert.equal(waits.length, 2, 'no wait after the last attempt');
});

test('the default attempt budget is bounded', async () => {
	const { fetchImpl, calls } = stubFetch(Array.from({ length: MAX_ATTEMPTS }, () => new Response('', { status: 500 })));
	await assert.rejects(fetchJsonWithRetry(URL_, { method: 'POST' }, { fetchImpl, sleep: async () => {} }), /POST .* gave up after 8 attempts/);
	assert.equal(calls.length, MAX_ATTEMPTS);
});

test('a 4xx other than 408 and 429 is an answer: thrown at once, not retried', async () => {
	const { fetchImpl, calls } = stubFetch([new Response('gone', { status: 410 })]);
	await assert.rejects(fetchJsonWithRetry(URL_, {}, { fetchImpl, sleep: async () => {} }), new RegExp(`GET ${URL_.replace(/[.*+?^${}()|[\]\\]/g, '\\$&')} -> HTTP 410$`));
	assert.equal(calls.length, 1);
});

test('a 200 whose body is not JSON is thrown at once, naming the request', async () => {
	const { fetchImpl, calls } = stubFetch([new Response('<html>busy</html>', { status: 200 })]);
	await assert.rejects(fetchJsonWithRetry(URL_, {}, { fetchImpl, sleep: async () => {} }), /-> a body that is not JSON/);
	assert.equal(calls.length, 1);
});

test('backoff doubles to its cap, with jitter in the top half of each step', () => {
	assert.equal(backoffMs(1, { random: () => 0 }), 1000);
	assert.equal(backoffMs(1, { random: () => 1 }), 2000);
	assert.equal(backoffMs(3, { random: () => 0.5 }), 6000);
	assert.equal(backoffMs(20, { random: () => 1 }), MAX_BACKOFF_MS);
	assert.equal(backoffMs(1, { random: () => 0, retryAfter: '86400' }), MAX_RETRY_AFTER_MS, 'Retry-After is capped');
	assert.equal(backoffMs(5, { random: () => 0, retryAfter: '1' }), 16_000, 'a shorter Retry-After does not cut the backoff');
});

test('Retry-After reads seconds or an HTTP date, and ignores anything else', () => {
	const now = Date.parse('2026-11-29T12:00:00Z');
	assert.equal(retryAfterMs('120', now), 120_000);
	assert.equal(retryAfterMs('Sun, 29 Nov 2026 12:00:30 GMT', now), 30_000);
	assert.equal(retryAfterMs('Sun, 29 Nov 2026 11:00:00 GMT', now), 0);
	assert.equal(retryAfterMs('soon', now), null);
	assert.equal(retryAfterMs(null, now), null);
});
