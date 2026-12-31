// What Waiting for you says about a request, and that nothing offers the page
// while its switch is off. Invocation:
//   npx tsx --test src/lib/settings/change_requests.test.ts

import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { insideIfBranch } from '../core/svelte_if_guard';
import { formatShortDistance } from '../format/short_distance';
import { formatDuration } from '../format/time';
import { formatWeightKg, type WeightUnit } from '../format/weight';
import { interpolate } from '../i18n/interpolate';
import { messages as de } from '../i18n/locales/de';
import { en } from '../i18n/locales/en';
import { messages as es } from '../i18n/locales/es';
import { messages as fr } from '../i18n/locales/fr';
import { messages as ja } from '../i18n/locales/ja';
import { messages as ptBR } from '../i18n/locales/pt-BR';
import { messages as ptPT } from '../i18n/locales/pt-PT';
import {
	answeredInKey,
	answerSaid,
	canApprove,
	APP_SETTINGS,
	changeText,
	deleteFacts,
	kindKey,
	parseChangeRequest,
	planEndText,
	parseChangeRequests,
	settingChanged,
	undoSaid,
	type ChangeRequest,
	type Wording,
} from './change_requests';

function wording(unit: WeightUnit = 'kg'): Wording {
	return {
		m: (key, params) => interpolate(en[key], params, 'en'),
		locale: 'en',
		weight: (kg) => formatWeightKg(kg, unit),
		when: (iso) => `on ${iso}`,
		duration: formatDuration,
		distance: (metres) => formatShortDistance(metres, 'km', 'en'),
	};
}

function request(over: Record<string, unknown> = {}): ChangeRequest {
	const r = parseChangeRequest({
		id: 'r1',
		app_name: 'Claude',
		item_kind: 'gym_workout',
		item_id: 'w1',
		item_name: 'Push day',
		item_date: '2026-12-21T10:00:00+00:00',
		action: 'edit',
		before: { title: 'Push day' },
		after: { title: 'Upper body' },
		status: 'waiting',
		created_at: '2026-12-23T10:00:00+00:00',
		expires_at: '2026-12-24T10:00:00+00:00',
		...over,
	});
	assert.ok(r);
	return r;
}

const set = (exercise: string, reps: number | null, weight_kg: number | null, more: Record<string, unknown> = {}) => ({
	exercise,
	reps,
	weight_kg,
	duration_s: null,
	rpe: null,
	set_type: 'working',
	...more,
});

const setsChange = (before: unknown, after: unknown, unit?: WeightUnit) =>
	changeText(request({ before: { sets: before }, after: { sets: after } }), wording(unit));

test('a kind, an app or a name this build does not know is still shown', () => {
	const r = request({ item_kind: 'swim', app_name: null, item_name: ' ', before: {}, after: {} });
	assert.equal(r.app, null);
	assert.equal(r.name, null);
	assert.equal(kindKey(r.kind), 'waiting.kindOther');
	assert.equal(kindKey('gym_workout'), 'recentlyDeleted.kindWorkout');
	assert.equal(en[kindKey('gym_routine')], 'Gym routine');
});

test('a setting shows by its own name with its value before and after, as the settings pages word them', () => {
	const ask = (setting: string, from: unknown, to: unknown) =>
		request({ item_kind: 'setting', item_name: null, item_date: null, before: { setting, value: from }, after: { setting, value: to } });
	const week = ask('week_start_day', null, 'sunday');
	assert.equal(en[kindKey(week.kind)], 'Setting');
	assert.deepEqual(changeText(week, wording()), {
		lines: [{ label: 'Week Starts On', before: ['App default'], after: ['Sunday'] }],
		partial: false,
	});
	assert.deepEqual(changeText(ask('units_pace_format', 'min_per_km', 'mph'), wording()).lines, [
		{ label: 'Pace Format', before: ['min/km'], after: ['mph'] },
	]);
	assert.deepEqual(changeText(ask('weight_unit', 'lbs', null), wording()).lines, [
		{ label: 'Weight Unit', before: ['Pounds'], after: ['App default'] },
	]);
	const unit = request({
		item_kind: 'setting',
		item_name: null,
		item_date: null,
		before: { setting: 'preferred_unit', value: 'km', units_pace_format: null },
		after: { setting: 'preferred_unit', value: 'mi', units_pace_format: 'min_per_mi' },
	});
	assert.deepEqual(changeText(unit, wording()), {
		lines: [
			{ label: 'Distance Unit', before: ['Kilometres'], after: ['Miles'] },
			{ label: 'Pace Format', before: ['App default'], after: ['min/mi'] },
		],
		partial: false,
	});
	const odd = request({
		item_kind: 'setting',
		before: { setting: 'week_start_day', value: 'monday', units_pace_format: 'kph' },
		after: { setting: 'week_start_day', value: 'sunday', units_pace_format: 'furlongs' },
	});
	assert.equal(changeText(odd, wording()).partial, true, 'a second change it cannot word is said to be there');
	for (const r of [
		ask('privacy_default', 'private', 'public'),
		ask('week_start_day', 'monday', 'saturday'),
		ask('week_start_day', 'monday', 7),
		request({ item_kind: 'setting', before: { setting: 'week_start_day', value: 'monday' }, after: { setting: 'weight_unit', value: 'kg' } }),
		ask('map_style', 'dark', 'streets'),
	]) {
		assert.deepEqual(changeText(r, wording()), { lines: [], partial: true }, 'what this build cannot name is not guessed at');
	}
});

test('only a setting that was applied or undone has the settings read again', () => {
	assert.equal(settingChanged('setting', 'approve', 'applied'), true);
	assert.equal(settingChanged('setting', 'undo', 'undone'), true);
	for (const answer of ['refused', 'stale', 'expired', 'not_found', 'undone', null, undefined]) {
		assert.equal(settingChanged('setting', 'approve', answer), false, `approve: ${answer}`);
	}
	for (const answer of ['stale', 'expired', 'not_found', 'applied', null]) {
		assert.equal(settingChanged('setting', 'undo', answer), false, `undo: ${answer}`);
	}
	assert.equal(settingChanged('setting', 'refuse', 'refused'), false);
	assert.equal(settingChanged('setting', 'refuse', 'applied'), false);
	for (const kind of ['gym_workout', 'run', 'food', 'water_day', 'settings', '']) {
		assert.equal(settingChanged(kind, 'approve', 'applied'), false, kind);
		assert.equal(settingChanged(kind, 'undo', 'undone'), false, kind);
	}
});

test('a changed setting reaches the app-wide signals through the one applier, and a failed read is only logged', () => {
	const read = (file: string) => readFileSync(resolve(file), 'utf8');
	const SETTERS = /\b(setUnit|setWeightUnit|setMapStyle|setUndoWindowS)\(/;
	const layout = read('src/routes/+layout.svelte');
	assert.match(layout, /applyShellSettings\(settings, auth\.user\?\.preferred_unit\)/);
	assert.doesNotMatch(layout, SETTERS, 'the root layout sets the signals only through applyShellSettings');
	const api = read('src/lib/settings/change_requests_api.ts');
	const refresh = api.slice(api.indexOf('export function showChangedSettings'));
	assert.match(refresh, /loadSettings\(uid\)/);
	assert.match(refresh, /applyShellSettings\(settings, /);
	assert.doesNotMatch(api, SETTERS);
	const page = read('src/routes/settings/account/waiting/+page.svelte');
	assert.match(page, /settingsChanged = settingChanged\(r\.kind, press, answer\)/);
	assert.match(page, /if \(settingsChanged\) \{\s*await showChangedSettings\(\)\.catch\(/);
	assert.doesNotMatch(page, SETTERS);
});

test('the settings it can word are the ones the database lets an app ask about, value for value', () => {
	const sql = readFileSync(resolve('../backend/supabase/migrations/20280527100000_mcp_settings.sql'), 'utf8');
	const body = sql.slice(sql.indexOf('function private.mcp_setting_choices()'));
	const rows = [...body.slice(0, body.indexOf('$$;')).matchAll(/\('([a-z_]+)', array\[([^\]]+)\], '[a-z_]+'\)/g)];
	assert.deepEqual(
		Object.fromEntries(rows.map((m) => [m[1], m[2].split(',').map((v) => v.trim().replace(/'/g, ''))])),
		Object.fromEntries(Object.entries(APP_SETTINGS).map(([name, s]) => [name, Object.keys(s.values)])),
	);
	for (const s of Object.values(APP_SETTINGS)) {
		for (const key of [s.label, ...Object.values(s.values).filter((v) => typeof v === 'string')]) {
			assert.ok(en[key as keyof typeof en], `${key} is a message`);
		}
	}
});

test('a day of water shows as that day, in litres, and a day with none says so', () => {
	const r = request({
		item_kind: 'water_day',
		item_name: null,
		item_date: null,
		before: { day: '2026-12-22', water_ml: null },
		after: { day: '2026-12-22', water_ml: 1893 },
	});
	const at = new Date(r.date!);
	assert.deepEqual([at.getFullYear(), at.getMonth(), at.getDate()], [2026, 11, 22], 'the runner’s own calendar day');
	assert.equal(en[kindKey(r.kind)], 'Water');
	assert.deepEqual(changeText(r, wording()), {
		lines: [{ label: 'Total for the day', before: [], after: ['1.893 L'] }],
		partial: false,
	});
	const cleared = changeText({ ...r, before: { water_ml: 3500 }, after: { water_ml: 0 } }, wording());
	assert.deepEqual(cleared.lines, [{ label: 'Total for the day', before: ['3.5 L'], after: ['0 L'] }]);
});

test('a corrected run shows its distance in the runner\'s unit, its time and its start', () => {
	const r = request({
		item_kind: 'run',
		before: { distance_m: 3000, duration_s: 1200, started_at: '2027-01-05T07:00:00+00:00' },
		after: { distance_m: 8000, duration_s: 2700, started_at: '2027-01-05T08:00:00+00:00' },
	});
	const shown = changeText(r, wording());
	assert.deepEqual(shown.lines, [
		{ label: 'Date and time', before: ['on 2027-01-05T07:00:00+00:00'], after: ['on 2027-01-05T08:00:00+00:00'] },
		{ label: 'Length', before: [formatDuration(1200)], after: [formatDuration(2700)] },
		{ label: 'Distance', before: [formatShortDistance(3000, 'km', 'en')], after: [formatShortDistance(8000, 'km', 'en')] },
	]);
	assert.equal(shown.partial, false);
	const close = changeText({ ...r, before: { distance_m: 5000 }, after: { distance_m: 5001 } }, wording());
	assert.deepEqual([close.lines, close.partial], [[], true]);
});

test('a food entry shows its name, meal and amounts in words, and a delete what goes', () => {
	const r = request({
		item_kind: 'food',
		item_name: 'Porridge',
		before: { item_name: 'Porridge', meal_slot: 'breakfast', calories: 300, protein_g: 10, sodium_mg: null, is_estimate: false },
		after: { item_name: 'Porridge with honey', meal_slot: 'lunch', calories: 420, protein_g: null, sodium_mg: 120, is_estimate: true },
	});
	assert.equal(en[kindKey(r.kind)], 'Food entry');
	assert.deepEqual(changeText(r, wording()), {
		lines: [
			{ label: 'Name', before: ['Porridge'], after: ['Porridge with honey'] },
			{ label: 'Meal', before: ['Breakfast'], after: ['Lunch'] },
			{ label: 'Calories', before: ['300 kcal'], after: ['420 kcal'] },
			{ label: 'Protein', before: ['10 g'], after: [] },
			{ label: 'Sodium', before: [], after: ['120 mg'] },
			{ label: 'Estimate', before: ['No'], after: ['Yes'] },
		],
		partial: false,
	});
	const gone = deleteFacts(
		request({ item_kind: 'food', action: 'delete', before: { started_at: '2026-12-20T12:30:00Z', meal_slot: 'lunch', calories: 420 }, after: null }),
		wording(),
	);
	assert.deepEqual(gone, { facts: [{ label: 'Meal', value: 'Lunch' }, { label: 'Calories', value: '420 kcal' }], partial: false });
});

test('a saved meal or recipe delete says its usual meal, its servings and the whole of one serving', () => {
	const per_serving = { calories: 403.5, protein_g: 10.6, carbs_g: 79, fat_g: null };
	const meal = request({
		item_kind: 'saved_meal',
		item_name: 'Oats',
		item_date: null,
		action: 'delete',
		before: { meal_slot: 'breakfast', per_serving },
		after: null,
	});
	assert.deepEqual([en[kindKey(meal.kind)], meal.name, meal.date, meal.partial], ['Saved meal', 'Oats', null, false]);
	assert.deepEqual(deleteFacts(meal, wording()), {
		facts: [
			{ label: 'Meal', value: 'Breakfast' },
			{ label: 'One serving', value: '403.5 kcal, 10.6 g protein, 79 g carbs' },
		],
		partial: false,
	});
	const recipe = request({ item_kind: 'recipe', action: 'delete', before: { meal_slot: null, servings: 2, per_serving }, after: null });
	assert.equal(en[kindKey(recipe.kind)], 'Recipe');
	assert.deepEqual(
		deleteFacts(recipe, wording()).facts.map((f) => f.label),
		['Servings it makes', 'One serving'],
	);
	assert.deepEqual(
		deleteFacts(request({ item_kind: 'saved_meal', action: 'delete', before: { meal_slot: null, foods: [] }, after: null }), wording()).partial,
		true,
	);
});

test('a run edit shows its title, notes, activity type and did-not-finish in words', () => {
	const r = request({
		item_kind: 'run',
		item_name: 'Morning run',
		before: { title: 'Morning run', notes: null, activity_type: 'run', is_dnf: false },
		after: { title: 'River loop', notes: 'Cut short at the bridge', activity_type: 'hike', is_dnf: true },
	});
	assert.equal(en[kindKey(r.kind)], 'Run');
	assert.deepEqual(changeText(r, wording()), {
		lines: [
			{ label: 'Name', before: ['Morning run'], after: ['River loop'] },
			{ label: 'Notes', before: [], after: ['Cut short at the bridge'] },
			{ label: 'Activity type', before: ['Run'], after: ['Trail run'] },
			{ label: 'Did not finish', before: ['No'], after: ['Yes'] },
		],
		partial: false,
	});
	const kept = changeText({ ...r, before: { title: 'Same', is_dnf: true }, after: { title: 'Same', is_dnf: false } }, wording());
	assert.deepEqual(
		kept.lines,
		[
			{ label: 'Name', before: ['Same'], after: ['No change'] },
			{ label: 'Did not finish', before: ['Yes'], after: ['No'] },
		],
		'a title sent unchanged is shown as staying',
	);
	const only = changeText({ ...r, before: { title: 'Same', notes: null }, after: { title: 'Same', notes: null } }, wording());
	assert.deepEqual(
		only,
		{
			lines: [
				{ label: 'Name', before: ['Same'], after: ['No change'] },
				{ label: 'Notes', before: [], after: ['No change'] },
			],
			partial: false,
		},
		'a request that changes nothing still shows the runner what was sent',
	);
	const meal = changeText({ ...r, kind: 'saved_meal', before: { name: 'Same', servings: 1 }, after: { name: 'Same', servings: 2 } }, wording());
	assert.deepEqual(meal.lines.map((l) => l.label), ['Servings it makes'], 'which is a rule for runs only');
	assert.equal(changeText({ ...r, before: { activity_type: 'run' }, after: { activity_type: 'swim' } }, wording()).lines[0].after[0], 'swim');
	assert.equal(changeText({ ...r, before: { is_public: false }, after: { is_public: true } }, wording()).partial, true);
});

const food = (id: string | null, item_name: string, more: Record<string, unknown> = {}) => ({
	id,
	item_name,
	calories: 100,
	protein_g: null,
	carbs_g: null,
	fat_g: null,
	...more,
});

test('a saved meal shows its foods by what they are, a renamed one as one change', () => {
	const r = request({
		item_kind: 'saved_meal',
		item_name: 'Oats',
		item_date: null,
		before: {
			name: 'Oats',
			meal_slot: 'breakfast',
			per_serving: { calories: 300, protein_g: 10.6, carbs_g: null, fat_g: null },
			foods: [food('a', 'Rolled oats', { protein_g: 10.6 }), food('b', 'Gel', { meal_slot: 'snack' }), food('c', 'Honey')],
		},
		after: {
			name: 'Big oats',
			meal_slot: null,
			per_serving: { calories: 1420, protein_g: 34.6, carbs_g: null, fat_g: null },
			foods: [food('b', 'Gel', { meal_slot: 'snack' }), food('a', 'Jumbo oats', { protein_g: 12 }), food(null, 'Whey', { protein_g: 24 })],
		},
	});
	assert.equal(kindKey(r.kind), 'waiting.kindSavedMeal');
	assert.deepEqual(changeText(r, wording()), {
		lines: [
			{ label: 'Name', before: ['Oats'], after: ['Big oats'] },
			{ label: 'Meal', before: ['Breakfast'], after: [] },
			{ label: 'One serving', before: ['300 kcal', '10.6 g protein'], after: ['1,420 kcal', '34.6 g protein'] },
			{ label: 'Rolled oats', before: ['Rolled oats', '100 kcal, 10.6 g protein'], after: ['Jumbo oats', '100 kcal, 12 g protein'] },
			{ label: 'Honey', before: ['100 kcal'], after: [] },
			{ label: 'Whey', before: [], after: ['100 kcal, 24 g protein'] },
			{ label: 'Order of foods', before: ['Rolled oats', 'Gel'], after: ['Gel', 'Jumbo oats'] },
		],
		partial: false,
	});
});

test('a recipe shows its servings and how much of each ingredient goes in', () => {
	const r = request({
		item_kind: 'recipe',
		before: { servings: 2, foods: [food('a', 'Mince', { quantity: 1.5 }), food('b', 'Salt', { quantity: 1, calories: null })] },
		after: { servings: 4, foods: [food('a', 'Mince', { quantity: 2 }), food('b', 'Salt', { quantity: 3, calories: null })] },
	});
	assert.deepEqual(changeText(r, wording()), {
		lines: [
			{ label: 'Servings it makes', before: ['2'], after: ['4'] },
			{ label: 'Mince', before: ['1.5 × (100 kcal)'], after: ['2 × (100 kcal)'] },
			{ label: 'Salt', before: ['Nothing entered'], after: ['3 × (Nothing entered)'] },
		],
		partial: false,
	});
});

test('a broken before or after, or an unknown action, is shown and marked as partly unreadable', () => {
	for (const over of [{ before: null }, { after: null }, { after: [1] }, { action: 'merge' }]) {
		assert.equal(request(over).partial, true, JSON.stringify(over));
	}
	assert.equal(request().partial, false);
	assert.equal(request({ action: 'delete', after: null }).partial, false);
});

test('a row with nothing to answer is left out, and an answer that is no list is an error', () => {
	assert.equal(parseChangeRequest({ status: 'waiting' }), null);
	assert.equal(parseChangeRequest({ id: 'a', status: 'refused' }), null);
	assert.equal(parseChangeRequest('x'), null);
	assert.throws(() => parseChangeRequests(null));
	assert.deepEqual(parseChangeRequests([]), []);
});

test('only what differs is shown, in plain words', () => {
	const { lines, partial } = changeText(
		request({
			before: { title: 'Push day', notes: null, started_at: '2026-12-21T10:00:00Z', duration_s: 2700 },
			after: { title: 'Push day', notes: 'Felt strong', started_at: '2026-12-22T10:00:00Z', duration_s: 3600 },
		}),
		wording(),
	);
	assert.deepEqual(lines, [
		{ label: 'Date and time', before: ['on 2026-12-21T10:00:00Z'], after: ['on 2026-12-22T10:00:00Z'] },
		{ label: 'Length', before: ['45:00'], after: ['1:00:00'] },
		{ label: 'Notes', before: [], after: ['Felt strong'] },
	]);
	assert.equal(partial, false);
});

test('a set shows in the runner’s own unit, and equal sets are left out', () => {
	const before = [set('Bench press', 8, 60), set('Bench press', 8, 60)];
	const after = [set('Bench press', 8, 60), set('Bench press', 10, 61.235, { rpe: 8.5, set_type: 'failure' })];
	assert.deepEqual(setsChange(before, after, 'lbs'), {
		lines: [{ label: 'Bench press, set 2', before: ['8 × 132.3 lbs'], after: ['10 × 135 lbs, RPE 8.5, To failure'] }],
		partial: false,
	});
});

test('taking out the first set does not read as a change to the others', () => {
	const sets = [set('Squat', 5, 80), set('Squat', 5, 90), set('Squat', 5, 100)];
	assert.deepEqual(setsChange(sets, sets.slice(1)).lines, [
		{ label: 'Squat, set 1', before: ['5 × 80 kg'], after: [] },
	]);
	assert.deepEqual(setsChange(sets.slice(0, 2), sets).lines, [
		{ label: 'Squat, set 3', before: [], after: ['5 × 100 kg'] },
	]);
});

test('an exercise added or taken out is one line with its sets', () => {
	const { lines } = setsChange(
		[set('Squat', 5, 80), set('Plank', null, null, { duration_s: 60 })],
		[set('Squat', 5, 80), set('Pull-up', 1, null), set('Pull-up', 6, null)],
	);
	assert.deepEqual(lines, [
		{ label: 'Plank', before: ['1:00'], after: [] },
		{ label: 'Pull-up', before: [], after: ['1 rep', '6 reps'] },
	]);
});

const routineSet = (reps: number, kg: number | null, more: Record<string, unknown> = {}) => ({
	set_type: 'working',
	target_reps_min: reps,
	target_reps_max: reps,
	target_weight_kg: kg,
	target_percent_1rm: null,
	target_rpe: null,
	rest_s: null,
	target_duration_s: null,
	target_distance_m: null,
	...more,
});
const exercise = (exercise_name: string, sets: unknown[], more: Record<string, unknown> = {}) => ({
	exercise_name,
	modality: 'weight_reps',
	notes: null,
	sets,
	...more,
});

test('a routine request shows a changed load and a removed exercise, before and after', () => {
	const before = [
		exercise('Back squat', [routineSet(5, 80), routineSet(5, 85)]),
		exercise('Row', [routineSet(8, 40)]),
		exercise('Plank', [routineSet(0, null, { target_reps_min: null, target_reps_max: null, target_duration_s: 60 })], { modality: 'time' }),
	];
	const after = [
		exercise('Back squat', [routineSet(5, 80), routineSet(5, 90)]),
		exercise('Plank', [routineSet(0, null, { target_reps_min: null, target_reps_max: null, target_duration_s: 60 })], { modality: 'time' }),
	];
	const r = request({ item_kind: 'gym_routine', item_date: null, before: { exercises: before }, after: { exercises: after } });
	assert.deepEqual(changeText(r, wording()), {
		lines: [
			{ label: 'Back squat, set 2', before: ['5 × 85 kg'], after: ['5 × 90 kg'] },
			{ label: 'Row', before: ['8 × 40 kg'], after: [] },
		],
		partial: false,
	});
	assert.deepEqual(changeText(r, wording('lbs')).lines[0].after, ['5 × 198.4 lbs']);
});

test('an exercise a routine request adds shows its notes', () => {
	const r = request({
		item_kind: 'gym_routine',
		before: { exercises: [exercise('Row', [routineSet(8, 40)])] },
		after: {
			exercises: [
				exercise('Row', [routineSet(8, 40)]),
				exercise('Push-up', [routineSet(10, null)], { modality: 'bodyweight_reps', notes: 'Chest to the floor' }),
			],
		},
	});
	assert.deepEqual(changeText(r, wording()), {
		lines: [
			{ label: 'Push-up', before: [], after: ['10 reps'] },
			{ label: 'Push-up, Notes', before: [], after: ['Chest to the floor'] },
		],
		partial: false,
	});
});

test('a routine made in the app, with one rep target and no top, loses one set and nothing else is said', () => {
	const typed = (reps: number, kg: number) => routineSet(reps, kg, { target_reps_max: null });
	const r = request({
		item_kind: 'gym_routine',
		before: { exercises: [exercise('Back squat', [typed(5, 80), typed(5, 85), typed(5, 90)])] },
		after: { exercises: [exercise('Back squat', [routineSet(5, 80), routineSet(5, 90)])] },
	});
	assert.deepEqual(changeText(r, wording()), {
		lines: [{ label: 'Back squat, set 2', before: ['5 × 85 kg'], after: [] }],
		partial: false,
	});
});

test('a routine set says its rep range, percent of one-rep max, rest, time and distance, and a note that changed', () => {
	const before = [exercise('Bench press', [routineSet(5, 60)], { notes: 'Pause on the chest' })];
	const after = [
		exercise(
			'Bench press',
			[routineSet(6, null, { target_reps_max: 8, target_percent_1rm: 80, target_rpe: 8, rest_s: 120, set_type: 'amrap' })],
			{ notes: 'Touch and go' },
		),
		exercise('Sled push', [routineSet(0, null, { target_reps_min: null, target_reps_max: null, target_distance_m: 40 })], { modality: 'distance' }),
		exercise('Push-up', [routineSet(6, null, { target_reps_max: 10 })], { modality: 'bodyweight_reps' }),
	];
	const r = request({ item_kind: 'gym_routine', before: { exercises: before }, after: { exercises: after } });
	const t = changeText(r, wording());
	assert.equal(t.partial, false);
	assert.deepEqual(t.lines, [
		{ label: 'Bench press, set 1', before: ['5 × 60 kg'], after: ['6–8 × 80 % of 1RM, RPE 8, Rest (s) 120, AMRAP'] },
		{ label: 'Sled push', before: [], after: [formatShortDistance(40, 'km', 'en')] },
		{ label: 'Push-up', before: [], after: ['Target reps 6–10'] },
		{ label: 'Bench press, Notes', before: ['Pause on the chest'], after: ['Touch and go'] },
	]);
	const unknown = request({
		item_kind: 'gym_routine',
		before: { exercises: [exercise('Row', [routineSet(8, 40, { grip: 'wide' })])] },
		after: { exercises: [exercise('Row', [routineSet(8, 45)])] },
	});
	assert.equal(changeText(unknown, wording()).partial, true, 'a set detail with no words is said to be missing');
	const broken = request({ item_kind: 'gym_routine', before: { exercises: 'x' }, after: { exercises: [] } });
	assert.deepEqual(changeText(broken, wording()), { lines: [], partial: true });
});

test('a routine request says a tempo that changed, and what an exercise is now measured by', () => {
	const routine = (before: unknown[], after: unknown[]) =>
		changeText(request({ item_kind: 'gym_routine', before: { exercises: before }, after: { exercises: after } }), wording());
	assert.deepEqual(
		routine([exercise('Row', [routineSet(8, 40, { tempo: '3110' })])], [exercise('Row', [routineSet(8, 40)])]),
		{ lines: [{ label: 'Row, set 1', before: ['8 × 40 kg, Tempo 3110'], after: ['8 × 40 kg'] }], partial: false },
	);
	const bodyweight = { modality: 'bodyweight_reps' };
	assert.deepEqual(
		routine([exercise('Dip', [routineSet(8, null)])], [exercise('dip', [routineSet(8, null)], bodyweight)]).lines.at(-1),
		{ label: 'Dip, Measured by', before: ['Weight × reps'], after: ['Bodyweight reps'] },
		'the same lift spelled in another case is still that lift',
	);
	assert.deepEqual(routine([exercise('Dip', [routineSet(8, null)])], [exercise('Dip', [routineSet(8, null)], bodyweight)]), {
		lines: [{ label: 'Dip, Measured by', before: ['Weight × reps'], after: ['Bodyweight reps'] }],
		partial: false,
	});
	assert.deepEqual(
		routine([exercise('Dip', [routineSet(8, 10)])], [exercise('Dip', [routineSet(8, null)], bodyweight)]).lines.map((l) => l.label),
		['Dip, set 1', 'Dip, Measured by'],
	);
	const emptied = routine([exercise('Dip', [routineSet(8, null)]), exercise('Row', [])], [exercise('Dip', [routineSet(8, null)], bodyweight)]);
	assert.equal(emptied.partial, true, 'an exercise with no sets that goes away is not on any line');
	const dropped = routine([exercise('Dip', [routineSet(8, null)]), exercise('Row', [])], [exercise('Dip', [routineSet(10, null)])]);
	assert.equal(dropped.partial, true, 'nor when another exercise has a line of its own');
	const added = routine([exercise('Dip', [routineSet(8, null)])], [exercise('Dip', [routineSet(10, null)]), exercise('Row', [])]);
	assert.equal(added.partial, true, 'nor one that is added');
});

test('a routine delete says how many logged workouts are kept', () => {
	const r = request({ item_kind: 'gym_routine', action: 'delete', after: null, before: { title: 'Leg day', exercise_count: 4, workouts_kept: 3 } });
	assert.deepEqual(deleteFacts(r, wording()), {
		facts: [
			{ label: 'Exercises', value: '4' },
			{ label: 'Logged workouts that are kept', value: '3' },
		],
		partial: false,
	});
});

test('a new order of the same exercises is said', () => {
	const a = set('Squat', 5, 80);
	const b = set('Row', 8, 40);
	assert.deepEqual(setsChange([a, b], [b, a]).lines, [
		{ label: 'Order of exercises', before: ['Squat', 'Row'], after: ['Row', 'Squat'] },
	]);
});

test('a difference that cannot be shown is never passed over in silence', () => {
	const cases: [string, unknown, unknown][] = [
		['a weight that rounds to the same text', { sets: [set('Squat', 5, 60)] }, { sets: [set('Squat', 5, 60.01)] }],
		['a set field added later', { sets: [set('Squat', 5, 60, { side: 'left' })] }, { sets: [set('Squat', 6, 60)] }],
		['sets in another shape', { sets: 'three' }, { sets: [] }],
		['an object field', { place: { gym: 1 } }, { place: { gym: 2 } }],
		['a date that is no date', { started_at: 'soon' }, { started_at: '2026-12-22T10:00:00Z' }],
		['nothing at all', {}, {}],
		['a food field added later', { foods: [food('a', 'Egg', { fiber_g: 1 })] }, { foods: [food('a', 'Eggs')] }],
		['an amount that rounds to the same text', { foods: [food('a', 'Egg')] }, { foods: [food('a', 'Egg', { calories: 100.0001 })] }],
		['foods in another shape', { foods: 'two' }, { foods: [] }],
		['a serving with more than its amounts', { per_serving: { calories: 1, fiber_g: 1 } }, { per_serving: { calories: 2 } }],
	];
	for (const [what, before, after] of cases) {
		assert.equal(changeText(request({ before, after }), wording()).partial, true, what);
	}
});

test('a field added later shows its values under a general label', () => {
	assert.deepEqual(changeText(request({ before: { mood: 'flat' }, after: { mood: 'good' } }), wording()), {
		lines: [{ label: 'Another detail', before: ['flat'], after: ['good'] }],
		partial: false,
	});
});

test('a delete says what the item holds, without repeating its name and date', () => {
	const held = { title: 'Push day', started_at: '2026-12-21T10:00:00Z', duration_s: 2700, exercise_count: 3, set_count: 12 };
	const r = request({ action: 'delete', after: null, before: held, item_name: null, item_date: null });
	assert.equal(r.name, 'Push day');
	assert.equal(r.date, '2026-12-21T10:00:00Z');
	assert.deepEqual(deleteFacts(r, wording()), {
		facts: [
			{ label: 'Length', value: '45:00' },
			{ label: 'Exercises', value: '3' },
			{ label: 'Sets', value: '12' },
		],
		partial: false,
	});
	assert.equal(deleteFacts(request({ action: 'delete', before: { sets: [1] } }), wording()).partial, true);
});

test('a run delete says how far it was and what goes with it', () => {
	const held = {
		title: null,
		started_at: '2026-12-21T10:00:00Z',
		duration_s: 1800,
		distance_m: 5000,
		activity_type: 'run',
		photo_count: 2,
		comment_count: 1,
		kudos_count: 3,
	};
	const r = request({ item_kind: 'run', action: 'delete', after: null, before: held, item_name: null });
	assert.deepEqual(deleteFacts(r, wording()), {
		facts: [
			{ label: 'Length', value: formatDuration(1800) },
			{ label: 'Distance', value: formatShortDistance(5000, 'km', 'en') },
			{ label: 'Activity type', value: 'Run' },
			{ label: 'Photos', value: '2' },
			{ label: 'Comments', value: '1' },
			{ label: 'Kudos', value: '3' },
		],
		partial: false,
	});
	const bare = deleteFacts({ ...r, before: { title: null, duration_s: 1800, distance_m: 5000 } }, wording());
	assert.deepEqual(bare.facts.map((f) => f.label), ['Length', 'Distance']);
});

test('every answer has a message of its own, and an unknown one has none', () => {
	const said = [
		answerSaid('applied', 'edit'),
		answerSaid('applied', 'delete'),
		...['refused', 'stale', 'expired', 'not_found'].map((a) => answerSaid(a, 'edit')),
		...['undone', 'stale', 'expired', 'not_found'].map(undoSaid),
	];
	assert.ok(said.every((s) => s && en[s.key]));
	assert.equal(new Set(said.map((s) => s!.key)).size, said.length);
	for (const odd of ['later', 'toString', '', null, true]) {
		assert.equal(answerSaid(odd, 'edit'), null);
		assert.equal(undoSaid(odd), null);
	}
});

test('the delete note gives the period the trash keeps', () => {
	const sql = readFileSync(resolve('../backend/supabase/migrations/20280422110000_deleted_items.sql'), 'utf8');
	const days = sql.match(/deleted_item_lifetime\(\)[\s\S]*?interval '(\d+) days'/)?.[1];
	assert.ok(days);
	assert.match(en['waiting.trashNote'], new RegExp(`\\b${days} days\\b`));
});

test('Account and Home lead here only once the switch is known to be on', () => {
	const template = (file: string) => {
		const s = readFileSync(resolve(file), 'utf8');
		return s.slice(s.lastIndexOf('</script>'));
	};
	for (const [file, flag] of [
		['src/routes/settings/account/+page.svelte', 'waitingCount'],
		['src/lib/components/WaitingForYouCard.svelte', 'count'],
	]) {
		const t = template(file);
		const links = [...t.matchAll(/\/settings\/account\/waiting/g)];
		assert.equal(links.length, 1, file);
		assert.ok(insideIfBranch(t, flag)(links[0].index), file);
	}
});

test('a change approved in the chat says so under "Changed by", and one approved here does not', () => {
	const said = (over: Record<string, unknown>) => {
		const key = answeredInKey(request(over));
		return key ? wording().m(key) : null;
	};
	assert.equal(said({ status: 'applied', answered_in: 'chat' }), 'You said yes to this in the chat.');
	assert.equal(said({ status: 'applied', answered_in: 'chat', action: 'delete', after: null }), 'You said yes to this in the chat.');
	assert.equal(said({ status: 'applied', answered_in: 'app' }), null);
	assert.equal(said({ status: 'applied' }), null);
	assert.equal(said({ status: 'applied', answered_in: 'email' }), null);
	assert.equal(said({ status: 'waiting', answered_in: 'chat' }), null);
	assert.equal(request({ status: 'applied', answered_in: 'email' }).answeredIn, null);

	const page = readFileSync(resolve('src/routes/settings/account/waiting/+page.svelte'), 'utf8');
	assert.match(page, /\{const answeredIn = \$derived\(answeredInKey\(r\)\)\}/);
	assert.match(page, /\{#if answeredIn\}<p class="line" data-testid="waiting-answered-in">\{m\(answeredIn\)\}<\/p>\{\/if\}/);
});

const planEnd = (over: Record<string, unknown> = {}) =>
	request({
		item_kind: 'training_plan',
		item_id: 'p1',
		item_name: 'Autumn 10k',
		item_date: null,
		action: 'end',
		before: { status: 'active', start_date: '2026-09-07', end_date: '2026-11-29' },
		after: { status: 'abandoned' },
		...over,
	});

test('a request to end a plan is its own action, named as a training plan, with its days and how it ends', () => {
	const r = planEnd();
	assert.deepEqual([r.action, r.name, r.date, r.partial, r.applied], ['end', 'Autumn 10k', null, false, false]);
	assert.equal(en[kindKey(r.kind)], 'Training plan');
	const said = planEndText(r);
	assert.equal(said.ending, 'abandoned');
	assert.ok(said.start && said.end);
	assert.deepEqual(
		[new Date(said.start).getDate(), new Date(said.start).getMonth(), new Date(said.end).getDate(), new Date(said.end).getMonth()],
		[7, 8, 29, 10],
		'the days are read as local days, so they do not show as the day before west of Greenwich',
	);
	assert.equal(planEndText(planEnd({ after: { status: 'completed' } })).ending, 'completed');
});

test('ending a plan is approved only when the page can say how it ends', () => {
	assert.equal(canApprove(planEnd()), true);
	for (const after of [{}, { status: 'deleted' }, { status: null }, null]) {
		const r = planEnd({ after });
		assert.equal(planEndText(r).ending, null, JSON.stringify(after));
		assert.equal(canApprove(r), false, JSON.stringify(after));
	}
	assert.equal(planEndText(planEnd({ item_kind: 'run' })).ending, null, 'only a plan is ended');
	assert.equal(planEndText(request({ item_kind: 'training_plan', after: { status: 'abandoned' } })).ending, null, 'and only by an end');
	assert.equal(canApprove(request()), true, 'every other request keeps its Approve');
	assert.equal(canApprove(request({ action: 'delete', after: null })), true);
});

test('an approved end says the plan has ended and that it cannot be undone, never that it can', () => {
	const said = answerSaid('applied', 'end');
	assert.deepEqual(said, { key: 'waiting.appliedEnd', tone: 'success' });
	for (const locale of [en, de, es, fr, ja, ptBR, ptPT]) {
		assert.ok(!/undo it here/i.test(locale['waiting.appliedEnd']));
		assert.ok(locale['waiting.appliedEnd'].includes('{name}'));
		assert.ok(locale['waiting.planEndConfirmTitle'].includes('{name}'));
		assert.ok(locale['waiting.planDates'].includes('{start}') && locale['waiting.planDates'].includes('{end}'));
		assert.ok(locale['waiting.asksEnd'].includes('{app}'));
	}
	assert.equal(en['waiting.appliedEnd'], '{name} has ended. This cannot be undone.');
	assert.equal(en['waiting.planEndNoUndo'], 'This cannot be undone. Your weeks, workouts and runs are kept, but the plan is over.');
	assert.deepEqual(answerSaid('stale', 'end'), { key: 'waiting.stale', tone: 'error' });
});

test('the page shows a plan end in full and confirms before it sends the yes', () => {
	const page = readFileSync(resolve('src/routes/settings/account/waiting/+page.svelte'), 'utf8');
	for (const key of ['waiting.planDates', 'waiting.planEndCompleted', 'waiting.planEndAbandoned', 'waiting.planEndNoUndo', 'waiting.asksEnd']) {
		assert.ok(page.includes(`'${key}'`), key);
	}
	assert.match(page, /press === 'approve' && r\.action === 'end' \? askToEnd\(r\) : send\(r, press\)/);
	assert.match(page, /<ConfirmDialog[\s\S]*?message=\{m\('waiting\.planEndNoUndo'\)\}[\s\S]*?danger[\s\S]*?onconfirm=\{confirmEnd\}/);
	assert.match(page, /\{#if canApprove\(r\)\}/);
});
