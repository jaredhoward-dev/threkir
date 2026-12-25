#!/usr/bin/env node
// Writes fixtures/exercise_demo_cases.json: the poses and drawings pose.ts
// computes for four small made-up movements and the value of each ease along a
// span (an unknown and an absent `ease` included), which the Dart half
// (apps/mobile_android/lib/exercise_demo_pose.dart) must reproduce to 1e-6.
// The numbers are the module's own and are not rounded.
//
//   node scripts/exercise_demos/gen_cases.mjs

import { writeFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';

import { demoDrawing, demoEased, demoPoseAt } from '../../apps/web/src/lib/exercise_demos/pose.ts';

/** @typedef {import('../../apps/web/src/lib/exercise_demos/pose.ts').DemoMovement} DemoMovement */
/** @typedef {import('../../apps/web/src/lib/exercise_demos/pose.ts').DemoKeyframe['angles']} DemoAngles */

export const CASES_PATH = join(dirname(fileURLToPath(import.meta.url)), '..', '..', 'fixtures', 'exercise_demo_cases.json');

/** @type {DemoAngles} */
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

/** @type {DemoMovement} */
const SIDE_SQUAT = {
	id: 'case-side-squat',
	view: 'side',
	duration_ms: 4000,
	still_at: 0.5,
	floor_y: 180,
	shoulder_half: 0,
	hip_half: 0,
	props: [
		{ type: 'line', from: [230, 40], to: [230, 180] },
		{ type: 'rect', x: 60, y: 150, w: 40, h: 30 },
	],
	accent: ['thigh_r', 'thigh_l'],
	keyframes: [
		{ at: 0, root: [150, 110], angles: STANDING },
		{
			at: 0.5,
			ease: 'inout',
			root: [132, 141],
			angles: {
				...STANDING,
				spine_lower: -62,
				spine_upper: -58,
				head: -70,
				upper_arm_l: 10,
				forearm_l: -5,
				upper_arm_r: 14,
				forearm_r: 2,
				thigh_l: 8,
				shin_l: 112,
				thigh_r: 12,
				shin_r: 110,
			},
		},
		{ at: 1, root: [150, 110], angles: STANDING },
	],
};

/** @type {DemoMovement} */
const FRONT_REACH = {
	id: 'case-front-reach',
	view: 'front',
	duration_ms: 3000,
	still_at: 0.4,
	floor_y: null,
	shoulder_half: 14,
	hip_half: 9,
	props: [],
	accent: ['upper_arm_r', 'forearm_r'],
	keyframes: [
		{ at: 0, root: [160, 105], angles: { ...STANDING, foot_l: 180 } },
		{
			at: 0.4,
			root: [164, 103],
			angles: {
				...STANDING,
				spine_upper: -84,
				upper_arm_l: 150,
				forearm_l: 165,
				upper_arm_r: -60,
				forearm_r: -75,
				thigh_l: 104,
				shin_l: 98,
				foot_l: 180,
			},
		},
		{ at: 1, root: [160, 105], angles: { ...STANDING, foot_l: 180 } },
	],
};

/** @type {DemoMovement} */
const LINEAR_SWING = {
	id: 'case-linear-swing',
	view: 'side',
	duration_ms: 2000,
	still_at: 0.25,
	floor_y: 182,
	shoulder_half: 0,
	hip_half: 0,
	props: [],
	accent: [],
	keyframes: [
		{ at: 0, root: [150, 110], angles: STANDING },
		{ at: 0.25, ease: 'linear', root: [150, 110], angles: { ...STANDING, thigh_r: 40, shin_r: 55, foot_r: -35 } },
		{ at: 0.75, ease: 'linear', root: [151, 110], angles: { ...STANDING, thigh_r: 130, shin_r: 150, foot_r: 60 } },
		{ at: 1, ease: 'linear', root: [150, 110], angles: STANDING },
	],
};

/** @type {DemoMovement} */
const EASED_REACH = {
	id: 'case-eased-reach',
	view: 'side',
	duration_ms: 3000,
	still_at: 0.5,
	floor_y: 182,
	shoulder_half: 0,
	hip_half: 0,
	props: [],
	accent: ['upper_arm_r'],
	keyframes: [
		{ at: 0, root: [150, 110], angles: STANDING },
		{ at: 0.3, ease: 'in', root: [147, 113], angles: { ...STANDING, upper_arm_r: 30, forearm_r: 20, spine_upper: -84 } },
		{ at: 0.5, ease: 'linear', root: [145, 115], angles: { ...STANDING, upper_arm_r: -10, forearm_r: -27, spine_upper: -80 } },
		{ at: 0.8, ease: 'out', root: [142, 118], angles: { ...STANDING, upper_arm_r: -70, forearm_r: -97, spine_upper: -74 } },
		{ at: 1, root: [150, 110], angles: STANDING },
	],
};

/** @type {[string, DemoMovement, number][]} */
const PLAN = [
	['side view at the first keyframe', SIDE_SQUAT, 0],
	['side view at a middle keyframe', SIDE_SQUAT, 0.5],
	['side view between keyframes, eased in and out', SIDE_SQUAT, 0.2],
	['side view on the way back', SIDE_SQUAT, 0.875],
	['side view past the end wraps', SIDE_SQUAT, 1.2],
	['side view before the start wraps', SIDE_SQUAT, -0.25],
	['front view at a keyframe', FRONT_REACH, 0.4],
	['front view between keyframes', FRONT_REACH, 0.7],
	['front view at exactly 1 wraps to the start', FRONT_REACH, 1],
	['linear ease between keyframes', LINEAR_SWING, 0.1],
	['linear ease across the long span', LINEAR_SWING, 0.6],
	['linear ease past the end wraps', LINEAR_SWING, 2.9],
	['ease in just after the start', EASED_REACH, 0.03],
	['ease in half way', EASED_REACH, 0.15],
	['ease in just before it arrives', EASED_REACH, 0.27],
	['ease in at the keyframe it arrives at', EASED_REACH, 0.3],
	['linear between an ease in and an ease out', EASED_REACH, 0.4],
	['ease out at the keyframe it leaves', EASED_REACH, 0.5],
	['ease out just after it leaves', EASED_REACH, 0.53],
	['ease out half way', EASED_REACH, 0.65],
	['ease out just before it arrives', EASED_REACH, 0.77],
	['ease out at the keyframe it arrives at', EASED_REACH, 0.8],
	['ease in past the end wraps', EASED_REACH, 1.15],
	['ease out before the start wraps', EASED_REACH, -0.35],
];

const EASE_VALUES = ['linear', 'inout', 'in', 'out', 'bounce', null];
const EASE_POSITIONS = [0, 0.1, 0.25, 0.5, 0.75, 0.9, 1];

export function exerciseDemoCases() {
	return {
		cases: PLAN.map(([name, movement, t]) => {
			const pose = demoPoseAt(movement, t);
			return { name, movement, t, pose, drawing: demoDrawing(movement, pose) };
		}),
		eases: EASE_VALUES.flatMap((ease) =>
			EASE_POSITIONS.map((u) => ({ ease, u, value: demoEased(u, ease ?? undefined) })),
		),
	};
}

export function renderExerciseDemoCases() {
	return `${JSON.stringify(exerciseDemoCases(), null, '\t')}\n`;
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
	writeFileSync(CASES_PATH, renderExerciseDemoCases());
}
