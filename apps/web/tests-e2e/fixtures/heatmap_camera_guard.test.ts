import assert from 'node:assert/strict';
import { readdirSync, readFileSync, statSync } from 'node:fs';
import { dirname, join, relative } from 'node:path';
import { fileURLToPath } from 'node:url';
import { test } from 'node:test';

import { stripComments } from '../../src/lib/core/strip_comments';

// Reason: a spec that moves the Explore map's camera itself races the view
// read each move owes (see fixtures/heatmap.ts). Every camera move goes
// through that fixture, which waits on `__exploreSettled` and the read.

const HERE = dirname(fileURLToPath(import.meta.url));
const E2E_ROOT = join(HERE, '..');
const FIXTURE = join(HERE, 'heatmap.ts');
const PAGE = join(HERE, '..', '..', 'src', 'routes', 'explore', '+page.svelte');

const CAMERA_MOVE = /\.(flyTo|easeTo|jumpTo|fitBounds|panTo|zoomTo|setCenter|setZoom)\s*\(|['"]moveend['"]/;

function specs(dir: string, out: string[] = []): string[] {
	for (const entry of readdirSync(dir)) {
		if (entry === 'node_modules' || entry === '.auth') continue;
		const full = join(dir, entry);
		if (statSync(full).isDirectory()) specs(full, out);
		else if (full.endsWith('.ts') && !full.endsWith('.test.ts') && full !== FIXTURE) out.push(full);
	}
	return out;
}

test('no e2e file but the map fixture moves the Explore camera', () => {
	const offenders: string[] = [];
	for (const file of specs(E2E_ROOT)) {
		const source = stripComments(readFileSync(file, 'utf8'));
		if (!source.includes('__exploreMap')) continue;
		source.split('\n').forEach((line, i) => {
			if (CAMERA_MOVE.test(line)) offenders.push(`${relative(E2E_ROOT, file)}:${i + 1}`);
		});
	}
	assert.deepEqual(
		offenders,
		[],
		'move the /explore camera with openExploreAt / jumpAndSettle / settleOnFeature from fixtures/heatmap.ts',
	);
});

test('the fixture waits on the settled hook and map handle the page still exposes', () => {
	const fixture = stripComments(readFileSync(FIXTURE, 'utf8'));
	assert.match(fixture, /__exploreSettled\?\.\(\)/);
	const page = readFileSync(PAGE, 'utf8');
	assert.match(page, /__exploreSettled\s*=/);
	assert.match(page, /__exploreMap\s*=/);
	assert.match(page, /const MEMORY_KEY = EXPLORE_MAP_VIEW_KEY;/);
	assert.match(
		readFileSync(join(HERE, '..', '..', 'src', 'lib', 'routes', 'map_view_memory.ts'), 'utf8'),
		/export const EXPLORE_MAP_VIEW_KEY = 'explore_map_last_view';/,
	);
});

test('the camera-move pattern catches the shape that raced', () => {
	assert.ok(CAMERA_MOVE.test("m.once('moveend', () => r());"));
	assert.ok(CAMERA_MOVE.test('m.flyTo({ center: [lng, lat], zoom: 13 });'));
	assert.ok(!CAMERA_MOVE.test('await jumpToVA(page);'));
});
