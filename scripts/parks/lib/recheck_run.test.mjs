// Whole runs of recheck.mjs (issue #1648, decisions § 3496) on a catalogue in
// a temporary folder, with the fetch, the build and the clock injected: what
// the script reads, visits, writes and exits with. Nothing here reaches a
// network or the committed catalogue. The rules it applies are tested in
// course_recheck.test.mjs.
// Run: node --test scripts/parks/lib/recheck_run.test.mjs

import assert from 'node:assert/strict';
import fs from 'node:fs';
import { tmpdir } from 'node:os';
import path from 'node:path';
import test from 'node:test';

import { main } from '../recheck.mjs';

const NOW = new Date('2026-12-21T07:17:00Z');

/**
 * A one-course park's manifest, the course held on `checks` or live.
 *
 * @param {string} park
 * @param {string[]} [checks]
 */
function manifest(park, checks = []) {
	const slug = `${park}-5k`;
	return {
		park: { slug: park, name: park },
		release: checks.length === 0 ? { status: 'live' } : { status: 'live', held: [{ course: slug, reason: 'Fails a check.' }] },
		gate: { park_failures: [] },
		race_courses: [{ slug, race_distance: '5k', ...(checks.length === 0 ? {} : { gate_failures: checks.map((check) => ({ check, detail: `${check} detail` })) }) }],
	};
}

/** @param {string} park @param {string[]} [checks] */
const failure = (park, checks = ['foot_access']) => ({
	region: 'zz',
	park,
	course: `${park}-5k`,
	checks,
	details: checks.map((check) => `${check}: ${check} detail`),
	first_seen: '2026-12-01',
});

/**
 * @param {import('node:test').TestContext} t
 * @param {{ parks: Record<string, string[]>, fresh?: Record<string, string[]>, recorded?: object[], fetchFails?: string[] }} spec
 *   `parks` maps a committed park to its course's failed checks, `fresh` to
 *   what the rebuild finds (nothing, when not named)
 */
function sandbox(t, { parks, fresh = {}, recorded, fetchFails = [] }) {
	const dir = fs.mkdtempSync(path.join(tmpdir(), 'recheck-run-test-'));
	t.after(() => fs.rmSync(dir, { recursive: true }));
	const catalogue = path.join(dir, 'catalogue');
	fs.mkdirSync(path.join(catalogue, 'zz'), { recursive: true });
	for (const [park, checks] of Object.entries(parks)) {
		const parkDir = path.join(catalogue, 'zz', park);
		fs.mkdirSync(parkDir);
		fs.writeFileSync(path.join(parkDir, 'manifest.json'), JSON.stringify(manifest(park, checks)));
		if (checks.length > 0) {
			const wait = { id: `${park}-5k`, course: `${park}-5k`, race_distance: null, checks, reason: 'Fails a check.', recorded_at: '2026-12-01', source: { issue: 1648 }, cleared_at: null };
			fs.writeFileSync(path.join(parkDir, 'waits.json'), JSON.stringify({ waits: [wait] }));
		}
	}
	const liveFailuresPath = path.join(dir, 'recheck_live_failures.json');
	if (recorded) fs.writeFileSync(liveFailuresPath, `${JSON.stringify({ live_failures: recorded }, null, 2)}\n`);
	const githubOutput = path.join(dir, 'github_output');
	const reportJson = path.join(dir, 'report.json');
	const reportMd = path.join(dir, 'report.md');
	/** @type {string[]} */
	const fetched = [];
	/** @param {string} workDir */
	const parkOf = (workDir) => JSON.parse(fs.readFileSync(path.join(workDir, 'manifest.json'), 'utf8')).park.slug;
	/** @param {string} park @param {string} name */
	const read = (park, name) => JSON.parse(fs.readFileSync(path.join(catalogue, 'zz', park, name), 'utf8'));
	return {
		catalogue,
		liveFailuresPath,
		reportJson,
		reportMd,
		fetched,
		read,
		recorded: () => (fs.existsSync(liveFailuresPath) ? JSON.parse(fs.readFileSync(liveFailuresPath, 'utf8')).live_failures : null),
		report: () => JSON.parse(fs.readFileSync(reportJson, 'utf8')),
		output: () => fs.readFileSync(githubOutput, 'utf8'),
		/** @param {string[]} args */
		run: (...args) =>
			main(['--report-json', reportJson, '--report-md', reportMd, ...args], {
				catalogue,
				unbuiltParks: path.join(dir, 'unbuilt_parks.json'),
				liveFailuresPath,
				githubOutput,
				now: NOW,
				fetchSnapshot: async (workDir, mode) => {
					const park = parkOf(workDir);
					if (mode === 'full') fetched.push(park);
					if (fetchFails.includes(park)) throw new Error('fetch_snapshot.mjs exited 1');
				},
				build: (workDir) => {
					const park = parkOf(workDir);
					return new Map([[path.join(workDir, 'manifest.json'), JSON.stringify(manifest(park, fresh[park]))]]);
				},
			}),
	};
}

test('a run drops the recorded failure of a park whose folder is gone, and keeps one it could not fetch', async (t) => {
	const kept = failure('pond');
	const box = sandbox(t, { parks: { pond: [], fen: [] }, recorded: [failure('gone'), kept], fetchFails: ['pond'] });
	assert.equal(await box.run(), 0);
	assert.deepEqual(box.fetched, ['pond', 'fen'], 'the recorded park goes first and the missing one is not fetched');
	assert.deepEqual(box.recorded(), [kept]);
	assert.equal(box.output(), 'changed=true\n');
	assert.deepEqual(box.report().errors.map((/** @type {{ park: string }} */ e) => e.park), ['pond']);
});

test('the record goes when the last park on it is gone', async (t) => {
	const box = sandbox(t, { parks: { pond: [] }, recorded: [failure('gone')] });
	assert.equal(await box.run(), 0);
	assert.equal(box.recorded(), null);
	assert.equal(box.output(), 'changed=true\n');
});

test('a run narrowed to one park drops the entry of a park that is gone and leaves another park\'s entry alone', async (t) => {
	const fen = failure('fen');
	const box = sandbox(t, { parks: { pond: [], fen: [] }, recorded: [failure('gone'), fen] });
	assert.equal(await box.run('--park', 'zz/pond'), 0);
	assert.deepEqual(box.fetched, ['pond'], 'the recorded park outside the narrowing is not rebuilt');
	assert.deepEqual(box.recorded(), [fen]);
	assert.equal(box.output(), 'changed=true\n');
	assert.deepEqual(box.report().recorded_missing, [{ region: 'zz', park: 'gone' }]);
	assert.match(fs.readFileSync(box.reportMd, 'utf8'), /Narrowed to `zz\/pond`[\s\S]*this run removes their entries: `zz\/gone`/);
});

test('a run narrowed to a park that is gone drops its entry and visits nothing', async (t) => {
	const pond = failure('pond');
	const box = sandbox(t, { parks: { pond: [] }, recorded: [failure('gone'), pond] });
	assert.equal(await box.run('--park', 'zz/gone'), 0);
	assert.deepEqual(box.fetched, []);
	assert.deepEqual(box.recorded(), [pond]);
});

test('a held course that now passes is written with its wait cleared, and a live one that now fails is only recorded', async (t) => {
	const box = sandbox(t, { parks: { bog: ['parking'], pond: [] }, fresh: { pond: ['foot_access'] } });
	assert.equal(await box.run(), 0);
	assert.deepEqual(box.read('bog', 'manifest.json'), manifest('bog'));
	assert.equal(box.read('bog', 'waits.json').waits[0].cleared_at, '2026-12-21');
	assert.deepEqual(box.read('pond', 'manifest.json'), manifest('pond'));
	assert.deepEqual(box.recorded().map((/** @type {any} */ f) => [f.course, f.checks, f.first_seen]), [['pond-5k', ['foot_access'], '2026-12-21']]);
	assert.equal(box.output(), 'changed=true\n');
	assert.ok(fs.readFileSync(box.reportMd, 'utf8').includes('pond-5k'));
});

test('a run in which nothing moved writes no record and says so', async (t) => {
	const box = sandbox(t, { parks: { bog: ['parking'], pond: [] }, fresh: { bog: ['parking'] } });
	assert.equal(await box.run(), 0);
	assert.equal(box.recorded(), null);
	assert.equal(box.read('bog', 'waits.json').waits[0].cleared_at, null);
	assert.equal(box.output(), 'changed=false\n');
});

test('a run in which every park failed to fetch exits 1 and keeps the record', async (t) => {
	const box = sandbox(t, { parks: { pond: [] }, recorded: [failure('pond')], fetchFails: ['pond'] });
	assert.equal(await box.run(), 1);
	assert.deepEqual(box.recorded(), [failure('pond')]);
	assert.equal(box.output(), 'changed=false\n');
});

test('an unreadable manifest stops the run before it fetches or writes anything', async (t) => {
	const box = sandbox(t, { parks: { bog: [], pond: [] }, recorded: [failure('bog')] });
	fs.writeFileSync(path.join(box.catalogue, 'zz', 'bog', 'manifest.json'), '{ "park": ');
	assert.equal(await box.run(), 1);
	assert.deepEqual(box.fetched, []);
	assert.deepEqual(box.recorded(), [failure('bog')], 'a park that cannot be read is not a removed one');
	assert.equal(fs.existsSync(box.reportJson), false);
});

test('a bad argument exits 2 before anything is read', async (t) => {
	const box = sandbox(t, { parks: { pond: [] } });
	assert.equal(await box.run('--max-parks', '0'), 2);
	assert.deepEqual(box.fetched, []);
});
