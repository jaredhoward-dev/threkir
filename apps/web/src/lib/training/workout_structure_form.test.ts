import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { workoutStructureError } from './workout_structure.ts';
import {
	formShowsSteps,
	saveClearsSteps,
	saveCutsSteps,
	structureForm,
	structureToSave,
	type StructureForm
} from './workout_structure_form.ts';

const timed = {
	warmup: { duration_s: 600, pace: 'easy' },
	repeats: { count: 6, duration_s: 180, recovery_duration_s: 90, recovery_pace: 'jog' },
	cooldown: { duration_s: 300, pace: 'easy' }
};
const track = {
	warmup: { distance_m: 1500, pace: 'easy' },
	repeats: { count: 5, distance_m: 1000, pace_sec_per_km: 240, recovery_distance_m: 400, recovery_pace: 'jog' },
	cooldown: { distance_m: 1500, pace: 'easy' }
};

function save(
	stored: unknown,
	change: (f: StructureForm) => void = () => {},
	opts: {
		storedKind?: string;
		kind?: string;
		unit?: 'km' | 'mi';
		from?: { distanceM: number | null; paceSecPerKm: number | null };
		to?: { distanceM: number | null; paceSecPerKm: number | null };
	} = {}
) {
	const storedKind = opts.storedKind ?? 'interval';
	const kind = opts.kind ?? storedKind;
	const unit = opts.unit ?? 'km';
	const initial = structureForm(stored, storedKind, unit);
	const form = structuredClone(initial);
	change(form);
	const out = structureToSave({
		form,
		initial,
		stored,
		kind,
		storedKind,
		unit,
		from: opts.from ?? { distanceM: 8000, paceSecPerKm: 300 },
		to: opts.to ?? opts.from ?? { distanceM: 8000, paceSecPerKm: 300 }
	});
	assert.equal(workoutStructureError(out), null);
	return out;
}

test('a save that changed no step keeps 6 x 3 min exactly, in either unit', () => {
	for (const unit of ['km', 'mi'] as const) {
		assert.deepEqual(save(timed, undefined, { unit }), timed);
		assert.deepEqual(save(track, undefined, { unit }), track);
	}
});

test('steps with no pace, and reps beside a steady part, survive a save', () => {
	const shared = { repeats: { count: 4, distance_m: 800, recovery_pace: 'jog' } };
	assert.deepEqual(save(shared), shared);
	const both = { steady: { distance_m: 6000 }, repeats: { count: 6, duration_s: 20 } };
	assert.deepEqual(save(both), both);
	assert.deepEqual(save(both, (f) => (f.count = 8)), {
		steady: { distance_m: 6000 },
		repeats: { count: 8, duration_s: 20, recovery_pace: 'jog' }
	});
});

test('a workout with no steps does not gain the form defaults from a note edit', () => {
	assert.equal(save(null, undefined, { storedKind: 'race' }), null);
	assert.equal(save(null), null);
});

test('timed steps show as minutes and seconds', () => {
	const f = structureForm(timed, 'interval', 'km');
	assert.deepEqual([f.mode, f.count], ['repeats', 6]);
	assert.deepEqual(f.rep, { by: 'time', distance: null, minutes: 3, seconds: 0 });
	assert.deepEqual(f.recovery, { by: 'time', distance: null, minutes: 1, seconds: 30 });
	assert.deepEqual(f.warmup, { by: 'time', distance: null, minutes: 10, seconds: 0 });
});

test('changing one part leaves the others as stored', () => {
	assert.deepEqual(save(timed, (f) => (f.count = 8)), {
		...timed,
		repeats: { ...timed.repeats, count: 8 }
	});
	assert.deepEqual(save(track, (f) => (f.warmup.distance = 2)), {
		...track,
		warmup: { distance_m: 2000, pace: 'easy' }
	});
});

test('a part can be changed from distance to time, and cleared', () => {
	const toTime = save(track, (f) => {
		f.rep = { by: 'time', distance: 1, minutes: 4, seconds: 30 };
		f.cooldown.distance = null;
	});
	assert.deepEqual(toTime, {
		warmup: track.warmup,
		repeats: {
			count: 5,
			duration_s: 270,
			pace_sec_per_km: 240,
			recovery_distance_m: 400,
			recovery_pace: 'jog'
		}
	});
});

test('switching from reps to steady drops the reps on purpose', () => {
	assert.deepEqual(
		save(track, (f) => {
			f.mode = 'steady';
			f.steady.distance = 5;
			f.steadyPace = { minutes: 4, seconds: 30 };
		}),
		{ warmup: track.warmup, steady: { distance_m: 5000, pace_sec_per_km: 270 }, cooldown: track.cooldown }
	);
});

test('a note edit keeps the steps of an easy, long or recovery run', () => {
	const strides = { steady: { distance_m: 6000 }, repeats: { count: 6, duration_s: 20 } };
	for (const kind of ['easy', 'long', 'recovery']) {
		assert.deepEqual(save(strides, undefined, { storedKind: kind }), strides, kind);
		assert.equal(formShowsSteps(kind, kind, strides), true, kind);
	}
	assert.equal(formShowsSteps('easy', 'easy', null), false);
	assert.equal(formShowsSteps('rest', 'rest', strides), false);
	assert.equal(save(strides, undefined, { storedKind: 'easy', kind: 'rest' }), null);
});

test('a new kind on a row with steps clears them, as on the phone', () => {
	assert.equal(save(track, undefined, { kind: 'tempo' }), null);
	assert.equal(formShowsSteps('tempo', 'interval', track), false);
	assert.equal(save(track, (f) => (f.count = 8), { kind: 'tempo' }), null);
});

interface Side {
	kind: string;
	distance_m: number | null;
	pace_sec_per_km: number | null;
}
test('steps left alone follow every shared target-edit case', () => {
	const edits = (
		JSON.parse(
			readFileSync(new URL('../../../../../fixtures/workout_structure_cases.json', import.meta.url), 'utf-8')
		) as { target_edits: { name: string; structure: unknown; from: Side; to: Side; expect: unknown; cuts?: boolean }[] }
	).target_edits;
	for (const c of edits) {
		const initial = structureForm(c.structure, c.from.kind, 'km');
		const args = {
			form: structuredClone(initial),
			initial,
			stored: c.structure,
			kind: c.to.kind,
			storedKind: c.from.kind,
			unit: 'km' as const,
			from: { distanceM: c.from.distance_m, paceSecPerKm: c.from.pace_sec_per_km },
			to: { distanceM: c.to.distance_m, paceSecPerKm: c.to.pace_sec_per_km }
		};
		assert.deepEqual(structureToSave(args), c.expect, c.name);
		const had = c.structure != null && c.expect == null && !Array.isArray(c.structure);
		assert.equal(saveClearsSteps(args), had, c.name);
		assert.equal(saveCutsSteps(args), c.cuts ?? false, c.name);
		if (c.cuts) assert.equal(saveCutsSteps({ ...args, form: { ...args.form, count: (args.form.count ?? 0) + 1 } }), false);
	}
});

test('a new unstructured kind has no steps, and broken stored steps are replaced', () => {
	assert.equal(save(track, undefined, { kind: 'easy' }), null);
	assert.equal(save([1, 2]), null);
	assert.deepEqual(save(null, undefined, { storedKind: 'easy', kind: 'tempo' }), {
		warmup: { distance_m: 2000, pace: 'easy' },
		cooldown: { distance_m: 2000, pace: 'easy' }
	});
});
