import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';
import type { PlaceLookupOutcome } from '../routes/geocoding_math.ts';
import { clubAreaSearchLost, clubPlaceFields, clubPointFrom } from './club_place.ts';

const found: PlaceLookupOutcome = {
	status: 'ok',
	place: { name: 'Richmond', center: { lng: -77.43, lat: 37.54 }, radiusM: 20_000, placeType: 'place' },
};
const noMatch: PlaceLookupOutcome = { status: 'ok', place: null };
const outage: PlaceLookupOutcome = { status: 'unavailable' };
const tooShort: PlaceLookupOutcome = { status: 'too_short' };

const read = (path: string) => readFileSync(new URL(path, import.meta.url), 'utf8');

test('a new club is stored at the place found, longitude first', () => {
	assert.equal(clubPointFrom(found), 'SRID=4326;POINT(-77.43 37.54)');
});

test('an outage reads differently from no match when a club is created', () => {
	assert.equal(clubPointFrom(outage), 'unavailable');
	assert.equal(clubPointFrom({ status: 'aborted' }), 'unavailable', 'a lookup that ran out of time is not "no such place"');
	assert.equal(clubPointFrom(noMatch), undefined);
	assert.equal(clubPointFrom(tooShort), undefined);
});

test('a club search lost its area half on an outage, not on no match', () => {
	assert.equal(clubAreaSearchLost(outage, false), true);
	assert.equal(clubAreaSearchLost(outage, true), true);
	assert.equal(clubAreaSearchLost(noMatch, false), false);
	assert.equal(clubAreaSearchLost(found, false), false);
});

test('a failed search loses the area half only when there was an area', () => {
	assert.equal(clubAreaSearchLost(found, true), true);
	assert.equal(clubAreaSearchLost(noMatch, true), false);
	assert.equal(clubAreaSearchLost(tooShort, true), false);
});

test('ClubEditor offers another try and a way to save the club anyway', () => {
	const src = read('../components/ClubEditor.svelte');
	assert.match(src, /place === 'unavailable'[\s\S]*?placeOutage = true;\s*return;/);
	assert.match(src, /handsFocus\(\(\) => submit\(\)[\s\S]{0,160}data-testid="club-place-retry"/);
	assert.match(src, /submit\(undefined, true\)[\s\S]{0,160}data-testid="club-place-skip"/);
});

test('the club list says when its search lost the area half', () => {
	const src = read('../components/SocialClubs.svelte');
	assert.match(src, /areaSearchLost = result\.areaSearchLost/);
	assert.match(src, /m\('socialClubs\.areaSearchLost'\)/);
});

const POINT = 'SRID=4326;POINT(-77.43 37.54)';

async function placeFields(
	typed: string,
	saved: string | null,
	outcome: PlaceLookupOutcome,
	{ withoutPlace = false, lacksPoint = false } = {},
) {
	const lookups: string[] = [];
	const fields = await clubPlaceFields({
		typed,
		saved,
		withoutPlace,
		lacksPoint: async () => lacksPoint,
		lookup: async (label) => {
			lookups.push(label);
			return outcome;
		},
	});
	return { fields, lookups };
}

test('a new or changed place is looked up by its trimmed name and written with its point', async () => {
	for (const saved of [null, 'Leeds']) {
		assert.deepEqual(await placeFields(' Richmond ', saved, found), {
			fields: { location_label: 'Richmond', location_point: POINT },
			lookups: ['Richmond'],
		});
	}
});

test('a changed place with no match drops the old point', async () => {
	for (const outcome of [noMatch, tooShort]) {
		const { fields } = await placeFields('Nowhere', 'Leeds', outcome);
		assert.deepEqual(fields, { location_label: 'Nowhere', location_point: null });
	}
});

test('a cleared place drops the old point without a lookup', async () => {
	assert.deepEqual(await placeFields('  ', 'Leeds', found), {
		fields: { location_label: null, location_point: null },
		lookups: [],
	});
});

test('an outage on a new or changed place asks, and going on anyway drops the old point', async () => {
	for (const saved of [null, 'Leeds']) {
		assert.equal((await placeFields('Richmond', saved, outage)).fields, 'unavailable');
		assert.deepEqual(await placeFields('Richmond', saved, outage, { withoutPlace: true }), {
			fields: { location_label: 'Richmond', location_point: null },
			lookups: [],
		});
	}
});

test('a place left alone is neither looked up nor written when the club has its point', async () => {
	assert.deepEqual(await placeFields(' Leeds ', 'Leeds', found), { fields: {}, lookups: [] });
	assert.deepEqual(await placeFields('', null, found, { lacksPoint: true }), {
		fields: {},
		lookups: [],
	});
});

test('a place left alone on a club with no point gets one, and never asks', async () => {
	assert.deepEqual(await placeFields('Richmond', 'Richmond', found, { lacksPoint: true }), {
		fields: { location_label: 'Richmond', location_point: POINT },
		lookups: ['Richmond'],
	});
	for (const outcome of [noMatch, outage]) {
		const { fields } = await placeFields('Richmond', 'Richmond', outcome, { lacksPoint: true });
		assert.deepEqual(fields, {});
	}
});

test('updateClub never writes a place name without a point beside it', () => {
	const src = read('../core/data.ts');
	const body = src.slice(src.indexOf('export async function updateClub('));
	assert.match(
		body.slice(0, body.indexOf('\n}\n')),
		/if \('location_label' in clean\) clean\.location_point \?\?= null;[\s\S]*\.update\(clean\)/,
	);
});

test('ClubEditor closed during the lookup saves nothing', () => {
	const src = read('../components/ClubEditor.svelte');
	assert.match(src, /onDestroy\(\(\) => \(closed = true\)\)/);
	assert.match(src, /await clubPlaceFields\([\s\S]*?\}\);\s*if \(closed\) return;/);
});
