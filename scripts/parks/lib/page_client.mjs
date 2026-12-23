// The one client for reading park websites (issue #1647), shared by the
// closure page check (decisions § 3205) and the closure dates check (§ 3206):
// one page at a time, a wait between two requests to one host, robots.txt
// obeyed, one deadline for an answer and its body, a size limit, and no
// retries (the next run is the retry). Each job passes its own user agent, so
// a site can tell them apart and refuse either by name in robots.txt.
//
// A redirect is followed only when it is the same page under the same site
// (http to https, `www.`, a trailing slash, letter case). Any other redirect
// is a page that moved, reported and not read: its new address belongs in the
// park's spec, and a site cannot send this check to an address nobody chose.

export const HOST_DELAY_MS = 5_000;
/** A site that asks for a longer wait than this between requests is not read. */
export const MAX_CRAWL_DELAY_MS = 30_000;
export const TIMEOUT_MS = 30_000;
export const MAX_BYTES = 3_000_000;
const MAX_ROBOTS_BYTES = 500_000;
const MAX_REDIRECTS = 3;

/**
 * @typedef {{ status: 'ok', type: 'html' | 'text', body: string, etag: string | null, lastModified: string | null } | { status: 'not_modified' } | { status: 'not_checked', reason: 'refused' | 'robots' | 'moved' | 'gone' | 'unreadable' | 'failed', detail: string }} Fetched
 * @typedef {{ allow: boolean, path: string }} RobotsRule
 * @typedef {{ rules: RobotsRule[], delayMs: number }} Robots
 */

/** @param {string} pattern a robots.txt path, `*` and a final `$` included @param {string} path */
function robotsMatch(pattern, path) {
	const anchored = pattern.endsWith('$');
	const parts = (anchored ? pattern.slice(0, -1) : pattern).split('*');
	if (!path.startsWith(parts[0])) return false;
	let at = parts[0].length;
	if (parts.length === 1) return !anchored || at === path.length;
	for (const part of parts.slice(1, -1)) {
		const found = path.indexOf(part, at);
		if (found === -1) return false;
		at = found + part.length;
	}
	const last = parts[parts.length - 1];
	return anchored ? path.length - last.length >= at && path.endsWith(last) : path.indexOf(last, at) !== -1;
}

/**
 * The rules for this check: the group that names it, or else the `*` group
 * (RFC 9309), with several groups of one name read as one.
 *
 * @param {string} text
 * @param {string} name the job's name in its user agent, before the version
 * @returns {Robots}
 */
export function parseRobots(text, name) {
	/** @type {Map<string, Robots>} */
	const groups = new Map();
	/** @type {string[]} */
	let agents = [];
	let inRules = false;
	for (const raw of text.split(/\r\n?|\n/)) {
		const line = raw.split('#', 1)[0];
		const colon = line.indexOf(':');
		if (colon === -1) continue;
		const key = line.slice(0, colon).trim().toLowerCase();
		const value = line.slice(colon + 1).trim();
		if (key === 'user-agent') {
			if (inRules) agents = [];
			inRules = false;
			agents.push(value.toLowerCase());
			continue;
		}
		if (key !== 'allow' && key !== 'disallow' && key !== 'crawl-delay') continue;
		inRules = true;
		for (const agent of agents) {
			const group = groups.get(agent) ?? { rules: [], delayMs: 0 };
			groups.set(agent, group);
			if (key === 'crawl-delay') {
				if (/^\d+(?:\.\d+)?$/.test(value)) group.delayMs = Math.max(group.delayMs, Number(value) * 1000);
			} else if (value !== '') group.rules.push({ allow: key === 'allow', path: value });
		}
	}
	return groups.get(name.toLowerCase()) ?? groups.get('*') ?? { rules: [], delayMs: 0 };
}

/** The longest matching rule decides, and a tie allows. @param {Robots} robots @param {string} path */
export function robotsAllow(robots, path) {
	let best = -1;
	let allow = true;
	for (const rule of robots.rules) {
		if (rule.path.length < best || !robotsMatch(rule.path, path)) continue;
		allow = rule.path.length === best ? allow || rule.allow : rule.allow;
		best = rule.path.length;
	}
	return allow;
}

/**
 * Why an address is never requested, or null. Asked of the first address and
 * of every hop.
 *
 * @param {URL} url
 */
function refusedAddress(url) {
	if (url.protocol !== 'https:') return 'not an https address';
	if (url.username !== '' || url.password !== '' || url.port !== '') return 'an address with a login or a port';
	if (!/^(?:[a-z0-9-]+\.)+[a-z][a-z0-9-]*$/.test(url.hostname) || /\.(?:local|internal|localhost)$/.test(url.hostname)) return 'not a public host name';
	return null;
}

/** @param {URL} from @param {URL} to */
export function isSamePage(from, to) {
	/** @param {URL} u */
	const site = (u) => u.hostname.replace(/^www\./, '');
	/** @param {URL} u */
	const page = (u) => `${u.pathname.replace(/\/+$/, '')}${u.search}`.toLowerCase();
	return refusedAddress(to) === null && site(from) === site(to) && page(from) === page(to);
}

/**
 * The body as text, or null past the limit. Read as it arrives, so a page
 * with no stated length cannot fill the memory.
 *
 * @param {Response} response
 * @param {number} max
 */
async function readCapped(response, max) {
	if (response.body === null) return '';
	const charset = /charset="?([\w-]+)/i.exec(response.headers.get('content-type') ?? '')?.[1] ?? 'utf-8';
	/** @type {Uint8Array[]} */
	const chunks = [];
	let size = 0;
	for await (const chunk of /** @type {AsyncIterable<Uint8Array>} */ (/** @type {unknown} */ (response.body))) {
		size += chunk.length;
		if (size > max) return null;
		chunks.push(chunk);
	}
	const bytes = Buffer.concat(chunks);
	try {
		return new TextDecoder(charset).decode(bytes);
	} catch {
		return new TextDecoder().decode(bytes);
	}
}

/** @param {unknown} err @param {number} timeoutMs */
function faultOf(err, timeoutMs) {
	const e = /** @type {{ name?: string, message?: string, cause?: { code?: string } }} */ (err);
	return e.name === 'TimeoutError' ? `no answer in ${timeoutMs / 1000} s` : (e.cause?.code ?? e.message ?? String(err));
}

/**
 * A client that reads pages in turn. Ask it for one page at a time.
 *
 * @param {object} opts
 * @param {string} opts.userAgent `<job>/<version>`, naming the job and nobody: no project, account or address
 * @param {boolean} [opts.plainText] take a `text/plain` answer too
 * @param {typeof globalThis.fetch} [opts.fetch]
 * @param {(ms: number) => Promise<void>} [opts.sleep]
 * @param {() => number} [opts.now]
 * @param {number} [opts.timeoutMs]
 */
export function createPageClient({ userAgent, plainText = false, fetch = globalThis.fetch, sleep = (ms) => new Promise((r) => setTimeout(r, ms)), now = Date.now, timeoutMs = TIMEOUT_MS }) {
	/** @type {Map<string, Robots | string>} a string is why the file could not be read */
	const robotsByHost = new Map();
	/** @type {Map<string, number>} */
	const lastRequest = new Map();

	/** @param {URL} url @param {Record<string, string>} headers */
	async function request(url, headers) {
		const robots = robotsByHost.get(url.host);
		const delay = Math.max(HOST_DELAY_MS, robots !== undefined && typeof robots !== 'string' ? robots.delayMs : 0);
		const last = lastRequest.get(url.host);
		if (last !== undefined && now() - last < delay) await sleep(delay - (now() - last));
		try {
			return await fetch(url, { redirect: 'manual', signal: AbortSignal.timeout(timeoutMs), headers: { 'User-Agent': userAgent, ...headers } });
		} finally {
			lastRequest.set(url.host, now());
		}
	}

	/** @param {Response} response */
	const discard = async (response) => {
		await response.body?.cancel().catch(() => {});
	};

	/**
	 * Follows a redirect to the same page; anything else is handed back.
	 *
	 * @param {URL} start
	 * @param {Record<string, string>} headers
	 * @param {(url: URL) => Promise<Extract<Fetched, { status: 'not_checked' }> | null>} [check] asked before each request
	 * @returns {Promise<{ response: Response } | { movedTo: string } | Extract<Fetched, { status: 'not_checked' }>>}
	 */
	async function follow(start, headers, check = async () => null) {
		let url = start;
		for (let hop = 0; hop <= MAX_REDIRECTS; hop++) {
			const refused = refusedAddress(url);
			if (refused !== null) return { status: 'not_checked', reason: 'failed', detail: refused };
			const stop = await check(url);
			if (stop !== null) return stop;
			const response = await request(url, headers);
			const location = response.headers.get('location');
			if (![301, 302, 303, 307, 308].includes(response.status) || location === null) return { response };
			await discard(response);
			if (!URL.canParse(location, url)) return { status: 'not_checked', reason: 'failed', detail: 'a redirect to an address that is not one' };
			const to = new URL(location, url);
			if (to.protocol === 'http:') to.protocol = 'https:';
			if (!isSamePage(start, to)) return { movedTo: to.href };
			url = to;
		}
		return { status: 'not_checked', reason: 'failed', detail: `more than ${MAX_REDIRECTS} redirects` };
	}

	/** RFC 9309: no file (any 4xx) allows all; a file that cannot be had allows nothing. @param {URL} url @returns {Promise<Robots | string>} */
	async function robotsFor(url) {
		const known = robotsByHost.get(url.host);
		if (known !== undefined) return known;
		/** @type {Robots | string} */
		let robots;
		try {
			const answer = await follow(new URL('/robots.txt', url), {});
			if (!('response' in answer)) robots = 'movedTo' in answer ? 'robots.txt redirects elsewhere' : answer.detail;
			else if (answer.response.status === 200) {
				const text = await readCapped(answer.response, MAX_ROBOTS_BYTES);
				robots = text === null ? 'robots.txt is too large' : parseRobots(text, userAgent.split('/', 1)[0]);
			} else {
				await discard(answer.response);
				robots = answer.response.status >= 400 && answer.response.status < 500 && answer.response.status !== 429 ? { rules: [], delayMs: 0 } : `robots.txt answered HTTP ${answer.response.status}`;
			}
		} catch (err) {
			robots = `robots.txt: ${faultOf(err, timeoutMs)}`;
		}
		robotsByHost.set(url.host, robots);
		return robots;
	}

	/**
	 * @param {string} address
	 * @param {{ etag?: string | null, lastModified?: string | null }} [validators] of the copy already read
	 * @returns {Promise<Fetched>}
	 */
	async function getPage(address, { etag = null, lastModified = null } = {}) {
		/** @type {Record<string, string>} */
		const headers = { Accept: plainText ? 'text/html, text/plain;q=0.9' : 'text/html' };
		if (etag !== null) headers['If-None-Match'] = etag;
		if (lastModified !== null) headers['If-Modified-Since'] = lastModified;
		try {
			const answer = await follow(new URL(address), headers, async (url) => {
				const robots = await robotsFor(url);
				if (typeof robots === 'string') return { status: 'not_checked', reason: 'failed', detail: robots };
				if (!robotsAllow(robots, `${url.pathname}${url.search}`)) return { status: 'not_checked', reason: 'robots', detail: `robots.txt disallows ${url.pathname}` };
				return robots.delayMs > MAX_CRAWL_DELAY_MS ? { status: 'not_checked', reason: 'robots', detail: `robots.txt asks for ${robots.delayMs / 1000} s between requests, longer than this job waits` } : null;
			});
			if ('movedTo' in answer) return { status: 'not_checked', reason: 'moved', detail: `redirects to ${answer.movedTo}` };
			if (!('response' in answer)) return answer;
			const { response } = answer;
			const { status } = response;
			if (status === 304 && (etag !== null || lastModified !== null)) {
				await discard(response);
				return { status: 'not_modified' };
			}
			if (status !== 200) {
				await discard(response);
				const reason = [401, 403, 451].includes(status) ? 'refused' : [404, 410].includes(status) ? 'gone' : 'failed';
				return { status: 'not_checked', reason, detail: `HTTP ${status}` };
			}
			const type = response.headers.get('content-type') ?? '';
			const isText = plainText && /^text\/plain\b/i.test(type);
			if (!isText && !/^(?:text\/html|application\/xhtml\+xml)\b/i.test(type)) {
				await discard(response);
				return { status: 'not_checked', reason: 'unreadable', detail: `not a web page (${type.slice(0, 80) || 'no content type'})` };
			}
			const body = await readCapped(response, MAX_BYTES);
			if (body === null) return { status: 'not_checked', reason: 'unreadable', detail: `over ${MAX_BYTES / 1e6} MB` };
			return { status: 'ok', type: isText ? 'text' : 'html', body, etag: response.headers.get('etag'), lastModified: response.headers.get('last-modified') };
		} catch (err) {
			return { status: 'not_checked', reason: 'failed', detail: faultOf(err, timeoutMs) };
		}
	}

	return { getPage };
}
