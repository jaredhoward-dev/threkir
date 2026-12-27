import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';
import type { PlaceLookupOutcome } from '../routes/geocoding_math.ts';
import { clubAreaSearchLost, clubPointFrom } from './club_place.ts';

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

test('ClubEditor offers another try and a way to create the club anyway', () => {
	const src = read('../components/ClubEditor.svelte');
	assert.match(src, /point === 'unavailable'[\s\S]*?placeOutage = true;\s*return;/);
	assert.match(src, /handsFocus\(\(\) => submit\(\)[\s\S]{0,160}data-testid="club-place-retry"/);
	assert.match(src, /submit\(undefined, true\)[\s\S]{0,160}data-testid="club-place-skip"/);
});

test('the club list says when its search lost the area half', () => {
	const src = read('../components/SocialClubs.svelte');
	assert.match(src, /areaSearchLost = 'areaSearchLost' in result && result\.areaSearchLost/);
	assert.match(src, /m\('socialClubs\.areaSearchLost'\)/);
});
