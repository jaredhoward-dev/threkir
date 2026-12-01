import { test } from 'node:test';
import { strict as assert } from 'node:assert';
import { readFileSync } from 'node:fs';

import {
	METRIC_UNITS,
	THRESHOLDS_BY_VERSION,
	beyondThreshold,
	flaggedShare,
	formatMetricValue,
	formatThreshold,
	isSignalFlag,
	isSignalMetric,
	metricValues,
	thresholdsFor,
	type SignalMetric,
} from './signal_quality.ts';

const DETECTOR_SRC = readFileSync(
	new URL('../../../../../backend/supabase/functions/segment-match/signal_quality.ts', import.meta.url),
	'utf8',
);

// The detector's per-version thresholds, loaded as code: the file imports
// nothing, so it runs here as it runs in segment-match.
const DETECTOR_THRESHOLDS = (await import(
	'../../../../../backend/supabase/functions/segment-match/signal_quality_thresholds.ts'
)) as {
	SIGNAL_QUALITY_VERSION: number;
	SIGNAL_QUALITY_THRESHOLDS: Record<number, Record<string, number>>;
};

test('the page knows exactly the detector\'s versions, the current one included', () => {
	const detector = Object.keys(DETECTOR_THRESHOLDS.SIGNAL_QUALITY_THRESHOLDS).map(Number).sort((a, b) => a - b);
	const page = Object.keys(THRESHOLDS_BY_VERSION).map(Number).sort((a, b) => a - b);
	assert.ok(detector.length > 0);
	assert.deepEqual(page, detector);
	assert.ok(thresholdsFor(DETECTOR_THRESHOLDS.SIGNAL_QUALITY_VERSION));
});

test('every version\'s thresholds are the detector\'s row for that version', () => {
	for (const [version, row] of Object.entries(THRESHOLDS_BY_VERSION)) {
		const detector = DETECTOR_THRESHOLDS.SIGNAL_QUALITY_THRESHOLDS[Number(version)];
		const seen = new Set<string>();
		for (const [metric, t] of Object.entries(row)) {
			assert.ok(Object.hasOwn(detector, t.constant), `v${version} ${metric}: ${t.constant} is a SignalThresholds field`);
			assert.equal(detector[t.constant], t.value, `v${version} ${metric}: ${t.constant}`);
			seen.add(t.constant);
		}
		assert.equal(seen.size, 8, `v${version}: eight distinct thresholds`);
	}
});

test('the detector compares against the row it reads, not a constant of its own', () => {
	// What makes the row above the detector's truth: signal_quality.ts takes its
	// cuts from the versioned table, and declares none beside it.
	assert.match(DETECTOR_SRC, /SIGNAL_QUALITY_THRESHOLDS\[SIGNAL_QUALITY_VERSION\]/);
	assert.match(DETECTOR_SRC, /f\.accuracy\.p90_m > t\.ACCURACY_P90_SUSPECT_M/);
	assert.doesNotMatch(DETECTOR_SRC, /export const [A-Z_]+_SUSPECT[A-Z_]* = [0-9.]+;/);
});

test('a version the page does not know has no thresholds, and nothing reads as beyond one', () => {
	assert.equal(thresholdsFor(null), null);
	assert.equal(thresholdsFor(999), null);
	assert.equal(thresholdsFor(Number('toString')), null);
	assert.equal(beyondThreshold(null, 'accuracy_p90_m', 1000), false);
	assert.equal(formatThreshold(null, 'accuracy_p90_m', 'en'), null);
	const page = readFileSync(new URL('./+page.svelte', import.meta.url), 'utf8');
	assert.match(page, /const thresholds = \$derived\(thresholdsFor\(version\)\)/);
	assert.match(page, /\{#if thresholds === null\}/);
	assert.doesNotMatch(page, /THRESHOLDS_BY_VERSION\[1\]|thresholdsFor\(1\)/);
});

test('the flag vocabulary is the detector\'s', () => {
	const m = DETECTOR_SRC.match(/export type SignalFlag =([^;]+);/);
	assert.ok(m);
	const flags = [...m[1].matchAll(/'([a-z_]+)'/g)].map((x) => x[1]);
	assert.equal(flags.length, 5);
	for (const f of flags) assert.ok(isSignalFlag(f), f);
	assert.equal(isSignalFlag('nope'), false);
});

const V1 = THRESHOLDS_BY_VERSION[1];

test('each side of a threshold is the detector\'s comparison', () => {
	assert.equal(beyondThreshold(V1, 'accuracy_p90_m', 25), false);
	assert.equal(beyondThreshold(V1, 'accuracy_p90_m', 25.1), true);
	assert.equal(beyondThreshold(V1, 'gnss_used_median', 4), false);
	assert.equal(beyondThreshold(V1, 'gnss_used_median', 3), true);
	assert.equal(beyondThreshold(V1, 'timing_mode_share', 0.98), true);
	assert.equal(beyondThreshold(V1, 'timing_mode_share', 0.979), false);
	assert.equal(beyondThreshold(V1, 'cadence_speed_mps', 4), true);
	assert.equal(beyondThreshold(V1, 'line_straight_share', 0.8), true);
	assert.equal(beyondThreshold(V1, 'timing_hop_speed_cv', 0.03), false);
	assert.equal(beyondThreshold(V1, 'accuracy_p90_m', null), false);
	assert.equal(beyondThreshold(V1, 'accuracy_p90_m', Number.NaN), false);
});

test('values read in their unit', () => {
	assert.equal(formatMetricValue('accuracy_p90_m', 25.25, 'en'), '25.3 m');
	assert.equal(formatMetricValue('gnss_cn0_median_dbhz', 25, 'en'), '25 dB-Hz');
	assert.equal(formatMetricValue('cadence_spm', 139.6, 'en'), '140 spm');
	assert.equal(formatMetricValue('cadence_speed_mps', 4, 'en'), '4 m/s');
	assert.equal(formatMetricValue('timing_mode_share', 0.985, 'en'), '98.5%');
	assert.equal(formatMetricValue('timing_hop_speed_cv', 0.0312, 'en'), '0.031');
	assert.equal(formatMetricValue('gnss_used_median', 3.5, 'en'), '4');
	assert.equal(formatMetricValue('accuracy_p90_m', null, 'en'), null);
	assert.equal(formatMetricValue('accuracy_p90_m', 1234.5, 'de'), '1.234,5 m');
});

test('thresholds read with their side', () => {
	assert.equal(formatThreshold(V1, 'accuracy_p90_m', 'en'), '> 25 m');
	assert.equal(formatThreshold(V1, 'gnss_used_median', 'en'), '< 4');
	assert.equal(formatThreshold(V1, 'line_straight_share', 'en'), '≥ 80%');
});

test('the flagged share is null with nothing measured', () => {
	assert.equal(flaggedShare(1, 4), 0.25);
	assert.equal(flaggedShare(0, 0), null);
});

test('metric names are recognised and nothing else', () => {
	for (const m of Object.keys(METRIC_UNITS)) assert.ok(isSignalMetric(m));
	assert.equal(isSignalMetric('toString'), false);
});

test('a run\'s findings read as the summary reads them', () => {
	const v = metricValues({
		accuracy: { p90_m: 40 },
		gnss: { present: false, used_median: null },
		cadence: { spm: 120, speed_mps: 4.2, checked: true },
		timing: { mode_share: 0.99, hop_speed_cv: 'x' },
		line: { straight_share: 0.9 },
	});
	const want: Record<SignalMetric, number | null> = {
		accuracy_p90_m: 40,
		gnss_used_median: null,
		gnss_cn0_median_dbhz: null,
		cadence_spm: 120,
		cadence_speed_mps: 4.2,
		timing_mode_share: 0.99,
		timing_hop_speed_cv: null,
		line_straight_share: 0.9,
	};
	assert.deepEqual(v, want);
	assert.equal(metricValues({ cadence: { spm: 120, speed_mps: 5, checked: false } }).cadence_spm, null);
	assert.equal(metricValues(null).accuracy_p90_m, null);
	assert.equal(metricValues([]).accuracy_p90_m, null);
});

test('the summary counts a flag only on the runs that row measured, so the page share is of the row', () => {
	// The page prints flagged / measured. A flag is a run-level fact and
	// weak_gnss is read from two values, so counted over every run it let the
	// C/N0 row pass 100 % (decisions § 2650). The newest definition of the
	// summary must filter on the row's own value.
	const migrations = new URL('../../../../../backend/supabase/migrations/', import.meta.url);
	const fix = readFileSync(
		new URL('20280112110100_admin_signal_quality_flagged_measured.sql', migrations),
		'utf8',
	);
	assert.match(fix, /create or replace function public\.admin_signal_quality_summary\(/);
	assert.match(fix, /count\(\*\) filter \(where x\.value is not null and m\.flag = any \(x\.flags\)\)/);
	const page = readFileSync(new URL('./+page.svelte', import.meta.url), 'utf8');
	assert.match(page, /\{r\.flagged\} \(\{share\(r\.flagged, r\.measured\)\}\)/);
	const en = readFileSync(new URL('../../../lib/i18n/locales/en.ts', import.meta.url), 'utf8');
	assert.match(en, /"admin\.signalQuality\.colFlagged": "Flagged, of measured"/);
});
