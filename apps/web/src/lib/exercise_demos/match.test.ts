import { test } from 'node:test';
import { strict as assert } from 'node:assert';
import { readFileSync } from 'node:fs';
import {
	demoDrawable,
	exerciseDemoFor,
	howtoReadable,
	howtoReviewed,
	matchExerciseDemo,
	type DemoLibrary,
	type ExerciseHowto,
} from './match';
import { DEMO_SEGMENTS, type DemoMovement, type DemoSegment } from './pose';

function standing(): Record<DemoSegment, number> {
	const angles = {} as Record<DemoSegment, number>;
	for (const s of DEMO_SEGMENTS) angles[s] = 90;
	return angles;
}

function movement(id: string): DemoMovement {
	return {
		id,
		view: 'side',
		duration_ms: 4000,
		still_at: 0.5,
		floor_y: 180,
		shoulder_half: 0,
		hip_half: 0,
		props: [{ type: 'rect', x: 200, y: 140, w: 40, h: 40 }],
		accent: ['thigh_r'],
		keyframes: [
			{ at: 0, root: [150, 99], angles: standing() },
			{ at: 0.5, root: [140, 130], angles: standing() },
			{ at: 1, root: [150, 99], angles: standing() },
		],
	};
}

function howto(id: string, demo: string, names: string[]): ExerciseHowto {
	return {
		id,
		demo,
		names,
		title: names[0],
		figure_label: 'A person doing the movement',
		setup: 'Stand tall.',
		steps: ['Go down.', 'Come up.'],
		feel: 'Your legs.',
		avoid: 'Rushing.',
		easier: 'Go less deep.',
		sides: 'No sides.',
		reviewed: null,
	};
}

const LIBRARY = {
	howtos: [
		howto('squat', 'squat', ['Squat', 'Squats']),
		howto('slow-squat', 'squat', ['Slow squats']),
		howto('plank', 'plank', ['Plank']),
		howto('bird-dog', 'bird-dog', ['Bird dog']),
	],
	movements: [movement('squat'), movement('plank')],
};

test('a name a how-to lists matches it and its drawing', () => {
	const hit = matchExerciseDemo(LIBRARY, 'Squats');
	assert.equal(hit?.howto.id, 'squat');
	assert.equal(hit?.movement.id, 'squat');
});

test('case and spacing are folded on both sides', () => {
	assert.equal(matchExerciseDemo(LIBRARY, '  slow   SQUATS ')?.howto.id, 'slow-squat');
	assert.equal(matchExerciseDemo(LIBRARY, 'plank')?.howto.id, 'plank');
});

test('nothing is matched by a guess', () => {
	assert.equal(matchExerciseDemo(LIBRARY, 'Side plank'), null);
	assert.equal(matchExerciseDemo(LIBRARY, 'Squat jump'), null);
	assert.equal(matchExerciseDemo(LIBRARY, 'Squa'), null);
	assert.equal(matchExerciseDemo(LIBRARY, ''), null);
	assert.equal(matchExerciseDemo(LIBRARY, '   '), null);
});

test('a how-to whose drawing is missing is no match', () => {
	assert.equal(matchExerciseDemo(LIBRARY, 'Bird dog'), null);
});

test('two movements share one drawing and keep their own text', () => {
	const a = matchExerciseDemo(LIBRARY, 'Squat');
	const b = matchExerciseDemo(LIBRARY, 'Slow squats');
	assert.equal(a?.movement, b?.movement);
	assert.notEqual(a?.howto.id, b?.howto.id);
});

test('a surface offers nothing while the library is null, and nothing for a name with no drawing', () => {
	assert.equal(exerciseDemoFor(null, 'Squat'), null);
	assert.equal(exerciseDemoFor(LIBRARY, 'Hip Thrust'), null);
	assert.equal(exerciseDemoFor(LIBRARY, 'Bird dog'), null);
	assert.equal(exerciseDemoFor(LIBRARY, ''), null);
	assert.equal(exerciseDemoFor(LIBRARY, 'Squat')?.howto.id, 'squat');
});

test('a library that cannot be read is no match for a surface, not a throw', () => {
	const warn = console.warn;
	console.warn = () => {};
	try {
		assert.equal(exerciseDemoFor({ howtos: null, movements: [] } as unknown as DemoLibrary, 'Squat'), null);
	} finally {
		console.warn = warn;
	}
});

test('an empty library matches nothing', () => {
	assert.equal(matchExerciseDemo({ howtos: [], movements: [] }, 'Squat'), null);
});

test('a how-to missing a field the player prints is no match', () => {
	const broken = { ...howto('plank', 'plank', ['Plank']), steps: 'Hold.' } as unknown as ExerciseHowto;
	assert.equal(howtoReadable(broken), false);
	assert.equal(matchExerciseDemo({ howtos: [broken], movements: [movement('plank')] }, 'Plank'), null);
	const noNames = { ...howto('plank', 'plank', ['Plank']), names: undefined } as unknown as ExerciseHowto;
	assert.equal(matchExerciseDemo({ howtos: [noNames], movements: [movement('plank')] }, 'Plank'), null);
});

test('a pose file that cannot be drawn is no match', () => {
	const noFrames = { ...movement('plank'), keyframes: [] };
	assert.equal(demoDrawable(noFrames), false);
	const gap = movement('plank');
	delete (gap.keyframes[1].angles as Partial<Record<DemoSegment, number>>).shin_r;
	assert.equal(demoDrawable(gap), false);
	assert.equal(demoDrawable({ ...movement('plank'), duration_ms: 0 }), false);
	assert.equal(demoDrawable(movement('plank')), true);
	assert.equal(
		matchExerciseDemo({ howtos: [howto('plank', 'plank', ['Plank'])], movements: [noFrames] }, 'Plank'),
		null,
	);
});

test('reviewed counts only when it names who and when', () => {
	const base = howto('plank', 'plank', ['Plank']);
	const withReviewed = (reviewed: unknown) => ({ ...base, reviewed }) as unknown as ExerciseHowto;
	assert.equal(howtoReviewed(withReviewed({ by: 'A physiotherapist', on: '2027-01-15' })), true);
	const missing: Partial<ExerciseHowto> = { ...base };
	delete missing.reviewed;
	assert.equal(howtoReviewed(missing as ExerciseHowto), false);
	for (const not of [null, undefined, false, true, 'yes', 1, [], {}, { by: 'A physiotherapist' }, { on: '2027-01-15' }, { by: '', on: '2027-01-15' }, { by: 'A physiotherapist', on: ' ' }, { by: 1, on: 2 }]) {
		assert.equal(howtoReviewed(withReviewed(not)), false, JSON.stringify(not));
	}
});

interface MatchCases {
	library: { movements: Record<string, DemoMovement>; howto: Record<string, ExerciseHowto> };
	cases: { name: string; input: string; howto: string | null; demo: string | null }[];
}

test('the shared matcher cases, replayed (the phone replays the same file)', () => {
	const shared: MatchCases = JSON.parse(
		readFileSync(new URL('../../../../../fixtures/exercise_demo_match_cases.json', import.meta.url), 'utf8'),
	);
	const library = {
		movements: Object.values(shared.library.movements),
		howtos: Object.values(shared.library.howto),
	};
	assert.ok(shared.cases.length >= 10);
	for (const c of shared.cases) {
		const hit = matchExerciseDemo(library, c.input);
		assert.deepEqual(
			{ howto: hit?.howto.id ?? null, demo: hit?.movement.id ?? null },
			{ howto: c.howto, demo: c.demo },
			c.name,
		);
	}
	for (const [id, file] of Object.entries(shared.library.movements)) assert.equal(file.id, id);
	for (const [id, file] of Object.entries(shared.library.howto)) assert.equal(file.id, id);
});
