import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

import {
	DEMO_BACKDROP_WIDTH,
	DEMO_FLOOR_INSET,
	DEMO_HEAD_RADIUS,
	DEMO_SEGMENTS,
	DEMO_SEGMENT_LENGTHS,
	DEMO_VIEW_WIDTH,
	demoDrawing,
	demoEased,
	demoPoseAt,
	type DemoDrawing,
	type DemoKeyframe,
	type DemoMovement,
	type DemoPose,
	type DemoStroke,
} from './pose';

const STANDING: DemoKeyframe['angles'] = {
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

const BENT: DemoKeyframe['angles'] = { ...STANDING, spine_upper: -50, thigh_r: 10, shin_r: 110, upper_arm_l: 30 };

function movement(over: Partial<DemoMovement> = {}): DemoMovement {
	return {
		id: 'test',
		view: 'side',
		duration_ms: 4000,
		still_at: 0.5,
		floor_y: 180,
		shoulder_half: 0,
		hip_half: 0,
		props: [],
		accent: [],
		keyframes: [
			{ at: 0, root: [150, 110], angles: STANDING },
			{ at: 0.5, root: [130, 140], angles: BENT },
			{ at: 1, root: [150, 110], angles: STANDING },
		],
		...over,
	};
}

const near = (actual: number, expected: number) =>
	assert.ok(Math.abs(actual - expected) < 1e-9, `${actual} is not ${expected}`);

const strokes = (d: DemoDrawing): DemoStroke[] => [...d.behind, ...d.body];

const segmentsOf = (list: DemoStroke[]) => list.map((s) => s.segment);

test('a keyframe position gives that keyframe', () => {
	const m = movement();
	assert.deepEqual(demoPoseAt(m, 0), { root: [150, 110], angles: STANDING });
	assert.deepEqual(demoPoseAt(m, 0.5), { root: [130, 140], angles: BENT });
});

test('between keyframes the default ease is in-out: slow at the ends, half way at the middle', () => {
	const m = movement();
	const quarter = demoPoseAt(m, 0.125);
	const u = 0.25 * 0.25 * (3 - 2 * 0.25);
	near(quarter.root[0], 150 + (130 - 150) * u);
	near(quarter.root[1], 110 + (140 - 110) * u);
	near(quarter.angles.thigh_r, 90 + (10 - 90) * u);
	near(quarter.angles.thigh_l, 90);
	const middle = demoPoseAt(m, 0.25);
	near(middle.root[0], 140);
	near(middle.angles.spine_upper, -70);
});

test('a linear keyframe is arrived at in a straight line', () => {
	const m = movement();
	m.keyframes[1].ease = 'linear';
	const pose = demoPoseAt(m, 0.125);
	near(pose.root[0], 145);
	near(pose.root[1], 117.5);
	near(pose.angles.thigh_r, 70);
	const back = demoPoseAt(m, 0.625);
	near(back.root[0], 130 + 20 * (0.25 * 0.25 * (3 - 2 * 0.25)));
});

test('the ease belongs to the keyframe being arrived at', () => {
	const m = movement();
	m.keyframes[2].ease = 'linear';
	near(demoPoseAt(m, 0.625).root[0], 135);
	near(demoPoseAt(m, 0.125).root[0], 150 - 20 * (0.25 * 0.25 * (3 - 2 * 0.25)));
});

test('a position outside 0 to 1 wraps', () => {
	const m = movement();
	assert.deepEqual(demoPoseAt(m, 1.5), demoPoseAt(m, 0.5));
	assert.deepEqual(demoPoseAt(m, 3.25), demoPoseAt(m, 0.25));
	assert.deepEqual(demoPoseAt(m, -0.75), demoPoseAt(m, 0.25));
	assert.deepEqual(demoPoseAt(m, 2), demoPoseAt(m, 0));
});

test('a last keyframe equal to the first makes the wrap seamless', () => {
	const m = movement();
	const before = demoPoseAt(m, 1 - 1e-9);
	const at = demoPoseAt(m, 1);
	const after = demoPoseAt(m, 1 + 1e-9);
	assert.deepEqual(at, { root: [150, 110], angles: STANDING });
	for (const pose of [before, after]) {
		assert.ok(Math.abs(pose.root[0] - at.root[0]) < 1e-6);
		assert.ok(Math.abs(pose.root[1] - at.root[1]) < 1e-6);
		for (const s of DEMO_SEGMENTS) assert.ok(Math.abs(pose.angles[s] - at.angles[s]) < 1e-6);
	}
});

test('a side view draws the _l limbs behind the body, muted', () => {
	const d = demoDrawing(movement(), demoPoseAt(movement(), 0.3));
	assert.deepEqual(segmentsOf(d.behind), ['thigh_l', 'shin_l', 'foot_l', 'upper_arm_l', 'forearm_l']);
	assert.ok(d.behind.every((s) => s.tone === 'muted'));
	assert.deepEqual(segmentsOf(d.body), [
		'spine_lower',
		'spine_upper',
		'thigh_r',
		'shin_r',
		'foot_r',
		'upper_arm_r',
		'forearm_r',
	]);
	assert.ok(d.body.every((s) => s.tone === 'ink'));
});

test('a front view draws nothing behind and spreads the shoulders and hips', () => {
	const m = movement({ view: 'front', shoulder_half: 14, hip_half: 9 });
	const pose: DemoPose = { root: [160, 110], angles: STANDING };
	const d = demoDrawing(m, pose);
	assert.deepEqual(d.behind, []);
	assert.deepEqual(segmentsOf(d.body), [
		'thigh_l',
		'shin_l',
		'foot_l',
		'thigh_r',
		'shin_r',
		'foot_r',
		'spine_lower',
		'spine_upper',
		'upper_arm_l',
		'forearm_l',
		'upper_arm_r',
		'forearm_r',
	]);
	assert.ok(d.body.every((s) => s.tone === 'ink'));
	const from = (segment: string) => d.body.find((s) => s.segment === segment)!.from;
	near(from('thigh_l')[0], 151);
	near(from('thigh_r')[0], 169);
	near(from('thigh_l')[1], 110);
	near(from('upper_arm_l')[0], 146);
	near(from('upper_arm_r')[0], 174);
	near(from('upper_arm_l')[1], 110 - 48);
	near(from('spine_lower')[0], 160);
});

test('accent wins over muted and over ink', () => {
	const m = movement({ accent: ['thigh_l', 'thigh_r', 'spine_upper'] });
	const d = demoDrawing(m, demoPoseAt(m, 0));
	const tone = (segment: string) => strokes(d).find((s) => s.segment === segment)!.tone;
	assert.equal(tone('thigh_l'), 'accent');
	assert.equal(tone('thigh_r'), 'accent');
	assert.equal(tone('spine_upper'), 'accent');
	assert.equal(tone('shin_l'), 'muted');
	assert.equal(tone('shin_r'), 'ink');
});

test('the floor and the props are the backdrop, muted', () => {
	const m = movement({
		props: [
			{ type: 'line', from: [230, 40], to: [230, 180] },
			{ type: 'rect', x: 60, y: 150, w: 40, h: 30 },
		],
	});
	const d = demoDrawing(m, demoPoseAt(m, 0));
	assert.deepEqual(d.backdrop, [
		{
			segment: 'floor',
			from: [DEMO_FLOOR_INSET, 180],
			to: [DEMO_VIEW_WIDTH - DEMO_FLOOR_INSET, 180],
			tone: 'muted',
			width: DEMO_BACKDROP_WIDTH,
		},
		{ segment: 'prop', from: [230, 40], to: [230, 180], tone: 'muted', width: DEMO_BACKDROP_WIDTH },
	]);
	assert.deepEqual(d.backdropRects, [{ x: 60, y: 150, w: 40, h: 30 }]);

	const bare = demoDrawing(movement({ floor_y: null }), demoPoseAt(m, 0));
	assert.deepEqual(bare.backdrop, []);
	assert.deepEqual(bare.backdropRects, []);
});

test('every segment is drawn at its fixed length, and the chains join', () => {
	for (const view of ['side', 'front'] as const) {
		const m = movement({ view, shoulder_half: view === 'front' ? 14 : 0, hip_half: view === 'front' ? 9 : 0 });
		for (const t of [0, 0.2, 0.5, 0.8]) {
			const d = demoDrawing(m, demoPoseAt(m, t));
			const all = strokes(d);
			assert.equal(all.length, 12);
			for (const s of all) {
				const length = Math.hypot(s.to[0] - s.from[0], s.to[1] - s.from[1]);
				near(length, DEMO_SEGMENT_LENGTHS[s.segment as keyof typeof DEMO_SEGMENT_LENGTHS]);
			}
			const by = (segment: string) => all.find((s) => s.segment === segment)!;
			assert.deepEqual(by('shin_r').from, by('thigh_r').to);
			assert.deepEqual(by('foot_l').from, by('shin_l').to);
			assert.deepEqual(by('forearm_r').from, by('upper_arm_r').to);
			assert.deepEqual(by('spine_upper').from, by('spine_lower').to);
			const neck = by('spine_upper').to;
			near(Math.hypot(d.head.centre[0] - neck[0], d.head.centre[1] - neck[1]), DEMO_SEGMENT_LENGTHS.head);
			assert.equal(d.head.radius, DEMO_HEAD_RADIUS);
		}
	}
});

test('the shared fixture holds what the module computes now', () => {
	const fixture = JSON.parse(
		readFileSync(new URL('../../../../../fixtures/exercise_demo_cases.json', import.meta.url), 'utf8'),
	) as {
		cases: { name: string; movement: DemoMovement; t: number; pose: DemoPose; drawing: DemoDrawing }[];
		eases: { ease: string | null; u: number; value: number }[];
	};
	assert.ok(fixture.cases.length >= 8);
	assert.deepEqual(new Set(fixture.cases.map((c) => c.movement.view)), new Set(['side', 'front']));
	for (const c of fixture.cases) {
		assert.deepEqual(Object.keys(c), ['name', 'movement', 't', 'pose', 'drawing'], c.name);
		const pose = demoPoseAt(c.movement, c.t);
		const computed = JSON.parse(JSON.stringify({ pose, drawing: demoDrawing(c.movement, pose) }));
		assert.deepEqual(computed, { pose: c.pose, drawing: c.drawing }, c.name);
	}
	const arrivals = new Set(fixture.cases.flatMap((c) => c.movement.keyframes.map((k) => k.ease)));
	assert.deepEqual(arrivals, new Set([undefined, 'linear', 'inout', 'in', 'out']));
	assert.deepEqual(new Set(fixture.eases.map((e) => e.ease)), new Set(['linear', 'inout', 'in', 'out', 'bounce', null]));
	for (const ease of ['linear', 'inout', 'in', 'out', 'bounce', null]) {
		const positions = fixture.eases.filter((e) => e.ease === ease).map((e) => e.u);
		assert.ok(positions.includes(0) && positions.includes(1) && positions.length >= 5, String(ease));
	}
	for (const e of fixture.eases) {
		assert.equal(demoEased(e.u, e.ease ?? undefined), e.value, `${e.ease} at ${e.u}`);
	}
});

const slope = (ease: string, u: number, h: number) => (demoEased(u + h, ease) - demoEased(u, ease)) / h;

test('ease in and ease out run from exactly 0 to exactly 1 and never go backwards', () => {
	for (const ease of ['in', 'out']) {
		assert.equal(demoEased(0, ease), 0);
		assert.equal(demoEased(1, ease), 1);
		let last = 0;
		for (let i = 1; i <= 10000; i++) {
			const value = demoEased(i / 10000, ease);
			assert.ok(value > last, `${ease} at ${i / 10000}`);
			last = value;
		}
	}
});

test('ease in starts at rest and arrives at 1.5 times the mean speed; ease out is its mirror', () => {
	const h = 1e-6;
	assert.ok(Math.abs(slope('in', 0, h)) < 1e-5);
	assert.ok(Math.abs(slope('in', 1 - h, h) - 1.5) < 1e-5);
	assert.ok(Math.abs(slope('out', 0, h) - 1.5) < 1e-5);
	assert.ok(Math.abs(slope('out', 1 - h, h)) < 1e-5);
	for (let i = 0; i <= 100; i++) {
		const u = i / 100;
		near(demoEased(u, 'out'), 1 - demoEased(1 - u, 'in'));
	}
});

test('the speed of ease in only rises and never passes 1.5; the speed of ease out only falls', () => {
	const h = 1e-4;
	let lastIn = -1;
	let lastOut = 2;
	for (let i = 0; i < 1000; i++) {
		const u = i / 1000;
		const speedIn = slope('in', u, h);
		const speedOut = slope('out', u, h);
		assert.ok(speedIn > lastIn && speedIn < 1.5, `in at ${u}`);
		assert.ok(speedOut < lastOut && speedOut >= 0, `out at ${u}`);
		lastIn = speedIn;
		lastOut = speedOut;
	}
});

test('an ease in then an ease out over equal spans is one ease in and out over both', () => {
	for (let i = 0; i <= 200; i++) {
		const v = i / 200;
		const joined = v < 0.5 ? demoEased(2 * v, 'in') / 2 : 0.5 + demoEased(2 * v - 1, 'out') / 2;
		near(joined, demoEased(v, 'inout'));
	}
});

test('beside a linear span of the same travel, an eased span 1.5 times as long joins at the same speed', () => {
	const h = 1e-6;
	const travel = 30;
	const linearSpan = 0.2;
	const easedSpan = 0.3;
	const linearSpeed = travel / linearSpan;
	near((travel * 1.5) / easedSpan, linearSpeed);
	assert.ok(Math.abs((travel * slope('in', 1 - h, h)) / easedSpan - linearSpeed) < 1e-3);
	assert.ok(Math.abs((travel * slope('out', 0, h)) / easedSpan - linearSpeed) < 1e-3);
});

test('an ease the format does not name is the default', () => {
	for (const u of [0, 0.2, 0.5, 0.9, 1]) {
		assert.equal(demoEased(u, 'bounce'), demoEased(u, 'inout'));
		assert.equal(demoEased(u, undefined), demoEased(u, 'inout'));
	}
});
