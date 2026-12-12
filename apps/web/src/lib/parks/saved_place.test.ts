// The saved-place gate, and whether the save control is actually behind it.
// Invocation:
//   npx tsx --test src/lib/parks/saved_place.test.ts
//
// `savedPlaceEnabled` reads the server's gate through Supabase, so the module
// is pinned from its source here. What this pins is the half the CISO /
// counsel review rests on (decisions § 2953): with the server gate shut, the
// Collections page offers no save and reads no saved place, and no build flag
// of the client's own can turn it on.

import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { insideIfBranch } from '../core/svelte_if_guard';

function read(path: string): string {
	return readFileSync(resolve(path), 'utf-8');
}

test('the gate is the server row, read fail-closed, and no client build flag exists', () => {
	const source = read('src/lib/parks/saved_place.ts');
	assert.match(source, /rpc\('saved_place_enabled', undefined, \{ get: true \}\)/);
	assert.match(source, /return data === true;/, 'only a literal true opens the gate');
	assert.equal((source.match(/return false;/g) ?? []).length, 2, 'an error and a throw both read off');
	assert.match(source, /rpc\('set_saved_place'/);
	assert.match(source, /rpc\('clear_saved_place'\)/);
	assert.doesNotMatch(read('src/env.ts'), /SAVED_PLACE/);
	assert.doesNotMatch(read('.env.example'), /SAVED_PLACE/);
});

test('the Collections page renders every saved-place control only under the gate', () => {
	const page = read('src/routes/collections/+page.svelte');
	assert.match(page, /let saveAllowed = \$state\(false\);/, 'the page must start with the gate shut');
	const script = page.slice(0, page.indexOf('</script>'));
	const gateAt = script.indexOf('const enabled = await savedPlaceEnabled();');
	const readAt = script.indexOf('fetchMySavedPlace()');
	assert.ok(gateAt > 0 && readAt > gateAt, 'the saved place is read only after the gate is asked');
	assert.match(script.slice(gateAt, readAt), /if \(!enabled\) return;/);
	const template = page.slice(page.indexOf('</script>'));
	const guarded = insideIfBranch(template, 'saveAllowed');
	for (const needle of [
		'data-testid="collections-saved-place-save"',
		'data-testid="collections-saved-place-use"',
		'data-testid="collections-saved-place-forget"',
	]) {
		const at = template.indexOf(needle);
		assert.notEqual(at, -1, `${needle} is no longer rendered — the guard is stale`);
		assert.ok(guarded(at), `${needle} renders with the server gate shut`);
	}
});

test('the save sends coordinates only, so a looked-up street address is never stored', () => {
	const source = read('src/lib/parks/saved_place.ts');
	assert.match(source, /export async function saveMyPlace\(lat: number, lng: number\): Promise<SavedPlace>/);
	assert.match(source, /rpc\('set_saved_place', \{ p_lat: lat, p_lng: lng \}\)/);
	const types = read('src/lib/database.types.ts');
	const table = types.slice(types.indexOf('      user_saved_places: {'), types.indexOf('      user_settings: {'));
	assert.doesNotMatch(table, /label/, 'user_saved_places has a label column again');
	const page = read('src/routes/collections/+page.svelte');
	assert.match(page, /saveMyPlace\(place\.lat, place\.lng\)/);
	assert.doesNotMatch(page, /saveMyPlace\([^)]*placeName/);
});

test('a failed saved-place read leaves every saved-place control hidden', () => {
	const page = read('src/routes/collections/+page.svelte');
	const script = page.slice(0, page.indexOf('</script>'));
	const fn = script.slice(script.indexOf('async function loadSaved()'), script.indexOf('function useSaved()'));
	assert.notEqual(fn, '', 'loadSaved is gone — the guard is stale');
	const writes = [...fn.matchAll(/saveAllowed = ([^;]+);/g)].map((m) => m[1]);
	assert.deepEqual(writes, ['true'], 'loadSaved opens the controls in one place only');
	const readAt = fn.indexOf('fetchMySavedPlace()');
	const catchAt = fn.indexOf('} catch', readAt);
	const openAt = fn.indexOf('saveAllowed = true;');
	assert.ok(readAt > 0 && catchAt > readAt, 'the read sits in a try');
	assert.match(fn.slice(catchAt, openAt), /return;/, 'the catch returns before the controls open');
	assert.ok(openAt > catchAt, 'the controls open only after the read succeeded');
});
