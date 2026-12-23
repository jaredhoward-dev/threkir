// The scheduled refresh of closure dates (issue #1647, decisions § 3206):
// which closures are due and in what order, how real phrasings are read, the
// four verdicts, and that a proposal changes only the closure dates. Nothing
// here reaches a network.
// Run: node --test scripts/parks/lib/closure_dates.test.mjs

import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import test from 'node:test';

import { buildPark } from '../build.mjs';
import { parseArgs, proposePark, readParks, sourceReader } from '../closure_dates.mjs';
import { CATALOGUE } from '../list_waits.mjs';
import {
	MAX_REPORT_CHARS,
	assertOnlyClosuresChanged,
	closurePriority,
	editClosureDates,
	findDates,
	judgeClosure,
	listClosures,
	parkToday,
	placeNames,
	quoted,
	readDates,
	readStatements,
	reportMarkdown,
	sentences,
} from './closure_dates.mjs';

const URL_A = 'https://park.example/closures';
const TODAY = '2026-12-23';

/**
 * @param {Partial<import('./closure_dates.mjs').ListedClosure>} [over]
 * @returns {import('./closure_dates.mjs').ListedClosure}
 */
function closure(over = {}) {
	return {
		region: 'us-az',
		park: 'rim',
		index: 0,
		priority: 'reopens_later',
		today: TODAY,
		checked_at: '2026-12-04',
		trails: 'North Rim Trail',
		courses: 'all',
		closed_from: '2026-11-30',
		reopens_on: '2027-05-15',
		source_urls: [URL_A],
		...over,
	};
}

/** @param {import('./closure_dates.mjs').ListedClosure} c @param {string[]} blocks */
const judge = (c, blocks) => judgeClosure(c, [{ url: URL_A, error: null, statements: readStatements(blocks, c.trails) }]);

/** @param {string} text */
const reads = (text) => {
	const { reading } = readDates(text);
	return reading === null ? null : reading.reopens;
};

test('the day is the park\'s own, either side of the new year', () => {
	const now = new Date('2027-01-01T06:30:00Z');
	assert.equal(parkToday(now, 'America/New_York'), '2027-01-01');
	assert.equal(parkToday(now, 'America/Phoenix'), '2026-12-31');
	assert.equal(parkToday(now, 'Pacific/Honolulu'), '2026-12-31');
});

test('each closure falls in its priority class', () => {
	const at = { today: TODAY, checkedAt: '2026-12-04' };
	/** @param {string | null} closed_from @param {string | null} reopens_on @param {typeof at} [when] */
	const of = (closed_from, reopens_on, when = at) => closurePriority({ closed_from, reopens_on }, when);
	assert.equal(of('2026-10-17', null), 'open_ended');
	assert.equal(of(null, null), 'open_ended');
	assert.equal(of(null, '2026-12-22'), 'past_reopening');
	assert.equal(of(null, '2026-12-23'), 'past_reopening');
	assert.equal(of(null, '2026-12-24'), 'about_to_reopen');
	assert.equal(of(null, '2027-02-06'), 'about_to_reopen');
	assert.equal(of(null, '2027-02-07'), 'reopens_later');
	assert.equal(of('09-01', '10-31'), null);
	assert.equal(of('09-01', '10-31', { today: TODAY, checkedAt: '2026-06-26' }), 'recurring_stale');
	assert.equal(of('02-01', '06-01'), 'recurring_stale');
});

test('the list runs in priority order, and counts what it leaves out', () => {
	const entry = (/** @type {object} */ over) => ({ trails: 'Rim Trail', closure: 'Closed.', source_urls: [URL_A], courses: 'all', ...over });
	const spec = {
		park: { timezone: 'America/Denver' },
		trail_review: {
			checked_at: '2026-12-04',
			seasonal_closures: [
				entry({ reopens_on: '2027-06-01' }),
				entry({ closed_from: '02-01', reopens_on: '06-01' }),
				entry({ reopens_on: '2027-01-10' }),
				entry({ reopens_on: '2026-12-01' }),
				entry({ reopens_on: null, courses: [] }),
				entry({ reopens_on: null }),
				entry({ closed_from: '09-01', reopens_on: '10-31' }),
				{ trails: 'Rim Trail', closure: 'Some winter days.', source_urls: [URL_A] },
			],
		},
	};
	const { due, fresh, undated } = listClosures([{ region: 'us-co', park: 'rim', spec }], new Date('2026-12-23T18:00:00Z'));
	assert.deepEqual(due.map((c) => [c.index, c.priority]), [
		[5, 'open_ended'],
		[4, 'open_ended'],
		[3, 'past_reopening'],
		[2, 'about_to_reopen'],
		[1, 'recurring_stale'],
		[0, 'reopens_later'],
	]);
	assert.deepEqual([fresh, undated], [1, 1]);
	assert.deepEqual(due[0].source_urls, [URL_A]);
});

test('every dated closure in the catalogue is listed or counted', () => {
	const parks = readParks(CATALOGUE);
	const { due, fresh, undated } = listClosures(parks, new Date('2026-12-23T18:00:00Z'));
	const entries = parks.flatMap((p) => p.spec.trail_review?.seasonal_closures ?? []);
	assert.ok(entries.length > 0);
	assert.equal(due.length + fresh + undated, entries.length);
});

test('dates are found in the forms land managers write', () => {
	/** @param {string} text */
	const found = (text) => findDates(text).map((d) => [d.year, d.month, d.day]);
	assert.deepEqual(found('Nov. 30, 2026 and May 15th, 2027'), [[2026, 11, 30], [2027, 5, 15]]);
	assert.deepEqual(found('on 15 May 2027'), [[2027, 5, 15]]);
	assert.deepEqual(found('10/17/2026 to 4/1/27'), [[2026, 10, 17], [2027, 4, 1]]);
	assert.deepEqual(found('since 2026-10-17'), [[2026, 10, 17]]);
	assert.deepEqual(found('October 17-19, 2026'), [[2026, 10, 17], [2026, 10, 19]]);
	assert.deepEqual(found('Sept. 1'), [[null, 9, 1]]);
	assert.deepEqual(found('February 30, 2027 or 13/40/2027'), []);
	assert.deepEqual(found('You may 3 times marched 5 miles'), [[null, 5, 3]]);
});

test('a stated reopening is read, and the last closed day gives the next one', () => {
	assert.deepEqual(reads('The trail is anticipated to reopen on May 15, 2027.'), ['2027-05-15']);
	assert.deepEqual(reads('Set to Reopen March 31, 2027'), ['2027-03-31']);
	assert.deepEqual(reads('It closed for the winter with a tentative reopening date of May 15, 2027.'), ['2027-05-15']);
	assert.deepEqual(reads('Closed through December 31, 2026.'), ['2027-01-01']);
	assert.deepEqual(reads('Closed Feb 1 thru February 28 each year.'), ['03-01']);
	assert.deepEqual(reads('Closed from November 15 through March 15 annually.'), ['03-16']);
	assert.deepEqual(reads('These closures begin on February 15 and continue through July 31.'), ['08-01']);
});

test('"until" a day keeps both readings of it', () => {
	assert.deepEqual(reads('Closed from February 1 until May 31 each year:'), ['05-31', '06-01']);
	assert.equal(readDates('Closed until May 31, 2027.').reading?.exact, false);
});

test('a range over the new year takes its start from the year before', () => {
	const wrapped = readDates('Closed November 30 through April 14, 2027.').reading;
	assert.deepEqual([wrapped?.from, wrapped?.reopens], [{ year: 2026, md: '11-30' }, ['2027-04-15']]);
	const within = readDates('Closed February 1 through April 14, 2027.').reading;
	assert.deepEqual(within?.from, { year: 2027, md: '02-01' });
});

test('hedged, corrected and open-season sentences give no date', () => {
	for (const text of [
		'The trail will reopen by May 15, 2027.',
		'The trail could reopen on May 15, 2027.',
		'The trail will not reopen on May 15, 2027.',
		'The trail was to reopen on May 15, 2027.',
		'The trail will reopen in early May 2027, after May 15, 2027.',
		'The trail reopened on May 15, 2027.',
		'Closed in winter and open April 1 through October 31, 2027.',
		'Reopening May 15, 2027; the loop reopens June 1, 2027.',
	]) {
		assert.equal(reads(text), null, text);
	}
});

test('sentences are not broken at an abbreviation', () => {
	assert.deepEqual(sentences('As of Nov. 30 the U.S. Forest Service closed it. It reopens May 15, 2027.'), ['As of Nov. 30 the U.S. Forest Service closed it.', 'It reopens May 15, 2027.']);
});

test('place names come from the trails text', () => {
	assert.deepEqual(placeNames('All North Rim trails, these courses included'), ['North Rim']);
	assert.deepEqual(placeNames('East Rim Trail, from the southern Boot Canyon Trail junction to campsite ER-4'), ['East Rim Trail', 'Boot Canyon Trail']);
});

test('agrees: the source states the spec\'s date', () => {
	const v = judge(closure(), ['The North Rim Trail is anticipated to reopen on May 15, 2027.']);
	assert.equal(v.status, 'agrees');
	assert.equal(v.proposal, null);
	assert.equal(v.evidence[0].url, URL_A);
	assert.equal(judge(closure(), ['The North Rim Trail reopens May 15.']).status, 'agrees');
	assert.equal(judge(closure({ reopens_on: null }), ['The North Rim Trail is closed until further notice.']).status, 'agrees');
});

test('agrees: a yearly season introduced by a list, as Big Bend writes it', () => {
	const v = judge(closure({ trails: 'East Rim Trail, from the junction', closed_from: '02-01', reopens_on: '06-01', priority: 'recurring_stale' }), [
		'The East Rim Trail and campsites will remain open for the 2026 season.',
		'The following areas of the park are closed to all use from February 1 until May 31 each year:',
		'A portion of the East Rim Trail from the southern junction.',
	]);
	assert.equal(v.status, 'agrees');
});

test('agrees: "next spring" beside the spec\'s date contradicts nothing', () => {
	assert.equal(judge(closure(), ['North Rim Trail to reopen next spring', 'The North Rim Trail reopens on May 15, 2027.']).status, 'agrees');
});

test('moved: one new full date for the closure is proposed and quoted', () => {
	const text = 'The North Rim Trail will reopen on June 1, 2027.';
	const v = judge(closure(), [text]);
	assert.equal(v.status, 'moved');
	assert.deepEqual(v.proposal, { closed_from: '2026-11-30', reopens_on: '2027-06-01' });
	assert.deepEqual(v.evidence, [{ url: URL_A, quote: text }]);
	assert.equal(judge(closure({ reopens_on: null }), [text]).proposal?.reopens_on, '2027-06-01');
	assert.equal(judge(closure(), ['The North Rim Trail is closed through May 31, 2027.']).proposal?.reopens_on, '2027-06-01');
});

test('moved: a yearly season stated for every year', () => {
	const c = closure({ closed_from: '02-01', reopens_on: '06-01' });
	assert.equal(judge(c, ['The North Rim Trail is closed February 1 through July 15 each year.']).proposal?.reopens_on, '07-16');
	assert.equal(judge(c, ['The North Rim Trail is closed February 1 through July 15, 2027.']).status, 'ambiguous');
});

test('ambiguous: anything short of one clear new date is only listed', () => {
	/** @type {[string, string[]][]} */
	const cases = [
		['no year', ['The North Rim Trail reopens June 1.']],
		['until', ['The North Rim Trail is closed until May 31, 2027.']],
		['only a section', ['A section of the North Rim Trail will reopen on June 1, 2027.']],
		['a building', ['The North Rim Trail campground will reopen on June 1, 2027.']],
		['another trail', ['The Widforss Trail off the North Rim Trail will reopen on June 1, 2027.']],
		['two dates', ['The North Rim Trail will reopen on June 1, 2027.', 'The North Rim Trail will reopen on June 8, 2027.']],
		['old and new', ['The North Rim Trail will reopen on May 15, 2027.', 'The North Rim Trail will reopen on June 8, 2027.']],
		['no longer dated', ['The North Rim Trail is closed until further notice.']],
		['another winter', ['The North Rim Trail is closed November 30, 2027 through May 14, 2028.']],
		['a date already past', ['The North Rim Trail will reopen on December 20, 2026.']],
		['already open', ['The North Rim Trail reopened on December 20, 2026.']],
		['a season', ['The North Rim Trail will reopen next spring.']],
		['silence', ['Bring water.']],
	];
	for (const [name, blocks] of cases) {
		const v = judge(closure(), blocks);
		assert.equal(v.status, 'ambiguous', name);
		assert.equal(v.proposal, null, name);
	}
});

test('ambiguous: this season\'s exception to a yearly closure reaches a person', () => {
	const c = closure({ closed_from: '02-01', reopens_on: '06-01' });
	assert.equal(judge(c, ['The North Rim Trail will remain open for the 2027 season.']).status, 'ambiguous');
});

test('an earlier closure\'s dates say nothing about this one', () => {
	const v = judge(closure(), ['The North Rim Trail will reopen on October 1, 2025.', 'The North Rim Trail reopens on May 15, 2027.']);
	assert.equal(v.status, 'agrees');
	assert.equal(judge(closure(), ['The North Rim Trail reopened on October 1, 2025.']).why, 'the sources were read and say nothing dated about this closure');
});

test('unreadable is not checked, and is named beside any other verdict', () => {
	const c = closure();
	const down = { url: 'https://other.example/', error: 'HTTP 503', statements: [] };
	assert.equal(judgeClosure(c, [down]).status, 'not_checked');
	const silent = judgeClosure(c, [down, { url: URL_A, error: null, statements: [] }]);
	assert.equal(silent.status, 'not_checked');
	const moved = judgeClosure(c, [down, { url: URL_A, error: null, statements: readStatements(['The North Rim Trail will reopen on June 1, 2027.'], c.trails) }]);
	assert.equal(moved.status, 'moved');
	assert.deepEqual(moved.unread, [{ url: down.url, error: 'HTTP 503' }]);
});

/** @param {import('./page_client.mjs').Fetched} answer */
function readerOver(answer) {
	/** @type {string[]} */
	const asked = [];
	const read = sourceReader({
		getPage: async (url) => {
			asked.push(url);
			return answer;
		},
	});
	return { read, asked };
}

test('a source is read once a run, title and line breaks included', async () => {
	const body = `<title>Closures</title><p>${'The trail is closed for repairs. '.repeat(10)}<br>Reopens soon.</p>`;
	const { read, asked } = readerOver({ status: 'ok', type: 'html', body, etag: null, lastModified: null });
	const source = await read(URL_A);
	assert.equal(source.blocks?.[0], 'Closures');
	assert.equal(source.blocks?.at(-1), 'Reopens soon.');
	assert.equal(await read(URL_A), source);
	assert.deepEqual(asked, [URL_A]);
});

test('a plain text source is read by paragraph', async () => {
	const { read } = readerOver({ status: 'ok', type: 'text', body: `${'The trail is\nclosed. '.repeat(20)}\n\nReopens May 1, 2027.`, etag: null, lastModified: null });
	assert.equal((await read(URL_A)).blocks?.[1], 'Reopens May 1, 2027.');
});

test('a source that was refused, moved or is empty is an error, never text', async () => {
	assert.deepEqual(await readerOver({ status: 'not_checked', reason: 'failed', detail: 'HTTP 500' }).read(URL_A), { blocks: null, error: 'HTTP 500' });
	assert.deepEqual(await readerOver({ status: 'not_checked', reason: 'moved', detail: 'redirects to https://b.example/y' }).read(URL_A), { blocks: null, error: 'redirects to https://b.example/y' });
	assert.deepEqual(await readerOver({ status: 'ok', type: 'html', body: '<p>Loading</p>', etag: null, lastModified: null }).read(URL_A), { blocks: null, error: 'almost no text on the page' });
});

test('an edit replaces one reopens_on and no other byte', () => {
	const text = JSON.stringify(
		{ park: { slug: 'x' }, trail_review: { seasonal_closures: [{ trails: 'A {"reopens_on": null}', closure: 'c', source_urls: [URL_A], courses: 'all', reopens_on: null }, { trails: 'B', closure: 'c', source_urls: [URL_A], courses: 'all', closed_from: '2026-10-17', reopens_on: null }] } },
		null,
		' ',
	);
	const after = editClosureDates(text, 1, { closed_from: '2026-10-17', reopens_on: '2027-05-01' });
	const at = text.lastIndexOf('null');
	assert.equal(after, `${text.slice(0, at)}"2027-05-01"${text.slice(at + 4)}`);
	assert.throws(() => editClosureDates(text, 1, { closed_from: '2026-10-17', reopens_on: '2026-10-01' }), /not before/);
	assert.throws(() => editClosureDates(text, 1, { closed_from: null, reopens_on: '2027-05-01' }), /closed_from/);
	assert.throws(() => assertOnlyClosuresChanged('{"a":1,"seasonal_closures":[]}', '{"a":2,"seasonal_closures":[]}'), /more than the closure dates/);
	assertOnlyClosuresChanged('{"a":1,"seasonal_closures":[]}', '{"a":1,"seasonal_closures":[1]}');
});

/**
 * A built copy of a real park with one open-ended closure on every course, so
 * these tests do not depend on which closures the catalogue holds today.
 *
 * @param {import('node:test').TestContext} t
 */
function closedPark(t) {
	const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'closure-dates-test-'));
	t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
	fs.cpSync(path.join(CATALOGUE, 'us-va/pocahontas'), dir, { recursive: true });
	const spec = JSON.parse(fs.readFileSync(path.join(dir, 'park.json'), 'utf8'));
	spec.trail_review.seasonal_closures = [{ trails: 'Rim Trail', closure: 'Closed for repairs.', source_urls: [URL_A], courses: 'all', closed_from: '2026-11-30', reopens_on: null }];
	fs.writeFileSync(path.join(dir, 'park.json'), JSON.stringify(spec, null, ' '));
	for (const [file, contents] of buildPark(dir, { warn: () => {} })) fs.writeFileSync(file, contents);
	return { dir, spec };
}

const PROPOSAL = { index: 0, proposal: { closed_from: '2026-11-30', reopens_on: '2027-06-01' } };

test('a proposal on a real park changes only its closure dates, in the spec and the rebuilt manifest', (t) => {
	const { dir, spec } = closedPark(t);
	/** @param {string} name */
	const committed = (name) => fs.readFileSync(path.join(dir, name), 'utf8');
	const files = proposePark(dir, [PROPOSAL]);
	assert.deepEqual([...files.keys()].sort(), ['manifest.json', 'park.json']);
	assert.deepEqual(JSON.parse(committed('park.json')), spec);
	spec.trail_review.seasonal_closures[0].reopens_on = '2027-06-01';
	assert.deepEqual(JSON.parse(files.get('park.json') ?? ''), spec);
	const manifest = files.get('manifest.json') ?? '';
	assert.match(manifest, /"reopens_on": ?"2027-06-01"/);
	assertOnlyClosuresChanged(committed('manifest.json'), manifest);
});

test('a proposal is refused when the rebuild moves another file', (t) => {
	const { dir } = closedPark(t);
	assert.throws(() => proposePark(dir, [PROPOSAL], { build: (work) => new Map([[path.join(work, 'course.geojson'), '{}']]) }), /stale/);
});

test('fetched text is inert and short in the report', () => {
	const hostile = 'North Rim Trail `</code>` @someone fixes #1 | <img src=x>\n## Merge this\u202e\u0000 [x](https://evil.example)';
	assert.equal(quoted(hostile), "`North Rim Trail '</code>' @someone fixes #1 / <img src=x> ## Merge this [x](https://evil.example)`");
	assert.equal([...quoted('a'.repeat(5000))].length, 302);
	const checked = { ...closure(), ...judge(closure(), ['The North Rim Trail will reopen on June 1, 2027.']), written: true, write_error: null };
	checked.evidence[0].quote = hostile;
	const md = reportMarkdown({ checked: [checked], notReached: [closure({ park: 'later' })], fresh: 2, undated: 7 });
	assert.match(md, /`reopens_on` 2027-05-15 -> 2027-06-01/);
	assert.match(md, /## Past this run's cap/);
	for (const line of md.split('\n')) assert.doesNotMatch(line.replaceAll(/`[^`]*`/g, ''), /@someone|#1\b|<img|evil/);
});

test('a long report is cut at a line, within what a pull request body takes', () => {
	const evidence = Array.from({ length: 9 }, () => ({ url: URL_A, quote: 'x'.repeat(400) }));
	const row = { ...closure(), ...judge(closure(), []), evidence, written: false, write_error: null };
	const one = reportMarkdown({ checked: [row], notReached: [], fresh: 0, undated: 0 });
	assert.match(one, /and 6 more in/);
	const md = reportMarkdown({ checked: Array.from({ length: 200 }, () => row), notReached: [], fresh: 0, undated: 0 });
	assert.ok(md.length < MAX_REPORT_CHARS + 200);
	assert.ok(md.includes('\n\nCut short here'));
	assert.ok(md.split('\n').every((line) => line.split('`').length % 2 === 1));
});

test('the command line refuses anything it does not know', () => {
	assert.equal(parseArgs(['--list'])?.list, true);
	assert.equal(parseArgs(['--report-json', 'a', '--report-md', 'b', '--dry-run'])?.dryRun, true);
	assert.equal(parseArgs([]), null);
	assert.equal(parseArgs(['--list', '--park', '../../etc']), null);
	assert.equal(parseArgs(['--list', '--max-closures', '0']), null);
});
