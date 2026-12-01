// Retried JSON requests for the network steps (`fetch_snapshot.mjs`).
//
// A park's elevation fetch runs for most of an hour, and the services it
// leans on fail transiently along the way: USGS EPQS answers HTTP 500 or an
// empty 200 under load, Overpass answers 429 or 504 when it is busy, and any
// connection can reset or stall. Each request is retried on its own with a
// bounded, jittered exponential backoff, so one bad minute costs one request
// a few retries instead of the whole run.
//
// Retried: HTTP 5xx, 408 and 429, a 200 with an empty body, a network error
// (a reset, a DNS failure) and a timeout. Not retried: any other 4xx, and a
// body that is not JSON; those are answers, and retrying them only hides the
// fault. After `maxAttempts` the error names the request and the last cause.

/** Attempts per request before giving up (the first try included). */
export const MAX_ATTEMPTS = 8;
/** The first backoff; each later one doubles, up to `MAX_BACKOFF_MS`. */
export const BASE_BACKOFF_MS = 2_000;
export const MAX_BACKOFF_MS = 120_000;
/** The longest a server's `Retry-After` is honoured for. */
export const MAX_RETRY_AFTER_MS = 300_000;

/**
 * The wait before the next attempt, after `attempt` attempts have failed.
 * Exponential with "equal jitter": half the step is fixed and half random, so
 * four parallel workers that failed together do not retry together. A
 * server's `Retry-After` (seconds, or an HTTP date) wins when it asks for
 * longer, up to `MAX_RETRY_AFTER_MS`.
 *
 * @param {number} attempt 1 after the first failure
 * @param {{ retryAfter?: string | null, random?: () => number, now?: number, baseMs?: number, capMs?: number }} [opts]
 */
export function backoffMs(attempt, opts = {}) {
	const { retryAfter = null, random = Math.random, now = Date.now(), baseMs = BASE_BACKOFF_MS, capMs = MAX_BACKOFF_MS } = opts;
	const step = Math.min(capMs, baseMs * 2 ** (attempt - 1));
	const jittered = step / 2 + (random() * step) / 2;
	const asked = retryAfterMs(retryAfter, now);
	return asked === null ? jittered : Math.max(jittered, Math.min(asked, MAX_RETRY_AFTER_MS));
}

/**
 * `Retry-After` in milliseconds, or null when absent or unreadable.
 *
 * @param {string | null | undefined} header
 * @param {number} now
 */
export function retryAfterMs(header, now) {
	if (header == null || header.trim() === '') return null;
	const trimmed = header.trim();
	if (/^\d+$/.test(trimmed)) return Number(trimmed) * 1000;
	const at = Date.parse(trimmed);
	return Number.isNaN(at) ? null : Math.max(0, at - now);
}

/**
 * Whether an HTTP status is a transient failure worth retrying (or, for
 * `overpass.mjs`, worth trying on another instance).
 *
 * @param {number} status
 */
export function retryableStatus(status) {
	return status >= 500 || status === 429 || status === 408;
}

/**
 * GET or POST `url` and parse its JSON body, retrying transient failures.
 *
 * @param {string} url
 * @param {RequestInit} [init]
 * @param {{
 *   fetchImpl?: typeof fetch,
 *   sleep?: (ms: number) => Promise<void>,
 *   random?: () => number,
 *   maxAttempts?: number,
 *   timeoutMs?: number,
 *   label?: string,
 *   onRetry?: (info: { attempt: number, waitMs: number, cause: string }) => void,
 * }} [opts]
 * @returns {Promise<any>}
 */
export async function fetchJsonWithRetry(url, init = {}, opts = {}) {
	const {
		fetchImpl = fetch,
		sleep = (ms) => new Promise((r) => setTimeout(r, ms)),
		random = Math.random,
		maxAttempts = MAX_ATTEMPTS,
		timeoutMs = 30_000,
		label = `${init.method ?? 'GET'} ${url}`,
		onRetry = () => {},
	} = opts;
	for (let attempt = 1; ; attempt++) {
		/** @type {string} */
		let cause;
		/** @type {string | null} */
		let retryAfter = null;
		try {
			// Without a deadline one stalled connection hangs the whole run.
			const res = await fetchImpl(url, { ...init, signal: AbortSignal.timeout(timeoutMs) });
			if (res.ok) {
				// Read inside the try: a reset mid-body is as transient as one
				// before the headers.
				const text = await res.text();
				// EPQS sometimes answers 200 with an empty body under load; that
				// is a transient failure, not data.
				if (text.trim() !== '') {
					try {
						return JSON.parse(text);
					} catch (err) {
						throw new FatalRequestError(`${label} -> a body that is not JSON (${err})`);
					}
				}
				cause = 'HTTP 200 with an empty body';
			} else {
				cause = `HTTP ${res.status}`;
				if (!retryableStatus(res.status)) throw new FatalRequestError(`${label} -> ${cause}`);
				retryAfter = res.headers.get('retry-after');
			}
		} catch (err) {
			if (err instanceof FatalRequestError) throw err;
			cause = err instanceof Error && err.name === 'TimeoutError' ? `no answer within ${timeoutMs / 1000} s` : String(err);
		}
		if (attempt >= maxAttempts) {
			throw new Error(`${label} -> gave up after ${attempt} attempts; last: ${cause}`);
		}
		const waitMs = backoffMs(attempt, { retryAfter, random });
		onRetry({ attempt, waitMs, cause });
		await sleep(waitMs);
	}
}

/** A failure retrying cannot fix: thrown straight out of the retry loop. */
class FatalRequestError extends Error {}
