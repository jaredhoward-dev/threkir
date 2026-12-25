/**
 * The exercise demonstration figure: one skeleton, posed by keyframes of
 * absolute segment angles, and the strokes a renderer draws for a pose
 * (docs/features/exercise_demos.md).
 *
 * Pure module with erasable syntax only, so the preview and checker scripts
 * import this file directly under Node. The Dart half is
 * `apps/mobile_android/lib/exercise_demo_pose.dart`; both are pinned by
 * `fixtures/exercise_demo_cases.json`.
 *
 * Angles are degrees in view-box space: 0 points right (+x), 90 points down
 * (+y). They are interpolated as plain numbers, never wrapped, so a file keeps
 * each segment's angle continuous across its keyframes.
 */

export const DEMO_VIEW_WIDTH = 320;
export const DEMO_VIEW_HEIGHT = 200;
export const DEMO_HEAD_RADIUS = 9;

export const DEMO_SEGMENTS = [
	'spine_lower',
	'spine_upper',
	'head',
	'upper_arm_l',
	'forearm_l',
	'upper_arm_r',
	'forearm_r',
	'thigh_l',
	'shin_l',
	'foot_l',
	'thigh_r',
	'shin_r',
	'foot_r',
] as const;

export type DemoSegment = (typeof DEMO_SEGMENTS)[number];

export const DEMO_SEGMENT_LENGTHS: Record<DemoSegment, number> = {
	spine_lower: 24,
	spine_upper: 24,
	head: 15,
	upper_arm_l: 26,
	forearm_l: 24,
	upper_arm_r: 26,
	forearm_r: 24,
	thigh_l: 36,
	shin_l: 34,
	foot_l: 11,
	thigh_r: 36,
	shin_r: 34,
	foot_r: 11,
};

export type DemoPoint = [number, number];

export type DemoEase = 'linear' | 'inout' | 'in' | 'out';

export interface DemoKeyframe {
	/** Position in the loop, 0 to 1. The first is 0 and the last is 1. */
	at: number;
	/** How the figure arrives at this keyframe. Default `inout`. */
	ease?: DemoEase;
	/** The pelvis. */
	root: DemoPoint;
	angles: Record<DemoSegment, number>;
}

export type DemoProp =
	| { type: 'line'; from: DemoPoint; to: DemoPoint }
	| { type: 'rect'; x: number; y: number; w: number; h: number };

export interface DemoMovement {
	id: string;
	/** `side`: the `_l` limbs are the far side, drawn muted behind the body. `front`: both sides drawn alike. */
	view: 'side' | 'front';
	duration_ms: number;
	/** The loop position shown when motion is reduced. */
	still_at: number;
	/** The floor line's y, or null for none. */
	floor_y: number | null;
	/** Half the shoulder and hip widths; 0 in a side view. `_l` joints sit at -x, `_r` at +x. */
	shoulder_half: number;
	hip_half: number;
	props: DemoProp[];
	/** Segments drawn in the accent colour: the part that is working. */
	accent: DemoSegment[];
	keyframes: DemoKeyframe[];
}

export interface DemoPose {
	root: DemoPoint;
	angles: Record<DemoSegment, number>;
}

export type DemoTone = 'ink' | 'muted' | 'accent';

export interface DemoStroke {
	segment: DemoSegment | 'floor' | 'prop';
	from: DemoPoint;
	to: DemoPoint;
	tone: DemoTone;
	width: number;
}

export interface DemoRect {
	x: number;
	y: number;
	w: number;
	h: number;
}

export interface DemoDrawing {
	/** Floor and props, drawn first, all muted. */
	backdrop: DemoStroke[];
	backdropRects: DemoRect[];
	/** The far-side limbs of a side view; empty in a front view. */
	behind: DemoStroke[];
	/** Spine, then the remaining limbs, in paint order. */
	body: DemoStroke[];
	/** Drawn last: a circle filled with the surface colour and stroked in ink. */
	head: { centre: DemoPoint; radius: number; width: number };
}

export const DEMO_LIMB_WIDTH = 7;
export const DEMO_SPINE_WIDTH = 8;
export const DEMO_BACKDROP_WIDTH = 3;
export const DEMO_HEAD_STROKE_WIDTH = 3;
export const DEMO_FLOOR_INSET = 16;

/**
 * Progress along a span for `u` from 0 to 1. `in` and `out` are the two halves
 * of `inout`: `in` ends and `out` starts at 1.5 times the span's mean speed,
 * with no acceleration there. Any other value is `inout`.
 */
export function demoEased(u: number, ease: string | undefined): number {
	if (ease === 'linear') return u;
	if (ease === 'in') return (u * u * (3 - u)) / 2;
	if (ease === 'out') return (u * (3 - u * u)) / 2;
	return u * u * (3 - 2 * u);
}

function lerp(a: number, b: number, u: number): number {
	return a + (b - a) * u;
}

/** The pose at loop position `t`. `t` outside 0 to 1 wraps, so a caller can pass elapsed / duration. */
export function demoPoseAt(movement: DemoMovement, t: number): DemoPose {
	const frames = movement.keyframes;
	const wrapped = t - Math.floor(t);
	let next = frames.findIndex((k) => k.at > wrapped);
	if (next <= 0) next = frames.length - 1;
	const a = frames[next - 1];
	const b = frames[next];
	const span = b.at - a.at;
	const u = demoEased(span > 0 ? (wrapped - a.at) / span : 0, b.ease);
	const angles = {} as Record<DemoSegment, number>;
	for (const s of DEMO_SEGMENTS) angles[s] = lerp(a.angles[s], b.angles[s], u);
	return { root: [lerp(a.root[0], b.root[0], u), lerp(a.root[1], b.root[1], u)], angles };
}

function end(from: DemoPoint, segment: DemoSegment, angles: Record<DemoSegment, number>): DemoPoint {
	const rad = (angles[segment] * Math.PI) / 180;
	const len = DEMO_SEGMENT_LENGTHS[segment];
	return [from[0] + Math.cos(rad) * len, from[1] + Math.sin(rad) * len];
}

/** What to draw for one pose, in paint order. Coordinates are in the 320 x 200 view box. */
export function demoDrawing(movement: DemoMovement, pose: DemoPose): DemoDrawing {
	const { root, angles } = pose;
	const side = movement.view === 'side';
	const accent = new Set<DemoSegment>(movement.accent);
	const tone = (s: DemoSegment, far: boolean): DemoTone => (accent.has(s) ? 'accent' : far ? 'muted' : 'ink');

	const backdrop: DemoStroke[] = [];
	const backdropRects: DemoRect[] = [];
	if (movement.floor_y !== null) {
		backdrop.push({
			segment: 'floor',
			from: [DEMO_FLOOR_INSET, movement.floor_y],
			to: [DEMO_VIEW_WIDTH - DEMO_FLOOR_INSET, movement.floor_y],
			tone: 'muted',
			width: DEMO_BACKDROP_WIDTH,
		});
	}
	for (const p of movement.props) {
		if (p.type === 'line') {
			backdrop.push({ segment: 'prop', from: p.from, to: p.to, tone: 'muted', width: DEMO_BACKDROP_WIDTH });
		} else {
			backdropRects.push({ x: p.x, y: p.y, w: p.w, h: p.h });
		}
	}

	const mid = end(root, 'spine_lower', angles);
	const neck = end(mid, 'spine_upper', angles);
	const headCentre = end(neck, 'head', angles);

	const chain = (from: DemoPoint, segments: DemoSegment[], far: boolean): DemoStroke[] => {
		const out: DemoStroke[] = [];
		let at = from;
		for (const s of segments) {
			const to = end(at, s, angles);
			out.push({ segment: s, from: at, to, tone: tone(s, far), width: DEMO_LIMB_WIDTH });
			at = to;
		}
		return out;
	};

	const hipL: DemoPoint = [root[0] - movement.hip_half, root[1]];
	const hipR: DemoPoint = [root[0] + movement.hip_half, root[1]];
	const shoulderL: DemoPoint = [neck[0] - movement.shoulder_half, neck[1]];
	const shoulderR: DemoPoint = [neck[0] + movement.shoulder_half, neck[1]];

	const legL = chain(hipL, ['thigh_l', 'shin_l', 'foot_l'], side);
	const armL = chain(shoulderL, ['upper_arm_l', 'forearm_l'], side);
	const legR = chain(hipR, ['thigh_r', 'shin_r', 'foot_r'], false);
	const armR = chain(shoulderR, ['upper_arm_r', 'forearm_r'], false);
	const spine: DemoStroke[] = [
		{ segment: 'spine_lower', from: root, to: mid, tone: tone('spine_lower', false), width: DEMO_SPINE_WIDTH },
		{ segment: 'spine_upper', from: mid, to: neck, tone: tone('spine_upper', false), width: DEMO_SPINE_WIDTH },
	];

	return {
		backdrop,
		backdropRects,
		behind: side ? [...legL, ...armL] : [],
		body: side ? [...spine, ...legR, ...armR] : [...legL, ...legR, ...spine, ...armL, ...armR],
		head: { centre: headCentre, radius: DEMO_HEAD_RADIUS, width: DEMO_HEAD_STROKE_WIDTH },
	};
}
