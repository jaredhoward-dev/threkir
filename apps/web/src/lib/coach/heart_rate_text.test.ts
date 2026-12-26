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
const TWIN_PGTAP = readFileSync(
	new URL('../../../../backend/supabase/tests/mcp_heart_rate_text_test.sql', import.meta.url),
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

const TWIN_HEART_RATE = [
	'pulse 150',
	'Pulse pasta',
	'keep pulses under 150',
	'150 pulses/min',
	'pulses a minute',
	'resting pulses',
	'pulses in zone 2',
	'keep pulses low',
	'pulses 100-150 g',
	'Pulsbereich 2',
	'Ruhepuls 48',
	'pulsaciones a 150',
	'pulsações baixas',
	'pulso 150',
	'pulsations basses',
	'pouls 150',
	'MAF',
	'MAF test',
	'MAF180',
	'MAF-Test',
	'MAFテスト',
	'Maftoul, then MAF 140',
	'Maftoul at 150bpm',
	'150 ppm',
	'gluten under 20 ppm',
	'HRを150以下',
	'HRは低め',
	'最大HRの75%',
	'max HRで',
	'平均bpm',
	'１５０ｂｐｍ以下',
	'ＨＲを１５０以下',
	'ＨＲ',
	'LTHRまで',
	'安静時RHR',
	'ゾーン2HR',
	'ゾーン2 HRで走る',
	'目標MAFペース',
	'脈拍を抑える',
	'ハートレート150',
	'ハートレートを150以下に',
	'ﾊｰﾄﾚｰﾄ',
	'脈150以下',
	'脈は150まで',
	'最大脈150',
	'脈を抑えて走る',
	'150の脈',
	'パルス150',
	'ﾊﾟﾙｽ150以下',
	'鼓動を感じる',
	'毎分150拍',
	'1分間に150拍',
	'150拍/分',
	'140〜150拍/分',
	'毎分150拍以下で散歩',
	'ピッチ180。毎分150拍まで',
	'ピッチを落として毎分150拍以下',
	'Trainingspuls 140',
	'Zielpulsbereich',
	'Herzrate 150',
	'150 Schläge pro Minute',
	'Schläge/min',
	'Durchschnittspuls',
	'MHF 190',
	'fréq. card. 150',
	'FCmoy 145',
	'FC repos',
	'battements par minute',
	'rythme cardiaque',
	'FCmáx',
	'FC media 150',
	'FCmed 150',
	'latidos por minuto',
	'150 lpm',
	'ritmo cardíaco',
	'batidas por minuto',
	'batimentos por minuto',
	'frequencímetro',
	'freq. cardíaca',
	'b.p.m. 150',
	'H.R. 150',
	'F.C. 150',
	'HRavg 150',
];
const TWIN_NOT_HEART_RATE = [
	'Mixed pulses',
	'Dried pulses (400g)',
	'Mixed pulses 2 cans',
	'Beans and pulses 150 g',
	'Pulses 30%',
	'Slow-cooked pulses',
	'Low fat pulses',
	'Heart healthy pulses',
	'Squat pulses',
	'Maftoul',
	'Maftoul salad 150 kcal',
	'Mafaldine al ragù',
	'Chicken mafé',
	'Mafe',
	'Mafroum',
	'Pizza mafiosa',
	'1hrジョグ',
	'ジョグ2hrs',
	'90分ジョグ',
	'5kmをVO2で',
	'LSDで20km',
	'Mサイズのごはん150g',
	'ミックスpulsesカレー',
	'マフトゥール',
	'山脈を走る',
	'山脈100kmコース',
	'静脈の検査',
	'文脈',
	'脈絡のないメモ',
	'人脈づくりラン',
	'インパルス150',
	'パルス20分',
	'ハートのコース',
	'ピッチ180拍',
	'ピッチは毎分180拍',
	'ケイデンスは今日も毎分180拍',
	'毎分180拍のメトロノーム',
	'180拍/分のピッチ',
	'毎分170歩',
	'4拍のリズム',
	'Impuls 150',
	'Trainingsimpuls',
	'3 Runden pro Minute',
	'Batida de coco',
	'batida de banana 150 ml',
	'frequent cardio',
	'propulsion',
	'impulsion',
	'compulsory rest',
	'Impulso final',
];

test('the cases are the ones the SQL twin is tested on', () => {
	for (const n of [...SQL_HEART_RATE, ...SQL_NOT_HEART_RATE]) {
		assert.ok(PGTAP.includes(`'${n}'`), `mcp_plan_reads_test.sql no longer tests "${n}"`);
	}
	const listed = [...TWIN_PGTAP.matchAll(/^ {4}'(.*)',?$/gm)].map((m) => m[1]);
	assert.deepEqual(listed, [...TWIN_HEART_RATE, ...TWIN_NOT_HEART_RATE]);
});

test('heart rate is recognised as the SQL twin recognises it', () => {
	for (const n of SQL_HEART_RATE) assert.equal(mentionsHeartRate(n), true, n);
});

test('foods and hours are let through, and heart rate is caught, in Japanese and full-width text too', () => {
	for (const n of TWIN_HEART_RATE) assert.equal(mentionsHeartRate(n), true, n);
	for (const n of TWIN_NOT_HEART_RATE) assert.equal(mentionsHeartRate(n), false, n);
});

test('an hour, an interval session and an empty note are not heart rate', () => {
	for (const n of [...SQL_NOT_HEART_RATE, null, undefined, '']) {
		assert.equal(mentionsHeartRate(n), false, String(n));
	}
});

test('the SQL twin it mirrors still has the patterns this file copies', () => {
	const sql = readFileSync(
		new URL(
			'../../../../backend/supabase/migrations/20280624100100_heart_rate_text_lets_foods_through.sql',
			import.meta.url,
		),
		'utf8',
	);
	for (const fragment of ['heart[\\s-]*(rate|beat|rhythm|zone)', 'karvonen', '(hr|lthr|mhr|rhr|hrr|hrv|hrm|hf|mhf|rhf|hfv|fc|vfc)']) {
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
