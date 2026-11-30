import { test } from 'node:test';
import { strict as assert } from 'node:assert';

import type { SignalQualityFlaggedRun, SignalQualityMetricRow } from '#lib/core/data.ts';
import {
	SignalQualityLoader,
	SignalQualityVersionMismatch,
	latestOnly,
	readFlaggedPage,
	summaryVersion,
	type FlaggedPageRequest,
} from './signal_quality_load.ts';

/** The two RPCs as the database answers them: a null (or absent) version is
 *  resolved to the newest version present at the moment of the call; an
 *  explicit version is that version. `afterSummary` runs once the summary has
 *  answered, so a test can land a version bump between the two reads. */
function fakeRpc(opts: { newest: number; afterSummary?: () => void }) {
	const server = {
		newest: opts.newest,
		flaggedCalls: [] as (number | null)[],
		async summary(detectorVersion: number | null = null): Promise<SignalQualityMetricRow[]> {
			const v = detectorVersion ?? server.newest;
			const rows = [metricRow(v), metricRow(v, 'gnss_used_median')];
			opts.afterSummary?.();
			return rows;
		},
		async flagged(req: {
			flag: string | null;
			detectorVersion?: number | null;
			limit: number;
			before: unknown;
		}): Promise<SignalQualityFlaggedRun[]> {
			server.flaggedCalls.push(req.detectorVersion ?? null);
			const v = req.detectorVersion ?? server.newest;
			return [run(`r${v}a`, v), run(`r${v}b`, v)].slice(0, req.limit);
		},
	};
	return server;
}

function metricRow(version: number, metric = 'accuracy_p90_m'): SignalQualityMetricRow {
	return {
		detector_version: version,
		metric,
		flag: 'poor_accuracy',
		runs: 3,
		measured: 3,
		flagged: 1,
		p10: 5,
		p50: 10,
		p90: 30,
		p99: 40,
	};
}

function run(id: string, version: number): SignalQualityFlaggedRun {
	return {
		run_id: id,
		detector_version: version,
		flags: ['poor_accuracy'],
		findings: { accuracy: { p90_m: 40 } },
		computed_at: '2026-11-30T12:00:00Z',
		started_at: '2026-11-30T11:00:00Z',
		activity_type: 'run',
		distance_m: 5000,
		duration_s: 1500,
		effort_ids: [],
	};
}

test('summaryVersion: the version the summary resolved, null when nothing is logged', () => {
	assert.equal(summaryVersion([]), null);
	assert.equal(summaryVersion([metricRow(2), metricRow(2, 'gnss_used_median')]), 2);
});

test('summaryVersion: a summary that mixes versions is refused', () => {
	assert.throws(() => summaryVersion([metricRow(1), metricRow(2, 'gnss_used_median')]), SignalQualityVersionMismatch);
});

test('readFlaggedPage: every read is pinned to the summary version, never left to the server', async () => {
	const seen: FlaggedPageRequest[] = [];
	const read = async (opts: FlaggedPageRequest) => {
		seen.push(opts);
		return [run('a', opts.detectorVersion)];
	};
	const first = await readFlaggedPage(read, 1, { flag: null, limit: 50, before: null });
	await readFlaggedPage(read, 1, {
		flag: 'weak_gnss',
		limit: 50,
		before: { computed_at: first.runs[0].computed_at, run_id: 'a' },
	});
	assert.deepEqual(
		seen.map((s) => s.detectorVersion),
		[1, 1],
	);
	assert.equal(seen[1].flag, 'weak_gnss');
	assert.deepEqual(seen[1].before, { computed_at: '2026-11-30T12:00:00Z', run_id: 'a' });
});

test('fakeRpc: an unpinned flagged read follows the newest version, so the bump is real', async () => {
	// Guards the test below: if the fake ignored null the race could not show.
	const server = fakeRpc({ newest: 1 });
	server.newest = 2;
	const rows = await server.flagged({ flag: null, detectorVersion: null, limit: 50, before: null });
	assert.deepEqual(
		rows.map((r) => r.detector_version),
		[2, 2],
	);
});

test('loader: a version bump between the summary and the flagged read cannot mix versions', async () => {
	const server = fakeRpc({ newest: 1, afterSummary: () => (server.newest = 2) });
	const loader = new SignalQualityLoader({ summary: () => server.summary(), flagged: server.flagged }, 50);

	const summary = await loader.summary();
	assert.equal(server.newest, 2, 'the bump landed between the reads');
	const summaryVersions = new Set(summary.map((r) => r.detector_version));
	assert.deepEqual([...summaryVersions], [1]);

	const first = await loader.runsPage(null, false);
	assert.equal(first.kind, 'page', `first page: ${JSON.stringify(first)}`);
	assert.ok(first.kind === 'page');
	assert.ok(first.runs.length > 0);
	assert.deepEqual(new Set(first.runs.map((r) => r.detector_version)), summaryVersions);

	const filtered = await loader.runsPage('poor_accuracy', false);
	const more = await loader.runsPage('poor_accuracy', true);
	for (const page of [filtered, more]) {
		assert.ok(page.kind === 'page');
		assert.deepEqual(new Set(page.runs.map((r) => r.detector_version)), summaryVersions);
	}
	assert.deepEqual(server.flaggedCalls, [1, 1, 1], 'every flagged read named the summary version');
});

test('loader: "load more" continues from the last row it holds', async () => {
	const server = fakeRpc({ newest: 3 });
	const seen: FlaggedPageRequest[] = [];
	const loader = new SignalQualityLoader(
		{
			summary: () => server.summary(),
			flagged: (req) => {
				seen.push(req);
				return server.flagged(req);
			},
		},
		2,
	);
	await loader.summary();
	const first = await loader.runsPage(null, false);
	assert.ok(first.kind === 'page' && first.hasMore);
	await loader.runsPage(null, true);
	assert.deepEqual(seen[1].before, { computed_at: '2026-11-30T12:00:00Z', run_id: 'r3b' });
});

test('loader: a page a newer request superseded is stale and changes nothing', async () => {
	const server = fakeRpc({ newest: 1 });
	let release!: () => void;
	const gate = new Promise<void>((r) => (release = r));
	const loader = new SignalQualityLoader(
		{
			summary: () => server.summary(),
			flagged: async (req) => {
				if (req.flag === 'weak_gnss') await gate;
				return server.flagged(req);
			},
		},
		50,
	);
	await loader.summary();
	const slow = loader.runsPage('weak_gnss', false);
	const fast = await loader.runsPage('poor_accuracy', false);
	release();
	assert.equal(fast.kind, 'page');
	assert.deepEqual(await slow, { kind: 'stale' });
});

test('loader: an empty summary loads no runs', async () => {
	const loader = new SignalQualityLoader({ summary: async () => [], flagged: async () => assert.fail('no read') }, 50);
	assert.deepEqual(await loader.summary(), []);
	assert.equal(loader.version, null);
	assert.deepEqual(await loader.runsPage(null, false), { kind: 'page', runs: [], hasMore: false });
});

test('loader: a flagged read that fails is an error, not stale', async () => {
	const server = fakeRpc({ newest: 1 });
	const boom = new Error('boom');
	const loader = new SignalQualityLoader(
		{ summary: () => server.summary(), flagged: async () => Promise.reject(boom) },
		50,
	);
	await loader.summary();
	assert.deepEqual(await loader.runsPage(null, false), { kind: 'error', error: boom });
});

test('readFlaggedPage: rows of another version are refused, not shown under the wrong thresholds', async () => {
	const ignoresPin = async () => [run('a', 1), run('b', 2)];
	await assert.rejects(
		readFlaggedPage(ignoresPin, 1, { flag: null, limit: 50, before: null }),
		(e: unknown) => e instanceof SignalQualityVersionMismatch && e.expected === 1 && e.got === 2,
	);
});

test('readFlaggedPage: hasMore only on a full page', async () => {
	const two = async (opts: FlaggedPageRequest) => [run('a', opts.detectorVersion), run('b', opts.detectorVersion)];
	assert.equal((await readFlaggedPage(two, 1, { flag: null, limit: 2, before: null })).hasMore, true);
	assert.equal((await readFlaggedPage(two, 1, { flag: null, limit: 3, before: null })).hasMore, false);
});

test('latestOnly: a superseded request is no longer current', () => {
	const requests = latestOnly();
	const first = requests.begin();
	assert.equal(first(), true);
	const second = requests.begin();
	assert.equal(first(), false);
	assert.equal(second(), true);
});
