// Whether the dates a park's spec gives a closure still match what its cited
// sources say (issue #1647, decisions § 3206): which closures need a fresh
// look and in what order, what a source's sentences state, the verdict, the
// edit to `park.json` and the report. Pure; the fetches are in
// page_client.mjs and page_text.mjs, and the job in ../closure_dates.mjs.
//
// A verdict is one of four:
//   agrees       a sentence naming the closure states the spec's own date (or,
//                for an open-ended closure, that there is no date yet)
//   moved        every sentence that can be read states the same one new,
//                future date, in full, for this closure: the only verdict
//                that edits a spec
//   ambiguous    anything else that was read, silence included
//   not_checked  nothing usable was found and a source could not be read
//
// The rules lean one way on purpose. A sentence that hedges, leaves out the
// year, says "until" a day (which may or may not be the last closed day),
// names only a section, or names another trail or a building is shown to a
// person and never becomes a date.

import { closureDateForm, courseClosureOrThrow } from './seasonal_closures.mjs';

export const ABOUT_TO_REOPEN_DAYS = 45;
export const RECURRING_STALE_DAYS = 180;
export const RECURRING_LEAD_DAYS = 45;
export const DEFAULT_MAX_CLOSURES = 40;
export const MAX_QUOTE_CHARS = 300;
const MAX_QUOTES_SHOWN = 3;
/** GitHub refuses a pull request body over 65,536 characters. */
export const MAX_REPORT_CHARS = 60_000;
const MAX_SENTENCE_CHARS = 1000;
const LIST_BLOCKS_AFTER_COLON = 6;
const MS_PER_DAY = 86_400_000;

/**
 * @typedef {'open_ended' | 'past_reopening' | 'about_to_reopen' | 'recurring_stale' | 'reopens_later'} Priority
 * @typedef {{
 *   region: string,
 *   park: string,
 *   index: number,
 *   priority: Priority,
 *   today: string,
 *   checked_at: string,
 *   trails: string,
 *   courses: 'all' | string[],
 *   closed_from: string | null,
 *   reopens_on: string | null,
 *   source_urls: string[],
 * }} ListedClosure
 * @typedef {{ year: number | null, month: number, day: number, start: number, end: number }} FoundDate
 * @typedef {{
 *   from: { year: number | null, md: string } | null,
 *   year: number | null,
 *   reopens: string[],
 *   exact: boolean,
 * }} DateReading `reopens` holds the possible first open days, as YYYY-MM-DD, or MM-DD when no year is stated
 * @typedef {{
 *   quote: string,
 *   reading: DateReading | null,
 *   vague: boolean,
 *   no_date: boolean,
 *   remains_open_year: number | null,
 *   yearly: boolean,
 *   partial: boolean,
 *   elsewhere: boolean,
 *   primary: boolean,
 * }} Statement `reading` null: the sentence is about a reopening and its date cannot be read; `vague`: it gives only a season ("next spring"), so it contradicts no date
 * @typedef {{ url: string, error: string | null, statements: Statement[] }} SourceReading
 * @typedef {'agrees' | 'moved' | 'ambiguous' | 'not_checked'} Status
 * @typedef {{ url: string, quote: string }} Evidence
 * @typedef {{
 *   status: Status,
 *   why: string,
 *   evidence: Evidence[],
 *   unread: { url: string, error: string }[],
 *   proposal: { closed_from: string | null, reopens_on: string } | null,
 * }} Verdict
 * @typedef {ListedClosure & Verdict & { written: boolean, write_error: string | null }} CheckedClosure
 */

/** @type {Priority[]} */
export const PRIORITIES = ['open_ended', 'past_reopening', 'about_to_reopen', 'recurring_stale', 'reopens_later'];

/** @type {Record<Priority, string>} */
export const PRIORITY_LABEL = {
	open_ended: 'no reopening date',
	past_reopening: 'reopening date has passed',
	about_to_reopen: `reopens within ${ABOUT_TO_REOPEN_DAYS} days`,
	recurring_stale: 'yearly season due a check',
	reopens_later: 'reopens later',
};

/** @param {number} n */
const two = (n) => String(n).padStart(2, '0');

/**
 * The calendar day it is in the park.
 *
 * @param {Date} now
 * @param {string} timezone
 */
export function parkToday(now, timezone) {
	const parts = new Intl.DateTimeFormat('en-US', { timeZone: timezone, year: 'numeric', month: '2-digit', day: '2-digit' }).formatToParts(now);
	/** @param {string} type */
	const part = (type) => parts.find((p) => p.type === type)?.value ?? '';
	return `${part('year')}-${part('month')}-${part('day')}`;
}

/** @param {string} day @param {number} n */
export function addDays(day, n) {
	return new Date(Date.parse(`${day}T00:00:00Z`) + n * MS_PER_DAY).toISOString().slice(0, 10);
}

/** @param {string} from @param {string} to */
const daysBetween = (from, to) => Math.round((Date.parse(`${to}T00:00:00Z`) - Date.parse(`${from}T00:00:00Z`)) / MS_PER_DAY);

/** @param {string} md @param {string} today the next day with that month and day, today included */
function nextOccurrence(md, today) {
	const year = Number(today.slice(0, 4));
	const thisYear = `${year}-${md}`;
	return thisYear >= today ? thisYear : `${year + 1}-${md}`;
}

/**
 * Why a dated closure needs a look, or null when it does not.
 *
 * @param {{ closed_from: string | null, reopens_on: string | null }} closure
 * @param {{ today: string, checkedAt: string }} at
 * @returns {Priority | null}
 */
export function closurePriority({ closed_from, reopens_on }, { today, checkedAt }) {
	if (reopens_on === null) return 'open_ended';
	if (closureDateForm(reopens_on) === 'one_off') {
		if (reopens_on <= today) return 'past_reopening';
		return daysBetween(today, reopens_on) <= ABOUT_TO_REOPEN_DAYS ? 'about_to_reopen' : 'reopens_later';
	}
	const untilStart = daysBetween(today, nextOccurrence(/** @type {string} */ (closed_from), today));
	return daysBetween(checkedAt, today) >= RECURRING_STALE_DAYS || untilStart <= RECURRING_LEAD_DAYS ? 'recurring_stale' : null;
}

/**
 * Every dated closure that needs a look, most pressing first: by priority,
 * then closures that close a course before those that close none, then the
 * earliest reopening, then the longest since a person checked.
 *
 * @param {{ region: string, park: string, spec: any }[]} parks
 * @param {Date} now
 * @returns {{ due: ListedClosure[], fresh: number, undated: number }} `fresh`: yearly seasons checked recently enough; `undated`: prose-only entries, which close nothing
 */
export function listClosures(parks, now) {
	/** @type {ListedClosure[]} */
	const due = [];
	let fresh = 0;
	let undated = 0;
	for (const { region, park, spec } of parks) {
		const entries = spec.trail_review?.seasonal_closures ?? [];
		if (entries.length === 0) continue;
		const today = parkToday(now, spec.park.timezone);
		const checkedAt = spec.trail_review.checked_at;
		entries.forEach((/** @type {any} */ e, /** @type {number} */ index) => {
			if (!('courses' in e)) {
				undated++;
				return;
			}
			const closure = courseClosureOrThrow(e, `${region}/${park}: trail_review.seasonal_closures[${index}]`);
			const priority = closurePriority(closure, { today, checkedAt });
			if (priority === null) {
				fresh++;
				return;
			}
			due.push({ region, park, index, priority, today, checked_at: checkedAt, trails: e.trails, courses: e.courses, ...closure, source_urls: e.source_urls });
		});
	}
	/** @param {ListedClosure} c */
	const rank = (c) => [String(PRIORITIES.indexOf(c.priority)), c.courses.length === 0 ? '1' : '0', c.reopens_on ?? '', c.checked_at, c.region, c.park, two(c.index)].join('|');
	due.sort((a, b) => (rank(a) < rank(b) ? -1 : 1));
	return { due, fresh, undated };
}

const MONTHS = ['jan', 'feb', 'mar', 'apr', 'may', 'jun', 'jul', 'aug', 'sep', 'oct', 'nov', 'dec'];
const MONTH = '(jan(?:uary)?|feb(?:ruary)?|mar(?:ch)?|apr(?:il)?|may|june?|july?|aug(?:ust)?|sept?(?:ember)?|oct(?:ober)?|nov(?:ember)?|dec(?:ember)?)\\b\\.?';
const YEAR = '(?:,?\\s+(\\d{4})\\b)?';
const DATE_FORMS = new RegExp(
	[
		`\\b${MONTH}\\s+(\\d{1,2})(?:st|nd|rd|th)?\\b(?:\\s?[-\\u2013]\\s?(\\d{1,2})(?:st|nd|rd|th)?\\b)?${YEAR}`,
		`\\b(\\d{1,2})(?:st|nd|rd|th)?\\s+(?:of\\s+)?${MONTH}${YEAR}`,
		'\\b(\\d{4})-(\\d{2})-(\\d{2})\\b',
		'(?<![\\d/])(\\d{1,2})/(\\d{1,2})/(\\d{4}|\\d{2})(?![\\d/])',
	].join('|'),
	'gi',
);

/** @param {string} name */
const monthNumber = (name) => MONTHS.indexOf(name.slice(0, 3).toLowerCase()) + 1;

/**
 * The calendar dates written in a sentence, left to right. A slash date is
 * read month first, as every manager in the catalogue (all in the US) writes
 * it. A day that does not exist is skipped.
 *
 * @param {string} text
 * @returns {FoundDate[]}
 */
export function findDates(text) {
	/** @type {FoundDate[]} */
	const out = [];
	/** @param {number | null} year @param {number} month @param {number} day @param {number} start @param {number} end */
	const add = (year, month, day, start, end) => {
		if (closureDateForm(`${year ?? 2028}-${two(month)}-${two(day)}`) === 'one_off') out.push({ year, month, day, start, end });
	};
	for (const m of text.matchAll(DATE_FORMS)) {
		const start = m.index;
		const end = start + m[0].length;
		if (m[1] !== undefined) {
			const year = m[4] === undefined ? null : Number(m[4]);
			const month = monthNumber(m[1]);
			if (m[3] === undefined) add(year, month, Number(m[2]), start, end);
			else {
				const split = start + m[0].search(/[-\u2013]/);
				add(year, month, Number(m[2]), start, split);
				add(year, month, Number(m[3]), split + 1, end);
			}
		} else if (m[5] !== undefined) add(m[7] === undefined ? null : Number(m[7]), monthNumber(m[6]), Number(m[5]), start, end);
		else if (m[8] !== undefined) add(Number(m[8]), Number(m[9]), Number(m[10]), start, end);
		else add(m[13].length === 2 ? 2000 + Number(m[13]) : Number(m[13]), Number(m[11]), Number(m[12]), start, end);
	}
	return out;
}

/** @param {{ year: number | null, month: number, day: number }} d */
const dayText = (d) => `${d.year === null ? '' : `${d.year}-`}${two(d.month)}-${two(d.day)}`;

/**
 * The day after, keeping an unstated year unstated. February 28 and 29 both
 * run to March 1 when there is no year: a yearly season never names the 29th.
 *
 * @param {{ year: number | null, month: number, day: number }} d
 */
function dayAfter(d) {
	if (d.year !== null) return addDays(dayText(d), 1);
	if (d.month === 2 && d.day >= 28) return '03-01';
	return addDays(`2027-${two(d.month)}-${two(d.day)}`, 1).slice(5);
}

const WEEKDAY = '(?:(?:mon|tues|wednes|thurs|fri|satur|sun)day,?\\s+)?';
const LAST_CLOSED_DAY = 'through|thru';
const UNTIL_DAY = 'until|till|to|-|\\u2013|\\u2014';
const BETWEEN_DATES = new RegExp(`^\\s*(?:and\\s+)?(?:(?:will\\s+)?(?:continues?|lasts?|runs?|remains?\\s+(?:closed|in\\s+effect))\\s+)?(?:(${LAST_CLOSED_DAY})|(?:${UNTIL_DAY}))\\s*${WEEKDAY}$`, 'i');
const CLOSED_THROUGH = new RegExp(`\\bclos(?:ed|es|ures?|ing)\\b[^;]*\\b(?:(${LAST_CLOSED_DAY})|until|till|to)\\s+${WEEKDAY}$`, 'i');
const REOPENS = /\b(?:re-?open(?:s|ing)?|opens?\s+again)\b([^;]{0,60})$/i;
const PLAIN_REOPEN_GAP = /^(?:[\s,:]|\b(?:on|for|date|day|of|is|are|set|to|the|trail|trails|season|expected|anticipated|scheduled|planned|public|hikers|visitors|(?:mon|tues|wednes|thurs|fri|satur|sun)day)\b)*$/i;
const HEDGED = /\b(?:not|never|no longer|originally|previously|initially|formerly|delay(?:ed|s)?|postponed?|rescheduled|pushed back|instead of|was to|were to|had been|unless|if|could|might|should|may (?:be|re-?open|extend|open|close)|as early as|no earlier than|no later than)\b/i;
const REOPENED = /\bre-?opened\b/i;
const NO_DATE = /\b(?:until further notice|closed indefinitely|indefinite closure|no (?:estimated |expected |firm )?re-?opening date|re-?opening date (?:has not been|is not|is unknown|to be determined|tbd))\b/i;
const YEARLY = /\b(?:each|every)\s+(?:year|winter|spring|summer|fall|autumn|season)\b|\bannual(?:ly)?\b|\byearly\b/i;
const REMAINS_OPEN = /\b(?:remains?|stays?|will be)\s+open\b/i;
const PARTIAL = /\b(?:sections?|segments?|portions?|parts?|partial(?:ly)?|half|between|except|miles?)\b/i;
const ELSEWHERE = /\b(?:campgrounds?|campsites?|camping|lodges?|lodging|hotels?|cabins?|visitor cent(?:er|re)s?|entrances?|parking|lots?|roads?|roadway|highway|hwy|bridges?|restrooms?|toilets?|stores?|shuttles?|permits?|pools?|beach(?:es)?|boat|offices?|museums?|trailheads?)\b/i;
const FEATURE = /(?:Trails?|Rim|Loop|Path|Greenway|Meadows?|Park|Mesa|Lake|Grove|Canyon|Creek|Point|Ridge|Mountain|Road|Drive|Boardwalk)$/;
const WALKED_FEATURE = /(?:Trail|Loop|Path|Greenway|Rim)$/;
const NAME = /\b[A-Z][\p{L}'\u2019]*(?:[ -][A-Z][\p{L}'\u2019]*)+/gu;

/**
 * The place names a closure's `trails` text gives, in order: runs of
 * capitalised words ending in a kind of place.
 *
 * @param {string} text
 */
export function placeNames(text) {
	/** @type {string[]} */
	const out = [];
	for (const m of text.matchAll(NAME)) {
		const name = m[0].replace(/^(?:All|The|Both|Its|Closed|On)\s+/, '');
		if (name.includes(' ') && FEATURE.test(name) && !out.includes(name)) out.push(name);
	}
	return out;
}

/** @param {string} text */
const lower = (text) => text.toLowerCase().replaceAll('\u2019', "'").replaceAll(/\s+/g, ' ');

/**
 * The reopening a sentence states, by its first phrase of that kind; null
 * when it states none that can be read.
 *
 * @param {string} s
 * @returns {{ reading: DateReading | null, mentions: boolean, vague: boolean }} `mentions`: it talks of a dated reopening or closed range, readable or not
 */
export function readDates(s) {
	const dates = findDates(s);
	const hedged = HEDGED.test(s);
	const openRange = /\bopen\b(?!\s+again)/i.test(s);
	/** @type {DateReading[]} */
	const readings = [];
	let mentions = false;
	dates.forEach((d, i) => {
		const prev = dates[i - 1];
		const before = s.slice(prev === undefined ? 0 : prev.end, d.start);
		const between = prev === undefined ? null : BETWEEN_DATES.exec(before);
		if (prev !== undefined && between !== null && /\bclos(?:ed|es|ures?|ing)\b/i.test(s)) {
			mentions = true;
			if (openRange) return;
			const wraps = dayText({ ...prev, year: null }) > dayText({ ...d, year: null });
			const year = prev.year ?? (d.year === null ? null : d.year - (wraps ? 1 : 0));
			const lastClosed = between[1] !== undefined;
			readings.push({
				from: { year, md: dayText({ ...prev, year: null }) },
				year: d.year,
				reopens: lastClosed ? [dayAfter(d)] : [dayText(d), dayAfter(d)],
				exact: lastClosed,
			});
			return;
		}
		const reopens = REOPENS.exec(before);
		if (reopens !== null) {
			mentions = true;
			if (PLAIN_REOPEN_GAP.test(reopens[1])) readings.push({ from: null, year: d.year, reopens: [dayText(d)], exact: true });
			return;
		}
		const closed = CLOSED_THROUGH.exec(before);
		if (closed !== null) {
			mentions = true;
			if (openRange) return;
			const lastClosed = closed[1] !== undefined;
			readings.push({ from: null, year: d.year, reopens: lastClosed ? [dayAfter(d)] : [dayText(d), dayAfter(d)], exact: lastClosed });
		}
	});
	if (REOPENED.test(s) && dates.length > 0) mentions = true;
	const vague = !mentions && !hedged && dates.length === 0 && /\bre-?open/i.test(s) && /\b(?:spring|summer|fall|autumn|winter|early|mid|late|memorial day|labor day)\b/i.test(s);
	const reading = hedged || REOPENED.test(s) || new Set(readings.map((r) => r.reopens.join())).size !== 1 ? null : readings[0];
	return { reading, mentions: mentions || vague, vague };
}

const ABBREVIATION = /(?:\b(?:jan|feb|mar|apr|jun|jul|aug|sept?|oct|nov|dec|st|mt|dr|hwy|rd|no|approx|a\.m|p\.m)|\b[a-z])\.$/i;

/** @param {string} block */
export function sentences(block) {
	/** @type {string[]} */
	const out = [];
	let current = '';
	for (const piece of block.split(/(?<=[.!?])\s+/)) {
		current = current === '' ? piece : `${current} ${piece}`;
		if (ABBREVIATION.test(piece)) continue;
		out.push(current);
		current = '';
	}
	if (current !== '') out.push(current);
	return out.filter((s) => s.length <= MAX_SENTENCE_CHARS);
}

/**
 * What a source says about one closure: its sentences that name one of the
 * closure's trails and speak of it being closed, open or reopening.
 *
 * @param {string[]} blocks the source's text, one paragraph, heading or list item each
 * @param {string} trails
 * @returns {Statement[]}
 */
export function readStatements(blocks, trails) {
	const names = placeNames(trails).map(lower);
	/** @type {Map<string, Statement>} */
	const out = new Map();
	blocks.forEach((block, i) => {
		for (const s of sentences(block)) {
			const own = names.filter((n) => lower(s).includes(n));
			const listed = own.length === 0 && s.endsWith(':') && blocks.slice(i + 1, i + 1 + LIST_BLOCKS_AFTER_COLON).some((b) => names.some((n) => lower(b).includes(n)));
			if (own.length === 0 && !listed) continue;
			const { reading, mentions, vague } = readDates(s);
			const noDate = NO_DATE.test(s);
			const year = REMAINS_OPEN.test(s) ? /\b(20\d{2})\b/.exec(s) : null;
			if (!mentions && !noDate && year === null) continue;
			const rest = own.reduce((text, n) => text.replaceAll(n, ' '), lower(s));
			const otherTrail = placeNames(s).some((n) => WALKED_FEATURE.test(n) && !names.some((own) => lower(n).includes(own) || own.includes(lower(n))));
			out.set(s, {
				quote: s,
				reading,
				vague,
				no_date: noDate,
				remains_open_year: year === null ? null : Number(year[1]),
				yearly: YEARLY.test(s),
				partial: PARTIAL.test(rest),
				elsewhere: ELSEWHERE.test(rest) || otherTrail,
				primary: !listed && own.includes(names[0]),
			});
		}
	});
	return [...out.values()];
}

/**
 * How one statement bears on the spec's dates: it states the same ones, a
 * new one that can be proposed, something a person must read, or nothing
 * about this closure (an earlier year's, say).
 *
 * @param {ListedClosure} c
 * @param {Statement} s
 * @returns {{ kind: 'same' } | { kind: 'new', date: string } | { kind: 'unclear', possible: string[] } | { kind: 'nothing' }}
 */
export function compareStatement(c, s) {
	const yearlySpec = c.reopens_on !== null && closureDateForm(c.reopens_on) === 'yearly';
	if (yearlySpec && s.remains_open_year !== null) {
		const ends = `${s.remains_open_year + (/** @type {string} */ (c.closed_from) > /** @type {string} */ (c.reopens_on) ? 1 : 0)}-${c.reopens_on}`;
		return ends > c.today ? { kind: 'unclear', possible: [] } : { kind: 'nothing' };
	}
	if (s.no_date) return c.reopens_on === null ? { kind: 'same' } : { kind: 'unclear', possible: [] };
	const r = s.reading;
	if (r === null) {
		return s.remains_open_year === null && isOver(c, s.quote) ? { kind: 'nothing' } : { kind: 'unclear', possible: [] };
	}
	const canPropose = r.exact && s.primary && !s.partial;
	if (yearlySpec) {
		const specReopens = /** @type {string} */ (c.reopens_on);
		const sameReopening = r.reopens.some((d) => d.slice(-5) === specReopens);
		const sameStart = r.from === null || r.from.md === c.closed_from;
		if (sameReopening && sameStart) return { kind: 'same' };
		if (canPropose && s.yearly && r.year === null && sameStart) return { kind: 'new', date: r.reopens[0] };
		return { kind: 'unclear', possible: r.reopens };
	}
	if (r.year === null) {
		return !s.yearly && c.reopens_on !== null && r.reopens.includes(c.reopens_on.slice(5)) ? { kind: 'same' } : { kind: 'unclear', possible: [] };
	}
	if (r.reopens.every((d) => d <= (c.closed_from ?? c.checked_at)) && !(c.reopens_on !== null && r.reopens.includes(c.reopens_on))) return { kind: 'nothing' };
	const from = r.from === null || r.from.year === null ? null : `${r.from.year}-${r.from.md}`;
	if (from !== null && (c.closed_from === null ? from > c.today : from !== c.closed_from)) return { kind: 'unclear', possible: r.reopens };
	if (c.reopens_on !== null && r.reopens.includes(c.reopens_on)) return { kind: 'same' };
	if (canPropose && !s.yearly && r.reopens[0] > c.today) return { kind: 'new', date: r.reopens[0] };
	return { kind: 'unclear', possible: r.reopens };
}

/**
 * Whether every full date in the sentence is from before this closure.
 *
 * @param {ListedClosure} c
 * @param {string} quote
 */
function isOver(c, quote) {
	const since = c.closed_from ?? c.checked_at;
	const dates = findDates(quote);
	return closureDateForm(since) === 'one_off' && dates.length > 0 && dates.every((d) => d.year !== null && dayText(d) <= since);
}

/**
 * @param {ListedClosure} c
 * @param {SourceReading[]} sources
 * @returns {Verdict}
 */
export function judgeClosure(c, sources) {
	/** @type {Record<'same' | 'vague' | 'elsewhere', Evidence[]>} */
	const found = { same: [], vague: [], elsewhere: [] };
	/** @type {(Evidence & { date: string })[]} */
	const news = [];
	/** @type {(Evidence & { possible: string[] })[]} */
	const unclear = [];
	for (const { url, statements } of sources) {
		for (const s of statements) {
			const result = compareStatement(c, s);
			const evidence = { url, quote: s.quote };
			if (result.kind === 'nothing') continue;
			if (s.elsewhere) found.elsewhere.push(evidence);
			else if (s.vague) found.vague.push(evidence);
			else if (result.kind === 'same') found.same.push(evidence);
			else if (result.kind === 'new') news.push({ ...evidence, date: result.date });
			else unclear.push({ ...evidence, possible: result.possible });
		}
	}
	const unread = sources.flatMap((s) => (s.error === null ? [] : [{ url: s.url, error: s.error }]));
	const dates = [...new Set(news.map((n) => n.date))];
	/** @param {Status} status @param {string} why @param {Evidence[]} evidence @param {Verdict['proposal']} [proposal] */
	const verdict = (status, why, evidence, proposal = null) => ({ status, why, evidence: evidence.map(({ url, quote }) => ({ url, quote })), unread, proposal });

	const conflicting = unclear.filter((u) => !(dates.length === 1 && u.possible.includes(dates[0])));
	if (found.same.length > 0 && news.length === 0 && unclear.length === 0) {
		if (c.reopens_on === null) return verdict('agrees', 'the source still gives no reopening date', found.same);
		return verdict('agrees', 'the source still states the date in the spec', found.same);
	}
	if (found.same.length > 0) return verdict('ambiguous', 'the sources state the date in the spec and something else too', [...news, ...unclear, ...found.same]);
	if (dates.length === 1 && conflicting.length === 0) {
		return verdict('moved', `the source states ${dates[0]}`, news, { closed_from: c.closed_from, reopens_on: dates[0] });
	}
	if (dates.length > 1) return verdict('ambiguous', `the sources state more than one new date (${dates.sort().join(', ')})`, [...news, ...unclear]);
	if (news.length + unclear.length + found.vague.length > 0) {
		return verdict('ambiguous', 'the source speaks of a reopening, and not clearly enough to take a date from', [...news, ...unclear, ...found.vague]);
	}
	if (found.elsewhere.length > 0) return verdict('ambiguous', 'the source dates only something near this closure', found.elsewhere);
	if (unread.length > 0) return verdict('not_checked', unread.length === sources.length ? 'no source could be read' : 'a source could not be read, and the ones that could say nothing dated about this closure', []);
	return verdict('ambiguous', 'the sources were read and say nothing dated about this closure', []);
}

/**
 * `park.json` with one closure's `reopens_on` replaced and every other byte
 * kept. Refuses an edit that would change anything else.
 *
 * @param {string} text
 * @param {number} index
 * @param {{ closed_from: string | null, reopens_on: string }} proposal
 */
export function editClosureDates(text, index, proposal) {
	const before = JSON.parse(text);
	const entry = before.trail_review.seasonal_closures[index];
	courseClosureOrThrow({ ...entry, reopens_on: proposal.reopens_on }, `seasonal_closures[${index}]`);
	if ((entry.closed_from ?? null) !== proposal.closed_from) throw new Error(`seasonal_closures[${index}]: closed_from is not the one the proposal was made for`);
	const [start, end] = entrySpan(text, index);
	const span = text.slice(start, end);
	const field = /("reopens_on"\s*:\s*)(?:null|"[^"\\]*")/g;
	if ([...span.matchAll(field)].length !== 1) throw new Error(`seasonal_closures[${index}]: reopens_on was not found once`);
	const after = text.slice(0, start) + span.replace(field, `$1"${proposal.reopens_on}"`) + text.slice(end);
	entry.reopens_on = proposal.reopens_on;
	if (JSON.stringify(JSON.parse(after)) !== JSON.stringify(before)) throw new Error(`seasonal_closures[${index}]: the edit would change more than its dates`);
	return after;
}

/**
 * Where the closure's object starts and ends in the file's text.
 *
 * @param {string} text
 * @param {number} index
 * @returns {[number, number]}
 */
function entrySpan(text, index) {
	const key = /"seasonal_closures"\s*:\s*\[/.exec(text);
	if (key === null) throw new Error('no seasonal_closures array');
	let depth = 0;
	let seen = -1;
	let start = -1;
	let inString = false;
	for (let i = key.index + key[0].length; i < text.length; i++) {
		const ch = text[i];
		if (inString) {
			if (ch === '\\') i++;
			else if (ch === '"') inString = false;
		} else if (ch === '"') inString = true;
		else if (ch === '{' && depth++ === 0) {
			seen++;
			start = i;
		} else if (ch === '}' && --depth === 0 && seen === index) return [start, i + 1];
		else if (ch === ']' && depth === 0) break;
	}
	throw new Error(`no seasonal_closures[${index}]`);
}

/**
 * Refuses a rebuild that changed anything in the manifest but closure dates.
 *
 * @param {string} before
 * @param {string} after
 */
export function assertOnlyClosuresChanged(before, after) {
	/** @param {string} text */
	const without = (text) => JSON.stringify(JSON.parse(text), (key, value) => (key === 'seasonal_closures' ? undefined : value));
	if (without(before) !== without(after)) throw new Error('the rebuild changed more than the closure dates: the committed park is stale, so rebuild it by hand first');
}

/**
 * Text from outside the repository as one Markdown code span: on one line,
 * shortened, with no control or invisible character and no backtick, so
 * nothing in it is a link, a mention, HTML or a table cell.
 *
 * @param {string} text
 * @param {number} [max]
 */
export function quoted(text, max = MAX_QUOTE_CHARS) {
	const flat = text
		.replaceAll(/[\p{Cc}\p{Cf}\p{Zl}\p{Zp}\s]+/gu, ' ')
		.replaceAll('`', "'")
		.replaceAll('|', '/')
		.trim();
	const chars = [...flat];
	return `\`${chars.length > max ? `${chars.slice(0, max - 3).join('')}...` : flat || '(empty)'}\``;
}

/** @param {{ closed_from: string | null, reopens_on: string | null }} c */
const datesText = (c) => `closed from ${c.closed_from ?? 'before the check'}, reopens ${c.reopens_on ?? 'with no date'}`;

/**
 * @param {{ checked: CheckedClosure[], notReached: ListedClosure[], fresh: number, undated: number }} run
 * @returns {string}
 */
export function reportMarkdown({ checked, notReached, fresh, undated }) {
	/** @param {ListedClosure} c */
	const title = (c) => `\`${c.region}/${c.park}\` closure ${c.index + 1} (${PRIORITY_LABEL[c.priority]}; ${datesText(c)}): ${quoted(c.trails, 120)}`;
	/** @param {CheckedClosure} c */
	const detail = (c) => [
		...c.evidence.slice(0, MAX_QUOTES_SHOWN).map((e) => `  - ${quoted(e.quote)} from ${quoted(e.url, 200)}`),
		...(c.evidence.length > MAX_QUOTES_SHOWN ? [`  - and ${c.evidence.length - MAX_QUOTES_SHOWN} more in \`report.json\``] : []),
		...c.unread.map((u) => `  - not read: ${quoted(u.url, 200)}, ${quoted(u.error, 160)}`),
	];
	const lines = [
		'A scheduled job re-read the sources cited for the dated closures below and compared their dates with the park specs (issue #1647). Nothing opens or closes until a person merges a change and a backend release loads it.',
		'',
		'## Proposed dates',
		'',
	];
	const moved = checked.filter((c) => c.status === 'moved');
	if (moved.length === 0) lines.push('None.');
	else lines.push('Read each quoted sentence against its page before merging. Only `reopens_on` is changed: the `closure` text beside it, and `checked_at`, need a person.', '');
	for (const c of moved) {
		lines.push(`- ${title(c)}`, `  - ${c.written ? 'changed here' : `not written: ${quoted(c.write_error ?? 'unknown', 200)}`}: \`reopens_on\` ${c.reopens_on ?? 'null'} -> ${c.proposal?.reopens_on}`, ...detail(c));
	}
	/** @type {[Status, string][]} */
	const sections = [
		['ambiguous', 'For a person to read'],
		['not_checked', 'Not checked'],
		['agrees', 'Still agrees'],
	];
	for (const [status, heading] of sections) {
		const rows = checked.filter((c) => c.status === status);
		lines.push('', `## ${heading}`, '');
		if (rows.length === 0) lines.push('None.');
		for (const c of rows) lines.push(`- ${title(c)}`, `  - ${c.why}`, ...detail(c));
	}
	if (notReached.length > 0) lines.push('', '## Past this run\'s cap', '', ...notReached.map((c) => `- ${title(c)}`));
	lines.push('', `Left out: ${fresh} yearly seasons checked recently and not about to start, and ${undated} entries with no dates, which close nothing.`, '');
	const whole = lines.join('\n');
	if (whole.length <= MAX_REPORT_CHARS) return whole;
	return `${whole.slice(0, whole.lastIndexOf('\n', MAX_REPORT_CHARS))}\n\nCut short here: the rest is in the run's \`report.json\`.\n`;
}
