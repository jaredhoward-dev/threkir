// What Waiting for you says about a request, and that nothing offers the page
// while its switch is off. Invocation:
//   npx tsx --test src/lib/settings/change_requests.test.ts

import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { insideIfBranch } from '../core/svelte_if_guard';
import { formatDuration } from '../format/time';
import { formatWeightKg, type WeightUnit } from '../format/weight';
import { interpolate } from '../i18n/interpolate';
import { en } from '../i18n/locales/en';
import {
	answerSaid,
	APP_SETTINGS,
	changeText,
	deleteFacts,
	kindKey,
	parseChangeRequest,
	parseChangeRequests,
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
