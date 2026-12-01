// Invocation:
//   npx tsx --test src/lib/parks/map_marker_clamp.test.ts

import { test } from 'node:test';
import { strict as assert } from 'node:assert';
import { chipEdgeShift, clampedCentres, markerBox, stemInset } from './map_marker_clamp.ts';
import { groupOverlapping } from './park_map.ts';

// A 390 px phone map, an 8 px margin, a 168 px chip whose stem may slide 60 px.
const W = 390;
const M = 8;
const CHIP = 168;
const MAX = 60;

test('a chip that fits around its point stays centred on it', () => {
	assert.equal(chipEdgeShift(195, CHIP, W, M, MAX), 0);
	// Exactly touching the margin on either side is still a fit.
	assert.equal(chipEdgeShift(M + CHIP / 2, CHIP, W, M, MAX), 0);
	assert.equal(chipEdgeShift(W - M - CHIP / 2, CHIP, W, M, MAX), 0);
});

test('a chip near the right edge slides left to the margin', () => {
	// Point at 330: centred, the chip would run from 246 to 414, past 382.
	assert.equal(chipEdgeShift(330, CHIP, W, M, MAX), -32);
});

test('a chip near the left edge slides right to the margin', () => {
	assert.equal(chipEdgeShift(40, CHIP, W, M, MAX), 52);
});

test('the slide stops where the stem would leave the chip, so an off-screen park stays off screen', () => {
	assert.equal(chipEdgeShift(W + 200, CHIP, W, M, MAX), -MAX);
	assert.equal(chipEdgeShift(-200, CHIP, W, M, MAX), MAX);
	// A negative allowance is no allowance.
	assert.equal(chipEdgeShift(330, CHIP, W, M, -5), 0);
});

test('a chip wider than the room between the margins is centred in the map', () => {
	// 300 px map, 168 + 2 * 140 margins do not fit: centred at 66.
	assert.equal(chipEdgeShift(100, CHIP, 300, 140, MAX), 50);
	assert.equal(chipEdgeShift(150, CHIP, 300, 140, MAX), 0);
});

const INSET = 16;

test('grouping reads the slid-in chips: two that meet only after sliding merge', () => {
	// Review of § 2663: A at x=40 slides to 8-176, B at x=216 spans 132-300.
	// On the raw points they are exactly a box apart and stay separate.
	const box = markerBox(16);
	const points = [
		{ x: 40, y: 300 },
		{ x: 216, y: 300 },
	];
	assert.deepEqual(groupOverlapping(points, box), [[0], [1]], 'the raw points do not overlap');
	const centres = clampedCentres(points, box.chipWidth, W, M, INSET);
	assert.deepEqual(centres, [
		{ x: 92, y: 300 },
		{ x: 216, y: 300 },
	]);
	assert.deepEqual(groupOverlapping(centres, box), [[0, 1]]);
});

test('chips far enough apart after sliding stay separate', () => {
	const box = markerBox(16);
	const centres = clampedCentres(
		[
			{ x: 30, y: 300 },
			{ x: 280, y: 300 },
		],
		box.chipWidth,
		W,
		M,
		INSET,
	);
	assert.deepEqual(groupOverlapping(centres, box), [[0], [1]]);
});

test('a narrower chip slides inside the widest chip\'s box, so grouping covers every real chip', () => {
	const box = markerBox(16);
	for (let x = -150; x <= W + 150; x += 3) {
		const [c] = clampedCentres([{ x, y: 0 }], box.chipWidth, W, M, INSET);
		for (const w of [60, 100, 140, box.chipWidth]) {
			const centre = x + chipEdgeShift(x, w, W, M, w / 2 - INSET);
			assert.ok(centre - w / 2 >= c.x - box.chipWidth / 2 - 1e-9, `left of a ${w} px chip at ${x}`);
			assert.ok(centre + w / 2 <= c.x + box.chipWidth / 2 + 1e-9, `right of a ${w} px chip at ${x}`);
		}
	}
});

test('the marker box is the 168 px chip, 48 px tall, at the default text size', () => {
	assert.deepEqual(markerBox(16), { width: 176, height: 68, chipWidth: 168, chipHeight: 48 });
});

test('the marker box grows with the browser text size, so enlarged chips still merge', () => {
	// At 200 % the chip may be 21rem = 336 px wide and its 2.5rem content outgrows the 48 px floor.
	assert.deepEqual(markerBox(32), { width: 344, height: 82 + 16 + 10 + 2, chipWidth: 336, chipHeight: 82 });
	const big = markerBox(32);
	const points = [
		{ x: 100, y: 400 },
		{ x: 400, y: 400 },
	];
	assert.deepEqual(groupOverlapping(points, markerBox(16)), [[0], [1]], 'the fixed 16 px box would keep them apart');
	assert.deepEqual(groupOverlapping(points, big), [[0, 1]], 'the 32 px box merges them');
});

/** How far above the flat underside a pill `height` tall is, `inset` in from its end. */
const sag = (height: number, inset: number) => {
	const r = height / 2;
	return r - Math.sqrt(r * r - (r - inset) ** 2);
};

test('the stem inset grows with the chip, so the stem meets it near flat at any text size', () => {
	// 16 px on the 48 px chip, as the first cut fixed it.
	assert.equal(stemInset(48), 16);
	assert.ok(sag(48, stemInset(48)) < 2, 'under 2 px from flat at 1x');
	// At a 32 px root the chip is 82 px: a fixed 16 px inset sits 8.5 px up
	// the curve; the scaled one keeps it within 3 px (review of § 2663).
	const tall = markerBox(32).chipHeight;
	assert.ok(sag(tall, 16) > 8, 'the fixed inset was far off flat');
	assert.ok(sag(tall, stemInset(tall)) <= 3, `${sag(tall, stemInset(tall))} px from flat at 2x`);
	assert.ok(sag(96, stemInset(96)) <= 3, 'and on a 96 px chip');
});

test('at 2x the slide cap is half the chip less the scaled inset', () => {
	const box = markerBox(32);
	const inset = stemInset(box.chipHeight);
	const [c] = clampedCentres([{ x: -400, y: 0 }], box.chipWidth, W, M, inset);
	assert.ok(Math.abs(c.x - (-400 + box.chipWidth / 2 - inset)) < 1e-9);
});
