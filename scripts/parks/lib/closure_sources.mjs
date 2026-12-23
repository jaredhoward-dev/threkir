// Reading the pages a park spec cites (issue #1647, decisions § 3206): one
// request at a time with a pause per host, robots.txt honoured on every host
// a redirect reaches, a deadline and a size cap, and the page reduced to
// plain text. What comes back is untrusted: it is only ever text to match.

export const USER_AGENT = 'park-closure-dates/1.0';
export const ROBOTS_TOKEN = 'park-closure-dates';
export const TIMEOUT_MS = 30_000;
export const MAX_BYTES = 3_000_000;
export const MAX_ROBOTS_BYTES = 500_000;
export const HOST_PAUSE_MS = 2_000;
export const MAX_CRAWL_DELAY_MS = 30_000;
const MAX_REDIRECTS = 5;
const MIN_TEXT_CHARS = 200;

/**
 * @typedef {{ allow: boolean, path: string }} RobotsRule
 * @typedef {{ rules: RobotsRule[], crawlDelayMs: number }} Robots
 * @typedef {{ blocks: string[], error: null } | { blocks: null, error: string }} PageText
 */

/**
 * The rules that apply to us (RFC 9309): the groups naming our token, else
 * the `*` groups.
 *
 * @param {string} text
 * @returns {Robots}
 */
export function parseRobots(text) {
	/** @type {{ agents: string[], rules: RobotsRule[], delayMs: number }[]} */
	const groups = [];
	let inAgents = false;
	for (const raw of text.split(/\r\n|\r|\n/)) {
		const line = raw.split('#', 1)[0];
		const colon = line.indexOf(':');
		if (colon < 0) continue;
		const field = line.slice(0, colon).trim().toLowerCase();
		const value = line.slice(colon + 1).trim();
		if (field === 'user-agent') {
			if (!inAgents) groups.push({ agents: [], rules: [], delayMs: 0 });
			groups[groups.length - 1].agents.push(value.toLowerCase());
			inAgents = true;
			continue;
		}
		const group = groups[groups.length - 1];
		if (field !== 'allow' && field !== 'disallow' && field !== 'crawl-delay') continue;
		inAgents = false;
		if (group === undefined) continue;
		if (field === 'crawl-delay') {
			if (/^\d+(?:\.\d+)?$/.test(value)) group.delayMs = Number(value) * 1000;
		} else if (value !== '') group.rules.push({ allow: field === 'allow', path: value });
	}
	const named = groups.filter((g) => g.agents.includes(ROBOTS_TOKEN));
	const ours = named.length > 0 ? named : groups.filter((g) => g.agents.includes('*'));
	return { rules: ours.flatMap((g) => g.rules), crawlDelayMs: Math.max(0, ...ours.map((g) => g.delayMs)) };
}

/** @param {string} pattern @param {string} path */
function ruleMatches(pattern, path) {
	const anchored = pattern.endsWith('$');
	const parts = (anchored ? pattern.slice(0, -1) : pattern).split('*');
	if (!path.startsWith(parts[0])) return false;
	let at = parts[0].length;
	for (let i = 1; i < parts.length; i++) {
		if (anchored && i === parts.length - 1) return path.length - parts[i].length >= at && path.endsWith(parts[i]);
		const found = path.indexOf(parts[i], at);
		if (found < 0) return false;
		at = found + parts[i].length;
	}
	return !anchored || at === path.length;
}

/** @param {Robots} robots @param {string} path the URL's path and query */
export function robotsAllows(robots, path) {
	/** @type {RobotsRule | null} */
	let best = null;
	for (const rule of robots.rules) {
		if (!ruleMatches(rule.path, path)) continue;
		if (best === null || rule.path.length > best.path.length || (rule.path.length === best.path.length && rule.allow)) best = rule;
	}
	return best === null || best.allow;
}

/** @type {Record<string, string>} */
const ENTITIES = { amp: '&', lt: '<', gt: '>', quot: '"', apos: "'", nbsp: ' ', ndash: '\u2013', mdash: '\u2014', rsquo: '\u2019', lsquo: '\u2018', ldquo: '\u201c', rdquo: '\u201d' };

/** @param {string} text */
function decodeEntities(text) {
	return text.replaceAll(/&(?:#(\d{1,7})|#x([0-9a-f]{1,6})|([a-z]{2,8}));/gi, (whole, dec, hex, name) => {
		if (name !== undefined) return ENTITIES[name.toLowerCase()] ?? whole;
		const code = dec !== undefined ? Number(dec) : Number.parseInt(hex, 16);
		return code > 0 && code <= 0x10ffff && !(code >= 0xd800 && code <= 0xdfff) ? String.fromCodePoint(code) : ' ';
	});
}

/** @param {string} html @param {string} open @param {string} close drops every span from `open` to the end of the `close` tag */
function dropSpans(html, open, close) {
	const lowerHtml = html.toLowerCase();
	let out = '';
	let at = 0;
	for (;;) {
		const start = lowerHtml.indexOf(open, at);
		if (start < 0) return out + html.slice(at);
		out += `${html.slice(at, start)} `;
		const closing = lowerHtml.indexOf(close, start + open.length);
		const end = closing < 0 ? -1 : html.indexOf('>', closing);
		if (end < 0) return out;
		at = end + 1;
	}
}

/**
 * A page's text, one block element each.
 *
 * @param {string} html
 * @returns {string[]}
 */
export function htmlBlocks(html) {
	let text = dropSpans(html, '<!--', '-->');
	for (const tag of ['script', 'style', 'noscript', 'svg', 'template']) text = dropSpans(text, `<${tag}`, `</${tag}`);
	return text
		.replaceAll(/\s+/g, ' ')
		.replaceAll(/<\/?(?:p|div|li|ul|ol|dl|dt|dd|tr|td|th|table|h[1-6]|br|hr|section|article|header|footer|main|nav|aside|title|option|button|figcaption|blockquote)\b[^<>]*>/gi, '\n')
		.replaceAll(/<[^<>]*>/g, ' ')
		.split('\n')
		.map((block) => decodeEntities(block).replaceAll(/\s+/g, ' ').trim())
		.filter((block) => block !== '');
}

/** @param {URL} url */
function refusedUrl(url) {
	if (url.protocol !== 'https:') return 'not an https address';
	if (url.username !== '' || url.password !== '' || url.port !== '') return 'an address with a login or a port';
	if (!/^(?:[a-z0-9-]+\.)+[a-z][a-z0-9-]*$/.test(url.hostname) || /\.(?:local|internal|localhost)$/.test(url.hostname)) return 'not a public host name';
	return null;
}

/** @param {Response} res @param {number} maxBytes */
async function readCapped(res, maxBytes) {
	if (res.body === null) return '';
	const reader = res.body.getReader();
	/** @type {Uint8Array[]} */
	const chunks = [];
	let size = 0;
	for (;;) {
		const { done, value } = await reader.read();
		if (done) break;
		size += value.byteLength;
		if (size > maxBytes) {
			await reader.cancel();
			throw new Error(`larger than ${maxBytes} bytes`);
		}
		chunks.push(value);
	}
	return new TextDecoder().decode(Buffer.concat(chunks));
}

/**
 * A reader that fetches each address once per run and keeps to the rules
 * above. It never throws: a page it could not read is an `error`.
 *
 * @param {{ fetchImpl?: typeof fetch, sleep?: (ms: number) => Promise<void>, now?: () => number }} [opts]
 * @returns {(url: string) => Promise<PageText>}
 */
export function pageReader({ fetchImpl = fetch, sleep = (ms) => new Promise((r) => setTimeout(r, ms)), now = Date.now } = {}) {
	/** @type {Map<string, PageText>} */
	const pages = new Map();
	/** @type {Map<string, Robots | string>} */
	const robotsByOrigin = new Map();
	/** @type {Map<string, number>} */
	const lastRequest = new Map();

	/** @param {URL} url @param {number} pauseMs */
	async function request(url, pauseMs) {
		const last = lastRequest.get(url.host);
		if (last !== undefined) await sleep(Math.max(0, last + pauseMs - now()));
		try {
			return await fetchImpl(url.href, {
				redirect: 'manual',
				headers: { 'User-Agent': USER_AGENT, Accept: 'text/html, text/plain;q=0.9' },
				signal: AbortSignal.timeout(TIMEOUT_MS),
			});
		} finally {
			lastRequest.set(url.host, now());
		}
	}

	/** @param {URL} from @param {Response} res */
	async function redirectTarget(from, res) {
		await res.body?.cancel();
		const location = res.headers.get('location');
		if (location === null) throw new Error(`HTTP ${res.status} with no address`);
		const next = new URL(location, from);
		const refused = refusedUrl(next);
		if (refused !== null) throw new Error(`redirected to ${refused}`);
		return next;
	}

	/** @param {number} status */
	const redirects = (status) => status >= 300 && status < 400 && status !== 304;

	/** @param {URL} page @returns {Promise<Robots | string>} the rules, or why they could not be read */
	async function robotsFor(page) {
		const known = robotsByOrigin.get(page.origin);
		if (known !== undefined) return known;
		/** @type {Robots | string} */
		let robots;
		try {
			let url = new URL('/robots.txt', page);
			let res = await request(url, HOST_PAUSE_MS);
			for (let hops = 0; redirects(res.status); hops++) {
				if (hops === MAX_REDIRECTS) throw new Error('too many redirects');
				url = await redirectTarget(url, res);
				res = await request(url, HOST_PAUSE_MS);
			}
			if (res.ok) robots = parseRobots(await readCapped(res, MAX_ROBOTS_BYTES));
			else {
				await res.body?.cancel();
				robots = res.status >= 400 && res.status < 500 && res.status !== 429 ? { rules: [], crawlDelayMs: 0 } : `robots.txt answered HTTP ${res.status}`;
			}
		} catch (err) {
			robots = `robots.txt could not be read: ${reason(err)}`;
		}
		robotsByOrigin.set(page.origin, robots);
		return robots;
	}

	/** @param {string} address @returns {Promise<PageText>} */
	async function read(address) {
		let url = new URL(address);
		const refused = refusedUrl(url);
		if (refused !== null) throw new Error(refused);
		for (let hops = 0; hops <= MAX_REDIRECTS; hops++) {
			const robots = await robotsFor(url);
			if (typeof robots === 'string') throw new Error(robots);
			if (!robotsAllows(robots, url.pathname + url.search)) throw new Error('robots.txt does not allow it');
			if (robots.crawlDelayMs > MAX_CRAWL_DELAY_MS) throw new Error('robots.txt asks for a longer pause than this job waits');
			const res = await request(url, Math.max(HOST_PAUSE_MS, robots.crawlDelayMs));
			if (redirects(res.status)) {
				url = await redirectTarget(url, res);
				continue;
			}
			const type = (res.headers.get('content-type') ?? '').split(';', 1)[0].trim().toLowerCase();
			if (!res.ok || !['text/html', 'application/xhtml+xml', 'text/plain'].includes(type)) {
				await res.body?.cancel();
				throw new Error(res.ok ? `not a page this job can read (${type || 'no content type'})` : `HTTP ${res.status}`);
			}
			const body = await readCapped(res, MAX_BYTES);
			const blocks = type === 'text/plain' ? body.split(/\n\s*\n/).map((b) => b.replaceAll(/\s+/g, ' ').trim()) : htmlBlocks(body);
			if (blocks.join('').length < MIN_TEXT_CHARS) throw new Error('almost no text on the page');
			return { blocks, error: null };
		}
		throw new Error('too many redirects');
	}

	return async (address) => {
		const known = pages.get(address);
		if (known !== undefined) return known;
		/** @type {PageText} */
		let page;
		try {
			page = await read(address);
		} catch (err) {
			page = { blocks: null, error: reason(err) };
		}
		pages.set(address, page);
		return page;
	};
}

/** @param {unknown} err */
function reason(err) {
	if (!(err instanceof Error)) return String(err);
	return err.name === 'TimeoutError' ? `no answer within ${TIMEOUT_MS / 1000} s` : err.message;
}
