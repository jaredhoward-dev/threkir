import { test } from 'node:test';
import assert from 'node:assert/strict';
import { workoutStructureError } from './workout_structure.ts';
import {
	formShowsSteps,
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
	opts: { storedKind?: string; kind?: string; unit?: 'km' | 'mi' } = {}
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
		takesSteps: formShowsSteps(kind, storedKind, stored),
		unit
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

test('a new unstructured kind has no steps, and broken stored steps are replaced', () => {
	assert.equal(save(track, undefined, { kind: 'easy' }), null);
	assert.equal(save([1, 2]), null);
	assert.deepEqual(save(null, undefined, { storedKind: 'easy', kind: 'tempo' }), {
		warmup: { distance_m: 2000, pace: 'easy' },
		cooldown: { distance_m: 2000, pace: 'easy' }
	});
});
