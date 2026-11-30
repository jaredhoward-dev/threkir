// Invocation:
//   npx tsx --test src/lib/parks/map_marker_clamp.test.ts

import { test } from 'node:test';
import { strict as assert } from 'node:assert';
import { chipEdgeShift } from './map_marker_clamp.ts';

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
