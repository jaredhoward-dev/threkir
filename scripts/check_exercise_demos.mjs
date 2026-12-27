#!/usr/bin/env node
// Checks the exercise demonstration files (docs/features/exercise_demos.md):
// every pose file under apps/web/src/lib/exercise_demos/movements, every
// how-to file under howto/en, and the size budget of the folder and of the
// bundle the phone apps ship.
//
//   node scripts/check_exercise_demos.mjs
//   node scripts/check_exercise_demos.mjs --allow-missing-demos
//
// `--allow-missing-demos` accepts a how-to file whose pose file is not there
// yet. It is for a local run while drawings are being written; CI runs
// without it.

import { registerHooks } from 'node:module';
import { join } from 'node:path';
import { pathToFileURL } from 'node:url';

import {
	DEMO_HEAD_RADIUS,
	DEMO_SEGMENTS,
	DEMO_VIEW_HEIGHT,
	DEMO_VIEW_WIDTH,
	demoDrawing,
	demoPoseAt,
} from '../apps/web/src/lib/exercise_demos/pose.ts';
import { HOWTO_DIR, MOVEMENTS_DIR, REPO_ROOT, readJsonFiles, renderBundle } from './gen_exercise_demos.mjs';

// gym_prs.ts imports its fold table without a file extension, which the web
// bundler resolves and Node does not. Resolving that one form here lets the
// checker fold names with the app's own function, not a copy of it.
registerHooks({
	resolve(specifier, context, nextResolve) {
		try {
			return nextResolve(specifier, context);
		} catch (error) {
			if (specifier.startsWith('.') && context.parentURL?.endsWith('.ts')) {
				return nextResolve(`${specifier}.ts`, context);
			}
			throw error;
		}
	},
});
const { normaliseExerciseName } = await import('../apps/web/src/lib/gym/gym_prs.ts');

export const POSE_FILE_MAX_BYTES = 10_000;
export const FOLDER_MAX_BYTES = 1_000_000;
export const BUNDLE_MAX_BYTES = 1_000_000;
export const LOOP_SAMPLES = 16;
export const FLOOR_SLACK = 5;
export const LOOP_CLOSE_TOLERANCE = 0.01;

const EASES = ['linear', 'inout', 'in', 'out'];

const POSE_FIELDS = [
	'id',
	'view',
	'duration_ms',
	'still_at',
	'floor_y',
	'shoulder_half',
	'hip_half',
	'props',
	'accent',
	'keyframes',
];
const HOWTO_FIELDS = [
	'id',
	'demo',
	'names',
	'title',
	'figure_label',
	'setup',
	'steps',
	'feel',
	'avoid',
	'easier',
	'sides',
	'reviewed',
];
const HOWTO_TEXT_FIELDS = ['title', 'figure_label', 'setup', 'feel', 'avoid', 'easier', 'sides'];

/** @typedef {import('../apps/web/src/lib/exercise_demos/pose.ts').DemoMovement} DemoMovement */

/** @param {unknown} v @returns {v is Record<string, unknown>} */
const isObject = (v) => typeof v === 'object' && v !== null && !Array.isArray(v);
/** @param {unknown} v @returns {v is number} */
const isNumber = (v) => typeof v === 'number' && Number.isFinite(v);
/** @param {unknown} v @returns {v is [number, number]} */
const isPoint = (v) => Array.isArray(v) && v.length === 2 && v.every(isNumber);
/** @param {unknown} v @returns {v is string} */
const isText = (v) => typeof v === 'string' && v.trim() !== '';

/**
 * @param {Record<string, unknown>} value
 * @param {string[]} required
 * @param {string[]} [optional]
 * @returns {string[]}
 */
function fieldProblems(value, required, optional = []) {
	const out = [];
	for (const key of required) if (!(key in value)) out.push(`missing field \`${key}\``);
	for (const key of Object.keys(value)) {
		if (!required.includes(key) && !optional.includes(key)) out.push(`unknown field \`${key}\``);
	}
	return out;
}

/**
 * @param {string} text
 * @returns {{ value?: Record<string, unknown>, problems: string[] }}
 */
function parseObject(text) {
	try {
		const value = JSON.parse(text);
		return isObject(value) ? { value, problems: [] } : { problems: ['is not a JSON object'] };
	} catch (error) {
		return { problems: [`is not valid JSON: ${error instanceof Error ? error.message : error}`] };
	}
}

/**
 * @param {unknown} prop
 * @returns {boolean}
 */
function isProp(prop) {
	if (!isObject(prop)) return false;
	if (prop.type === 'line') {
		return fieldProblems(prop, ['type', 'from', 'to']).length === 0 && isPoint(prop.from) && isPoint(prop.to);
	}
	if (prop.type === 'rect') {
		return (
			fieldProblems(prop, ['type', 'x', 'y', 'w', 'h']).length === 0 &&
			[prop.x, prop.y, prop.w, prop.h].every(isNumber)
		);
	}
	return false;
}

/**
 * @param {unknown} frame
 * @param {number} index
 * @returns {string[]}
 */
function keyframeProblems(frame, index) {
	const where = `keyframe ${index}`;
	if (!isObject(frame)) return [`${where} is not an object`];
	const out = fieldProblems(frame, ['at', 'root', 'angles'], ['ease']).map((p) => `${where}: ${p}`);
	if ('at' in frame && !isNumber(frame.at)) out.push(`${where}: \`at\` is not a finite number`);
	if ('ease' in frame && !EASES.includes(/** @type {string} */ (frame.ease))) {
		out.push(`${where}: \`ease\` is ${JSON.stringify(frame.ease)}, not one of ${EASES.map((e) => `"${e}"`).join(', ')}`);
	}
	if ('root' in frame && !isPoint(frame.root)) out.push(`${where}: \`root\` is not [x, y]`);
	if ('angles' in frame) {
		if (!isObject(frame.angles)) {
			out.push(`${where}: \`angles\` is not an object`);
		} else {
			for (const s of DEMO_SEGMENTS) {
				if (!(s in frame.angles)) out.push(`${where}: no angle for \`${s}\``);
				else if (!isNumber(frame.angles[s])) out.push(`${where}: the angle for \`${s}\` is not a finite number`);
			}
			for (const key of Object.keys(frame.angles)) {
				if (!DEMO_SEGMENTS.some((s) => s === key)) out.push(`${where}: \`${key}\` is not a segment`);
			}
		}
	}
	return out;
}

/**
 * @param {DemoMovement} movement
 * @returns {string[]}
 */
function loopProblems(movement) {
	const out = [];
	const frames = movement.keyframes;
	const first = frames[0];
	const last = frames[frames.length - 1];
	if (first.at !== 0) out.push('the first keyframe is not at 0');
	if (last.at !== 1) out.push('the last keyframe is not at 1');
	for (let i = 1; i < frames.length; i++) {
		if (!(frames[i].at > frames[i - 1].at)) out.push(`keyframe ${i}: \`at\` does not rise above keyframe ${i - 1}`);
	}
	const apart = (/** @type {number} */ a, /** @type {number} */ b) => Math.abs(a - b) > LOOP_CLOSE_TOLERANCE;
	if (apart(first.root[0], last.root[0]) || apart(first.root[1], last.root[1])) {
		out.push('the last keyframe does not repeat the first: `root` differs');
	}
	for (const s of DEMO_SEGMENTS) {
		if (apart(first.angles[s], last.angles[s])) out.push(`the last keyframe does not repeat the first: \`${s}\` differs`);
	}
	return out;
}

/**
 * @param {DemoMovement} movement
 * @returns {string[]}
 */
function boundsProblems(movement) {
	const positions = new Map();
	movement.keyframes.forEach((k, i) => positions.set(k.at, `keyframe ${i}`));
	for (let i = 0; i < LOOP_SAMPLES; i++) {
		const t = i / LOOP_SAMPLES;
		if (!positions.has(t)) positions.set(t, `loop position ${t}`);
	}
	const floor = movement.floor_y === null ? null : movement.floor_y + FLOOR_SLACK;
	const out = new Set();
	for (const [t, where] of positions) {
		const drawing = demoDrawing(movement, demoPoseAt(movement, t));
		for (const stroke of [...drawing.behind, ...drawing.body]) {
			for (const [x, y] of [stroke.from, stroke.to]) {
				if (x < 0 || x > DEMO_VIEW_WIDTH || y < 0 || y > DEMO_VIEW_HEIGHT) {
					out.add(`${where}: \`${stroke.segment}\` leaves the ${DEMO_VIEW_WIDTH} x ${DEMO_VIEW_HEIGHT} box`);
				}
				if (floor !== null && y > floor) {
					out.add(`${where}: \`${stroke.segment}\` is more than ${FLOOR_SLACK} px below the floor`);
				}
			}
		}
		const [hx, hy] = drawing.head.centre;
		if (
			hx - DEMO_HEAD_RADIUS < 0 ||
			hx + DEMO_HEAD_RADIUS > DEMO_VIEW_WIDTH ||
			hy - DEMO_HEAD_RADIUS < 0 ||
			hy + DEMO_HEAD_RADIUS > DEMO_VIEW_HEIGHT
		) {
			out.add(`${where}: the head leaves the ${DEMO_VIEW_WIDTH} x ${DEMO_VIEW_HEIGHT} box`);
		}
		if (floor !== null && hy + DEMO_HEAD_RADIUS > floor) {
			out.add(`${where}: the head is more than ${FLOOR_SLACK} px below the floor`);
		}
	}
	return [...out];
}

/**
 * @param {string} name the file's name, `<id>.json`
 * @param {string} text
 * @returns {string[]}
 */
export function poseFileProblems(name, text) {
	const out = [];
	const bytes = Buffer.byteLength(text);
	if (bytes > POSE_FILE_MAX_BYTES) out.push(`is ${bytes} bytes, over the ${POSE_FILE_MAX_BYTES} byte budget`);
	const parsed = parseObject(text);
	if (!parsed.value) return [...out, ...parsed.problems];
	const m = parsed.value;
	const shape = fieldProblems(m, POSE_FIELDS);
	if ('id' in m && m.id !== name.slice(0, -'.json'.length)) shape.push('`id` is not the file name');
	if ('view' in m && m.view !== 'side' && m.view !== 'front') shape.push('`view` is neither "side" nor "front"');
	if ('duration_ms' in m && !isNumber(m.duration_ms)) shape.push('`duration_ms` is not a finite number');
	if ('still_at' in m && !isNumber(m.still_at)) shape.push('`still_at` is not a finite number');
	if ('floor_y' in m && m.floor_y !== null && !isNumber(m.floor_y)) shape.push('`floor_y` is neither a number nor null');
	for (const key of ['shoulder_half', 'hip_half']) {
		const v = m[key];
		if (key in m && !(isNumber(v) && v >= 0)) shape.push(`\`${key}\` is not a number of 0 or more`);
	}
	if ('props' in m) {
		if (!Array.isArray(m.props)) shape.push('`props` is not an array');
		else m.props.forEach((p, i) => isProp(p) || shape.push(`prop ${i} is neither a line (from, to) nor a rect (x, y, w, h)`));
	}
	if ('accent' in m) {
		if (!Array.isArray(m.accent)) shape.push('`accent` is not an array');
		else {
			for (const a of m.accent) {
				if (!DEMO_SEGMENTS.some((s) => s === a)) shape.push(`\`accent\` names \`${a}\`, which is not a segment`);
			}
		}
	}
	if ('keyframes' in m) {
		if (!Array.isArray(m.keyframes) || m.keyframes.length < 2) shape.push('`keyframes` is not an array of two or more');
		else m.keyframes.forEach((k, i) => shape.push(...keyframeProblems(k, i)));
	}
	if (shape.length > 0) return [...out, ...shape];

	const movement = /** @type {DemoMovement} */ (/** @type {unknown} */ (m));
	if (movement.duration_ms < 1000 || movement.duration_ms > 10000) out.push('`duration_ms` is outside 1000 to 10000');
	if (movement.still_at < 0 || movement.still_at > 1) out.push('`still_at` is outside 0 to 1');
	const loop = loopProblems(movement);
	out.push(...loop);
	if (loop.every((p) => !p.includes('`at`') && !p.includes('keyframe is not at'))) out.push(...boundsProblems(movement));
	return out;
}

/**
 * @param {string} name the file's name, `<id>.json`
 * @param {string} text
 * @returns {{ problems: string[], demo: string | null, names: string[] }}
 */
export function howtoFileProblems(name, text) {
	const parsed = parseObject(text);
	if (!parsed.value) return { problems: parsed.problems, demo: null, names: [] };
	const h = parsed.value;
	const out = fieldProblems(h, HOWTO_FIELDS);
	if ('id' in h && h.id !== name.slice(0, -'.json'.length)) out.push('`id` is not the file name');
	if ('demo' in h && !isText(h.demo)) out.push('`demo` is empty');
	for (const key of HOWTO_TEXT_FIELDS) if (key in h && !isText(h[key])) out.push(`\`${key}\` is empty`);
	for (const key of ['names', 'steps']) {
		const v = h[key];
		if (!(key in h)) continue;
		if (!Array.isArray(v) || v.length === 0) out.push(`\`${key}\` is not a non-empty array`);
		else if (!v.every(isText)) out.push(`\`${key}\` holds an entry that is not non-empty text`);
	}
	if ('reviewed' in h && h.reviewed !== null) {
		const r = h.reviewed;
		const ok =
			isObject(r) &&
			fieldProblems(r, ['by', 'on']).length === 0 &&
			isText(r.by) &&
			typeof r.on === 'string' &&
			/^\d{4}-\d{2}-\d{2}$/.test(r.on) &&
			!Number.isNaN(Date.parse(r.on));
		if (!ok) out.push('`reviewed` is neither null nor { by, on: "YYYY-MM-DD" }');
	}
	return {
		problems: out,
		demo: typeof h.demo === 'string' ? h.demo : null,
		names: Array.isArray(h.names) ? h.names.filter((n) => typeof n === 'string') : [],
	};
}

/**
 * Every problem in the two folders, one line each, prefixed with the file.
 *
 * @param {{ movementsDir?: string, howtoDir?: string, allowMissingDemos?: boolean }} [options]
 * @returns {string[]}
 */
export function exerciseDemoProblems({
	movementsDir = MOVEMENTS_DIR,
	howtoDir = HOWTO_DIR,
	allowMissingDemos = false,
} = {}) {
	const out = [];
	const poses = readJsonFiles(movementsDir);
	const howtos = readJsonFiles(howtoDir);
	const label = (/** @type {string} */ path) => (path.startsWith(REPO_ROOT) ? path.slice(REPO_ROOT.length + 1) : path);

	for (const file of poses) {
		for (const problem of poseFileProblems(file.name, file.text)) out.push(`${label(file.path)}: ${problem}`);
	}

	const poseIds = new Set(poses.map((f) => f.name.slice(0, -'.json'.length)));
	const used = new Set();
	/** @type {Map<string, string>} */
	const folded = new Map();
	for (const file of howtos) {
		const { problems, demo, names } = howtoFileProblems(file.name, file.text);
		for (const problem of problems) out.push(`${label(file.path)}: ${problem}`);
		if (demo !== null) {
			used.add(demo);
			if (!poseIds.has(demo) && !allowMissingDemos) {
				out.push(`${label(file.path)}: \`demo\` names \`${demo}\`, and ${label(join(movementsDir, `${demo}.json`))} does not exist`);
			}
		}
		for (const name of names) {
			const key = normaliseExerciseName(name);
			if (key === '') continue;
			const holder = folded.get(key);
			if (holder !== undefined && holder !== file.path) {
				out.push(`${label(file.path)}: the name "${name}" folds to "${key}", which ${label(holder)} also lists`);
			} else {
				folded.set(key, file.path);
			}
		}
	}
	for (const file of poses) {
		if (!used.has(file.name.slice(0, -'.json'.length))) out.push(`${label(file.path)}: no how-to file uses this pose file`);
	}

	const folderBytes = [...poses, ...howtos].reduce((sum, f) => sum + Buffer.byteLength(f.text), 0);
	if (folderBytes > FOLDER_MAX_BYTES) {
		out.push(`${label(movementsDir)} and ${label(howtoDir)} hold ${folderBytes} bytes, over the ${FOLDER_MAX_BYTES} byte budget`);
	}
	if (out.length === 0) {
		const bundleBytes = Buffer.byteLength(renderBundle(movementsDir, howtoDir));
		if (bundleBytes > BUNDLE_MAX_BYTES) {
			out.push(`the phone bundle would be ${bundleBytes} bytes, over the ${BUNDLE_MAX_BYTES} byte budget`);
		}
	}
	return out;
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
	const problems = exerciseDemoProblems({ allowMissingDemos: process.argv.includes('--allow-missing-demos') });
	for (const problem of problems) console.error(`::error::${problem}`);
	if (problems.length > 0) process.exit(1);
}
