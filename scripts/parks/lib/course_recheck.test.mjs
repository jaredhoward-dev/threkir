// The scheduled re-check of waiting courses (issue #1648, decisions § 3104):
// which parks a run takes, what a fresh rebuild means for each course, what
// is written and the report. The fetch and the build are injected; nothing
// here reaches a network.
// Run: node --test scripts/parks/lib/course_recheck.test.mjs

import assert from 'node:assert/strict';
import fs from 'node:fs';
import { tmpdir } from 'node:os';
import path from 'node:path';
import test from 'node:test';

import {
	LIVE_FAILURES_FILE,
	buildReport,
	classifyPark,
	classifyRefusedBuild,
	liveFailuresText,
	mergeLiveFailures,
	parseLiveFailures,
	recheckPark,
	reportMarkdown,
	selectLiveParks,
	selectParks,
	selectRecordedParks,
	shouldWritePark,
	updatedWaitsText,
	visitOrder,
	weekIndex,
} from './course_recheck.mjs';
import { parseWaits, reconcileParkWaits } from './course_waits.mjs';
import { CATALOGUE, UNBUILT_PARKS, readCatalogueWaits } from '../list_waits.mjs';

const REF = { region: 'us-va', park: 'pond' };
const TODAY = '2026-12-21';

/**
 * A manifest of three courses: `held` maps a held course to its checks, and
 * every other course loads.
 *
 * @param {Record<string, string[]>} held
 * @returns {any}
 */
function manifest(held) {
	const slugs = ['pond-5k', 'pond-10k', 'pond-half'];
	const heldSlugs = slugs.filter((s) => held[s]);
	return {
		park: { slug: 'pond', name: 'Pond Park' },
		release: heldSlugs.length === 0 ? { status: 'live' } : { status: 'live', held: heldSlugs.map((course) => ({ course, reason: 'Fails a check.' })) },
		gate: { park_failures: [] },
		race_courses: slugs.map((slug) => ({
			slug,
			race_distance: slug.slice(5),
			...(held[slug] ? { gate_failures: held[slug].map((check) => ({ check, detail: `${check} detail` })) } : {}),
		})),
	};
}

/**
 * @param {string} course
 * @param {string[]} checks
 * @param {object} [over]
 */
function wait(course, checks, over = {}) {
	return { id: course, course, race_distance: null, checks, reason: 'Fails a check.', recorded_at: '2026-12-01', source: { issue: 1648 }, cleared_at: null, ...over };
}

/** @param {any[]} waits */
const waitsText = (waits) => `${JSON.stringify({ waits }, null, 2)}\n`;

/**
 * @param {string} region
 * @param {string} park
 * @param {object} [over]
 * @returns {any}
 */
function listed(region, park, over = {}) {
	return { region, park, park_built: true, id: `${park}-5k`, state: 'held', course: `${park}-5k`, ...over };
}

test('a run takes at most the cap, and only parks with a built, held course', () => {
	const waits = [
		listed('us-va', 'b'),
		listed('us-va', 'a'),
		listed('us-va', 'a', { id: 'a-10k', course: 'a-10k' }),
		listed('us-ky', 'c'),
		listed('us-va', 'd', { state: 'unbuilt', course: null, id: 'd-half' }),
		listed('us-va', 'e', { state: 'unbuilt', course: null, park_built: false, id: 'e-5k' }),
	];
	const { rechecked, deferred, notRechecked } = selectParks(waits, { maxParks: 2, week: 0 });
	assert.deepEqual(rechecked, [{ region: 'us-ky', park: 'c' }, { region: 'us-va', park: 'a' }]);
	assert.deepEqual(deferred, [{ region: 'us-va', park: 'b' }]);
	assert.deepEqual(notRechecked.map((n) => n.id), ['d-half', 'e-5k']);
	assert.match(notRechecked[0].why, /unbuilt course/);
	assert.match(notRechecked[1].why, /unbuilt park/);
});

test('the window moves on by one cap a week and reaches every park', () => {
	const waits = ['a', 'b', 'c', 'd', 'e'].map((p) => listed('us-va', p));
	/** @param {number} week */
	const parks = (week) => selectParks(waits, { maxParks: 2, week }).rechecked.map((p) => p.park);
	assert.deepEqual(parks(0), ['a', 'b']);
	assert.deepEqual(parks(1), ['c', 'd']);
	assert.deepEqual(parks(2), ['e', 'a']);
	const seen = new Set([0, 1, 2].flatMap(parks));
	assert.equal(seen.size, 5);
});

test('a cap above the number of parks takes each park once', () => {
	const waits = ['a', 'b'].map((p) => listed('us-va', p));
	assert.deepEqual(selectParks(waits, { maxParks: 5, week: 7 }).rechecked.map((p) => p.park).sort(), ['a', 'b']);
	assert.deepEqual(selectParks([], { maxParks: 5, week: 7 }), { rechecked: [], deferred: [], notRechecked: [] });
	assert.throws(() => selectParks(waits, { maxParks: 0, week: 0 }), /at least 1/);
});

/** @param {string[]} slugs */
const built = (slugs) => slugs.map((park) => ({ region: 'us-va', park }));

test('the live window takes only parks with no held course, and leaves the held window as it was', () => {
	const waits = [listed('us-va', 'b'), listed('us-va', 'd', { state: 'unbuilt', course: null, id: 'd-half' })];
	const parks = built(['e', 'd', 'c', 'b', 'a']);
	const live = selectLiveParks(parks, waits, { maxParks: 2, week: 0 });
	assert.deepEqual(live.rechecked.map((p) => p.park), ['a', 'c']);
	assert.deepEqual(live.deferred.map((p) => p.park), ['d', 'e']);
	assert.deepEqual(selectParks(waits, { maxParks: 2, week: 0 }).rechecked, [{ region: 'us-va', park: 'b' }]);
});

test('the live window moves on by one cap a week, reaches every park and never takes one twice in a run', () => {
	const parks = built(['a', 'b', 'c', 'd', 'e', 'f', 'g']);
	/** @param {number} week */
	const taken = (week) => selectLiveParks(parks, [], { maxParks: 3, week }).rechecked.map((p) => p.park);
	assert.deepEqual(taken(0), ['a', 'b', 'c']);
	assert.deepEqual(taken(1), ['d', 'e', 'f']);
	assert.deepEqual(taken(2), ['g', 'a', 'b']);
	assert.equal(new Set([0, 1, 2].flatMap(taken)).size, 7);
	assert.deepEqual(selectLiveParks(built(['a', 'b']), [], { maxParks: 5, week: 3 }).rechecked.map((p) => p.park).sort(), ['a', 'b']);
});

test('a live cap of 0 takes no park, and a cap that is not a whole number is refused', () => {
	const parks = built(['a', 'b']);
	assert.deepEqual(selectLiveParks(parks, [], { maxParks: 0, week: 4 }), { rechecked: [], deferred: parks });
	assert.throws(() => selectLiveParks(parks, [], { maxParks: -1, week: 0 }), /at least 0/);
	assert.throws(() => selectLiveParks(parks, [], { maxParks: 1.5, week: 0 }), /at least 0/);
});

test('every built park of the committed catalogue is in exactly one of the two windows', () => {
	const { waits, problems, parks } = readCatalogueWaits(CATALOGUE, UNBUILT_PARKS);
	assert.deepEqual(problems, []);
	const held = selectParks(waits, { maxParks: parks.length, week: 0 }).rechecked;
	const live = selectLiveParks(parks, waits, { maxParks: parks.length, week: 0 }).rechecked;
	assert.ok(live.length > 0);
	const all = [...held, ...live].map((p) => `${p.region}/${p.park}`);
	assert.equal(new Set(all).size, all.length);
	assert.deepEqual([...all].sort(), parks.map((p) => `${p.region}/${p.park}`).sort());
});

/** @param {string} park @param {string} course */
const failure = (park, course) => ({ region: 'us-va', park, course, checks: ['foot_access'], details: [], first_seen: '2026-12-14' });

test('the parks with a live failure on record are taken once each, and one with no folder is handed back as missing', () => {
	const record = [failure('ridge', 'ridge-5k'), failure('ridge', 'ridge-10k'), failure('gone', 'gone-5k'), failure('bay', 'bay-5k')];
	const picked = selectRecordedParks(record, built(['bay', 'ridge', 'shore']), { maxParks: 5, week: 0 });
	assert.deepEqual(picked.rechecked.map((p) => p.park), ['bay', 'ridge']);
	assert.deepEqual(picked.deferred, []);
	assert.deepEqual(picked.missing, [{ region: 'us-va', park: 'gone' }]);
	assert.deepEqual(selectRecordedParks([], built(['bay']), { maxParks: 5, week: 3 }), { rechecked: [], deferred: [], missing: [] });
});

test('recorded parks past their cap rotate by the week, a cap of 0 takes none, and a bad cap is refused', () => {
	const slugs = ['a', 'b', 'c', 'd', 'e', 'f', 'g'];
	const record = slugs.map((s) => failure(s, `${s}-5k`));
	const seen = new Set();
	for (let week = 0; week < 4; week++) {
		const { rechecked, deferred } = selectRecordedParks(record, built(slugs), { maxParks: 2, week });
		assert.equal(rechecked.length, 2);
		assert.equal(deferred.length, 5);
		for (const p of rechecked) seen.add(p.park);
	}
	assert.equal(seen.size, 7);
	const none = selectRecordedParks(record, built(slugs), { maxParks: 0, week: 1 });
	assert.deepEqual(none.rechecked, []);
	assert.equal(none.deferred.length, 7);
	assert.throws(() => selectRecordedParks(record, built(slugs), { maxParks: -1, week: 0 }), /at least 0/);
});

test('a run visits the recorded parks first and each park once, and the two windows keep every place', () => {
	const waits = [listed('us-va', 'pond'), listed('us-va', 'cove'), listed('us-va', 'marsh')];
	const parks = built(['bay', 'cove', 'marsh', 'pond', 'ridge', 'shore']);
	const record = [failure('shore', 'shore-5k'), failure('pond', 'pond-5k'), failure('cove', 'cove-5k')];
	const opts = { maxParks: 2, week: 0 };
	const selection = selectParks(waits, opts);
	const liveSelection = selectLiveParks(parks, waits, opts);
	const recorded = selectRecordedParks(record, parks, { maxParks: 5, week: 0 });
	const order = visitOrder(recorded, selection, liveSelection);
	assert.deepEqual(
		order.map((v) => `${v.park}:${v.window}`),
		['cove:recorded', 'pond:recorded', 'shore:recorded', 'marsh:held', 'bay:live', 'ridge:live'],
	);
	assert.deepEqual(selection.rechecked.map((p) => p.park), ['cove', 'marsh']);
	assert.deepEqual(liveSelection.rechecked.map((p) => p.park), ['bay', 'ridge']);
	assert.deepEqual(
		visitOrder({ rechecked: [] }, selection, liveSelection).map((v) => v.park),
		['cove', 'marsh', 'bay', 'ridge'],
	);
});

test('a recorded failure the map has fixed clears on the run that takes its park first, and one that lasts changes nothing', () => {
	const record = [failure('pond', 'pond-5k'), failure('ridge', 'ridge-5k')];
	const text = liveFailuresText(record);
	const ridge = { region: 'us-va', park: 'ridge' };
	const fixed = classifyPark(REF, manifest({}), manifest({}), []);
	const lasting = { ...ridge, build_error: null, newly_passes: [], still_held: [], live_now_fails: [{ ...ridge, course: 'ridge-5k', wait_id: null, checks_before: [], checks_now: ['foot_access'], details: ['moved'] }] };
	const both = mergeLiveFailures(record, [fixed, lasting], TODAY);
	assert.deepEqual(both.cleared, [{ ...REF, course: 'pond-5k' }]);
	assert.deepEqual(both.failures, [record[1]]);
	assert.equal(liveFailuresText(mergeLiveFailures(record, [lasting], TODAY).failures), text);
	assert.equal(liveFailuresText(mergeLiveFailures([record[0]], [fixed], TODAY).failures), null);
});

test('a recorded failure of a park with no folder any more is dropped, and the file goes with the last one', () => {
	const gone = { region: 'us-va', park: 'gone', course: 'gone-5k', checks: ['backtrack'], details: ['d'], first_seen: '2026-12-01' };
	const kept = { region: 'us-va', park: 'shore', course: 'shore-5k', checks: ['parking'], details: ['d'], first_seen: '2026-12-08' };
	const { missing } = selectRecordedParks([gone, kept], [{ region: 'us-va', park: 'shore' }], { maxParks: 0, week: 0 });
	assert.deepEqual(mergeLiveFailures([gone, kept], [], TODAY, missing), { failures: [kept], cleared: [] });
	assert.equal(liveFailuresText(mergeLiveFailures([gone], [], TODAY, missing).failures), null);
	assert.deepEqual(mergeLiveFailures([gone, kept], [], TODAY).failures, [gone, kept]);
	const run = report([], { recorded: { rechecked: [], deferred: [], missing }, liveFailuresChanged: true });
	assert.equal(run.changed, true);
	assert.match(reportMarkdown(run), /- 1 named in `recheck_live_failures\.json` with no catalogue folder to rebuild; this run removes their entries: `us-va\/gone`/);
});

test('narrowing to one park narrows the recorded parks to rebuild and never the ones with no folder', () => {
	const record = [failure('ridge', 'ridge-5k'), failure('gone', 'gone-5k'), failure('bay', 'bay-5k'), failure('lost', 'lost-5k')];
	const parks = built(['bay', 'ridge', 'shore']);
	const missing = [{ region: 'us-va', park: 'gone' }, { region: 'us-va', park: 'lost' }];
	const opts = { maxParks: 5, week: 0 };
	assert.deepEqual(selectRecordedParks(record, parks, { ...opts, onlyPark: 'us-va/bay' }), { rechecked: [{ region: 'us-va', park: 'bay' }], deferred: [], missing });
	assert.deepEqual(selectRecordedParks(record, parks, { ...opts, onlyPark: 'us-va/shore' }), { rechecked: [], deferred: [], missing });
	assert.deepEqual(selectRecordedParks(record, parks, { ...opts, onlyPark: 'us-va/gone' }), { rechecked: [], deferred: [], missing });
	assert.deepEqual(selectRecordedParks(record, parks, { ...opts, onlyPark: null }), selectRecordedParks(record, parks, opts));
	const narrowed = selectRecordedParks(record, parks, { ...opts, onlyPark: 'us-va/bay' });
	assert.deepEqual(mergeLiveFailures(record, [], TODAY, narrowed.missing).failures, [record[2], record[0]]);
});

test('weekIndex is the same for a Monday run and its rerun, and one more the Monday after', () => {
	const monday = weekIndex(new Date('2026-12-21T07:17:00Z'));
	assert.equal(weekIndex(new Date('2026-12-23T23:59:59Z')), monday);
	assert.equal(weekIndex(new Date('2026-12-28T07:17:00Z')), monday + 1);
	assert.equal(weekIndex(new Date('2027-01-04T07:17:00Z')), monday + 2);
});

test('a held course the fresh build loads is newly passing, with its wait named', () => {
	const out = classifyPark(REF, manifest({ 'pond-half': ['parking'] }), manifest({}), [wait('pond-half', ['parking'])]);
	assert.deepEqual(out.newly_passes, [{ ...REF, course: 'pond-half', wait_id: 'pond-half', checks_before: ['parking'], checks_now: [], details: [] }]);
	assert.deepEqual(out.still_held, []);
	assert.deepEqual(out.live_now_fails, []);
	assert.equal(shouldWritePark(out), true);
});

test('a course held before and after is still held, on the same or other checks', () => {
	const out = classifyPark(REF, manifest({ 'pond-half': ['parking'], 'pond-10k': ['backtrack'] }), manifest({ 'pond-half': ['join_gap'], 'pond-10k': ['backtrack'] }), []);
	assert.deepEqual(out.still_held.map((c) => [c.course, c.checks_before, c.checks_now]), [
		['pond-10k', ['backtrack'], ['backtrack']],
		['pond-half', ['parking'], ['join_gap']],
	]);
	assert.deepEqual(out.still_held[1].details, ['join_gap: join_gap detail']);
	assert.equal(shouldWritePark(out), false);
});

test('a live course the fresh build holds is reported, and its park is not written', () => {
	const out = classifyPark(REF, manifest({ 'pond-half': ['parking'] }), manifest({ 'pond-5k': ['foot_access'] }), [wait('pond-half', ['parking'])]);
	assert.deepEqual(out.live_now_fails.map((c) => [c.course, c.checks_now, c.wait_id]), [['pond-5k', ['foot_access'], null]]);
	assert.equal(out.newly_passes.length, 1);
	assert.equal(shouldWritePark(out), false);
});

test('a staged park that becomes live clears every course that now loads', () => {
	const staged = manifest({});
	staged.release = { status: 'staged', reason: 'Every course fails.' };
	staged.gate.park_failures = [{ check: 'parking', detail: 'no car park' }];
	const out = classifyPark(REF, staged, manifest({ 'pond-half': ['laps'] }), []);
	assert.deepEqual(out.newly_passes.map((c) => c.course), ['pond-5k', 'pond-10k']);
	assert.deepEqual(out.newly_passes[0].checks_before, ['parking']);
	assert.deepEqual(out.still_held.map((c) => c.course), ['pond-half']);
});

test('a refused build reports every live course and keeps the held ones held', () => {
	const out = classifyRefusedBuild(REF, manifest({ 'pond-half': ['parking'] }), [wait('pond-half', ['parking'])], 'pond-5k: way 12 is missing');
	assert.equal(out.build_error, 'pond-5k: way 12 is missing');
	assert.deepEqual(out.live_now_fails.map((c) => [c.course, c.checks_now]), [['pond-5k', ['source_data']], ['pond-10k', ['source_data']]]);
	assert.match(out.live_now_fails[0].details[0], /way 12 is missing/);
	assert.deepEqual(out.still_held.map((c) => [c.course, c.wait_id, c.checks_now]), [['pond-half', 'pond-half', ['parking']]]);
	assert.equal(shouldWritePark(out), false);
});

test('the waits record gets cleared_at for a passing course and the fresh checks for a held one', () => {
	const before = [wait('pond-half', ['parking']), wait('pond-10k', ['backtrack']), wait('pond-5k', ['laps'], { cleared_at: '2026-12-05' })];
	const fresh = manifest({ 'pond-10k': ['join_gap', 'backtrack'] });
	const out = classifyPark(REF, manifest({ 'pond-half': ['parking'], 'pond-10k': ['backtrack'] }), fresh, parseWaits(waitsText(before), 'w', 'park'));
	const text = updatedWaitsText(waitsText(before), out, TODAY);
	const after = JSON.parse(text).waits;
	assert.equal(after[0].cleared_at, TODAY);
	assert.deepEqual(after[1].checks, ['join_gap', 'backtrack']);
	assert.equal(after[1].cleared_at, null);
	assert.deepEqual(after[2], before[2]);
	assert.deepEqual(Object.keys(after[0]), Object.keys(before[0]));
	assert.deepEqual(reconcileParkWaits(parseWaits(text, 'w', 'park'), fresh, 'us-va/pond'), []);
});

test('a held course on the same checks in another order leaves its wait untouched', () => {
	const before = [wait('pond-half', ['parking']), wait('pond-10k', ['backtrack', 'join_gap'])];
	const out = classifyPark(REF, manifest({ 'pond-half': ['parking'], 'pond-10k': ['join_gap', 'backtrack'] }), manifest({ 'pond-10k': ['join_gap', 'backtrack'] }), []);
	assert.deepEqual(JSON.parse(updatedWaitsText(waitsText(before), out, TODAY)).waits[1], before[1]);
});

test('a live failure is recorded once and kept byte for byte while it lasts', () => {
	const failing = classifyPark(REF, manifest({}), manifest({ 'pond-5k': ['foot_access'] }), []);
	const first = mergeLiveFailures([], [failing], '2026-12-21');
	assert.deepEqual(first.failures, [{ ...REF, course: 'pond-5k', checks: ['foot_access'], details: ['foot_access: foot_access detail'], first_seen: '2026-12-21' }]);
	const second = mergeLiveFailures(first.failures, [failing], '2026-12-28');
	assert.equal(liveFailuresText(second.failures), liveFailuresText(first.failures));
	assert.deepEqual(second.cleared, []);
});

test('a live failure on other checks is a new entry, and one that passes again is cleared', () => {
	const recorded = [{ ...REF, course: 'pond-5k', checks: ['foot_access'], details: ['d'], first_seen: '2026-12-21' }];
	const moved = mergeLiveFailures(recorded, [classifyPark(REF, manifest({}), manifest({ 'pond-5k': ['parking'] }), [])], '2026-12-28');
	assert.deepEqual(moved.failures.map((f) => [f.checks, f.first_seen]), [[['parking'], '2026-12-28']]);
	assert.deepEqual(moved.cleared, []);
	const passing = mergeLiveFailures(recorded, [classifyPark(REF, manifest({}), manifest({}), [])], '2026-12-28');
	assert.deepEqual(passing.failures, []);
	assert.deepEqual(passing.cleared, [{ ...REF, course: 'pond-5k' }]);
	assert.equal(liveFailuresText(passing.failures), null);
});

test('a park the run did not reach keeps its recorded live failures', () => {
	const recorded = [{ region: 'us-ky', park: 'cave', course: 'cave-5k', checks: ['parking'], details: ['d'], first_seen: '2026-12-14' }];
	const out = mergeLiveFailures(recorded, [classifyPark(REF, manifest({}), manifest({ 'pond-5k': ['foot_access'] }), [])], TODAY);
	assert.deepEqual(out.failures.map((f) => `${f.region}/${f.park}`), ['us-ky/cave', 'us-va/pond']);
	assert.deepEqual(out.cleared, []);
});

test('the live failures record round-trips and refuses another shape', () => {
	const recorded = [{ ...REF, course: 'pond-5k', checks: ['parking'], details: ['d'], first_seen: TODAY }];
	assert.deepEqual(parseLiveFailures(liveFailuresText(recorded)), recorded);
	assert.deepEqual(parseLiveFailures(null), []);
	assert.throws(() => parseLiveFailures('{"waits":[]}'), new RegExp(LIVE_FAILURES_FILE));
});

/**
 * A park folder on disk and a fake build that answers with `fresh` once the
 * fake fetch has run.
 *
 * @param {any} committed
 * @param {any[] | null} waits null for a park with no `waits.json`
 * @param {any | Error} fresh
 */
function parkOnDisk(committed, waits, fresh) {
	const root = fs.mkdtempSync(path.join(tmpdir(), 'course-recheck-test-'));
	const parkDir = path.join(root, 'park');
	const workDir = path.join(root, 'work');
	fs.mkdirSync(parkDir);
	fs.mkdirSync(workDir);
	fs.writeFileSync(path.join(parkDir, 'manifest.json'), JSON.stringify(committed));
	if (waits !== null) fs.writeFileSync(path.join(parkDir, 'waits.json'), waitsText(waits));
	fs.writeFileSync(path.join(parkDir, 'snapshot.json'), '{"fetched_at":"2026-12-01"}');
	/** @type {string[]} */
	const calls = [];
	return {
		root,
		parkDir,
		calls,
		opts: {
			ref: REF,
			parkDir,
			workDir,
			today: TODAY,
			/** @param {string} dir @param {'full' | 'course-ends'} mode */
			fetchSnapshot: async (dir, mode) => {
				calls.push(`fetch ${mode} ${path.relative(root, dir)}`);
				fs.writeFileSync(path.join(dir, 'snapshot.json'), `{"fetched_at":"${TODAY}","mode":"${mode}"}`);
			},
			/** @param {string} dir */
			build: (dir) => {
				calls.push(`build ${path.relative(root, dir)}`);
				if (fresh instanceof Error) throw new Error(`${dir}/park.json: ${fresh.message}`);
				return new Map([
					[path.join(dir, 'snapshot.json'), fs.readFileSync(path.join(dir, 'snapshot.json'), 'utf8')],
					[path.join(dir, 'manifest.json'), `${JSON.stringify(fresh, null, 2)}\n`],
					[path.join(dir, 'pond-half.geojson'), '{}\n'],
				]);
			},
		},
	};
}

test('recheckPark fetches, builds, fetches the course ends and builds again, in the copy only', async () => {
	const committed = manifest({ 'pond-half': ['parking'] });
	const park = parkOnDisk(committed, [wait('pond-half', ['parking'])], manifest({}));
	const { outcome, files } = await recheckPark(park.opts);
	assert.deepEqual(park.calls, ['fetch full work', 'build work', 'fetch course-ends work', 'build work']);
	assert.deepEqual(outcome.newly_passes.map((c) => c.course), ['pond-half']);
	assert.ok(files);
	assert.deepEqual([...files.keys()].sort(), ['manifest.json', 'pond-half.geojson', 'snapshot.json', 'waits.json']);
	assert.equal(JSON.parse(files.get('waits.json') ?? '').waits[0].cleared_at, TODAY);
	assert.match(files.get('snapshot.json') ?? '', /course-ends/);
	assert.deepEqual(JSON.parse(fs.readFileSync(path.join(park.parkDir, 'manifest.json'), 'utf8')), committed);
	assert.equal(fs.readFileSync(path.join(park.parkDir, 'snapshot.json'), 'utf8'), '{"fetched_at":"2026-12-01"}');
	fs.rmSync(park.root, { recursive: true });
});

test('recheckPark hands back no files when nothing passes, however the snapshot moved', async () => {
	const committed = manifest({ 'pond-half': ['parking'] });
	const park = parkOnDisk(committed, [wait('pond-half', ['parking'])], manifest({ 'pond-half': ['join_gap'] }));
	const { outcome, files } = await recheckPark(park.opts);
	assert.equal(files, null);
	assert.deepEqual(outcome.still_held.map((c) => c.checks_now), [['join_gap']]);
	fs.rmSync(park.root, { recursive: true });
});

test('recheckPark hands back no files for a park with a live course that would now fail', async () => {
	const park = parkOnDisk(manifest({ 'pond-half': ['parking'] }), [wait('pond-half', ['parking'])], manifest({ 'pond-5k': ['foot_access'] }));
	const { outcome, files } = await recheckPark(park.opts);
	assert.equal(files, null);
	assert.deepEqual(outcome.live_now_fails.map((c) => c.course), ['pond-5k']);
	fs.rmSync(park.root, { recursive: true });
});

test('recheckPark reports a refused build without the temporary path, and lets a failed fetch throw', async () => {
	const refused = parkOnDisk(manifest({ 'pond-half': ['parking'] }), [wait('pond-half', ['parking'])], new Error('pond-5k is 9 % off its published distance'));
	const { outcome, files } = await recheckPark(refused.opts);
	assert.equal(files, null);
	assert.equal(outcome.build_error, 'us-va/pond/park.json: pond-5k is 9 % off its published distance');
	assert.deepEqual(outcome.live_now_fails.map((c) => c.course), ['pond-5k', 'pond-10k']);
	fs.rmSync(refused.root, { recursive: true });

	const down = parkOnDisk(manifest({ 'pond-half': ['parking'] }), [wait('pond-half', ['parking'])], manifest({}));
	await assert.rejects(recheckPark({ ...down.opts, fetchSnapshot: async () => Promise.reject(new Error('fetch_snapshot.mjs exited 1')) }), /exited 1/);
	fs.rmSync(down.root, { recursive: true });
});

test('recheckPark reports a live course that would now fail in a park with no waits record, and writes nothing', async () => {
	const committed = manifest({});
	const park = parkOnDisk(committed, null, manifest({ 'pond-10k': ['foot_access'] }));
	const { outcome, files } = await recheckPark(park.opts);
	assert.equal(files, null);
	assert.deepEqual(outcome.live_now_fails.map((c) => [c.course, c.checks_now, c.wait_id]), [['pond-10k', ['foot_access'], null]]);
	assert.deepEqual([outcome.newly_passes, outcome.still_held], [[], []]);
	assert.deepEqual(fs.readdirSync(park.parkDir).sort(), ['manifest.json', 'snapshot.json']);
	assert.deepEqual(JSON.parse(fs.readFileSync(path.join(park.parkDir, 'manifest.json'), 'utf8')), committed);
	fs.rmSync(park.root, { recursive: true });
});

test('recheckPark finds nothing in a park with no waits record whose courses still pass, and reports every course when the build refuses', async () => {
	const same = parkOnDisk(manifest({}), null, manifest({}));
	const unchanged = await recheckPark(same.opts);
	assert.equal(unchanged.files, null);
	assert.deepEqual([unchanged.outcome.newly_passes, unchanged.outcome.still_held, unchanged.outcome.live_now_fails], [[], [], []]);
	assert.deepEqual(mergeLiveFailures([], [unchanged.outcome], TODAY), { failures: [], cleared: [] });
	fs.rmSync(same.root, { recursive: true });

	const refused = parkOnDisk(manifest({}), null, new Error('way 12 is missing'));
	const { outcome } = await recheckPark(refused.opts);
	assert.deepEqual(outcome.live_now_fails.map((c) => c.course), ['pond-5k', 'pond-10k', 'pond-half']);
	fs.rmSync(refused.root, { recursive: true });
});

test('a failed fetch in a park with no waits record throws, so it is a skipped park and never a live failure', async () => {
	const down = parkOnDisk(manifest({}), null, manifest({ 'pond-5k': ['foot_access'] }));
	await assert.rejects(recheckPark({ ...down.opts, fetchSnapshot: async () => Promise.reject(new Error('fetch_snapshot.mjs exited 1')) }), /exited 1/);
	const second = parkOnDisk(manifest({}), null, manifest({ 'pond-5k': ['foot_access'] }));
	await assert.rejects(
		recheckPark({ ...second.opts, fetchSnapshot: async (_dir, mode) => (mode === 'course-ends' ? Promise.reject(new Error('course ends exited 1')) : undefined) }),
		/course ends exited 1/,
	);
	const prior = [{ ...REF, course: 'pond-5k', checks: ['parking'], details: [], first_seen: '2026-12-01' }];
	assert.deepEqual(mergeLiveFailures(prior, [], TODAY), { failures: prior, cleared: [] });
	fs.rmSync(down.root, { recursive: true });
	fs.rmSync(second.root, { recursive: true });
});

test('a held course that passes in a park with no waits record is refused, not written', async () => {
	const park = parkOnDisk(manifest({ 'pond-half': ['parking'] }), null, manifest({}));
	await assert.rejects(recheckPark(park.opts), /no waits\.json/);
	fs.rmSync(park.root, { recursive: true });
});

/** @param {import('./course_recheck.mjs').ParkOutcome[]} outcomes @param {object} [over] */
function report(outcomes, over = {}) {
	return buildReport({
		generatedAt: '2026-12-21T06:00:00.000Z',
		onlyPark: null,
		recorded: { rechecked: [], deferred: [], missing: [] },
		visits: [
			{ ...REF, window: 'held', seconds: 0 },
			{ region: 'us-va', park: 'ridge', window: 'live', seconds: 0 },
		],
		selection: { rechecked: [REF], deferred: [{ region: 'us-ky', park: 'cave' }], notRechecked: [] },
		liveSelection: { rechecked: [{ region: 'us-va', park: 'ridge' }], deferred: [{ region: 'us-va', park: 'shore' }, { region: 'us-wv', park: 'gorge' }] },
		outcomes,
		written: [],
		liveFailuresCleared: [],
		liveFailuresChanged: false,
		errors: [],
		...over,
	});
}

test('the report is unchanged when no park was written and no live failure moved', () => {
	const stillHeld = classifyPark(REF, manifest({ 'pond-half': ['parking'] }), manifest({ 'pond-half': ['join_gap'] }), []);
	const r = report([stillHeld]);
	assert.equal(r.changed, false);
	assert.equal(r.parks_with_held_courses, 2);
	assert.equal(report([stillHeld], { written: [REF] }).changed, true);
	assert.equal(report([stillHeld], { liveFailuresChanged: true }).changed, true);
});

test('the pull request body lists a live course that would now fail under its own heading', () => {
	const out = classifyPark(REF, manifest({ 'pond-half': ['parking'] }), manifest({ 'pond-5k': ['foot_access'] }), []);
	const md = reportMarkdown(report([out], { liveFailuresChanged: true }));
	const live = md.slice(md.indexOf('## Live courses that would now fail'), md.indexOf('## Still held'));
	assert.match(live, /stay live and their files are unchanged/);
	assert.match(live, /\| `us-va\/pond` \| `pond-5k` \| foot_access \| foot_access: foot_access detail \|/);
	assert.match(md, /`pond-half`: was held on parking; not written: a live course of the same park would now fail/);
	assert.match(md, /Rechecked 1 of 2 other parks with a held course; 1 wait for a later run\./);
	assert.match(md, /Rechecked 1 of 3 other parks with no held course, for a live course that would now fail; 2 wait for a later run\./);
});

test('the report counts the parks with no held course and names the ones this run took', () => {
	const r = report([]);
	assert.equal(r.parks_without_held_courses, 3);
	assert.deepEqual(r.live_rechecked, [{ region: 'us-va', park: 'ridge' }]);
	assert.deepEqual(r.live_deferred.map((p) => p.park), ['shore', 'gorge']);
	assert.equal(r.changed, false);
});

test('the pull request body names a cleared wait, a moved check, a cleared live failure and a failed fetch', () => {
	const out = classifyPark(REF, manifest({ 'pond-half': ['parking'], 'pond-10k': ['backtrack'] }), manifest({ 'pond-10k': ['join_gap'] }), []);
	const md = reportMarkdown(
		report([out], {
			written: [REF],
			liveFailuresCleared: [{ ...REF, course: 'pond-5k' }],
			errors: [{ region: 'us-ky', park: 'cave', error: 'fetch_snapshot.mjs exited 1 | again' }],
		}),
	);
	assert.match(md, /`pond-half`: was held on parking; rebuilt park and cleared wait in this pull request/);
	assert.match(md, /## Live courses that would now fail\n\nNone\./);
	assert.match(md, /`pond-5k`: removed from `recheck_live_failures.json`/);
	assert.match(md, /Courses still held: 1\. On different checks than before: 1\./);
	assert.match(md, /`pond-10k`: backtrack -> join_gap \(checks updated in its wait/);
	assert.match(md, /`us-ky\/cave`: fetch_snapshot.mjs exited 1 \\\| again/);
});

test('the summary says what the run visited, how long each park took, and what it skipped and why', () => {
	const cave = { region: 'us-ky', park: 'cave' };
	const out = classifyPark(REF, manifest({ 'pond-half': ['parking'] }), manifest({}), []);
	const md = reportMarkdown(
		report([out], {
			written: [REF],
			recorded: { rechecked: [cave], deferred: [{ region: 'us-va', park: 'shore' }], missing: [{ region: 'us-va', park: 'gone' }] },
			visits: [
				{ ...cave, window: 'recorded', seconds: 41 },
				{ ...REF, window: 'held', seconds: 95 },
				{ region: 'us-va', park: 'ridge', window: 'live', seconds: 12 },
			],
			selection: {
				rechecked: [REF],
				deferred: [cave, { region: 'us-ky', park: 'falls' }],
				notRechecked: [{ region: 'us-va', park: 'dune', id: 'dune-unbuilt', why: 'unbuilt park: no catalogue folder to rebuild' }],
			},
			errors: [{ ...cave, error: 'fetch_snapshot.mjs exited 1' }],
		}),
	);
	assert.match(md, /Rechecked first 1 of 2 parks with a live failure on record; 1 wait for a later run\./);
	assert.match(md, /Rechecked 1 of 2 other parks with a held course; 1 wait for a later run\./);
	assert.match(md, /Rechecked 1 of 2 other parks with no held course, for a live course that would now fail; 1 wait for a later run\./);
	const run = md.slice(md.indexOf('## This run'));
	assert.match(run, /Visited 3 parks in 148 s, in this order\./);
	assert.match(run, /\| `us-ky\/cave` \| live failure on record \| 41 \| fetch failed, skipped \|\n\| `us-va\/pond` \| held course \| 95 \| 1 now pass, 0 still held, 0 live would now fail; written \|\n\| `us-va\/ridge` \| no held course \| 12 \| 0 now pass, 0 still held, 0 live would now fail \|/);
	assert.match(run, /- 1 with a live failure on record, past this run's cap; a later run takes them: `us-va\/shore`/);
	assert.match(run, /- 1 named in `recheck_live_failures\.json` with no catalogue folder to rebuild; this run removes their entries: `us-va\/gone`/);
	assert.match(run, /- 1 with a held course, past this run's cap; a later run takes them: `us-ky\/falls`/);
	assert.doesNotMatch(run, /held course, past this run's cap[^\n]*cave/);
	assert.match(run, /- 1 with no held course, past this run's cap; a later run takes them: `us-wv\/gorge`/);
	for (const park of ['us-ky/cave', 'us-va/pond', 'us-va/ridge', 'us-va/shore', 'us-va/gone', 'us-ky/falls', 'us-wv/gorge', 'us-va/dune']) {
		assert.equal(run.split(`\`${park}\``).length - 1, 1, `${park} is named once in the summary`);
	}
	assert.match(run, /- `us-va\/dune` `dune-unbuilt`: unbuilt park: no catalogue folder to rebuild/);
	assert.doesNotMatch(run, /Narrowed to/);
});

test('the summary of a run narrowed to one park says so, and a run with nothing to visit or skip says that', () => {
	const none = { rechecked: [], deferred: [] };
	const md = reportMarkdown(report([], { onlyPark: 'us-va/pond', visits: [], selection: { ...none, notRechecked: [] }, liveSelection: none }));
	const run = md.slice(md.indexOf('## This run'));
	assert.match(run, /Narrowed to `us-va\/pond`: every other park was left out by the `park` input\./);
	assert.match(run, /No park was visited\./);
	assert.match(run, /Nothing: every park in scope was visited\./);
});

test('a recorded park waiting past its cap that its own window takes is counted as visited there, and nowhere as waiting', () => {
	const shore = { region: 'us-va', park: 'shore' };
	const md = reportMarkdown(
		report([], {
			recorded: { rechecked: [], deferred: [shore, REF], missing: [] },
			visits: [
				{ ...REF, window: 'held', seconds: 3 },
				{ region: 'us-va', park: 'ridge', window: 'live', seconds: 4 },
			],
		}),
	);
	assert.match(md, /Rechecked first 0 of 1 parks with a live failure on record; 1 wait for a later run\./);
	assert.match(md, /Rechecked 1 of 2 other parks with a held course; 1 wait for a later run\./);
	assert.match(md, /Rechecked 1 of 2 other parks with no held course, for a live course that would now fail; 1 wait for a later run\./);
	const run = md.slice(md.indexOf('## This run'));
	assert.match(run, /- 1 with a live failure on record, past this run's cap; a later run takes them: `us-va\/shore`\n/);
	assert.match(run, /- 1 with no held course, past this run's cap; a later run takes them: `us-wv\/gorge`\n/);
	for (const park of ['us-va/pond', 'us-va/ridge', 'us-va/shore', 'us-ky/cave', 'us-wv/gorge']) {
		assert.equal(run.split(`\`${park}\``).length - 1, 1, `${park} is named once in the summary`);
	}
});
