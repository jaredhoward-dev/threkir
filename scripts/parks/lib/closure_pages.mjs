// The closure page check for parks whose land manager has no closure feed
// (issue #1647, decisions § 3205): which pages a park has, the notices on a
// page, how they differ from the park's stored baseline, and the report.
// Pure. The requests are in page_client.mjs, the run in
// ../watch_closure_pages.mjs.
//
// Two rules hold everywhere here. A page that could not be read is "not
// checked", never "unchanged". And nothing here opens or closes a course: a
// change asks a person to look.

import { createHash } from 'node:crypto';

import { MIN_PAGE_TEXT, plainLine, textBlocks } from './page_text.mjs';

/** A park's baseline, beside its `park.json`. */
export const CLOSURE_PAGES_FILE = 'closure_pages.json';
export const MAX_NOTICES = 400;
export const QUOTE_LENGTH = 160;
/** Days a page may go unread before a person is told, whatever the reason. */
export const UNREAD_DAYS = 28;
const REPORT_QUOTES = 3;
/** Under GitHub's 65,536 characters for a pull request body or a comment. */
const MAX_REPORT = 60_000;

/**
 * `dcr_alert`: the element Virginia State Parks keeps for a park's alerts, and
 * the closure lines of the box beside it. `closure_page`: every line of a page
 * whose address says it is about closures (its `main` element, or without one
 * every line that is not a menu's short label). `closure_lines`: only the lines of
 * any other page that speak of a closure. The number moves when a reader's
 * output changes, which makes the next read of each page a first read.
 *
 * @typedef {'dcr_alert/1' | 'closure_page/1' | 'closure_lines/1'} Reader
 * @typedef {{ sha: string, quote: string }} Notice
 * @typedef {'refused' | 'robots' | 'moved' | 'gone' | 'no_alert_block' | 'unreadable'} LastingReason
 * @typedef {LastingReason | 'failed'} NotCheckedReason `failed` is a fault that may pass by the next run
 * @typedef {{ url: string, reader: Reader }} WatchedPage
 * @typedef {{ url: string, reader: Reader, read_at: string | null, etag: string | null, last_modified: string | null, notices: Notice[], not_checked: { reason: NotCheckedReason, detail: string, since: string } | null }} StoredPage
 * @typedef {{ status: 'read', notices: Notice[], etag: string | null, lastModified: string | null } | { status: 'not_modified' } | { status: 'not_checked', reason: NotCheckedReason, detail: string }} PageResult
 * @typedef {{ last_read: string | null, failing_since: string | null }} PageHistory the day a run last read the page, and the first day of the failures since, null while it reads
 * @typedef {{ region: string, park: string }} ParkRef
 * @typedef {{ kind: 'changed', added: Notice[], removed: Notice[] } | { kind: 'first_read', notices: Notice[] } | { kind: 'unchanged' } | { kind: 'not_checked', reason: NotCheckedReason, detail: string, isNew: boolean, failingSince: string | null }} Verdict
 * @typedef {ParkRef & { url: string, verdict: Verdict }} Finding
 */

const REASONS = ['refused', 'robots', 'moved', 'gone', 'no_alert_block', 'unreadable', 'failed'];
const READERS = ['dcr_alert/1', 'closure_page/1', 'closure_lines/1'];

const NOT_A_PAGE = /\.(?:pdf|jpe?g|png|gif|webp|svg|json|geojson|xml|kml|kmz|gpx|zip|csv)$/i;
/** Map data, archives and booking systems a spec cites for its line, never for a closure. */
const NOT_A_MANAGER = /(?:^|\.)(?:openstreetmap\.org|github\.com|archive\.org|arcgis\.com|recreation\.gov|amazonaws\.com)$/;
const CLOSURE_PATH = /(?:closure|detour|alert|trail-status|trail-updates|\/conditions\/)/i;
const CLOSURE_WORDS = /\b(?:clos(?:ed?|es|ing|ures?)|detours?|re-?open(?:s|ed|ing)?|impassable|wash(?:ed)?[ -]?out|flood(?:ed|ing)?|prescribed (?:burn|fire)|evacuat\w*|off[ -]limits|storm damage)\b/i;
/** Text a bot check or an error page shows with a 200. */
const BLOCK_PAGE = /\b(?:checking your browser|verify (?:that )?you are (?:a )?human|enable javascript and cookies|request unsuccessful|access denied|pardon our interruption)\b/i;

const DATE = '(?:(?:mon|tues?|wed(?:nes)?|thu(?:rs)?|fri|sat(?:ur)?|sun)(?:day)?,? )?(?:(?:jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)[a-z]*\\.? \\d{1,2},? \\d{4}|\\d{1,2}[/.-]\\d{1,2}[/.-]\\d{2,4}|\\d{4}-\\d{2}-\\d{2})';
/** "Last updated on ...": says when the page was saved, not when a trail is shut. */
const STAMP = new RegExp(`(?:(?:this |the )?page )?(?:was )?(?:last )?(?:updated|modified|reviewed|published|posted)(?: on| at| as of)?:? ?${DATE}(?:,? (?:at )?\\d{1,2}:\\d{2}(?::\\d{2})?(?: ?[ap]\\.?m\\.?)?)?`, 'gi');
const AGO = /\b(?:\d+|an?) (?:second|minute|hour|day|week|month)s? ago\b/gi;
/** The state of an opening-hours widget at the moment of the request. */
const HOURS_WIDGET = /^(?:we are |we're |currently |now )?(?:open|closed)(?: now| today)?(?: until \d{1,2}(?::\d{2})? ?[ap]\.?m)?[.!]?$/i;
/** A weather widget's reading at the moment of the request. */
const TEMPERATURE = /^[-−]?\d{1,3} ?°(?: ?[CF])?$/i;
/** Session tokens and cache-busters: a long run with a digit in it. */
const TOKEN = /\b(?=[a-z0-9_-]*\d)[a-z0-9_-]{24,}\b/gi;

/**
 * What a notice is compared by: its words and numbers, without the save date,
 * tokens, letter case or punctuation. Empty when nothing is left.
 *
 * @param {string} line
 */
export function noticeKey(line) {
	if (HOURS_WIDGET.test(line) || TEMPERATURE.test(line)) return '';
	return line
		.replace(STAMP, ' ')
		.replace(AGO, ' ')
		.replace(TOKEN, ' ')
		.toLowerCase()
		.replace(/[’‘']/g, '')
		.replace(/[^\p{L}\p{N}]+/gu, ' ')
		.trim();
}

/** @param {string} text @param {number} max */
function clip(text, max) {
	const chars = [...text];
	return chars.length <= max ? text : `${chars.slice(0, max - 1).join('').trimEnd()}…`;
}

/** @param {string[]} lines @returns {Notice[]} */
function toNotices(lines) {
	/** @type {Map<string, Notice>} */
	const notices = new Map();
	for (const line of lines) {
		const key = noticeKey(line);
		if (key === '') continue;
		const sha = createHash('sha256').update(key).digest('hex').slice(0, 16);
		if (!notices.has(sha)) notices.set(sha, { sha, quote: clip(line, QUOTE_LENGTH) });
	}
	return [...notices.values()];
}

/**
 * The notices on a fetched page, or why it cannot be read as one.
 *
 * @param {string} html
 * @param {Reader} reader
 * @returns {{ notices: Notice[] } | { reason: 'no_alert_block' | 'unreadable', detail: string }}
 */
export function readNotices(html, reader) {
	const all = textBlocks(html) ?? [];
	const length = all.reduce((sum, line) => sum + line.length, 0);
	if (length < MIN_PAGE_TEXT) return { reason: 'unreadable', detail: `the page has ${length} characters of text: it is drawn by a script, or is not the page` };
	if (length < 2_000 && all.some((line) => BLOCK_PAGE.test(line))) return { reason: 'unreadable', detail: 'the site answered with a browser check' };

	/** @type {string[]} */
	let lines;
	if (reader === 'dcr_alert/1') {
		const alert = textBlocks(html, { id: 'alert' });
		if (alert === null) return { reason: 'no_alert_block', detail: 'the page no longer has the element its alerts are in' };
		const beside = textBlocks(html, { id: 'know_before_you_go' }) ?? [];
		lines = [...alert, ...beside.filter((line) => CLOSURE_WORDS.test(line))];
	} else if (reader === 'closure_page/1') lines = textBlocks(html, { tag: 'main' }) ?? all.filter((line) => CLOSURE_WORDS.test(line) || /\d/.test(line) || line.split(' ').length >= 5);
	else lines = all.filter((line) => CLOSURE_WORDS.test(line));

	const notices = toNotices(lines);
	if (notices.length > MAX_NOTICES) return { reason: 'unreadable', detail: `the page has ${notices.length} lines to compare, over ${MAX_NOTICES}` };
	return { notices };
}

/**
 * The pages to read for a park: its website and every page its spec cites,
 * less map data, files and pages of other kinds. A Forest Service page adds
 * its forest's alerts page, which is where a forest posts closures. A site
 * with a closures page of its own is read there alone; a dated news post is
 * not such a page, since the next closure gets another post.
 *
 * @param {{ park: { website_url?: string | null }, trail_review?: { source_urls?: string[], seasonal_closures?: { source_urls?: string[] }[] } }} spec
 * @returns {WatchedPage[]}
 */
export function pagesToWatch(spec) {
	const review = spec.trail_review ?? {};
	const cited = [spec.park.website_url, ...(review.source_urls ?? []), ...(review.seasonal_closures ?? []).flatMap((c) => c.source_urls ?? [])];
	/** @type {Map<string, WatchedPage>} */
	const pages = new Map();
	for (const raw of cited) {
		if (typeof raw !== 'string' || !URL.canParse(raw)) continue;
		const url = new URL(raw);
		url.hash = '';
		if (url.protocol !== 'https:' || url.username !== '' || NOT_A_MANAGER.test(url.hostname) || NOT_A_PAGE.test(url.pathname)) continue;
		if (/\/(?:rest\/services|DocumentCenter)\//i.test(url.pathname) || /\/(?:download|open)$/i.test(url.pathname)) continue;
		const forest = url.hostname === 'www.fs.usda.gov' ? /^\/(r\d{2}\/[a-z0-9-]+)(\/|$)/.exec(url.pathname) : null;
		if (forest !== null) {
			const alerts = `https://www.fs.usda.gov/${forest[1]}/alerts`;
			pages.set(alerts, { url: alerts, reader: 'closure_page/1' });
			if (url.pathname.replace(/\/$/, '') === `/${forest[1]}`) continue;
		}
		const isDcrPark = url.hostname === 'www.dcr.virginia.gov' && /^\/state-parks\/[a-z0-9-]+$/.test(url.pathname);
		pages.set(url.href, { url: url.href, reader: isDcrPark ? 'dcr_alert/1' : CLOSURE_PATH.test(url.pathname) ? 'closure_page/1' : 'closure_lines/1' });
	}
	const list = [...pages.values()];
	const covered = new Set(list.filter((p) => p.reader !== 'closure_lines/1' && !/\/\d{4}\/\d{2}\//.test(p.url)).map((p) => new URL(p.url).hostname));
	return list.filter((p) => p.reader !== 'closure_lines/1' || !covered.has(new URL(p.url).hostname));
}

/**
 * Whether a park is this check's to do: live, and not an NPS park, whose
 * alerts have a feed.
 *
 * @param {{ park: { agency?: string, nps_park_code?: string | null } }} spec
 * @param {{ release?: { status?: string } }} manifest
 */
export function isWatched(spec, manifest) {
	return manifest.release?.status === 'live' && spec.park.agency !== 'nps' && !spec.park.nps_park_code;
}

/** @param {unknown} v @returns {v is Record<string, unknown>} */
const isObject = (v) => typeof v === 'object' && v !== null && !Array.isArray(v);
/** @param {unknown} v */
const isDay = (v) => typeof v === 'string' && /^\d{4}-\d{2}-\d{2}$/.test(v);
/** Sent back to the site as a header, so only what a header may carry. @param {unknown} v */
const isValidator = (v) => v === null || (typeof v === 'string' && /^[\x20-\x7e]{1,200}$/.test(v));

/**
 * @param {string | null} text
 * @param {string} where
 * @returns {StoredPage[]}
 */
export function parseClosurePages(text, where) {
	if (text === null) return [];
	const file = JSON.parse(text);
	if (!isObject(file) || Object.keys(file).join() !== 'pages' || !Array.isArray(file.pages)) throw new Error(`${where}: must be { "pages": [...] }`);
	const seen = new Set();
	for (const [i, page] of file.pages.entries()) {
		/** @param {string} what */
		const refuse = (what) => new Error(`${where}: page ${i + 1} ${what}`);
		if (!isObject(page) || Object.keys(page).sort().join() !== 'etag,last_modified,not_checked,notices,read_at,reader,url') throw refuse('takes exactly url, reader, read_at, etag, last_modified, notices and not_checked');
		if (typeof page.url !== 'string' || !page.url.startsWith('https://') || seen.has(page.url)) throw refuse('needs an https url used once in the file');
		seen.add(page.url);
		if (typeof page.reader !== 'string' || !READERS.includes(page.reader.replace(/\/\d+$/, '/1'))) throw refuse('names an unknown reader');
		if (page.read_at !== null && !isDay(page.read_at)) throw refuse('read_at must be a YYYY-MM-DD date or null');
		if (!isValidator(page.etag) || !isValidator(page.last_modified)) throw refuse('etag and last_modified must be a header value or null');
		if (!Array.isArray(page.notices) || !page.notices.every((n) => isObject(n) && Object.keys(n).sort().join() === 'quote,sha' && typeof n.quote === 'string' && /^[0-9a-f]{16}$/.test(String(n.sha)))) throw refuse('notices must be a list of { sha, quote }');
		const nc = page.not_checked;
		if (nc !== null && !(isObject(nc) && Object.keys(nc).sort().join() === 'detail,reason,since' && REASONS.includes(String(nc.reason)) && typeof nc.detail === 'string' && isDay(nc.since))) throw refuse('not_checked must be null or { reason, detail, since }');
		if (page.read_at === null && nc === null) throw refuse('was neither read nor marked not checked');
	}
	return /** @type {StoredPage[]} */ (file.pages);
}

/** @param {StoredPage[]} pages */
export function closurePagesText(pages) {
	return `${JSON.stringify({ pages }, null, 2)}\n`;
}

/** @param {string} from @param {string} to */
const daysBetween = (from, to) => Math.round((Date.parse(to) - Date.parse(from)) / 86_400_000);

/**
 * A page's history with one more result in it. It changes on every run, so it
 * is carried from run to run outside the repository: in the baseline it would
 * be lost whenever no pull request was opened, or open one for nothing.
 *
 * @param {PageHistory | null} before null for a page with none, whose failures then count from today
 * @param {PageResult} result
 * @param {string} today
 * @returns {PageHistory}
 */
export function nextHistory(before, result, today) {
	if (result.status !== 'not_checked') return { last_read: today, failing_since: null };
	return { last_read: before?.last_read ?? null, failing_since: before?.failing_since ?? today };
}

/**
 * @param {string | null} text
 * @returns {Map<string, PageHistory>} by address
 */
export function parseHistory(text) {
	if (text === null) return new Map();
	const file = JSON.parse(text);
	if (!isObject(file) || Object.keys(file).join() !== 'pages' || !isObject(file.pages)) throw new Error('the history must be { "pages": {...} }');
	for (const [url, h] of Object.entries(file.pages)) {
		if (!isObject(h) || Object.keys(h).sort().join() !== 'failing_since,last_read' || !Object.values(h).every((day) => day === null || isDay(day))) throw new Error(`the history of ${url} must be { last_read, failing_since }, each a YYYY-MM-DD date or null`);
	}
	return new Map(Object.entries(/** @type {Record<string, PageHistory>} */ (file.pages)));
}

/** @param {Map<string, PageHistory>} history */
export function historyText(history) {
	return `${JSON.stringify({ pages: Object.fromEntries([...history].sort(([a], [b]) => (a < b ? -1 : 1))) }, null, 2)}\n`;
}

/**
 * What one read of a page means against its baseline, and the baseline it
 * leaves: `next` is `stored` itself when nothing is worth a review, so a run
 * that finds nothing writes nothing.
 *
 * A lasting reason a page was not checked is stored once, as a mark on the
 * notices last read, and later runs do not raise it again. Two things raise a
 * marked page again: it moves or goes, for another reason than the mark's or
 * after a run has read it since the mark, because a person can fix that; and
 * `UNREAD_DAYS` of failures that began after the mark. The second also raises
 * a page that only ever has passing faults, and holds a site that refuses
 * every other day to one mark.
 *
 * @param {WatchedPage} page
 * @param {StoredPage | null} stored
 * @param {PageResult} result
 * @param {string} today
 * @param {PageHistory} [history] with today's result in it
 * @returns {{ verdict: Verdict, next: StoredPage | null }}
 */
export function comparePage(page, stored, result, today, history = nextHistory(null, result, today)) {
	const baseline = stored !== null && stored.read_at !== null && stored.reader === page.reader ? stored : null;
	if (result.status === 'not_checked') {
		const { reason, detail } = result;
		const known = stored?.not_checked ?? null;
		const failingSince = history.failing_since;
		const readSinceMark = known !== null && history.last_read !== null && history.last_read >= known.since;
		const fixable = (reason === 'moved' || reason === 'gone') && (known?.reason !== reason || readSinceMark);
		const unread = failingSince !== null && daysBetween(failingSince, today) >= UNREAD_DAYS && (known === null || known.since < failingSince);
		const isNew = (known === null && reason !== 'failed') || fixable || unread;
		/** @type {Verdict} */
		const verdict = { kind: 'not_checked', reason, detail, isNew, failingSince };
		if (!isNew) return { verdict, next: stored };
		const base = stored ?? { ...page, read_at: null, etag: null, last_modified: null, notices: [] };
		return { verdict, next: { ...base, not_checked: { reason, detail: clip(detail, 300), since: today } } };
	}
	if (result.status === 'not_modified') {
		if (baseline === null) throw new Error(`${page.url} answered "not modified" to a request with nothing to compare`);
		return { verdict: { kind: 'unchanged' }, next: stored };
	}
	/** @type {StoredPage} */
	const next = { url: page.url, reader: page.reader, read_at: today, etag: isValidator(result.etag) ? result.etag : null, last_modified: isValidator(result.lastModified) ? result.lastModified : null, notices: result.notices, not_checked: null };
	if (baseline === null) return { verdict: { kind: 'first_read', notices: result.notices }, next };
	const before = new Set(baseline.notices.map((n) => n.sha));
	const now = new Set(result.notices.map((n) => n.sha));
	const added = result.notices.filter((n) => !before.has(n.sha));
	const removed = baseline.notices.filter((n) => !now.has(n.sha));
	return added.length + removed.length === 0 ? { verdict: { kind: 'unchanged' }, next: stored } : { verdict: { kind: 'changed', added, removed }, next };
}

/**
 * Text from a page, for a report: a code span, where Markdown, HTML, mentions
 * and issue references mean nothing, with nothing in it that could end it.
 *
 * @param {string} text
 */
export function quoted(text) {
	const safe = plainLine(text.replace(/&/g, '&amp;')).replace(/`/g, "'").replace(/</g, '‹').replace(/>/g, '›');
	return `\`${safe === '' ? ' ' : safe}\``;
}

/** @type {Record<NotCheckedReason, string>} */
const REASON_TEXT = {
	refused: 'the site refuses this check',
	robots: "the site's robots.txt asks for it not to be read",
	moved: 'the page has moved: put its new address in the spec',
	gone: 'the page is gone: find where the notices are now and put that in the spec',
	no_alert_block: 'its alert box was not found, so the page needs a new reader',
	unreadable: 'no readable text came back',
	failed: 'the request failed; the next run tries again',
};

/** @param {string} lead @param {Notice[]} notices */
function quoteLines(lead, notices) {
	const closuresFirst = [...notices].sort((a, b) => Number(CLOSURE_WORDS.test(b.quote)) - Number(CLOSURE_WORDS.test(a.quote)));
	const lines = closuresFirst.slice(0, REPORT_QUOTES).map((n) => `  - ${lead}: ${quoted(n.quote)}`);
	if (notices.length > REPORT_QUOTES) lines.push(`  - and ${notices.length - REPORT_QUOTES} more`);
	return lines;
}

/**
 * Findings that say the same of the same page, once, with every park it is for.
 *
 * @param {Finding[]} findings
 */
function byPage(findings) {
	/** @type {Map<string, { url: string, verdict: Verdict, parks: string[] }>} */
	const pages = new Map();
	for (const { region, park, url, verdict } of findings) {
		const key = JSON.stringify([url, verdict]);
		const entry = pages.get(key) ?? { url, verdict, parks: [] };
		entry.parks.push(`${region}/${park}`);
		pages.set(key, entry);
	}
	return [...pages.values()];
}

/** The findings a person is asked to look at. @param {Finding[]} findings */
export function toReview(findings) {
	return findings.filter(({ verdict: v }) => v.kind === 'changed' || v.kind === 'first_read' || (v.kind === 'not_checked' && v.isNew));
}

/**
 * Names what a run asks a person to look at, so a later run can tell whether
 * an open pull request already says it. The wording of a passing fault is left
 * out, since it can differ every day.
 *
 * @param {Finding[]} findings
 */
export function reviewDigest(findings) {
	const said = toReview(findings).map((f) => (f.verdict.kind === 'not_checked' && f.verdict.reason === 'failed' ? { ...f, verdict: { ...f.verdict, detail: '' } } : f));
	return createHash('sha256').update(JSON.stringify(said)).digest('hex').slice(0, 20);
}

/** @param {Finding[]} findings @param {string[]} unwatched live parks with no page to read */
export function closureReport(findings, unwatched) {
	const pages = byPage(findings);
	/** @param {Verdict['kind']} kind */
	const count = (kind) => pages.filter((p) => p.verdict.kind === kind).length;
	const out = [
		'Closure pages of parks whose land manager has no closure feed, read against the stored notices. Nothing here opens or closes a course.',
		'',
		`${pages.length} pages: ${count('unchanged')} unchanged, ${count('changed')} changed, ${count('first_read')} read for the first time, ${count('not_checked')} not checked.`,
	];
	if (toReview(findings).length > 0) out.push('', 'Merging these files says the notices below were looked at. For each park: does a notice shut a trail a course walks? If so, date it in `trail_review.seasonal_closures` of that park\'s `park.json` first.');
	/** @param {string} title @param {typeof pages} list @param {(v: Verdict) => string[]} detail */
	const section = (title, list, detail) => {
		if (list.length === 0) return;
		out.push('', `## ${title}`, '');
		for (const { url, verdict, parks } of list) out.push(`- **${parks.join(', ')}**: <${url}>`, ...detail(verdict));
	};
	section('Changed', pages.filter((p) => p.verdict.kind === 'changed'), (v) => (v.kind === 'changed' ? [...quoteLines('now says', v.added), ...quoteLines('no longer says', v.removed)] : []));
	/** @param {Verdict} v */
	const why = (v) => (v.kind === 'not_checked' ? [`  - ${v.reason === 'failed' && v.isNew ? 'every request fails: check its address, and where the notices are now' : REASON_TEXT[v.reason]} (${quoted(v.detail)})${v.failingSince === null ? '' : `, failing since ${v.failingSince}`}`] : []);
	section('Newly not checked', pages.filter((p) => p.verdict.kind === 'not_checked' && p.verdict.isNew), why);
	section('Read for the first time', pages.filter((p) => p.verdict.kind === 'first_read'), (v) => (v.kind === 'first_read' ? (v.notices.length === 0 ? ['  - no notice'] : quoteLines('says', v.notices)) : []));
	section('Still not checked', pages.filter((p) => p.verdict.kind === 'not_checked' && !p.verdict.isNew), why);
	if (unwatched.length > 0) out.push('', '## Parks with no page to read', '', ...unwatched.map((park) => `- ${park}`));
	let body = out.join('\n');
	if (body.length > MAX_REPORT) body = `${body.slice(0, body.lastIndexOf('\n', MAX_REPORT))}\n\nThe rest is in the run's closure-pages artifact, report.json.`;
	return `${body}\n\n<!-- closure-pages:${reviewDigest(findings)} -->\n`;
}
