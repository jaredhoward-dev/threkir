import { test } from 'node:test';
import { strict as assert } from 'node:assert';
import {
	NEAR_YOU_DEFAULT_RADIUS_KM,
	NEAR_YOU_RADII_KM,
	checklistUnits,
	collectionProgress,
	NEAR_YOU_PLACE_REACH_M,
	nearYouPlaceBias,
	nearYouPlaces,
	parkPoints,
	parksNear,
	partOfCollections,
	progressFromRows,
	tickedParkIds,
	type CollectionTickRow,
	type CollectionUnitRow,
	type UnitPark,
} from './park_collections.ts';

const park = (id: string, name: string, unitName: string | null = null, lat: number | null = null, lng: number | null = null): UnitPark => ({
	id,
	name,
	slug: id,
	region_code: 'US-VA',
	unit_name: unitName,
	centroid_lat: lat,
	centroid_lng: lng,
});

const unit = (unitKey: string, parkId: string, open = true, collection = 'c1'): CollectionUnitRow => ({
	collection_id: collection,
	collection_slug: collection,
	unit_key: unitKey,
	park_id: parkId,
	has_open_course: open,
});

const tick = (unitKey: string, parkId: string, doneAt: string, collection = 'c1'): CollectionTickRow => ({
	collection_id: collection,
	unit_key: unitKey,
	park_id: parkId,
	done_at: doneAt,
});

const parks = [
	park('yell-1', 'Old Faithful, Yellowstone', 'Yellowstone'),
	park('yell-2', 'Canyon, Yellowstone', 'Yellowstone'),
	park('shen', 'Shenandoah'),
	park('acad', 'Acadia'),
];
const units = [unit('nps:yell', 'yell-1'), unit('nps:yell', 'yell-2'), unit('park:shen', 'shen'), unit('park:acad', 'acad', false)];

test('checklistUnits folds rows that share a unit key into one named unit', () => {
	const list = checklistUnits('c1', units, parks);
	assert.deepEqual(
		list.map((u) => [u.unitKey, u.name, u.parks.length, u.hasOpenCourse]),
		[
			['park:acad', 'Acadia', 1, false],
			['park:shen', 'Shenandoah', 1, true],
			['nps:yell', 'Yellowstone', 2, true],
		],
	);
});

test('checklistUnits orders units by name without regard to case, the same on every platform', () => {
	const list = checklistUnits(
		'c1',
		[unit('park:z', 'z'), unit('park:a', 'a'), unit('park:m', 'm')],
		[park('z', 'zion'), park('a', 'Acadia'), park('m', 'mammoth cave')],
	);
	assert.deepEqual(
		list.map((u) => u.name),
		['Acadia', 'mammoth cave', 'zion'],
	);
});

test('checklistUnits ignores other collections and parks it was not given', () => {
	const list = checklistUnits('c1', [...units, unit('park:x', 'x'), unit('park:shen', 'shen', true, 'c2')], parks);
	assert.deepEqual(list.map((u) => u.unitKey), ['park:acad', 'park:shen', 'nps:yell']);
});

test('a tick marks its unit and links the park it was earned in, earliest first', () => {
	const list = checklistUnits('c1', units, parks, [
		tick('nps:yell', 'yell-2', '2026-06-02T10:00:00Z'),
		tick('nps:yell', 'yell-1', '2026-05-01T10:00:00Z'),
		tick('park:shen', 'shen', '2026-07-01T10:00:00Z', 'c2'),
	]);
	const yell = list.find((u) => u.unitKey === 'nps:yell')!;
	assert.equal(yell.doneAt, '2026-05-01T10:00:00Z');
	assert.equal(yell.linkPark?.id, 'yell-1');
	assert.equal(list.find((u) => u.unitKey === 'park:shen')!.doneAt, null);
	assert.equal(list.find((u) => u.unitKey === 'park:shen')!.linkPark?.id, 'shen');
});

test('collectionProgress leaves a closed unit out of the total unless it is done', () => {
	assert.deepEqual(collectionProgress(checklistUnits('c1', units, parks)), { done: 0, total: 2 });
	const done = checklistUnits('c1', units, parks, [tick('park:acad', 'acad', '2026-01-01T00:00:00Z')]);
	assert.deepEqual(collectionProgress(done), { done: 1, total: 3 });
});

test('progressFromRows matches collectionProgress without the parks', () => {
	const ticks = [tick('nps:yell', 'yell-1', '2026-05-01T10:00:00Z'), tick('park:acad', 'acad', '2026-01-01T00:00:00Z')];
	assert.deepEqual(progressFromRows('c1', units, ticks), collectionProgress(checklistUnits('c1', units, parks, ticks)));
	assert.deepEqual(progressFromRows('c1', units, ticks), { done: 2, total: 3 });
	assert.deepEqual(progressFromRows('c2', units, ticks), { done: 0, total: 0 });
});

test('partOfCollections names the collections a park is in, with progress', () => {
	const collections = [
		{ id: 'c1', slug: 'national-parks', title: 'National parks' },
		{ id: 'c2', slug: 'virginia', title: 'Virginia parks' },
	];
	const all = [...units, unit('park:shen', 'shen', true, 'c2')];
	const ticks = [tick('park:shen', 'shen', '2026-03-01T00:00:00Z'), tick('park:shen', 'shen', '2026-03-01T00:00:00Z', 'c2')];
	assert.deepEqual(partOfCollections('shen', collections, all, ticks), [
		{ slug: 'national-parks', title: 'National parks', progress: { done: 1, total: 2 } },
		{ slug: 'virginia', title: 'Virginia parks', progress: { done: 1, total: 1 } },
	]);
	assert.deepEqual(partOfCollections('yell-2', collections, all, ticks), [
		{ slug: 'national-parks', title: 'National parks', progress: { done: 1, total: 2 } },
	]);
	assert.deepEqual(partOfCollections('nowhere', collections, all, ticks), []);
});

test('parksNear filters by the radius, nearest first, skipping parks with no centroid', () => {
	const near = [
		park('a', 'A', null, 37.54, -77.43),
		park('b', 'B', null, 37.9, -77.43),
		park('c', 'C', null, 39.0, -77.43),
		park('d', 'D'),
	];
	const richmond = { lat: 37.54, lng: -77.43 };
	assert.deepEqual(parksNear(near, richmond, 50).map((n) => n.park.id), ['a', 'b']);
	assert.deepEqual(parksNear(near, richmond, 25).map((n) => n.park.id), ['a']);
	assert.deepEqual(parksNear(near, richmond, 200).map((n) => n.park.id), ['a', 'b', 'c']);
	const b = parksNear(near, richmond, 50)[1]!;
	assert.ok(b.distanceM > 39_000 && b.distanceM < 41_000, `expected ~40 km, got ${b.distanceM}`);
});

test('the radii are the four offered, default 50', () => {
	assert.deepEqual([...NEAR_YOU_RADII_KM], [25, 50, 100, 200]);
	assert.ok((NEAR_YOU_RADII_KM as readonly number[]).includes(NEAR_YOU_DEFAULT_RADIUS_KM));
});

test('tickedParkIds names the done parks, once each, in a collection or not', () => {
	const ids = tickedParkIds([
		{ park_id: 'yell-1', done_at: '2026-05-01T10:00:00Z' },
		{ park_id: 'yell-1', done_at: '2026-05-01T10:00:00Z' },
		{ park_id: 'fall-line-trail', done_at: '2026-07-01T10:00:00Z' },
	]);
	assert.deepEqual([...ids].sort(), ['fall-line-trail', 'yell-1']);
	assert.equal(tickedParkIds([]).size, 0);
});

test('parkPoints keeps each park with a centroid, in order', () => {
	assert.deepEqual(parkPoints([park('a', 'A', null, 37.5, -77.4), park('b', 'B'), park('c', 'C', null, 38, -78)]), [
		{ lat: 37.5, lng: -77.4 },
		{ lat: 38, lng: -78 },
	]);
});

test('nearYouPlaces offers only places with a park within reach, one per name, at most three', () => {
	const parks = [park('a', 'A', null, 37.54, -77.43), park('b', 'B')];
	const places = [
		{ name: 'Richmond, Virginia, United States', lat: 37.54, lng: -77.44 },
		{ name: 'Richmond, North Yorkshire, United Kingdom', lat: 54.4, lng: -1.74 },
		{ name: 'richmond, virginia, united states', lat: 37.55, lng: -77.45 },
		{ name: 'Petersburg, Virginia', lat: 37.23, lng: -77.4 },
		{ name: 'Charlottesville, Virginia', lat: 38.03, lng: -78.48 },
		{ name: 'Roanoke, Virginia', lat: 37.27, lng: -79.94 },
	];
	assert.deepEqual(
		nearYouPlaces(places, parks).map((p) => p.name),
		['Richmond, Virginia, United States', 'Petersburg, Virginia', 'Charlottesville, Virginia'],
	);
	assert.deepEqual(nearYouPlaces(places, [park('b', 'B')]), [], 'no park with a point: nothing to offer');
});

test('nearYouPlaces reaches as far as the largest radius and no further', () => {
	assert.equal(NEAR_YOU_PLACE_REACH_M, Math.max(...NEAR_YOU_RADII_KM) * 1000);
	const parks = [park('a', 'A', null, 37.54, -77.43)];
	// 111.32 km to a degree of latitude, due north of the only park.
	const at = (km: number, name: string) => ({ name, lat: 37.54 + km / 111.32, lng: -77.43 });
	assert.deepEqual(
		nearYouPlaces([at(300, 'Three hundred km'), at(150, 'One fifty km')], parks).map((p) => p.name),
		['One fifty km'],
		'a place whose nearest park is past every radius is not offered',
	);
});

test('nearYouPlaceBias holds the lookup to the parks\' countries and ranks near their centre', () => {
	const bias = nearYouPlaceBias([park('a', 'A', null, 37, -77), park('b', 'B', null, 39, -79), park('c', 'C')], 'en-GB');
	assert.deepEqual(bias.countries, ['gb', 'us']);
	assert.deepEqual(bias.proximity, { lat: 38, lng: -78 });
	assert.deepEqual(nearYouPlaceBias([], null), {});
});
