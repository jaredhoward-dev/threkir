// Unit tests for the ford waterways (decisions § 2664).
// Run: node --test scripts/parks/lib/waterways.test.mjs

import assert from 'node:assert/strict';
import test from 'node:test';

import { BRAID_MERGE_M, WATERWAY_AROUND_M, braidIds, crossesThrough, fordCrossingsAlong, parseWaterways, segmentCrossing, waterwaysQuery } from './waterways.mjs';

test('waterwaysQuery asks for running water around the listed ford ways, ids sorted', () => {
	const q = waterwaysQuery([30, 10]);
	assert.match(q, /way\(id:10,30\)->\.fords;/);
	assert.match(q, new RegExp(`way\\(around\\.fords:${WATERWAY_AROUND_M}\\)\\[waterway~"\\^\\(river\\|stream`));
	assert.match(q, /out geom;/);
	assert.throws(() => waterwaysQuery([]), /no ford ways/);
});

test('parseWaterways keeps fordable waterways with a line, sorted, named, intermittent and culverts flagged', () => {
	const body = {
		elements: [
			{ type: 'way', id: 7, tags: { waterway: 'stream', name: ' Jeremys Run ' }, geometry: [{ lat: 1, lon: 2 }, { lat: 1.1, lon: 2.1 }] },
			{ type: 'way', id: 3, tags: { waterway: 'stream', intermittent: 'yes' }, geometry: [{ lat: 0, lon: 0 }, { lat: 0.1, lon: 0 }] },
			{ type: 'way', id: 4, tags: { waterway: 'stream', tunnel: 'culvert', seasonal: 'yes' }, geometry: [{ lat: 0, lon: 0 }, { lat: 0.1, lon: 0 }] },
			{ type: 'way', id: 9, tags: { waterway: 'stream', tunnel: 'no', intermittent: 'no' }, geometry: [{ lat: 0, lon: 0 }, { lat: 0.1, lon: 0 }] },
			{ type: 'way', id: 5, tags: { waterway: 'dam' }, geometry: [{ lat: 0, lon: 0 }, { lat: 0.1, lon: 0 }] },
			{ type: 'way', id: 6, tags: { waterway: 'river' }, geometry: [{ lat: 0, lon: 0 }] },
			{ type: 'node', id: 8 },
		],
	};
	const line = [{ lat: 0, lon: 0 }, { lat: 0.1, lon: 0 }];
	assert.deepEqual(parseWaterways(body), [
		{ id: 3, waterway: 'stream', intermittent: true, line },
		{ id: 4, waterway: 'stream', intermittent: true, culvert: true, line },
		{ id: 7, waterway: 'stream', name: 'Jeremys Run', line: [{ lat: 1, lon: 2 }, { lat: 1.1, lon: 2.1 }] },
		{ id: 9, waterway: 'stream', line },
	]);
	assert.throws(() => parseWaterways({}), /no elements/);
});

test('segmentCrossing gives where two segments meet, ends included, and null when they do not', () => {
	const hit = segmentCrossing({ lat: 0, lon: 0 }, { lat: 0, lon: 0.002 }, { lat: -0.001, lon: 0.0005 }, { lat: 0.001, lon: 0.0005 });
	assert.ok(hit && Math.abs(hit.t - 0.25) < 1e-6 && Math.abs(hit.u - 0.5) < 1e-6);
	const touch = segmentCrossing({ lat: 0, lon: 0 }, { lat: 0, lon: 0.002 }, { lat: 0.001, lon: 0.001 }, { lat: 0, lon: 0.001 });
	assert.ok(touch && Math.abs(touch.u - 1) < 1e-9, 'an end on the other segment still meets it');
	assert.equal(segmentCrossing({ lat: 0, lon: 0 }, { lat: 0, lon: 0.002 }, { lat: 0.001, lon: 0 }, { lat: 0.001, lon: 0.002 }), null);
	assert.equal(segmentCrossing({ lat: 0, lon: 0 }, { lat: 0, lon: 0.002 }, { lat: 0.0001, lon: 0.003 }, { lat: -0.0001, lon: 0.003 }), null);
});

test('crossesThrough tells a crossing from a touch', () => {
	const p = { lat: 0, lon: 0 };
	const w = { lat: 0, lon: -0.001 }, e = { lat: 0, lon: 0.001 }, n = { lat: 0.001, lon: 0 }, s = { lat: -0.001, lon: 0 };
	assert.equal(crossesThrough(p, w, e, n, s), true);
	assert.equal(crossesThrough(p, w, e, n, { lat: 0.001, lon: 0.001 }), false, 'both arms north: the stream touches and bends back');
});

const points = [{ lat: 0, lng: 0 }, { lat: 0, lng: 0.001 }, { lat: 0, lng: 0.002 }];
const cum = [0, 111.2, 222.4];
/** @param {Partial<Parameters<typeof fordCrossingsAlong>[0]>} over */
const along = (over) => fordCrossingsAlong({ points, cum, isFordEdge: () => true, waterways: [], mergeM: 30, ...over });

test('fordCrossingsAlong reads only ford edges and reads a crossing through a shared node once', () => {
	// The stream passes exactly through point 1, so both edges touch it.
	const stream = { id: 1, waterway: 'stream', line: [{ lat: -0.001, lon: 0.001 }, { lat: 0, lon: 0.001 }, { lat: 0.001, lon: 0.001 }] };
	assert.deepEqual(along({ waterways: [stream] }), [111.2]);
	assert.deepEqual(along({ waterways: [stream], isFordEdge: () => false }), []);
	assert.deepEqual(along({ waterways: [stream], isFordEdge: (i) => i === 1 }), [111.2], 'read from the edge leaving the node');
	const second = { id: 2, waterway: 'stream', line: [{ lat: -0.001, lon: 0.0015 }, { lat: 0.001, lon: 0.0015 }] };
	assert.deepEqual(along({ waterways: [second, stream], isFordEdge: (i) => i === 1 }).map(Math.round), [111, 167]);
});

test('fordCrossingsAlong skips a stream that only ends or starts on the trail, or touches it and bends back', () => {
	const ends = { id: 3, waterway: 'stream', line: [{ lat: 0.001, lon: 0.0005 }, { lat: 0, lon: 0.0005 }] };
	const starts = { id: 4, waterway: 'stream', line: [{ lat: 0, lon: 0.0005 }, { lat: -0.001, lon: 0.0005 }] };
	const touches = { id: 5, waterway: 'stream', line: [{ lat: 0.001, lon: 0.0004 }, { lat: 0, lon: 0.0005 }, { lat: 0.001, lon: 0.0006 }] };
	assert.deepEqual(along({ waterways: [ends, starts, touches] }), []);
	const through = { id: 6, waterway: 'stream', line: [{ lat: 0.001, lon: 0.0005 }, { lat: 0, lon: 0.0005 }, { lat: -0.001, lon: 0.0005 }] };
	assert.deepEqual(along({ waterways: [through] }).map(Math.round), [56], 'a stream vertex on the trail with water on both sides is a crossing');
});

test('fordCrossingsAlong skips a culvert: the water passes under the trail', () => {
	const culvert = { id: 7, waterway: 'stream', culvert: /** @type {true} */ (true), line: [{ lat: 0.001, lon: 0.0005 }, { lat: -0.001, lon: 0.0005 }] };
	assert.deepEqual(along({ waterways: [culvert] }), []);
	const intermittent = { ...culvert, id: 8, culvert: undefined, intermittent: /** @type {true} */ (true) };
	assert.deepEqual(along({ waterways: [intermittent] }).map(Math.round), [56], 'an intermittent stream is still a ford');
});

test('a braid and its main channel crossed close together are one ford; two crossings of one channel stay two', () => {
	const main = { id: 10, waterway: 'stream', name: 'Run', line: [{ lat: 0.001, lon: 0.0010 }, { lat: -0.001, lon: 0.0010 }, { lat: -0.002, lon: 0.0005 }, { lat: -0.001, lon: 0.0001 }, { lat: 0.001, lon: 0.0001 }] };
	const braid = { id: 11, waterway: 'stream', name: 'Run', line: [{ lat: 0.001, lon: 0.0010 }, { lat: 0.0005, lon: 0.0013 }, { lat: -0.001, lon: 0.0010 }] };
	assert.deepEqual([...braidIds([main, braid])], [11]);
	// Main at 111 m, braid about 26 m on (inside BRAID_MERGE_M): one ford.
	const hits = along({ waterways: [main, braid] }).map(Math.round);
	assert.deepEqual(hits, [11, 111]);
	assert.ok(26 < BRAID_MERGE_M);
	// Without the braid's twin it is a stream of its own, and the main channel's two crossings stay two.
	assert.deepEqual(braidIds([braid]).size, 0);
});
