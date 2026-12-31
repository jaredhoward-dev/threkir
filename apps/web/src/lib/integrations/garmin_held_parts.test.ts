// Whether a recording of several tracks comes in whole or track by track:
//   npx tsx --test src/lib/integrations/garmin_held_parts.test.ts

import { test } from 'node:test';
import assert from 'node:assert/strict';

import { heldInParts, type ImportedEffort, type ImportedFileRun } from './garmin_dedupe';

const T0 = Date.parse('2026-06-01T06:00:00Z');
const file = (startS: number, distanceM: number, durationS: number): ImportedFileRun => ({
	startedAt: new Date(T0 + startS * 1000).toISOString(),
	distancesM: [distanceM],
	durationS,
});
const run = (startS: number, distanceM: number, durationS?: number): ImportedEffort => ({
	startedAtMs: T0 + startS * 1000,
	distanceM,
	durationS,
});

/// Ten kilometres, then 400 m after a pause.
const tail = { whole: file(0, 10_408, 4750), parts: [file(0, 9985, 4490), file(4560, 423, 190)] };
/// Two hundred metres, then ten kilometres.
const lead = { whole: file(0, 10_200, 4100), parts: [file(0, 200, 70), file(100, 10_000, 4000)] };
const halves = { whole: file(0, 8800, 4300), parts: [file(0, 2200, 1000), file(1290, 6600, 3010)] };

const split = ({ whole, parts }: typeof tail, ...runs: ImportedEffort[]) => heldInParts(whole, parts, runs);

test('nothing here, or the whole, is one run', () => {
	for (const recording of [tail, lead, halves]) {
		assert.equal(split(recording), false);
		assert.equal(split(recording, run(90_000, 5000, 1800)), false, 'another day');
		assert.equal(split(recording, run(0, recording.whole.distancesM[0], recording.whole.durationS)), false);
	}
});

test('any track here alone brings the others beside it, however little they add', () => {
	assert.equal(split(tail, run(0, 9985, 4490)), true, 'as the import before § 3625 stored it');
	assert.equal(split(tail, run(0, 9985)), true, 'with no duration');
	assert.equal(split(tail, run(0, 9985, 4490), run(4560, 423, 190)), true, 'both, already apart');
	assert.equal(split(tail, run(4562, 425, 188)), true, 'the tail, from another device');
	assert.equal(split(halves, run(0, 2210, 1000)), true);
	assert.equal(split(halves, run(1292, 6650, 2990)), true, 'the second, from another device');
	assert.equal(split(lead, run(101, 9990, 3990)), true, 'the second, near enough to pass for the whole');
});

test("another device's copy of the whole is the whole, though the first track is nearly as long", () => {
	for (const copy of [run(2, 10_350, 4745), run(2, 10_150, 4300), run(0, 9990, 4500), run(0, 10_408)]) {
		assert.equal(split(tail, copy), false);
	}
	assert.equal(split(lead, run(3, 10_150, 4090)), false);
	assert.equal(split(halves, run(1, 8750, 3900)), false);
	assert.equal(split(tail, run(0, 9985, 4490), run(2, 10_350, 4745)), false, 'beside the first track');
});

test('a run whose date or distance was not read decides nothing', () => {
	assert.equal(split(tail, { startedAtMs: NaN, distanceM: 9985 }, run(0, NaN)), false);
});
