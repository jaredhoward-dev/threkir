// Unit tests for the ford waterways (decisions § 2664).
// Run: node --test scripts/parks/lib/waterways.test.mjs

import assert from 'node:assert/strict';
import test from 'node:test';

import { WATERWAY_AROUND_M, fordCrossingsAlong, parseWaterways, segmentCrossing, waterwaysQuery } from './waterways.mjs';

test('waterwaysQuery asks for running water around the listed ford ways, ids sorted', () => {
	const q = waterwaysQuery([30, 10]);
	assert.match(q, /way\(id:10,30\)->\.fords;/);
	assert.match(q, new RegExp(`way\\(around\\.fords:${WATERWAY_AROUND_M}\\)\\[waterway~"\\^\\(river\\|stream`));
	assert.match(q, /out geom;/);
	assert.throws(() => waterwaysQuery([]), /no ford ways/);
});

test('parseWaterways keeps fordable waterways with a line, sorted, named when OSM names them', () => {
	const body = {
		elements: [
			{ type: 'way', id: 7, tags: { waterway: 'stream', name: ' Jeremys Run ' }, geometry: [{ lat: 1, lon: 2 }, { lat: 1.1, lon: 2.1 }] },
			{ type: 'way', id: 3, tags: { waterway: 'stream', intermittent: 'yes' }, geometry: [{ lat: 0, lon: 0 }, { lat: 0.1, lon: 0 }] },
			{ type: 'way', id: 5, tags: { waterway: 'dam' }, geometry: [{ lat: 0, lon: 0 }, { lat: 0.1, lon: 0 }] },
			{ type: 'way', id: 6, tags: { waterway: 'river' }, geometry: [{ lat: 0, lon: 0 }] },
			{ type: 'node', id: 8 },
		],
	};
	assert.deepEqual(parseWaterways(body), [
		{ id: 3, waterway: 'stream', line: [{ lat: 0, lon: 0 }, { lat: 0.1, lon: 0 }] },
		{ id: 7, waterway: 'stream', name: 'Jeremys Run', line: [{ lat: 1, lon: 2 }, { lat: 1.1, lon: 2.1 }] },
	]);
	assert.throws(() => parseWaterways({}), /no elements/);
});

test('segmentCrossing finds where two segments cross, and null when they do not', () => {
	const t = segmentCrossing({ lat: 0, lon: 0 }, { lat: 0, lon: 0.002 }, { lat: -0.001, lon: 0.0005 }, { lat: 0.001, lon: 0.0005 });
	assert.ok(t !== null && Math.abs(t - 0.25) < 1e-6);
	assert.equal(segmentCrossing({ lat: 0, lon: 0 }, { lat: 0, lon: 0.002 }, { lat: 0.001, lon: 0 }, { lat: 0.001, lon: 0.002 }), null);
	assert.equal(segmentCrossing({ lat: 0, lon: 0 }, { lat: 0, lon: 0.002 }, { lat: 0.0001, lon: 0.003 }, { lat: -0.0001, lon: 0.003 }), null);
});

test('fordCrossingsAlong reads only ford edges and merges a crossing through a shared node', () => {
	const points = [{ lat: 0, lng: 0 }, { lat: 0, lng: 0.001 }, { lat: 0, lng: 0.002 }];
	const cum = [0, 111.2, 222.4];
	// The stream passes exactly through point 1, so both edges touch it.
	const stream = { id: 1, waterway: 'stream', line: [{ lat: -0.001, lon: 0.001 }, { lat: 0.001, lon: 0.001 }] };
	assert.deepEqual(fordCrossingsAlong({ points, cum, isFordEdge: () => true, waterways: [stream], mergeM: 30 }), [111.2]);
	assert.deepEqual(fordCrossingsAlong({ points, cum, isFordEdge: () => false, waterways: [stream], mergeM: 30 }), []);
	const second = { ...stream, id: 2, line: [{ lat: -0.001, lon: 0.0015 }, { lat: 0.001, lon: 0.0015 }] };
	const at = fordCrossingsAlong({ points, cum, isFordEdge: (i) => i === 1, waterways: [second, stream], mergeM: 30 });
	assert.deepEqual(at.map(Math.round), [111, 167]);
});
