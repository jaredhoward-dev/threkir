import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { test } from 'node:test';

import type { HappeningNearRow } from '../core/data.ts';
import { narrowHappeningNearRows } from './near_you.ts';

function raw(kind: string, details: unknown): unknown {
	return {
		kind,
		id: 'x',
		name: 'x',
		lat: 37.5,
		lng: -77.4,
		distance_m: 10,
		starts_at: null,
		details,
		search_radius_m: 5000,
		widened: false,
		fallback: false,
	};
}

test('narrowHappeningNearRows drops a row of an unknown kind and keeps the known ones in order', () => {
	const out = narrowHappeningNearRows([raw('club', {}), raw('podcast', {}), raw('fallback', {}), raw('route', {})]);
	assert.deepEqual(
		out.map((r) => r.kind),
		['club', 'fallback', 'route'],
	);
});

test('narrowHappeningNearRows turns a non-object or array details into an empty object', () => {
	for (const bad of [null, undefined, 'text', 7, true, ['a', 'b']]) {
		const [r] = narrowHappeningNearRows([raw('event', bad)]);
		assert.deepEqual(r.details, {}, `details ${JSON.stringify(bad)}`);
	}
});

test('narrowHappeningNearRows keeps an object details and copies it', () => {
	const details = { park_region_code: 'us-va' };
	const [r] = narrowHappeningNearRows([raw('park_course', details)]);
	assert.deepEqual(r.details, details);
	assert.notEqual(r.details, details);
});

test('narrowHappeningNearRows returns an empty list for null data', () => {
	assert.deepEqual(narrowHappeningNearRows(null), [] as HappeningNearRow[]);
});

test('fetchHappeningNear asks happening_near with the point as a GET, the radius left to its default, and throws on an error', () => {
	// data.ts cannot be imported under tsx (Svelte stores, Supabase client), so the call is pinned by shape.
	const src = readFileSync(resolve(import.meta.dirname, '../core/data.ts'), 'utf-8');
	const start = src.indexOf('export async function fetchHappeningNear(');
	assert.ok(start >= 0);
	const fn = src.slice(start, src.indexOf('\n}\n', start));
	assert.match(fn, /rpc\('happening_near', \{ p_lat: at\.lat, p_lng: at\.lng \}, \{ get: true \}\)/);
	assert.match(fn, /if \(error\) \{[\s\S]*throw dbError\(error\);/);
	assert.match(fn, /return narrowHappeningNearRows\(data\)/);
});
