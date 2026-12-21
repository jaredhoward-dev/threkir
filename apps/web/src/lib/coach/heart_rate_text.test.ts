import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { mentionsHeartRate } from './heart_rate_text';

// The cases the SQL twin's pgTAP file asserts, so the Coach and the connector
// screen the same text.
const PGTAP = readFileSync(
	new URL('../../../../backend/supabase/tests/mcp_plan_reads_test.sql', import.meta.url),
	'utf8',
);
const SQL_HEART_RATE = [
	'Keep HR under 150',
	'zone 2 HR',
	'Puls unter 150',
	'fréquence cardiaque basse',
	'心拍数150以下',
	'150bpm cap',
];
const SQL_NOT_HEART_RATE = [
	'1 hr easy',
	'2hr long run',
	'2-3 hrs on feet',
	'1hr15 steady',
	'5x1 km @ VO2 with 400 m jog.',
	'Chrono off',
	'cardio day',
];

test('the cases are the ones the SQL twin is tested on', () => {
	for (const n of [...SQL_HEART_RATE, ...SQL_NOT_HEART_RATE]) {
		assert.ok(PGTAP.includes(`'${n}'`), `mcp_plan_reads_test.sql no longer tests "${n}"`);
	}
});

test('heart rate is recognised as the SQL twin recognises it', () => {
	for (const n of SQL_HEART_RATE) assert.equal(mentionsHeartRate(n), true, n);
});

test('an hour, an interval session and an empty note are not heart rate', () => {
	for (const n of [...SQL_NOT_HEART_RATE, null, undefined, '']) {
		assert.equal(mentionsHeartRate(n), false, String(n));
	}
});

test('the SQL twin it mirrors still has the patterns this file copies', () => {
	const sql = readFileSync(
		new URL(
			'../../../../backend/supabase/migrations/20280301100000_mcp_plan_reads.sql',
			import.meta.url,
		),
		'utf8',
	);
	for (const fragment of ['heart[\\s-]*(rate|beat|rhythm|zone)', 'karvonen', '(hr|lthr|mhr|rhr|hrr|hrv|hrm|hf|fc)']) {
		assert.ok(sql.includes(fragment), fragment);
	}
});

test('more ways a note names heart rate', () => {
	for (const n of ['HR zone 2', 'Z2 HR', 'stay under 75% of max HR', 'MAF pace', 'Herzfrequenz 140', 'heart-rate cap 150']) {
		assert.equal(mentionsHeartRate(n), true, n);
	}
	for (const n of ['Easy 45 min', 'half hr shakeout', 'Tempo 3 x 10 min', 'Hill repeats']) {
		assert.equal(mentionsHeartRate(n), false, n);
	}
});
