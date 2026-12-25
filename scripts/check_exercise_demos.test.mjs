// Unit tests for scripts/check_exercise_demos.mjs: one good pose file and one
// good how-to file pass, and each rule fires on an input that breaks only it.
//
// Run: node --test scripts/check_exercise_demos.test.mjs

import { test } from 'node:test';
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { mkdirSync, mkdtempSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';

import {
	BUNDLE_MAX_BYTES,
	FOLDER_MAX_BYTES,
	POSE_FILE_MAX_BYTES,
	exerciseDemoProblems,
	howtoFileProblems,
	poseFileProblems,
} from './check_exercise_demos.mjs';
import { REPO_ROOT } from './gen_exercise_demos.mjs';

const STANDING = {
	spine_lower: -90,
	spine_upper: -90,
	head: -90,
	upper_arm_l: 90,
	forearm_l: 90,
	upper_arm_r: 90,
	forearm_r: 90,
	thigh_l: 90,
	shin_l: 90,
	foot_l: 0,
	thigh_r: 90,
	shin_r: 90,
	foot_r: 0,
};

/** @returns {any} */
const pose = () => ({
	id: 'squat',
	view: 'side',
	duration_ms: 4000,
	still_at: 0.5,
	floor_y: 180,
	shoulder_half: 0,
	hip_half: 0,
	props: [{ type: 'line', from: [230, 40], to: [230, 180] }],
	accent: ['thigh_r'],
	keyframes: [
		{ at: 0, root: [150, 110], angles: { ...STANDING } },
		{ at: 0.5, ease: 'inout', root: [150, 110], angles: { ...STANDING, thigh_r: 60, shin_r: 110 } },
		{ at: 1, root: [150, 110], angles: { ...STANDING } },
	],
});

/** @returns {any} */
const howto = () => ({
	id: 'squat',
	demo: 'squat',
	names: ['Squats', 'Squat'],
	title: 'Squats',
	figure_label: 'A person lowering into a squat and standing up',
	setup: 'Stand.',
	steps: ['Go down.', 'Stand up.'],
	feel: 'Thighs.',
	avoid: 'Heels lifting.',
	easier: 'Use a chair.',
	sides: 'No sides.',
	reviewed: null,
});

/**
 * @param {(m: any) => void} change
 * @param {string} [name]
 */
const poseProblems = (change, name = 'squat.json') => {
	const m = pose();
	change(m);
	return poseFileProblems(name, JSON.stringify(m));
};

/**
 * @param {(h: any) => void} change
 * @param {string} [name]
 */
const howtoProblems = (change, name = 'squat.json') => {
	const h = howto();
	change(h);
	return howtoFileProblems(name, JSON.stringify(h)).problems;
};

/**
 * @param {string[]} problems
 * @param {RegExp} pattern
 */
const fires = (problems, pattern) =>
	assert.ok(problems.some((p) => pattern.test(p)), `no problem matches ${pattern}: ${JSON.stringify(problems)}`);

/**
 * @param {Record<string, unknown>} poses
 * @param {Record<string, unknown>} howtos
 */
const folder = (poses, howtos) => {
	const root = mkdtempSync(join(tmpdir(), 'exercise-demos-'));
	const movementsDir = join(root, 'movements');
	const howtoDir = join(root, 'howto', 'en');
	mkdirSync(movementsDir, { recursive: true });
	mkdirSync(howtoDir, { recursive: true });
	for (const [name, value] of Object.entries(poses)) {
		writeFileSync(join(movementsDir, name), typeof value === 'string' ? value : JSON.stringify(value));
	}
	for (const [name, value] of Object.entries(howtos)) {
		writeFileSync(join(howtoDir, name), typeof value === 'string' ? value : JSON.stringify(value));
	}
	return { movementsDir, howtoDir };
};

test('a good pose file has no problems', () => {
	assert.deepEqual(poseProblems(() => {}), []);
	assert.deepEqual(poseProblems((m) => (m.floor_y = null)), []);
	assert.deepEqual(poseProblems((m) => m.props.push({ type: 'rect', x: 1, y: 2, w: 3, h: 4 })), []);
	for (const ease of ['linear', 'inout', 'in', 'out']) {
		assert.deepEqual(poseProblems((m) => (m.keyframes[1].ease = ease)), [], ease);
		assert.deepEqual(poseProblems((m) => (m.keyframes[2].ease = ease)), [], ease);
	}
});

test('a pose file must hold exactly the documented fields', () => {
	fires(poseProblems((m) => delete m.still_at), /missing field `still_at`/);
	fires(poseProblems((m) => (m.note = 'x')), /unknown field `note`/);
	fires(poseProblems((m) => (m.keyframes[1].hold = 1)), /keyframe 1: unknown field `hold`/);
	fires(poseProblems((m) => delete m.keyframes[1].root), /keyframe 1: missing field `root`/);
	assert.deepEqual(poseFileProblems('squat.json', '{'), [poseFileProblems('squat.json', '{')[0]]);
	fires(poseFileProblems('squat.json', '{'), /not valid JSON/);
	fires(poseFileProblems('squat.json', '[]'), /not a JSON object/);
});

test('a pose file must hold the documented types', () => {
	fires(poseProblems((m) => (m.view = 'top')), /`view`/);
	fires(poseProblems((m) => (m.duration_ms = '4000')), /`duration_ms` is not a finite number/);
	fires(poseProblems((m) => (m.still_at = null)), /`still_at` is not a finite number/);
	fires(poseProblems((m) => (m.floor_y = 'none')), /`floor_y`/);
	fires(poseProblems((m) => (m.hip_half = -1)), /`hip_half`/);
	fires(poseProblems((m) => (m.shoulder_half = '0')), /`shoulder_half`/);
	fires(poseProblems((m) => (m.props = [{ type: 'circle', r: 3 }])), /prop 0/);
	fires(poseProblems((m) => (m.props = [{ type: 'line', from: [1, 2] }])), /prop 0/);
	fires(poseProblems((m) => (m.props = {})), /`props` is not an array/);
	fires(poseProblems((m) => (m.keyframes = [m.keyframes[0]])), /`keyframes`/);
	fires(poseProblems((m) => (m.keyframes[1].ease = 'bounce')), /keyframe 1: `ease` is "bounce", not one of "linear", "inout", "in", "out"/);
	fires(poseProblems((m) => (m.keyframes[2].ease = 'In')), /keyframe 2: `ease` is "In"/);
	fires(poseProblems((m) => (m.keyframes[1].ease = 'ease-in')), /keyframe 1: `ease`/);
	fires(poseProblems((m) => (m.keyframes[1].ease = null)), /keyframe 1: `ease` is null/);
	fires(poseProblems((m) => (m.keyframes[1].ease = 1)), /keyframe 1: `ease` is 1/);
	fires(poseProblems((m) => (m.keyframes[1].root = [1])), /keyframe 1: `root`/);
	fires(poseProblems((m) => (m.keyframes[1].at = '0.5')), /keyframe 1: `at`/);
});

test('the id is the file name', () => {
	fires(poseProblems(() => {}, 'lunge.json'), /`id` is not the file name/);
});

test('every keyframe gives a finite angle for all 13 segments and no others', () => {
	fires(poseProblems((m) => delete m.keyframes[1].angles.foot_l), /keyframe 1: no angle for `foot_l`/);
	fires(poseProblems((m) => (m.keyframes[0].angles.head = '90')), /keyframe 0: the angle for `head`/);
	fires(poseProblems((m) => (m.keyframes[0].angles.head = null)), /keyframe 0: the angle for `head`/);
	fires(poseProblems((m) => (m.keyframes[2].angles.tail = 0)), /keyframe 2: `tail` is not a segment/);
});

test('`at` starts at 0, ends at 1 and rises strictly', () => {
	fires(poseProblems((m) => (m.keyframes[0].at = 0.1)), /first keyframe is not at 0/);
	fires(poseProblems((m) => (m.keyframes[2].at = 0.9)), /last keyframe is not at 1/);
	fires(
		poseProblems((m) => m.keyframes.splice(2, 0, { ...m.keyframes[1], at: 0.5 })),
		/keyframe 2: `at` does not rise/,
	);
	fires(
		poseProblems((m) => m.keyframes.splice(2, 0, { ...m.keyframes[1], at: 0.4 })),
		/keyframe 2: `at` does not rise/,
	);
});

test('the last keyframe repeats the first, within 0.01', () => {
	fires(poseProblems((m) => (m.keyframes[2].root = [150, 110.02])), /does not repeat the first: `root`/);
	fires(poseProblems((m) => (m.keyframes[2].angles.shin_l = 90.5)), /does not repeat the first: `shin_l`/);
	assert.deepEqual(poseProblems((m) => (m.keyframes[2].angles.shin_l = 90.005)), []);
});

test('`still_at`, `duration_ms` and `accent` are in range', () => {
	fires(poseProblems((m) => (m.still_at = 1.2)), /`still_at` is outside 0 to 1/);
	fires(poseProblems((m) => (m.still_at = -0.1)), /`still_at` is outside 0 to 1/);
	fires(poseProblems((m) => (m.duration_ms = 999)), /`duration_ms` is outside/);
	fires(poseProblems((m) => (m.duration_ms = 10001)), /`duration_ms` is outside/);
	assert.deepEqual(poseProblems((m) => (m.duration_ms = 1000)), []);
	assert.deepEqual(poseProblems((m) => (m.duration_ms = 10000)), []);
	fires(poseProblems((m) => (m.accent = ['thigh'])), /`accent` names `thigh`/);
	fires(poseProblems((m) => (m.accent = 'thigh_r')), /`accent` is not an array/);
});

test('every joint and the head stay inside the box at every keyframe', () => {
	fires(
		poseProblems((m) => {
			m.floor_y = null;
			m.keyframes[1].root = [140, 30];
		}),
		/keyframe 1: the head leaves the 320 x 200 box/,
	);
	fires(
		poseProblems((m) => {
			m.keyframes[1].root = [8, 120];
			m.keyframes[1].angles.upper_arm_r = 180;
		}),
		/keyframe 1: `upper_arm_r` leaves the 320 x 200 box/,
	);
	fires(
		poseProblems((m) => {
			m.floor_y = null;
			for (const k of m.keyframes) k.root = [150, 135];
		}),
		/keyframe 0: `shin_r` leaves the 320 x 200 box/,
	);
});

test('the box is checked between keyframes too', () => {
	const problems = poseProblems((m) => {
		m.floor_y = null;
		m.keyframes = [
			{ at: 0, root: [40, 110], angles: { ...STANDING } },
			{ at: 0.3, ease: 'linear', root: [40, 110], angles: { ...STANDING, thigh_r: 450, shin_r: 450 } },
			{ at: 1, root: [40, 110], angles: { ...STANDING } },
		];
	});
	assert.deepEqual(
		problems.filter((p) => p.startsWith('keyframe')),
		[],
	);
	fires(problems, /loop position 0\.\d+: `(shin|foot)_r` leaves the 320 x 200 box/);
});

test('nothing sits more than 5 px below the floor', () => {
	fires(poseProblems((m) => (m.floor_y = 170)), /`(shin|foot)_r` is more than 5 px below the floor/);
	assert.deepEqual(poseProblems((m) => (m.floor_y = 176)), []);
	fires(
		poseProblems((m) => {
			m.floor_y = 100;
			for (const k of m.keyframes) {
				k.root = [150, 60];
				for (const s of Object.keys(k.angles)) k.angles[s] = 0;
				k.angles.head = 90;
				k.angles.spine_lower = 90;
				k.angles.spine_upper = 90;
			}
		}),
		/the head is more than 5 px below the floor/,
	);
});

test('a pose file over the byte budget fails', () => {
	const m = pose();
	const text = JSON.stringify(m, null, ' '.repeat(10)).padEnd(POSE_FILE_MAX_BYTES + 1, ' ');
	fires(poseFileProblems('squat.json', text), /over the 10000 byte budget/);
	assert.deepEqual(poseFileProblems('squat.json', text.slice(0, POSE_FILE_MAX_BYTES)), []);
});

test('a good how-to file has no problems', () => {
	assert.deepEqual(howtoProblems(() => {}), []);
	assert.deepEqual(howtoProblems((h) => (h.reviewed = { by: 'A physiotherapist', on: '2027-01-15' })), []);
});

test('a how-to file must hold exactly the documented fields', () => {
	fires(howtoProblems((h) => delete h.easier), /missing field `easier`/);
	fires(howtoProblems((h) => (h.tip = 'x')), /unknown field `tip`/);
	fires(howtoProblems(() => {}, 'lunge.json'), /`id` is not the file name/);
});

test('names, steps and the text fields are not empty', () => {
	fires(howtoProblems((h) => (h.names = [])), /`names` is not a non-empty array/);
	fires(howtoProblems((h) => (h.names = ['Squat', ' '])), /`names` holds an entry/);
	fires(howtoProblems((h) => (h.steps = [])), /`steps` is not a non-empty array/);
	fires(howtoProblems((h) => (h.steps = 'Go down.')), /`steps` is not a non-empty array/);
	fires(howtoProblems((h) => (h.steps = ['Go down.', 3])), /`steps` holds an entry/);
	for (const key of ['title', 'figure_label', 'setup', 'feel', 'avoid', 'easier', 'sides', 'demo']) {
		fires(howtoProblems((h) => (h[key] = '  ')), new RegExp(`\`${key}\` is empty`));
	}
});

test('`reviewed` is null or names who checked and the day', () => {
	const bad = [
		{},
		{ by: 'A physiotherapist' },
		{ by: '', on: '2027-01-15' },
		{ by: 'A physiotherapist', on: '15/01/2027' },
		{ by: 'A physiotherapist', on: '2027-13-45' },
		{ by: 'A physiotherapist', on: '2027-01-15', note: 'x' },
		'yes',
		true,
	];
	for (const value of bad) fires(howtoProblems((h) => (h.reviewed = value)), /`reviewed`/);
});

test('a good folder has no problems, and an empty one passes', () => {
	assert.deepEqual(exerciseDemoProblems(folder({ 'squat.json': pose() }, { 'squat.json': howto() })), []);
	assert.deepEqual(exerciseDemoProblems(folder({}, {})), []);
	const two = folder(
		{ 'squat.json': pose() },
		{
			'squat.json': howto(),
			'slow-squat.json': { ...howto(), id: 'slow-squat', names: ['Slow squats'] },
		},
	);
	assert.deepEqual(exerciseDemoProblems(two), []);
});

test('problems name the file', () => {
	const dirs = folder({ 'squat.json': { ...pose(), view: 'top' } }, { 'squat.json': { ...howto(), title: '' } });
	const problems = exerciseDemoProblems(dirs);
	fires(problems, /movements\/squat\.json: `view`/);
	fires(problems, /howto\/en\/squat\.json: `title` is empty/);
});

test('a how-to file must name a pose file that exists, unless told otherwise', () => {
	const dirs = folder({}, { 'squat.json': howto() });
	fires(exerciseDemoProblems(dirs), /howto\/en\/squat\.json: `demo` names `squat`, and .*movements\/squat\.json does not exist/);
	assert.deepEqual(exerciseDemoProblems({ ...dirs, allowMissingDemos: true }), []);
});

test('a pose file no how-to uses is a problem', () => {
	const dirs = folder(
		{ 'squat.json': pose(), 'lunge.json': { ...pose(), id: 'lunge' } },
		{ 'squat.json': howto() },
	);
	const problems = exerciseDemoProblems(dirs);
	assert.equal(problems.length, 1);
	fires(problems, /movements\/lunge\.json: no how-to file uses this pose file/);
});

test('two how-to files cannot list names that fold to the same key', () => {
	const dirs = folder(
		{ 'squat.json': pose() },
		{
			'squat.json': { ...howto(), names: ['Squats', 'Squat'] },
			'slow-squat.json': { ...howto(), id: 'slow-squat', names: ['Slow squats', '  SQUAT  '] },
		},
	);
	const problems = exerciseDemoProblems(dirs);
	assert.equal(problems.length, 1);
	fires(problems, /howto\/en\/squat\.json: the name "Squat" folds to "squat", which .*howto\/en\/slow-squat\.json also lists/);
});

test('the folder and the phone bundle have a byte budget', () => {
	assert.equal(FOLDER_MAX_BYTES, 1_000_000);
	assert.equal(BUNDLE_MAX_BYTES, 1_000_000);
	/** @type {Record<string, unknown>} */
	const howtos = {};
	const filler = 'x'.repeat(100_000);
	for (let i = 0; i < 11; i++) {
		howtos[i === 0 ? 'squat.json' : `squat-${i}.json`] = {
			...howto(),
			id: i === 0 ? 'squat' : `squat-${i}`,
			names: [`Squat ${i}`],
			setup: filler,
		};
	}
	const problems = exerciseDemoProblems(folder({ 'squat.json': pose() }, howtos));
	assert.equal(problems.length, 1);
	fires(problems, /hold \d+ bytes, over the 1000000 byte budget/);
});

test('the command prints one ::error:: line per problem and exits 1; the tree itself is judged by CI', () => {
	const run = spawnSync(process.execPath, ['scripts/check_exercise_demos.mjs', '--allow-missing-demos'], {
		cwd: REPO_ROOT,
		encoding: 'utf8',
	});
	const lines = run.stderr.split('\n').filter((line) => line !== '');
	assert.ok(lines.every((line) => line.startsWith('::error::')), run.stderr);
	assert.equal(run.status, lines.length > 0 ? 1 : 0);
});
