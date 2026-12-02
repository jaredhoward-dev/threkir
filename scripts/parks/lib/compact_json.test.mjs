// Pins the layout of the catalogue's course GeoJSON and snapshot.json
// (decisions § 2738). Run: node --test scripts/parks/lib/compact_json.test.mjs

import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import test from 'node:test';

import { compactJson } from './compact_json.mjs';

const here = path.dirname(fileURLToPath(import.meta.url));
const caledon = path.join(here, '..', 'catalogue', 'us-va', 'caledon');

test('a GeoJSON course writes one position per line, everything else one key per line', () => {
	const geojson = {
		type: 'FeatureCollection',
		features: [
			{
				type: 'Feature',
				properties: { kind: 'course', park: 'p', course: 'c', name: 'C' },
				geometry: {
					type: 'LineString',
					coordinates: [
						[-77.123456, 38.654321, 12.3],
						[-77.123457, 38.654322],
					],
				},
			},
			{ type: 'Feature', properties: { kind: 'checkpoint', order: 1 }, geometry: { type: 'Point', coordinates: [-77.1, 38.6] } },
		],
	};
	assert.equal(
		compactJson(geojson),
		`{
 "type": "FeatureCollection",
 "features": [
  {
   "type": "Feature",
   "properties": {
    "kind": "course",
    "park": "p",
    "course": "c",
    "name": "C"
   },
   "geometry": {
    "type": "LineString",
    "coordinates": [
     [-77.123456,38.654321,12.3],
     [-77.123457,38.654322]
    ]
   }
  },
  {
   "type": "Feature",
   "properties": {
    "kind": "checkpoint",
    "order": 1
   },
   "geometry": {
    "type": "Point",
    "coordinates": [-77.1,38.6]
   }
  }
 ]
}
`,
	);
});

test('a numeric object is one line; an object holding a string stays expanded', () => {
	assert.equal(
		compactJson({ nodes: { 1: { lat: 38.1234567, lon: -77.1, ele: null } }, tags: { highway: 'path' }, ids: [3, 1, 2] }),
		`{
 "nodes": {
  "1": {"lat":38.1234567,"lon":-77.1,"ele":null}
 },
 "tags": {
  "highway": "path"
 },
 "ids": [3,1,2]
}
`,
	);
});

test('empty containers and dropped values follow JSON.stringify', () => {
	assert.equal(compactJson({ a: [], b: {}, c: undefined, d: [undefined, { e: 1 }] }), `{
 "a": [],
 "b": {},
 "d": [
  null,
  {"e":1}
 ]
}
`);
});

test('the committed catalogue round-trips: same parsed value, same bytes on a second pass', () => {
	for (const name of fs.readdirSync(caledon).filter((f) => f.endsWith('.geojson') || f === 'snapshot.json')) {
		const text = fs.readFileSync(path.join(caledon, name), 'utf8');
		const value = JSON.parse(text);
		const once = compactJson(value);
		assert.deepEqual(JSON.parse(once), value, name);
		assert.equal(compactJson(JSON.parse(once)), once, `${name} is not stable`);
		assert.equal(once, text, `${name} is not in the compact layout; rebuild it with build.mjs`);
		assert.ok(once.length < JSON.stringify(value, null, 1).length, name);
	}
});
