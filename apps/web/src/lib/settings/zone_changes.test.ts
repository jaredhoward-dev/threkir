// The same cases as `packages/api_client/test/zone_changes_test.dart`.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { applyPrefsChanges } from './settings_cache';
import { zonesChanged, zonesLeft } from './zone_changes';

const zone = (lat: number, radius_m = 200) => ({ lat, lng: 0, radius_m });
const edit = (from: number[], next: number[]) => ({
	privacy_zones: next.map((l) => zone(l)),
	privacy_zones_from: from.map((l) => zone(l)),
});
const lats = (zones: unknown) => (zones as { lat: number }[]).map((z) => z.lat);

test('a list edited from an old copy keeps zones added and removed elsewhere', () => {
	const bag = { privacy_zones: [zone(1), zone(7)] };
	const next = applyPrefsChanges(bag, edit([1, 2], [1, 2, 8]));
	assert.deepEqual(lats(next.privacy_zones), [1, 7, 8]);
	assert.equal('privacy_zones_from' in next, false);
	assert.deepEqual(lats(applyPrefsChanges(bag, edit([1], [])).privacy_zones), [7]);
});

test('an edited zone is kept when it was removed elsewhere', () => {
	assert.deepEqual(zonesChanged([], [zone(1)], [zone(1, 300)]), [zone(1, 300)]);
});

test('a list without the one it was edited from replaces the setting', () => {
	assert.deepEqual(lats(applyPrefsChanges({ privacy_zones: [zone(7)] }, { privacy_zones: [zone(8)] }).privacy_zones), [8]);
});

test('a radius under 100 m, or none, is 100 m, and a zone stored twice is one', () => {
	const held = [{ lat: 1, lng: 0 }, zone(2, 50), zone(3), zone(3)];
	assert.deepEqual(zonesChanged(held, [zone(1, 100), zone(2, 100)], []), [zone(3)]);
});

test('an older unsent edit keeps what a newer stored one did not undo', () => {
	assert.deepEqual(zonesLeft(edit([1], [1, 7]), edit([1, 7], [1, 7, 8])), edit([1], [1, 7]));
	assert.equal(zonesLeft(edit([1], [1, 7]), edit([1, 7], [1])), null);
	assert.equal(zonesLeft(edit([1, 7], [1]), edit([1], [1, 7])), null);
	assert.deepEqual(zonesLeft({ privacy_zones: [zone(7), zone(9)] }, edit([7, 9], [7])), {
		privacy_zones: [zone(7)],
		privacy_zones_from: [],
	});
});
