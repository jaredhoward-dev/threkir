// The record of held and unbuilt courses (issue #1648, decisions § 3098): the
// checked parse, the reconcile against a manifest, the listing, and the
// committed catalogue's own record.
// Run: node --test scripts/parks/lib/course_waits.test.mjs

import assert from 'node:assert/strict';
import fs from 'node:fs';
import { tmpdir } from 'node:os';
import path from 'node:path';
import test from 'node:test';

import { CATALOGUE, UNBUILT_PARKS, readCatalogueWaits } from '../list_waits.mjs';
import { RACE_DISTANCES, UNBUILT_PARKS_FILE, WAITS_FILE, listParkWaits, listUnbuiltParkWaits, parseWaits, reconcileParkWaits, waitingCourses } from './course_waits.mjs';
import { GATE_CHECKS } from './golive_gate.mjs';

/**
 * @param {object} [over]
 * @returns {any} loosely typed, so a case can bend one field out of shape
 */
function held(over = {}) {
	return {
		id: 'pond-5k',
		course: 'pond-5k',
		race_distance: null,
		checks: ['backtrack'],
		reason: 'Each lap re-runs 57 % of itself, over 15 %.',
		recorded_at: '2026-11-20',
		source: { issue: 1430 },
		cleared_at: null,
		...over,
	};
}

/** @param {object} [over] */
function unbuilt(over = {}) {
	return held({ id: 'pond-half', course: null, race_distance: 'half', checks: ['parking'], ...over });
}

/** @param {object} [over] */
function unbuiltPark(over = {}) {
	return unbuilt({ park: { region: 'us-va', slug: 'mill-park', name: 'Mill Park', osm_boundary: 'way/1' }, ...over });
}

/**
 * @param {any[]} waits
 * @param {'park' | 'unbuilt_park'} [scope]
 */
function parse(waits, scope = 'park') {
	return parseWaits(JSON.stringify({ waits }), 'f.json', scope);
}

/**
 * A park with a live 10K and a 5K the gate holds on backtrack.
 *
 * @param {object} [over]
 * @returns {any}
 */
function manifest(over = {}) {
	return {
		park: { slug: 'pond', name: 'Pond Park', osm_boundary: 'relation/7' },
		release: { status: 'live', held: [{ course: 'pond-5k', reason: 'Go-live gate failed: backtrack.' }] },
		gate: { park_failures: [] },
		courses: [],
		race_courses: [
			{ slug: 'pond-5k', race_distance: '5k', gate_failures: [{ check: 'backtrack', detail: 'each lap re-runs 57 % of itself, over 15 %' }] },
			{ slug: 'pond-10k', race_distance: '10k', gate_failures: [] },
		],
		...over,
	};
}

test('a well-formed record parses, held and unbuilt entries alike', () => {
	const waits = parse([held(), unbuilt()]);
	assert.deepEqual(waits[0], held());
	assert.equal(waits[1].course, null);
	assert.equal(waits[1].race_distance, 'half');
	assert.deepEqual(parse([held({ source: { issue: 1595, decision: 2855 } })])[0].source, { issue: 1595, decision: 2855 });
});

test('a file that is not { waits: [...] }, or lists none, is refused', () => {
	assert.throws(() => parseWaits('[]', 'f.json', 'park'), /must be \{ "waits": \[\.\.\.\] \}/);
	assert.throws(() => parseWaits('{"waits":[],"note":"x"}', 'f.json', 'park'), /must be \{ "waits"/);
	assert.throws(() => parse([]), /lists no waits: delete the file/);
});

test('an entry with a missing or extra key is refused', () => {
	const { cleared_at: _dropped, ...short } = held();
	assert.throws(() => parse([short]), /wait 1 takes exactly checks,cleared_at,course,id,race_distance,reason,recorded_at,source/);
	assert.throws(() => parse([held({ note: 'x' })]), /takes exactly/);
	assert.throws(() => parse([unbuiltPark()]), /takes exactly/, 'a park folder entry names no park');
});

test('a check the go-live gate cannot emit is refused, and every one it can is taken', () => {
	assert.throws(() => parse([held({ checks: ['too_hilly'] })]), /check "too_hilly" is not one the go-live gate emits/);
	assert.throws(() => parse([held({ checks: ['start_parking'] })]), /not one the go-live gate emits/, 'a gate note is not a failing check');
	assert.throws(() => parse([held({ checks: [] })]), /non-empty list without repeats/);
	assert.throws(() => parse([held({ checks: ['backtrack', 'backtrack'] })]), /non-empty list without repeats/);
	assert.deepEqual(parse([held({ checks: [...GATE_CHECKS] })])[0].checks, [...GATE_CHECKS]);
});

test('ids, dates, reasons and sources are checked', () => {
	assert.throws(() => parse([held({ id: 'Pond 5K' })]), /id is not a slug/);
	assert.throws(() => parse([held(), held()]), /uses an id twice/);
	assert.throws(() => parse([held(), held({ id: 'pond-5k-again' })]), /two open waits for one course/);
	assert.throws(() => parse([held({ recorded_at: '20 Nov 2026' })]), /recorded_at must be a YYYY-MM-DD date/);
	assert.throws(() => parse([held({ recorded_at: '2026-13-40' })]), /recorded_at must be a YYYY-MM-DD date/);
	assert.throws(() => parse([held({ reason: '  ' })]), /reason must be 1-500 characters/);
	assert.throws(() => parse([held({ reason: 'x'.repeat(501) })]), /reason must be 1-500 characters/);
	assert.throws(() => parse([held({ source: {} })]), /source takes an issue number, a decision number or both/);
	assert.throws(() => parse([held({ source: { issue: 1430, owner: 'someone' } })]), /source takes an issue number/);
	assert.throws(() => parse([held({ source: { issue: '1430' } })]), /source issue must be a positive whole number/);
});

test('an unbuilt entry names its distance and a built one leaves it to the manifest', () => {
	assert.deepEqual(RACE_DISTANCES, ['5k', '10k', '15k', 'half', 'marathon', '50k', '50mi', '100k']);
	assert.throws(() => parse([unbuilt({ race_distance: null })]), /race_distance must be one of 5k, 10k/);
	assert.throws(() => parse([unbuilt({ race_distance: '8k' })]), /race_distance must be one of/);
	assert.throws(() => parse([held({ race_distance: '5k' })]), /race_distance must be null for a built course/);
});

test('a cleared entry names the course that went live, on or after the day it was recorded', () => {
	assert.equal(parse([held({ cleared_at: '2026-12-25' })])[0].cleared_at, '2026-12-25');
	assert.throws(() => parse([unbuilt({ cleared_at: '2026-12-25' })]), /is cleared but names no course/);
	assert.throws(() => parse([held({ cleared_at: '2026-11-01' })]), /was cleared before it was recorded/);
	assert.throws(() => parse([held({ cleared_at: 'yes' })]), /cleared_at must be a YYYY-MM-DD date/);
});

test('an unbuilt park entry names its park and never a built course', () => {
	const [wait] = parse([unbuiltPark()], 'unbuilt_park');
	assert.deepEqual(wait.park, { region: 'us-va', slug: 'mill-park', name: 'Mill Park', osm_boundary: 'way/1' });
	assert.equal(parse([unbuiltPark({ park: { region: 'us-va', slug: 'mill-park', name: 'Mill Park', osm_boundary: null } })], 'unbuilt_park')[0].park?.osm_boundary, null);
	assert.throws(() => parse([unbuilt()], 'unbuilt_park'), /takes exactly/);
	assert.throws(() => parse([unbuiltPark({ course: 'mill-5k', race_distance: null })], 'unbuilt_park'), /a built park's waits go in its own folder/);
	assert.throws(() => parse([unbuiltPark({ park: { region: 'us-va', slug: 'mill-park', name: 'Mill Park' } })], 'unbuilt_park'), /park takes exactly region, slug, name and osm_boundary/);
	assert.throws(() => parse([unbuiltPark({ park: { region: 'Virginia', slug: 'mill-park', name: 'Mill Park', osm_boundary: null } })], 'unbuilt_park'), /park region must be a catalogue region folder/);
	assert.throws(() => parse([unbuiltPark({ park: { region: 'us-va', slug: 'mill-park', name: 'Mill Park', osm_boundary: 'node/1' } })], 'unbuilt_park'), /osm_boundary must be way/);
});

test('the waiting courses of a manifest are its held ones, or every course of a staged park', () => {
	assert.deepEqual([...waitingCourses(manifest(), 'p')], [['pond-5k', { race_distance: '5k', checks: ['backtrack'], details: ['backtrack: each lap re-runs 57 % of itself, over 15 %'] }]]);
	assert.equal(waitingCourses(manifest({ release: { status: 'live' } }), 'p').size, 0);
	const staged = manifest({
		release: { status: 'staged', reason: 'Go-live gate failed: park: source_data.' },
		gate: { park_failures: [{ check: 'source_data', detail: 'no course_ends fetched' }] },
	});
	const waiting = waitingCourses(staged, 'p');
	assert.deepEqual([...waiting.keys()], ['pond-5k', 'pond-10k']);
	assert.deepEqual(waiting.get('pond-10k')?.checks, ['source_data'], 'a course that fails nothing itself waits on the park-wide check');
	assert.deepEqual(waiting.get('pond-5k')?.checks, ['backtrack']);
	assert.equal(waitingCourses({ ...manifest({ release: { status: 'live' } }), race_courses: undefined }, 'p').size, 0, 'a manifest with no race courses');
	assert.throws(() => waitingCourses(manifest({ release: undefined }), 'p'), /p has no release/);
});

test('a record in step with its manifest has nothing to report', () => {
	assert.deepEqual(reconcileParkWaits(parse([held(), unbuilt()]), manifest(), 'r/pond'), []);
	assert.deepEqual(reconcileParkWaits([], manifest({ release: { status: 'live' } }), 'r/pond'), []);
});

test('a held course with no open entry is reported', () => {
	assert.deepEqual(reconcileParkWaits([], manifest(), 'r/pond'), ['r/pond: pond-5k is held by the gate (backtrack) and has no open entry in waits.json']);
	const cleared = parse([held({ cleared_at: '2026-12-01' })]);
	assert.deepEqual(reconcileParkWaits(cleared, manifest(), 'r/pond'), [
		'r/pond: pond-5k is held by the gate (backtrack) and has no open entry in waits.json',
		'r/pond: wait pond-5k is cleared and pond-5k is still held (backtrack)',
	]);
});

test('an open entry for a course that is now live is reported, and a cleared one is not', () => {
	const live = manifest({ release: { status: 'live' } });
	assert.deepEqual(reconcileParkWaits(parse([held()]), live, 'r/pond'), ['r/pond: wait pond-5k is open and pond-5k is now live: set its cleared_at']);
	assert.deepEqual(reconcileParkWaits(parse([held({ cleared_at: '2026-12-25' })]), live, 'r/pond'), []);
});

test('an entry whose checks differ from the manifest, or whose course is not in it, is reported', () => {
	assert.deepEqual(reconcileParkWaits(parse([held({ checks: ['parking'] })]), manifest(), 'r/pond'), [
		'r/pond: wait pond-5k records parking and the manifest holds pond-5k on backtrack',
	]);
	assert.deepEqual(reconcileParkWaits(parse([held(), held({ id: 'pond-50k', course: 'pond-50k' })]), manifest(), 'r/pond'), [
		'r/pond: wait pond-50k names pond-50k, which the manifest does not have',
	]);
	assert.deepEqual(reconcileParkWaits(parse([held(), unbuilt({ id: 'pond-10k', race_distance: '10k' })]), manifest(), 'r/pond'), [
		'r/pond: wait pond-10k is recorded as unbuilt and the manifest has that course: set its course',
	]);
});

test('the listing carries open waits only, with the gate detail and distance from the manifest', () => {
	const waits = parse([held(), unbuilt(), held({ id: 'pond-10k', course: 'pond-10k', cleared_at: '2026-12-01' })]);
	const listed = listParkWaits('r', 'pond', waits, manifest());
	assert.deepEqual(
		listed.map((w) => [w.id, w.state, w.race_distance]),
		[
			['pond-5k', 'held', '5k'],
			['pond-half', 'unbuilt', 'half'],
		],
	);
	assert.deepEqual(listed[0], {
		region: 'r',
		park: 'pond',
		park_built: true,
		park_name: 'Pond Park',
		osm_boundary: 'relation/7',
		id: 'pond-5k',
		state: 'held',
		course: 'pond-5k',
		race_distance: '5k',
		checks: ['backtrack'],
		details: ['backtrack: each lap re-runs 57 % of itself, over 15 %'],
		reason: 'Each lap re-runs 57 % of itself, over 15 %.',
		recorded_at: '2026-11-20',
		source: { issue: 1430 },
	});
	assert.deepEqual(listed[1].details, []);
	const [park] = listUnbuiltParkWaits(parse([unbuiltPark()], 'unbuilt_park'));
	assert.deepEqual([park.region, park.park, park.park_built, park.park_name, park.osm_boundary, park.state], ['us-va', 'mill-park', false, 'Mill Park', 'way/1', 'unbuilt']);
});

/**
 * A catalogue on disk holding the `manifest()` park at `zz/pond`.
 *
 * @param {{ waits?: any[], unbuiltParks?: any[] }} files
 */
function catalogueOnDisk({ waits, unbuiltParks }) {
	const dir = fs.mkdtempSync(path.join(tmpdir(), 'course-waits-'));
	const parkDir = path.join(dir, 'catalogue', 'zz', 'pond');
	fs.mkdirSync(parkDir, { recursive: true });
	fs.writeFileSync(path.join(parkDir, 'manifest.json'), JSON.stringify(manifest()));
	if (waits) fs.writeFileSync(path.join(parkDir, WAITS_FILE), JSON.stringify({ waits }));
	const unbuiltFile = path.join(dir, UNBUILT_PARKS_FILE);
	if (unbuiltParks) fs.writeFileSync(unbuiltFile, JSON.stringify({ waits: unbuiltParks }));
	return { root: path.join(dir, 'catalogue'), unbuiltFile, dir };
}

test('the catalogue read lists park and unbuilt-park waits, and narrows by region and park', (t) => {
	const { root, unbuiltFile, dir } = catalogueOnDisk({ waits: [held()], unbuiltParks: [unbuiltPark()] });
	t.after(() => fs.rmSync(dir, { recursive: true }));
	const all = readCatalogueWaits(root, unbuiltFile);
	assert.deepEqual(all.problems, []);
	assert.deepEqual(all.parks, [{ region: 'zz', park: 'pond' }]);
	assert.deepEqual(readCatalogueWaits(root, unbuiltFile, { region: 'us-va' }).parks, []);
	assert.deepEqual(
		all.waits.map((w) => `${w.region}/${w.park}/${w.id}`),
		['zz/pond/pond-5k', 'us-va/mill-park/pond-half'],
	);
	assert.deepEqual(readCatalogueWaits(root, unbuiltFile, { region: 'zz' }).waits.map((w) => w.id), ['pond-5k']);
	assert.deepEqual(readCatalogueWaits(root, unbuiltFile, { park: 'mill-park' }).waits.map((w) => w.id), ['pond-half']);
	assert.deepEqual(readCatalogueWaits(root, unbuiltFile, { region: 'us-va', park: 'pond' }).waits, []);
});

test('the catalogue read reports a held course with no record and lists nothing for that park', (t) => {
	const { root, unbuiltFile, dir } = catalogueOnDisk({});
	t.after(() => fs.rmSync(dir, { recursive: true }));
	assert.deepEqual(readCatalogueWaits(root, unbuiltFile), {
		waits: [],
		problems: ['zz/pond: pond-5k is held by the gate (backtrack) and has no open entry in waits.json'],
		parks: [{ region: 'zz', park: 'pond' }],
	});
});

test('an unbuilt park that now has a catalogue folder is reported', (t) => {
	const { root, unbuiltFile, dir } = catalogueOnDisk({ waits: [held()], unbuiltParks: [unbuiltPark({ park: { region: 'zz', slug: 'pond', name: 'Pond Park', osm_boundary: null } })] });
	t.after(() => fs.rmSync(dir, { recursive: true }));
	assert.deepEqual(readCatalogueWaits(root, unbuiltFile).problems, ["unbuilt_parks.json: wait pond-half is for zz/pond, which now has a catalogue folder: move it to that folder's waits.json"]);
});

test('an unbuilt park with a catalogue folder is reported only when the read is not narrowed away from it', (t) => {
	const { root, unbuiltFile, dir } = catalogueOnDisk({ waits: [held()], unbuiltParks: [unbuiltPark({ park: { region: 'zz', slug: 'pond', name: 'Pond Park', osm_boundary: null } })] });
	t.after(() => fs.rmSync(dir, { recursive: true }));
	fs.mkdirSync(path.join(root, 'zz', 'mill-park'));
	assert.equal(readCatalogueWaits(root, unbuiltFile, { region: 'zz' }).problems.length, 1);
	assert.equal(readCatalogueWaits(root, unbuiltFile, { park: 'pond' }).problems.length, 1);
	assert.deepEqual(readCatalogueWaits(root, unbuiltFile, { region: 'us-va' }).problems, []);
	assert.deepEqual(readCatalogueWaits(root, unbuiltFile, { park: 'mill-park' }).problems, []);
	assert.deepEqual(readCatalogueWaits(root, unbuiltFile, { region: 'zz', park: 'mill-park' }).problems, []);
});

test('an unbuilt parks file that cannot be read or parsed is a problem, and the park waits are still listed', (t) => {
	const { root, unbuiltFile, dir } = catalogueOnDisk({ waits: [held()] });
	t.after(() => fs.rmSync(dir, { recursive: true }));
	const listed = [{ region: 'zz', park: 'pond' }];
	/** @param {RegExp} problem @param {{ region?: string, park?: string }} [only] */
	const check = (problem, only) => {
		const out = readCatalogueWaits(root, unbuiltFile, only);
		assert.equal(out.problems.length, 1);
		assert.match(out.problems[0], problem);
		assert.deepEqual(out.parks, listed);
		assert.deepEqual(out.waits.map((w) => w.id), ['pond-5k']);
	};
	fs.writeFileSync(unbuiltFile, '{ "waits": [');
	check(/^unbuilt_parks\.json cannot be read: /);
	check(/^unbuilt_parks\.json cannot be read: /, { region: 'zz', park: 'pond' });
	fs.writeFileSync(unbuiltFile, JSON.stringify({ waits: [] }));
	check(/^unbuilt_parks\.json lists no waits: delete the file instead$/);
	fs.writeFileSync(unbuiltFile, JSON.stringify({ waits: [unbuiltPark({ id: 'Not A Slug' })] }));
	check(/^unbuilt_parks\.json wait 1 id is not a slug$/);
	fs.rmSync(unbuiltFile);
	fs.mkdirSync(unbuiltFile);
	check(/^unbuilt_parks\.json cannot be read: EISDIR/);
});

test("a park's manifest or waits file that cannot be read or parsed is a problem, and the other parks are still listed", (t) => {
	const { root, unbuiltFile, dir } = catalogueOnDisk({ waits: [held()], unbuiltParks: [unbuiltPark()] });
	t.after(() => fs.rmSync(dir, { recursive: true }));
	const parkDir = path.join(root, 'zz', 'bog');
	const manifestFile = path.join(parkDir, 'manifest.json');
	const waitsFile = path.join(parkDir, WAITS_FILE);
	/** @param {string | null} manifestText @param {string | null} waitsText @param {RegExp[]} expected */
	const check = (manifestText, waitsText, expected) => {
		fs.rmSync(parkDir, { recursive: true, force: true });
		fs.mkdirSync(parkDir);
		if (manifestText === null) fs.mkdirSync(manifestFile);
		else fs.writeFileSync(manifestFile, manifestText);
		if (waitsText === null) fs.mkdirSync(waitsFile);
		else fs.writeFileSync(waitsFile, waitsText);
		const out = readCatalogueWaits(root, unbuiltFile);
		assert.equal(out.problems.length, expected.length, out.problems.join('\n'));
		expected.forEach((problem, i) => assert.match(out.problems[i], problem));
		assert.deepEqual(out.parks.map((p) => p.park), ['bog', 'pond'], 'a park with an unreadable manifest is not a removed one');
		assert.deepEqual(out.waits.map((w) => w.park), ['pond', 'mill-park']);
	};
	const goodManifest = JSON.stringify(manifest());
	const goodWaits = JSON.stringify({ waits: [held()] });
	check('{ "park": ', goodWaits, [/^zz\/bog\/manifest\.json cannot be read: /]);
	check('null', goodWaits, [/^zz\/bog\/manifest\.json cannot be read: it is not a JSON object$/]);
	check(null, goodWaits, [/^zz\/bog\/manifest\.json cannot be read: EISDIR/]);
	check('{}', goodWaits, [/^zz\/bog has no release/]);
	check(goodManifest, '{ "waits": [', [/^zz\/bog\/waits\.json cannot be read: /]);
	check(goodManifest, '{ "waits": [] }', [/^zz\/bog\/waits\.json lists no waits: delete the file instead$/]);
	check(goodManifest, null, [/^zz\/bog\/waits\.json cannot be read: EISDIR/]);
	check('{', '{', [/^zz\/bog\/manifest\.json cannot be read: /, /^zz\/bog\/waits\.json cannot be read: /]);
});

// The committed catalogue's own record. A held course with no entry, an open
// entry for a course that now loads, and a check the gate cannot emit each
// fail here, in CI's globbed parks suites.
test('every committed held course has an open entry, and no entry is out of step with its manifest', () => {
	const { waits, problems } = readCatalogueWaits(CATALOGUE, UNBUILT_PARKS);
	assert.deepEqual(problems, []);
	assert.ok(waits.some((w) => w.state === 'held') && waits.some((w) => w.state === 'unbuilt' && w.park_built) && waits.some((w) => !w.park_built));
	for (const wait of waits) {
		for (const check of wait.checks) assert.ok(GATE_CHECKS.includes(check), `${wait.id}: ${check}`);
		if (wait.state === 'held') assert.ok(wait.details.length > 0, `${wait.id} carries the manifest's gate detail`);
	}
	assert.equal(new Set(waits.map((w) => `${w.region}/${w.park}/${w.id}`)).size, waits.length);
});

test('a waits file sits only in a park folder that has a manifest', () => {
	for (const region of fs.readdirSync(CATALOGUE)) {
		for (const park of fs.readdirSync(path.join(CATALOGUE, region))) {
			const dir = path.join(CATALOGUE, region, park);
			if (fs.existsSync(path.join(dir, WAITS_FILE))) assert.ok(fs.existsSync(path.join(dir, 'manifest.json')), `${region}/${park}/${WAITS_FILE} has no manifest beside it`);
		}
	}
});
