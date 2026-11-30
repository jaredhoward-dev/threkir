// One Overpass query, answered by the first public instance that can
// (`scout.mjs`, `fetch_snapshot.mjs`; decisions § 2660).
//
// Any single public Overpass instance goes down for hours at a time: in the
// 2026-11-29 round overpass-api.de answered 429, 502 and 504 and then refused
// TLS connections from the build machine for over an hour. So a query is
// tried against a list of instances in order, failing over to the next on a
// transient failure, with `fetch_retry.mjs`'s backoff between passes.
//
// The instances, and why each may be used here (the list and every policy
// below: https://wiki.openstreetmap.org/wiki/Overpass_API#Public_Overpass_API_instances,
// read 2026-11-30; this project runs a handful of queries per park, by hand):
//   - VK Maps, https://maps.mail.ru/osm/tools/overpass/ : "Feel free to use
//     our services in any project. There are currently no requests
//     limitations". First, because it is the one that answered from the build
//     machine through the 2026-11-29 outage and again on 2026-11-30, when
//     Private.coffee accepted connections and sent nothing for 20 s.
//   - Private.coffee, https://overpass.private.coffee/ : "Feel free to use
//     our service in any project, there is no rate limit in place"; its own
//     page allows commercial use, asks for a User-Agent naming the project and
//     a contact, POST over GET, and notice before more than ten requests a
//     second or ten at once.
// Not listed by default: overpass-api.de (FOSSGIS), whose policy says
// "Commercial use should use self-hosted or paid Overpass servers"; the
// keyed instances (Geofabrik, NextGIS, ...), which need an account; and the
// regional ones (overpass.maprva.org covers Virginia only, so a park
// elsewhere would get an empty, not a failed, answer). `PARKS_OVERPASS_URL`
// replaces the list for one run, e.g. with a keyed or self-hosted instance.
//
// Every instance runs the same Overpass software over the same planet data;
// they differ only in how recent their copy is. So the answer records which
// instance gave it and its `osm3s.timestamp_osm_base` (the OSM data date),
// and nothing else about a result depends on which instance answered.
//
// Failover: HTTP 5xx, 408 and 429, a network error or a timeout, a body that
// is not JSON (an instance's HTML error page), and a JSON body whose
// `remark` reports a runtime error (Overpass answers 200 with whatever it had
// gathered when a query times out or runs out of memory, so that body is
// partial data, not an answer). Not failed over: any other 4xx (a bad query
// fails the same everywhere). An instance that answered 429 or sent
// `Retry-After` is not asked again before that wait is over, at least the 30
// s the Overpass usage policy asks for after a 429; meanwhile the next
// instance is tried.

import { backoffMs, retryableStatus } from './fetch_retry.mjs';

/** The public instances tried in order, unless `PARKS_OVERPASS_URL` is set. */
export const OVERPASS_ENDPOINTS = Object.freeze([
	'https://maps.mail.ru/osm/tools/overpass/api/interpreter',
	'https://overpass.private.coffee/api/interpreter',
]);

/** The env var that replaces `OVERPASS_ENDPOINTS`: one URL, or several comma-separated. */
export const OVERPASS_URL_ENV = 'PARKS_OVERPASS_URL';

/** Passes over the whole list before giving up. */
export const MAX_PASSES = 4;

/** The Overpass usage policy's pause after a 429, when no `Retry-After` says otherwise. */
export const RATE_LIMIT_PAUSE_MS = 30_000;

/** A query's own server-side budget is `[timeout:180]`; allow for the transfer. */
export const OVERPASS_TIMEOUT_MS = 240_000;

/**
 * The instances to try: `PARKS_OVERPASS_URL` when set, else the defaults.
 *
 * @param {Record<string, string | undefined>} [env]
 * @returns {string[]}
 */
export function overpassEndpoints(env = process.env) {
	const override = env[OVERPASS_URL_ENV]?.trim();
	if (!override) return [...OVERPASS_ENDPOINTS];
	const urls = override.split(',').map((u) => u.trim()).filter(Boolean);
	for (const u of urls) {
		const parsed = URL.canParse(u) ? new URL(u) : null;
		if (!parsed || (parsed.protocol !== 'https:' && parsed.protocol !== 'http:')) {
			throw new Error(`${OVERPASS_URL_ENV}: "${u}" is not an http(s) URL`);
		}
	}
	return urls;
}

/**
 * Run one Overpass QL query (POSTed as `data=`), failing over between
 * instances. Returns the parsed body, the instance that answered and its OSM
 * data date.
 *
 * @param {string} query
 * @param {{
 *   endpoints?: string[],
 *   userAgent: string,
 *   fetchImpl?: typeof fetch,
 *   sleep?: (ms: number) => Promise<void>,
 *   now?: () => number,
 *   random?: () => number,
 *   maxPasses?: number,
 *   timeoutMs?: number,
 *   onFailover?: (info: { endpoint: string, cause: string, waitMs: number }) => void,
 * }} opts
 * @returns {Promise<{ body: any, endpoint: string, osmBase: string | null }>}
 */
export async function fetchOverpass(query, opts) {
	const {
		endpoints = overpassEndpoints(),
		userAgent,
		fetchImpl = fetch,
		sleep = (ms) => new Promise((r) => setTimeout(r, ms)),
		now = Date.now,
		random = Math.random,
		maxPasses = MAX_PASSES,
		timeoutMs = OVERPASS_TIMEOUT_MS,
		onFailover = () => {},
	} = opts;
	if (endpoints.length === 0) throw new Error('fetchOverpass: no Overpass endpoints');
	const body = new URLSearchParams({ data: query }).toString();
	/** Per instance: the earliest time it may be asked again. */
	const notBefore = new Map(endpoints.map((e) => [e, 0]));
	/** @type {string[]} */
	const causes = [];
	for (let pass = 1; pass <= maxPasses; pass++) {
		for (const endpoint of endpoints) {
			const waitFor = (notBefore.get(endpoint) ?? 0) - now();
			if (waitFor > 0) await sleep(waitFor);
			/** @type {string} */
			let cause;
			/** @type {string | null} */
			let retryAfter = null;
			let rateLimited = false;
			try {
				const res = await fetchImpl(endpoint, {
					method: 'POST',
					headers: { 'User-Agent': userAgent, 'Content-Type': 'application/x-www-form-urlencoded' },
					body,
					signal: AbortSignal.timeout(timeoutMs),
				});
				if (res.ok) {
					const parsed = parseBody(await res.text());
					if (parsed.ok) {
						return { body: parsed.body, endpoint, osmBase: parsed.body?.osm3s?.timestamp_osm_base ?? null };
					}
					cause = parsed.cause;
				} else {
					cause = `HTTP ${res.status}`;
					if (!retryableStatus(res.status)) throw new FatalOverpassError(`Overpass ${endpoint} -> ${cause}`);
					retryAfter = res.headers.get('retry-after');
					rateLimited = res.status === 429;
				}
			} catch (err) {
				if (err instanceof FatalOverpassError) throw err;
				cause = err instanceof Error && err.name === 'TimeoutError' ? `no answer within ${timeoutMs / 1000} s` : describe(err);
			}
			causes.push(`${endpoint}: ${cause}`);
			let waitMs = backoffMs(pass, { retryAfter, random, now: now() });
			if (rateLimited) waitMs = Math.max(waitMs, RATE_LIMIT_PAUSE_MS);
			notBefore.set(endpoint, now() + waitMs);
			onFailover({ endpoint, cause, waitMs });
		}
	}
	throw new Error(
		`Overpass: every instance failed after ${maxPasses} passes (set ${OVERPASS_URL_ENV} to use another); last causes:\n  ${causes.slice(-endpoints.length).join('\n  ')}`,
	);
}

/**
 * @param {string} text
 * @returns {{ ok: true, body: any } | { ok: false, cause: string }}
 */
function parseBody(text) {
	if (text.trim() === '') return { ok: false, cause: 'HTTP 200 with an empty body' };
	/** @type {any} */
	let body;
	try {
		body = JSON.parse(text);
	} catch {
		return { ok: false, cause: `HTTP 200 with a body that is not JSON: ${text.trim().slice(0, 80)}` };
	}
	if (typeof body?.remark === 'string' && /runtime error/i.test(body.remark)) {
		return { ok: false, cause: `partial answer: ${body.remark}` };
	}
	return { ok: true, body };
}

/** A fetch error with its cause (undici hides ECONNRESET in `cause`). @param {unknown} err */
function describe(err) {
	if (!(err instanceof Error)) return String(err);
	const inner = /** @type {any} */ (err).cause;
	return inner ? `${err.message} (${inner.code ?? inner.message ?? inner})` : String(err);
}

/** A failure no other instance can fix: thrown straight out. */
class FatalOverpassError extends Error {}
