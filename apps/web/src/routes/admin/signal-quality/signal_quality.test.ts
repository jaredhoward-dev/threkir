import { test } from 'node:test';
import { strict as assert } from 'node:assert';
import { readFileSync } from 'node:fs';

import {
	METRIC_THRESHOLDS,
	beyondThreshold,
	flaggedShare,
	formatMetricValue,
	formatThreshold,
	isSignalFlag,
	isSignalMetric,
	metricValues,
	type SignalMetric,
} from './signal_quality.ts';

const DETECTOR_SRC = readFileSync(
	new URL('../../../../../backend/supabase/functions/segment-match/signal_quality.ts', import.meta.url),
	'utf8',
);

test('every threshold is the detector constant it names', () => {
	const seen = new Set<string>();
	for (const [metric, t] of Object.entries(METRIC_THRESHOLDS)) {
		const m = DETECTOR_SRC.match(new RegExp(`export const ${t.constant} = ([0-9.]+);`));
		assert.ok(m, `${metric}: ${t.constant} is declared in segment-match/signal_quality.ts`);
		assert.equal(Number(m[1]), t.value, `${metric}: ${t.constant}`);
		seen.add(t.constant);
	}
	assert.equal(seen.size, 8);
});

test('the flag vocabulary is the detector\'s', () => {
	const m = DETECTOR_SRC.match(/export type SignalFlag =([^;]+);/);
	assert.ok(m);
	const flags = [...m[1].matchAll(/'([a-z_]+)'/g)].map((x) => x[1]);
	assert.equal(flags.length, 5);
	for (const f of flags) assert.ok(isSignalFlag(f), f);
	assert.equal(isSignalFlag('nope'), false);
});

test('each side of a threshold is the detector\'s comparison', () => {
	assert.equal(beyondThreshold('accuracy_p90_m', 25), false);
	assert.equal(beyondThreshold('accuracy_p90_m', 25.1), true);
	assert.equal(beyondThreshold('gnss_used_median', 4), false);
	assert.equal(beyondThreshold('gnss_used_median', 3), true);
	assert.equal(beyondThreshold('timing_mode_share', 0.98), true);
	assert.equal(beyondThreshold('timing_mode_share', 0.979), false);
	assert.equal(beyondThreshold('cadence_speed_mps', 4), true);
	assert.equal(beyondThreshold('line_straight_share', 0.8), true);
	assert.equal(beyondThreshold('timing_hop_speed_cv', 0.03), false);
	assert.equal(beyondThreshold('accuracy_p90_m', null), false);
	assert.equal(beyondThreshold('accuracy_p90_m', Number.NaN), false);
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
	assert.equal(formatThreshold('accuracy_p90_m', 'en'), '> 25 m');
	assert.equal(formatThreshold('gnss_used_median', 'en'), '< 4');
	assert.equal(formatThreshold('line_straight_share', 'en'), '≥ 80%');
});

test('the flagged share is null with nothing measured', () => {
	assert.equal(flaggedShare(1, 4), 0.25);
	assert.equal(flaggedShare(0, 0), null);
});

test('metric names are recognised and nothing else', () => {
	for (const m of Object.keys(METRIC_THRESHOLDS)) assert.ok(isSignalMetric(m));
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
