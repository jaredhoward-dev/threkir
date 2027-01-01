import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { test } from 'node:test';
import { fileURLToPath } from 'node:url';

import { USER_AGENT, checkParks, readWatchedParks } from '../watch_closure_pages.mjs';
import { closurePagesText, closureReport, comparePage, historyText, isWatched, nextHistory, noticeKey, pagesToWatch, parseClosurePages, parseHistory, quoted, readNotices, reviewDigest, toReview } from './closure_pages.mjs';
import { createPageClient } from './page_client.mjs';

const HERE = path.dirname(fileURLToPath(import.meta.url));
/** Pages fetched 2026-12-23 and trimmed: the parts a reader looks at, a menu, a script and a footer. @param {string} name */
const fixture = (name) => fs.readFileSync(path.join(HERE, 'fixtures/closure_pages', `${name}.html`), 'utf8');
const DOUTHAT = fixture('dcr_douthat');
const PORTLAND = fixture('portland_trail_closures');

/** @type {import('./closure_pages.mjs').WatchedPage} */
const DCR_PAGE = { url: 'https://www.dcr.virginia.gov/state-parks/douthat', reader: 'dcr_alert/1' };
/** @type {import('./closure_pages.mjs').WatchedPage} */
const PORTLAND_PAGE = { url: 'https://www.portland.gov/parks/nature/trail-closures-and-delays', reader: 'closure_page/1' };

/** @param {string} html @param {import('./closure_pages.mjs').WatchedPage} page @returns {import('./closure_pages.mjs').PageResult} */
function read(html, page) {
	const result = readNotices(html, page.reader);
	return 'notices' in result ? { status: 'read', notices: result.notices, etag: '"a1"', lastModified: null } : { status: 'not_checked', ...result };
}
/** @param {string} html @param {import('./closure_pages.mjs').WatchedPage} page */
function baselineOf(html, page) {
	const { next } = comparePage(page, null, read(html, page), '2026-12-01');
	assert.ok(next);
	return next;
}
/** Replaces text a fixture must have, so an edited fixture cannot empty a test. @param {string} html @param {string} from @param {string} to */
function swap(html, from, to) {
	assert.ok(html.includes(from), `the fixture has no ${from}`);
	return html.replaceAll(from, to);
}
/** @param {import('./closure_pages.mjs').Notice[]} notices */
const quotes = (notices) => notices.map((n) => n.quote);

const ALERT = '<span>Douthat Lake will be slowly drawn down on Dec. 16 and raised back to normal depth in early March.</span>';

test('a park page gives its alert and the closure lines beside it, and nothing of the menu, script or footer', () => {
	const result = readNotices(DOUTHAT, 'dcr_alert/1');
	assert.ok('notices' in result);
	assert.match(result.notices[0].quote, /^Douthat Lake will be slowly drawn down/);
	assert.ok(quotes(result.notices).some((q) => /^Access to Green Pastures is closed Nov\. 1-April 30/.test(q)));
	assert.ok(!quotes(result.notices).some((q) => /Camp Store is open|^State Parks|^Closures$|Last Modified/.test(q)));
});

test('an empty alert box is a page with no alert, not a page that cannot be read', () => {
	const result = readNotices(fixture('dcr_caledon'), 'dcr_alert/1');
	assert.ok('notices' in result);
	assert.equal(result.notices.length, 1);
	assert.match(result.notices[0].quote, /^Caledon State Park is closed to the public two days in November/);
});

test('a closures page is read whole, so a notice with no closure word counts, and the city banner outside it does not', () => {
	const result = readNotices(PORTLAND, 'closure_page/1');
	assert.ok('notices' in result);
	const all = quotes(result.notices);
	assert.ok(all.some((q) => /^A section of the Ridge Trail .* severely damaged by a tree fall/.test(q)));
	assert.ok(!all.some((q) => /Most City of Portland offices|updated on|Editor log in/.test(q)));
});

test('unchanged: the same page leaves the stored baseline as it was', () => {
	for (const [html, page] of /** @type {const} */ ([[DOUTHAT, DCR_PAGE], [PORTLAND, PORTLAND_PAGE]])) {
		const stored = baselineOf(html, page);
		const { verdict, next } = comparePage(page, stored, read(html, page), '2026-12-23');
		assert.deepEqual(verdict, { kind: 'unchanged' });
		assert.equal(next, stored);
	}
});

test('a changed alert is flagged with the new words and the old', () => {
	const now = swap(DOUTHAT, ALERT, '<span>Blue Suck Falls Trail is closed until further notice: the bridge is washed out.</span>');
	const { verdict, next } = comparePage(DCR_PAGE, baselineOf(DOUTHAT, DCR_PAGE), read(now, DCR_PAGE), '2026-12-23');
	assert.ok(verdict.kind === 'changed');
	assert.deepEqual(quotes(verdict.added), ['Blue Suck Falls Trail is closed until further notice: the bridge is washed out.']);
	assert.match(verdict.removed[0].quote, /^Douthat Lake/);
	assert.equal(next?.read_at, '2026-12-23');
});

test('a moved date inside a notice is a change', () => {
	const now = swap(PORTLAND, 'closed on Wednesday, December 23, 2026', 'closed on Monday, January 4, 2027');
	const { verdict } = comparePage(PORTLAND_PAGE, baselineOf(PORTLAND, PORTLAND_PAGE), read(now, PORTLAND_PAGE), '2026-12-23');
	assert.ok(verdict.kind === 'changed');
	assert.equal(verdict.added.length, 1);
	assert.match(verdict.added[0].quote, /January 4, 2027/);
});

test('noise only: a new save date, banner, tokens, letter case, spacing and slide order are not a change', () => {
	let now = swap(PORTLAND, 'updated on December 22, 2026', 'updated on January 3, 2027');
	now = swap(now, 'Most City of Portland offices will be closed the Fridays', 'City Hall is closed all week');
	now = swap(now, 'js-view-dom-id-913933b9b2dbed94aa071f98eea6f8ec83046a6f7de69790385a52e7407d1e54', 'js-view-dom-id-0b7e');
	now = swap(now, '<h3>Ridge Trail</h3>', '<h3>\n  RIDGE&nbsp;Trail </h3><!-- rendered 1798041413 -->');
	now = swap(now, '</body>', '<script>var closed = "Trail closed <p>detour</p>";</script></body>');
	assert.deepEqual(comparePage(PORTLAND_PAGE, baselineOf(PORTLAND, PORTLAND_PAGE), read(now, PORTLAND_PAGE), '2026-12-23').verdict, { kind: 'unchanged' });

	let park = swap(DOUTHAT, '8 December 2026', '23 December 2026');
	park = swap(park, 'image/data/do-image-01.jpg', 'image/data/do-image-09.jpg');
	assert.deepEqual(comparePage(DCR_PAGE, baselineOf(DOUTHAT, DCR_PAGE), read(park, DCR_PAGE), '2026-12-23').verdict, { kind: 'unchanged' });
});

test('an alert taken down is a change; an alert box taken off the page is not checked', () => {
	const stored = baselineOf(DOUTHAT, DCR_PAGE);
	const cleared = comparePage(DCR_PAGE, stored, read(swap(DOUTHAT, ALERT, ''), DCR_PAGE), '2026-12-23').verdict;
	assert.ok(cleared.kind === 'changed');
	assert.equal(cleared.added.length, 0);
	assert.match(cleared.removed[0].quote, /^Douthat Lake/);

	const { verdict, next } = comparePage(DCR_PAGE, stored, read(swap(DOUTHAT, '<div id="alert">', '<div id="park-notices">'), DCR_PAGE), '2026-12-23');
	assert.ok(verdict.kind === 'not_checked');
	assert.equal(verdict.reason, 'no_alert_block');
	assert.deepEqual(next?.notices, stored.notices, 'the notices last read are kept');
	assert.equal(next?.read_at, '2026-12-01');
});

test('a browser check and a page drawn by a script are not checked, never "no notices"', () => {
	const filler = 'Please wait while your request is reviewed by this site. '.repeat(6);
	for (const html of ['<html><body><div id="app"></div><script src="/a.js"></script></body></html>', `<body><p>Checking your browser before you go on.</p><p>${filler}</p></body>`]) {
		const result = readNotices(html, 'closure_lines/1');
		assert.ok('reason' in result);
		assert.equal(result.reason, 'unreadable');
	}
});

test('a lasting reason is raised once, one passing fault never, and a page that then moves is raised again', () => {
	const stored = baselineOf(DOUTHAT, DCR_PAGE);
	const failed = comparePage(DCR_PAGE, stored, { status: 'not_checked', reason: 'failed', detail: 'HTTP 503' }, '2026-12-23');
	assert.deepEqual(failed.verdict, { kind: 'not_checked', reason: 'failed', detail: 'HTTP 503', isNew: false, failingSince: '2026-12-23' });
	assert.equal(failed.next, stored);

	/** @type {import('./closure_pages.mjs').PageResult} */
	const refused = { status: 'not_checked', reason: 'refused', detail: 'HTTP 403' };
	const first = comparePage(DCR_PAGE, stored, refused, '2026-12-23');
	assert.ok(first.verdict.kind === 'not_checked' && first.verdict.isNew);
	assert.deepEqual(first.next?.not_checked, { reason: 'refused', detail: 'HTTP 403', since: '2026-12-23' });
	const again = comparePage(DCR_PAGE, first.next, refused, '2026-12-24');
	assert.ok(again.verdict.kind === 'not_checked' && !again.verdict.isNew);
	assert.equal(again.next, first.next);
	const back = comparePage(DCR_PAGE, first.next, read(DOUTHAT, DCR_PAGE), '2026-12-25');
	assert.deepEqual(back.verdict, { kind: 'unchanged' });
	assert.equal(back.next, first.next, 'a site that refuses every other day does not write a file each time');
	const moved = comparePage(DCR_PAGE, first.next, { status: 'not_checked', reason: 'moved', detail: 'redirects to https://x.example/' }, '2026-12-26');
	assert.ok(moved.verdict.kind === 'not_checked' && moved.verdict.isNew);
});

/** @type {import('./page_client.mjs').Fetched} */
const READS = { status: 'ok', type: 'html', body: DOUTHAT, etag: null, lastModified: null };
/** @param {'moved' | 'failed' | 'refused'} reason @param {string} detail @returns {import('./page_client.mjs').Fetched} */
const fails = (reason, detail) => ({ status: 'not_checked', reason, detail });

/**
 * One park over many days, through the job's own loop. Each day's history goes
 * through its file, and the pull request a run opens is merged the same day
 * unless `merge` is false.
 *
 * @param {{ merge?: boolean }} [opts]
 */
function watchOverDays({ merge = true } = {}) {
	let stored = [baselineOf(DOUTHAT, DCR_PAGE)];
	/** @type {string | null} */
	let carried = null;
	let day = Date.parse('2026-12-01');
	return {
		loseHistory: () => void (carried = null),
		/** @param {import('./page_client.mjs').Fetched} answer @param {number} [days] @returns {Promise<string[]>} the days something was raised */
		run: async (answer, days = 1) => {
			/** @type {string[]} */
			const raised = [];
			for (let i = 0; i < days; i++) {
				day += 86_400_000;
				const today = new Date(day).toISOString().slice(0, 10);
				const history = parseHistory(carried);
				const { findings, writes } = await checkParks([{ region: 'us-va', park: 'douthat', file: 'f', pages: [DCR_PAGE], stored }], { getPage: async () => answer }, today, history);
				carried = historyText(history);
				assert.equal(writes.size, toReview(findings).length, 'a file is written exactly when a person has something to look at');
				if (writes.size > 0) raised.push(today);
				if (merge && writes.size > 0) stored = parseClosurePages(writes.get('f') ?? null, 'f');
			}
			return raised;
		},
	};
}

test('a page that moves again after it was read is raised again, and only once', async () => {
	const { run } = watchOverDays();
	const moved = fails('moved', 'redirects to https://x.example/');
	assert.deepEqual(await run(moved, 3), ['2026-12-02']);
	assert.deepEqual(await run(READS, 2), [], 'the recovery itself is nothing to review');
	assert.deepEqual(await run(moved, 40), ['2026-12-07']);
});

test('a page that only ever fails is raised once, after 28 days', async () => {
	const { run } = watchOverDays();
	assert.deepEqual(await run(fails('failed', 'HTTP 500'), 100), ['2026-12-30']);
	assert.deepEqual(await run(READS), []);
	assert.deepEqual(await run(fails('failed', 'ENOTFOUND'), 60), ['2027-04-10'], 'and again after a recovery');
});

test('faults with a read in between are never raised, however long the baseline has stood', async () => {
	const { run } = watchOverDays();
	assert.deepEqual(await run(READS, 60), []);
	assert.deepEqual(await run(fails('failed', 'HTTP 503'), 27), []);
	assert.deepEqual(await run(READS), []);
	assert.deepEqual(await run(fails('failed', 'HTTP 503'), 27), []);
});

test('a site that refuses every other day keeps one mark, and one that then refuses for good is raised again', async () => {
	const { run } = watchOverDays();
	const refused = fails('refused', 'HTTP 403');
	assert.deepEqual(await run(refused), ['2026-12-02']);
	for (let i = 0; i < 20; i++) assert.deepEqual([...(await run(READS)), ...(await run(refused))], []);
	assert.equal((await run(refused, 90)).length, 1);
});

test('a lost history delays a page that fails, and never silences it', async () => {
	const { run, loseHistory } = watchOverDays();
	const failed = fails('failed', 'HTTP 500');
	assert.deepEqual(await run(failed, 20), []);
	loseHistory();
	assert.equal((await run(failed, 60)).length, 1);
});

test('while its pull request is open, a page that fails in other words each day says nothing new', () => {
	/** @param {string} detail @param {string} today */
	const digest = (detail, today) => {
		const { verdict } = comparePage(DCR_PAGE, baselineOf(DOUTHAT, DCR_PAGE), { status: 'not_checked', reason: 'failed', detail }, today, { last_read: '2026-11-20', failing_since: '2026-11-21' });
		assert.ok(verdict.kind === 'not_checked' && verdict.isNew);
		return reviewDigest([{ region: 'us-va', park: 'douthat', url: DCR_PAGE.url, verdict }]);
	};
	assert.equal(digest('HTTP 500', '2026-12-23'), digest('no answer in 30 s', '2026-12-24'));
});

test('the history is checked as it is read, and the report says since when a page has failed', () => {
	assert.deepEqual(nextHistory({ last_read: '2026-12-01', failing_since: '2026-12-02' }, { status: 'not_modified' }, '2026-12-03'), { last_read: '2026-12-03', failing_since: null });
	assert.deepEqual(parseHistory(null), new Map());
	assert.throws(() => parseHistory('[]'), /must be/);
	assert.throws(() => parseHistory('{"pages":{"https://a.example/":{"last_read":"soon","failing_since":null}}}'), /YYYY-MM-DD/);
	const { verdict } = comparePage(DCR_PAGE, null, { status: 'not_checked', reason: 'failed', detail: 'ENOTFOUND' }, '2026-12-29', { last_read: null, failing_since: '2026-12-01' });
	assert.match(closureReport([{ region: 'us-va', park: 'douthat', url: DCR_PAGE.url, verdict }], []), /## Newly not checked\n\n.*\n {2}- every request fails: check its address.* \(`ENOTFOUND`\), failing since 2026-12-01/);
});

test('a page never read and a page whose reader changed are first reads', () => {
	const refusedFirst = comparePage(DCR_PAGE, null, { status: 'not_checked', reason: 'refused', detail: 'HTTP 403' }, '2026-12-01').next;
	assert.equal(refusedFirst?.read_at, null);
	assert.equal(comparePage(DCR_PAGE, refusedFirst, read(DOUTHAT, DCR_PAGE), '2026-12-23').verdict.kind, 'first_read');
	assert.equal(comparePage(DCR_PAGE, { ...baselineOf(DOUTHAT, DCR_PAGE), reader: 'closure_lines/1' }, read(DOUTHAT, DCR_PAGE), '2026-12-23').verdict.kind, 'first_read');
});

test('noticeKey drops save dates, opening-hours and weather widgets and keeps a closure date', () => {
	assert.equal(noticeKey('This page was last updated on 12/22/2026 at 4:05 p.m.'), '');
	assert.equal(noticeKey('Closed now'), '');
	assert.equal(noticeKey('Posted 3 days ago'), 'posted');
	for (const reading of ['61°F', '-4 °C', '102°']) assert.equal(noticeKey(reading), '');
	assert.equal(noticeKey('Trail closed above 100°F'), 'trail closed above 100 f');
	assert.equal(noticeKey('Trail closed until March 3, 2027 (updated Dec. 1, 2026).'), 'trail closed until march 3 2027');
	assert.notEqual(noticeKey('Closed until 3/3/2027'), noticeKey('Closed until 4/3/2027'));
});

test('pagesToWatch keeps the pages a manager writes, and adds the forest alerts page', () => {
	const pages = pagesToWatch({
		park: { website_url: 'https://www.dcr.virginia.gov/state-parks/caledon' },
		trail_review: {
			source_urls: [
				'https://www.dcr.virginia.gov/state-parks/caledon',
				'https://www.dcr.virginia.gov/state-parks/document/data/trail-guide-caledon.pdf',
				'https://www.openstreetmap.org/relation/6259381',
				'https://apps.fs.usda.gov/arcx/rest/services/EDW/EDW_TrailNFSPublish_01/MapServer/0',
				'https://www.dcr.virginia.gov/state-parks/blog/featured-hike-boyds-hole-trail-4144',
				'https://www.fs.usda.gov/r08/gwj',
				'https://visitdamascus.org/the-virginia-creeper-trail/',
				'http://plain.example/closures',
			],
			seasonal_closures: [{ source_urls: ['https://visitdamascus.org/2025/10/24/damascus-area-trail-updates/', 'https://example.org/park#hours'] }],
		},
	});
	assert.deepEqual(pages, [
		{ url: 'https://www.dcr.virginia.gov/state-parks/caledon', reader: 'dcr_alert/1' },
		{ url: 'https://www.fs.usda.gov/r08/gwj/alerts', reader: 'closure_page/1' },
		{ url: 'https://visitdamascus.org/the-virginia-creeper-trail/', reader: 'closure_lines/1' },
		{ url: 'https://visitdamascus.org/2025/10/24/damascus-area-trail-updates/', reader: 'closure_page/1' },
		{ url: 'https://example.org/park', reader: 'closure_lines/1' },
	]);
});

test('only live parks with no feed are watched', () => {
	assert.equal(isWatched({ park: { agency: 'state' } }, { release: { status: 'live' } }), true);
	assert.equal(isWatched({ park: { agency: 'state' } }, { release: { status: 'staged' } }), false);
	assert.equal(isWatched({ park: { agency: 'nps', nps_park_code: 'shen' } }, { release: { status: 'live' } }), false);
	assert.equal(isWatched({ park: { agency: 'state', nps_park_code: 'redw' } }, { release: { status: 'live' } }), false);
});

test('page text in a report cannot be markup, a mention, an issue reference or a second line', () => {
	const evil = 'Trail closed `</code><img src=x onerror=alert(1)> @someone #1\n\n## Heading [x](https://e.example) <!-- closure-pages:0 -->\u202e&lt;b&gt;';
	const line = quoted(evil);
	assert.match(line, /^`[^`\n<>]*`$/);
	const { verdict } = comparePage(DCR_PAGE, { ...baselineOf(DOUTHAT, DCR_PAGE) }, { status: 'read', notices: [{ sha: '0'.repeat(16), quote: evil }], etag: null, lastModified: null }, '2026-12-23');
	const report = closureReport([{ region: 'us-va', park: 'douthat', url: DCR_PAGE.url, verdict }], []);
	assert.ok(!report.includes('<img'));
	assert.equal(report.match(/^## /gm)?.length, 1);
	assert.equal(report.match(/<!--/g)?.length, 1);
});

test('the report names a shared page once with all its parks, and its digest follows what is to be reviewed', () => {
	/** @type {import('./closure_pages.mjs').Verdict} */
	const changed = { kind: 'changed', added: [{ sha: 'a'.repeat(16), quote: 'Trail 3 is closed' }], removed: [] };
	const url = 'https://www.fs.usda.gov/r08/gwj/alerts';
	/** @type {import('./closure_pages.mjs').Finding[]} */
	const findings = [{ region: 'us-va', park: 'a', url, verdict: changed }, { region: 'us-va', park: 'b', url, verdict: changed }, { region: 'us-va', park: 'c', url: DCR_PAGE.url, verdict: { kind: 'not_checked', reason: 'failed', detail: 'HTTP 503', isNew: false, failingSince: '2026-12-20' } }];
	const report = closureReport(findings, ['us-va/d']);
	assert.match(report, /2 pages: 0 unchanged, 1 changed, 0 read for the first time, 1 not checked/);
	assert.match(report, /\*\*us-va\/a, us-va\/b\*\*: <https:\/\/www\.fs\.usda\.gov\/r08\/gwj\/alerts>\n {2}- now says: `Trail 3 is closed`/);
	assert.match(report, /## Still not checked\n\n- \*\*us-va\/c\*\*/);
	assert.match(report, /## Parks with no page to read\n\n- us-va\/d/);
	assert.ok(report.includes(`<!-- closure-pages:${reviewDigest(findings)} -->`));
	assert.equal(reviewDigest(findings), reviewDigest(findings.slice(0, 2)), 'a passing fault is not something to review');
	assert.equal(toReview(findings).length, 2);
	const long = Array.from({ length: 900 }, (_, i) => ({ region: 'us-va', park: `p${i}`, url: `https://example.org/${i}`, verdict: changed }));
	assert.ok(closureReport(long, []).length < 65_536);
	assert.match(closureReport(long, []), /report\.json\.\n\n<!-- closure-pages:/);
});

test('a baseline round-trips, and a malformed one is refused', () => {
	const pages = [baselineOf(DOUTHAT, DCR_PAGE)];
	assert.deepEqual(parseClosurePages(closurePagesText(pages), 'f'), pages);
	assert.deepEqual(parseClosurePages(null, 'f'), []);
	/** @param {object} over */
	const bad = (over) => () => parseClosurePages(JSON.stringify({ pages: [{ ...pages[0], ...over }] }), 'f');
	assert.throws(bad({ etag: 'a\r\nCookie: x' }), /header value/);
	assert.throws(bad({ url: 'http://x.example' }), /https url/);
	assert.throws(bad({ reader: 'other/1' }), /unknown reader/);
	assert.throws(bad({ read_at: null }), /neither read nor marked/);
	assert.throws(bad({ note: 1 }), /takes exactly/);
	assert.throws(() => parseClosurePages('[]', 'f'), /must be/);
});

test('every committed baseline parses, and every live park without a feed has a page to read or is known not to', () => {
	const parks = readWatchedParks(path.join(HERE, '../catalogue'), []);
	assert.ok(parks.length >= 50);
	assert.deepEqual(parks.filter((p) => p.pages.length === 0).map((p) => `${p.region}/${p.park}`), []);
	assert.equal(parks.filter((p) => p.pages.some((q) => q.reader === 'dcr_alert/1')).length, 21);
});

test('a run asks for a shared page once, sends back its validators, and writes only the park that changed', async () => {
	const changedHtml = swap(DOUTHAT, ALERT, '<span>All trails closed for storm damage.</span>');
	const portland = baselineOf(PORTLAND, PORTLAND_PAGE);
	const parks = [
		{ region: 'us-va', park: 'a', file: 'a.json', pages: [DCR_PAGE], stored: [baselineOf(DOUTHAT, DCR_PAGE)] },
		{ region: 'us-or', park: 'b', file: 'b.json', pages: [PORTLAND_PAGE], stored: [portland] },
		{ region: 'us-or', park: 'c', file: 'c.json', pages: [PORTLAND_PAGE], stored: [portland] },
	];
	/** @type {[string, object][]} */
	const asked = [];
	const client = {
		/** @param {string} url @param {object} [validators] @returns {Promise<import('./page_client.mjs').Fetched>} */
		getPage: async (url, validators = {}) => {
			asked.push([url, validators]);
			return url === DCR_PAGE.url ? { status: 'ok', type: 'html', body: changedHtml, etag: '"b2"', lastModified: null } : { status: 'not_modified' };
		},
	};
	const { findings, writes } = await checkParks(parks, client, '2026-12-23');
	assert.deepEqual(asked, [[DCR_PAGE.url, { etag: '"a1"', lastModified: null }], [PORTLAND_PAGE.url, { etag: '"a1"', lastModified: null }]]);
	assert.deepEqual(findings.map((f) => f.verdict.kind), ['changed', 'unchanged', 'unchanged']);
	assert.deepEqual([...writes.keys()], ['a.json']);
	assert.equal(parseClosurePages(writes.get('a.json') ?? null, 'a.json')[0].etag, '"b2"');
});

test('a shared page with one park still to read it sends no validators, so "not modified" cannot answer for that park', async () => {
	const parks = [
		{ region: 'us-or', park: 'b', file: 'b.json', pages: [PORTLAND_PAGE], stored: [baselineOf(PORTLAND, PORTLAND_PAGE)] },
		{ region: 'us-or', park: 'c', file: 'c.json', pages: [PORTLAND_PAGE], stored: [] },
	];
	const client = {
		/** @param {string} _url @param {object} [validators] @returns {Promise<import('./page_client.mjs').Fetched>} */
		getPage: async (_url, validators = {}) => {
			assert.deepEqual(validators, {});
			return { status: 'ok', type: 'html', body: PORTLAND, etag: null, lastModified: null };
		},
	};
	const { findings } = await checkParks(parks, client, '2026-12-23');
	assert.deepEqual(findings.map((f) => f.verdict.kind), ['unchanged', 'first_read']);
});

test('a refusal, a moved page and a removed page reach the report through the real client', async () => {
	/** @type {Record<string, () => Response>} */
	const answers = {
		'https://refuses.example/park': () => new Response('no', { status: 403 }),
		'https://moved.example/park': () => new Response(null, { status: 301, headers: { location: 'https://moved.example/new-park' } }),
		'https://gone.example/park': () => new Response('', { status: 404 }),
	};
	const fetch = /** @type {typeof globalThis.fetch} */ (async (input) => answers[String(input)]?.() ?? new Response('', { status: 404 }));
	const parks = Object.keys(answers).map((url, i) => ({ region: 'us-va', park: `p${i}`, file: `${i}.json`, pages: [/** @type {const} */ ({ url, reader: 'closure_lines/1' })], stored: [] }));
	const { findings, writes } = await checkParks(parks, createPageClient({ userAgent: USER_AGENT, fetch, sleep: async () => {} }), '2026-12-23');
	assert.deepEqual(findings.map((f) => (f.verdict.kind === 'not_checked' ? f.verdict.reason : f.verdict.kind)), ['refused', 'moved', 'gone']);
	assert.equal(writes.size, 3);
	const report = closureReport(findings, []);
	assert.match(report, /0 unchanged, 0 changed, 0 read for the first time, 3 not checked/);
	assert.match(report, /the page has moved: put its new address in the spec \(`redirects to https:\/\/moved\.example\/new-park`\)/);
});
