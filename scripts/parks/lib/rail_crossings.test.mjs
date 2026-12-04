// Unit tests for where a course crosses a railway at grade.
// Run: node --test scripts/parks/lib/rail_crossings.test.mjs

import assert from 'node:assert/strict';
import test from 'node:test';

import { RAIL_FETCH_PATTERN, mainLine, parseRailCrossings, railBox, railBoxQuery, railCrossingAt, runningRail } from './rail_crossings.mjs';

// The course runs east along the equator through node 2; a railway runs north-south through it.
const here = { lat: 0, lon: 0.0005 };
const prev = { id: 1, lat: 0, lon: 0 };
const next = { id: 3, lat: 0, lon: 0.001 };
const north = { node: 21, lat: 0.0003, lon: 0.0005 };
const south = { node: 22, lat: -0.0003, lon: 0.0005 };

/** @param {Record<string, string>} tags @param {Array<{ node: number, lat: number, lon: number }>} arms @param {number} [id] */
const line = (tags, arms, id = 50) => ({ id, tags, arms });

test('runningRail takes rail, light rail, narrow gauge and heritage lines at grade only', () => {
	assert.equal(runningRail({ railway: 'rail' }), true);
	assert.equal(runningRail({ railway: 'light_rail' }), true);
	assert.equal(runningRail({ railway: 'narrow_gauge' }), true);
	assert.equal(runningRail({ railway: 'preserved' }), true, 'a heritage line still runs trains');
	assert.equal(runningRail({ railway: 'abandoned' }), false);
	assert.equal(runningRail({ railway: 'disused' }), false);
	assert.equal(runningRail({ railway: 'tram' }), false);
	assert.equal(runningRail({ railway: 'rail', bridge: 'yes' }), false);
	assert.equal(runningRail({ railway: 'rail', bridge: 'no' }), true);
	assert.equal(runningRail({ railway: 'rail', tunnel: 'yes' }), false);
	const re = new RegExp(RAIL_FETCH_PATTERN);
	assert.ok(re.test('rail') && re.test('narrow_gauge') && re.test('preserved') && !re.test('rail_disused') && !re.test('tram'));
});

test('mainLine is usage=main or no usage, and not a siding, spur or marked minor line', () => {
	assert.equal(mainLine({ railway: 'rail', usage: 'main' }), true);
	assert.equal(mainLine({ railway: 'rail', usage: 'main', service: 'siding' }), false);
	assert.equal(mainLine({ railway: 'rail', usage: 'branch' }), false);
	assert.equal(mainLine({ railway: 'rail' }), true, 'an untagged line counts (decisions § 2827)');
	assert.equal(mainLine({ railway: 'rail', service: 'spur' }), false);
	assert.equal(mainLine({ railway: 'preserved', usage: 'tourism' }), false);
	assert.equal(mainLine({ railway: 'rail', usage: 'industrial' }), false);
});

test('parseRailCrossings keeps each running line through a course node with its arms', () => {
	const body = {
		elements: [
			{ type: 'way', id: 7, nodes: [21, 2, 22], tags: { railway: 'rail', usage: 'main', name: 'Mountain Subdivision', operator: 'dropped' } },
			{ type: 'way', id: 8, nodes: [2, 30], tags: { railway: 'rail', bridge: 'yes' } },
			{ type: 'node', id: 21, lat: north.lat, lon: north.lon },
			{ type: 'node', id: 2, lat: here.lat, lon: here.lon, tags: { railway: 'crossing', 'crossing:barrier': 'no', 'railway:position': 'mi:1' } },
			{ type: 'node', id: 22, lat: south.lat, lon: south.lon },
			{ type: 'node', id: 30, lat: 0.001, lon: 0.001 },
		],
	};
	assert.deepEqual(parseRailCrossings(body, [1, 2, 3]), {
		2: {
			tags: { 'crossing:barrier': 'no', railway: 'crossing' },
			lines: [{ id: 7, tags: { name: 'Mountain Subdivision', railway: 'rail', usage: 'main' }, arms: [north, south] }],
		},
	});
	assert.deepEqual(parseRailCrossings({ elements: [] }, [1]), {});
});

test('parseRailCrossings stops on a malformed response', () => {
	assert.throws(() => parseRailCrossings({}, [1]), /no elements/);
	assert.throws(() => parseRailCrossings({ elements: [{ type: 'way', id: 7, nodes: [1, 2], tags: { railway: 'rail' } }] }, [1]), /omits node/);
	assert.throws(() => parseRailCrossings({ elements: [{ type: 'node', id: 1, lat: 99, lon: 0 }] }, [1]), /coordinate/);
	assert.throws(() => parseRailCrossings({ elements: [{ type: 'relation', id: 1 }] }, [1]), /unexpected/);
});

test('railCrossingAt: a line across the path is crossed; one the course meets or follows is not', () => {
	const entry = { tags: { railway: 'crossing' }, lines: [line({ railway: 'rail', usage: 'main', name: 'Main' }, [north, south])] };
	assert.deepEqual(railCrossingAt(entry, here, prev, next), { main: true, mapped: true, line: 50, lines: [50], name: 'Main' });
	// The course turns north along the line's side: both arms are not on two sides.
	const turnNorth = { id: 9, lat: 0.0003, lon: 0.0006 };
	assert.equal(railCrossingAt({ tags: {}, lines: [line({ railway: 'rail' }, [north])] }, here, prev, turnNorth), null);
	// The course walks the track itself.
	assert.equal(railCrossingAt({ tags: {}, lines: [line({ railway: 'rail' }, [{ ...prev, node: 1 }, { ...next, node: 3 }])] }, here, prev, next), null);
	assert.equal(railCrossingAt(undefined, here, prev, next), null);
});

test('railCrossingAt reads a line split at the crossing as one, and reports an unmapped branch crossing', () => {
	const entry = {
		tags: {},
		lines: [line({ railway: 'rail', usage: 'branch' }, [north], 61), line({ railway: 'rail', usage: 'branch' }, [south], 60)],
	};
	assert.deepEqual(railCrossingAt(entry, here, prev, next), { main: false, mapped: false, line: 60, lines: [60, 61], name: null });
	const level = { tags: { railway: 'level_crossing' }, lines: [line({ railway: 'rail', usage: 'main' }, [north, south])] };
	assert.equal(railCrossingAt(level, here, prev, next)?.mapped, true);
	const bridge = { tags: {}, lines: [line({ railway: 'rail', bridge: 'yes' }, [north, south])] };
	assert.equal(railCrossingAt(bridge, here, prev, next), null);
});

test('railBox pads a snapshot\'s node bounds; railBoxQuery asks for every running line in any box with all its nodes', () => {
	assert.deepEqual(railBox({ 1: { lat: 63.73, lon: -148.9 }, 2: { lat: 63.74, lon: -148.88 } }), [63.729, -148.901, 63.741, -148.879]);
	assert.throws(() => railBox({}), /no nodes/);
	const q = railBoxQuery([
		[1, 2, 3, 4],
		[5, 6, 7, 8],
	]);
	assert.match(q, /way\[railway~"\^\(rail\|light_rail\|narrow_gauge\|preserved\)\$"\]\(1,2,3,4\);/);
	assert.match(q, /\(5,6,7,8\);\n\)->\.rails;\n\.rails out body;\nnode\(w\.rails\);\nout body;$/);
});
