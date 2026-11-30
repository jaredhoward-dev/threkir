import { test } from 'node:test';
import { strict as assert } from 'node:assert';
import { readFileSync } from 'node:fs';

import type { SignalQualityFlaggedRun, SignalQualityMetricRow } from '#lib/core/data.ts';
import {
	SignalQualityVersionMismatch,
	latestOnly,
	readFlaggedPage,
	summaryVersion,
	type FlaggedPageRequest,
} from './signal_quality_load.ts';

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

test('readFlaggedPage: a version bump between the reads cannot put the new version under the old summary', async () => {
	// The server has moved on to version 2. A read that left the version to
	// the server would get version 2's runs; a pinned read asks for 1.
	let newest = 1;
	const server = async (opts: { detectorVersion: number | null }) => [run('r', opts.detectorVersion ?? newest)];
	const version = summaryVersion([metricRow(1)]);
	assert.equal(version, 1);
	newest = 2;
	const page = await readFlaggedPage(server, version!, { flag: null, limit: 50, before: null });
	assert.deepEqual(
		page.runs.map((r) => r.detector_version),
		[1],
	);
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

test('the page reads through the pinned loader and drops superseded pages', () => {
	const page = readFileSync(new URL('./+page.svelte', import.meta.url), 'utf8');
	assert.match(page, /readFlaggedPage\(fetchSignalQualityFlagged, version,/);
	assert.match(page, /version = summaryVersion\(rows\)/);
	assert.doesNotMatch(page, /summary\[0\]\?\.detector_version/);
	assert.doesNotMatch(page, /fetchSignalQualityFlagged\(\{/);
	assert.match(page, /if \(!isCurrent\(\)\) return;/);
	assert.match(page, /thresholdsFor\(run\.detector_version\)/);
});
