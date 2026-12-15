// The reader's-place accuracy ring is sized in metres at the map's zoom, as
// the phone's CircleMarker(useRadiusInMeter: true) draws it (decisions § 2978).
//
// Invocation:
//   npx tsx --test src/lib/routes/reader_place.test.ts

import { test } from 'node:test';
import assert from 'node:assert/strict';
import {
	ACCURACY_RING_MAX_PX,
	accuracyRingPx,
	metresPerPixel,
	readerPlace,
	sizeReaderPlaceRing,
	type ReaderPlaceMap,
} from './reader_place.ts';

const close = (actual: number, expected: number, tolerance: number) =>
	assert.ok(Math.abs(actual - expected) <= tolerance, `${actual} is not within ${tolerance} of ${expected}`);

test('metresPerPixel: the equator at zoom 0 spans the world in 512 px, and halves per zoom step', () => {
	close(metresPerPixel(0, 0), 40_075_016.686 / 512, 1e-6);
	close(metresPerPixel(0, 1), metresPerPixel(0, 0) / 2, 1e-6);
	close(metresPerPixel(0, 15), 2.388657133911758, 1e-9);
});

test('metresPerPixel: a pixel spans cos(lat) as much ground away from the equator', () => {
	close(metresPerPixel(60, 10), metresPerPixel(0, 10) / 2, 1e-9);
});

test('accuracyRingPx: the diameter is twice the radius over metres per pixel', () => {
	// 20 m at the equator, zoom 15: 40 / 2.3887 = 16.75 px.
	close(accuracyRingPx(20, 0, 15), 40 / 2.388657133911758, 1e-9);
	// One zoom step in doubles it.
	close(accuracyRingPx(20, 0, 16), 2 * accuracyRingPx(20, 0, 15), 1e-9);
	// The same 20 m at 60 degrees north is twice as many pixels.
	close(accuracyRingPx(20, 60, 15), 2 * accuracyRingPx(20, 0, 15), 1e-9);
});

test('accuracyRingPx: no accuracy draws no ring, as the phone draws none', () => {
	for (const none of [0, -5, Number.NaN, Number.POSITIVE_INFINITY]) assert.equal(accuracyRingPx(none, 51.5, 14), 0);
});

test('accuracyRingPx: a ring wider than any screen is capped', () => {
	assert.equal(accuracyRingPx(5_000, 0, 20), ACCURACY_RING_MAX_PX);
	assert.ok(accuracyRingPx(5_000, 0, 8) < ACCURACY_RING_MAX_PX);
});

type Style = Record<string, string>;
function fakePlace() {
	const ring = { style: {} as Style };
	const element = {
		querySelector: (selector: string) => (selector === '[data-testid="map-reader-place-ring"]' ? ring : null),
	} as unknown as HTMLElement;
	return { element, ring };
}

test('sizeReaderPlaceRing: shows the ring at its size, and hides it with no accuracy', () => {
	const { element, ring } = fakePlace();
	sizeReaderPlaceRing(element, { lat: 0, lng: 0, accuracyM: 20 }, 15);
	assert.equal(ring.style.display, 'block');
	assert.equal(ring.style.width, `${accuracyRingPx(20, 0, 15)}px`);
	assert.equal(ring.style.height, ring.style.width);
	sizeReaderPlaceRing(element, { lat: 0, lng: 0, accuracyM: 0 }, 15);
	assert.equal(ring.style.display, 'none');
});

test('readerPlace: moves the marker to the fix and resizes the ring on every zoom until removed', () => {
	const { element, ring } = fakePlace();
	let zoom = 12;
	const listeners = new Set<() => void>();
	const map: ReaderPlaceMap = {
		getZoom: () => zoom,
		on: (_type, fn) => listeners.add(fn),
		off: (_type, fn) => listeners.delete(fn),
	};
	const placed: [number, number][] = [];
	let removed = false;
	const place = readerPlace(map, {
		setLngLat: (at) => placed.push(at),
		getElement: () => element,
		remove: () => (removed = true),
	});

	place.show({ lat: 51.5, lng: -0.1, accuracyM: 30 });
	assert.deepEqual(placed, [[-0.1, 51.5]]);
	assert.equal(ring.style.width, `${accuracyRingPx(30, 51.5, 12)}px`);

	zoom = 16;
	for (const fn of listeners) fn();
	assert.equal(ring.style.width, `${accuracyRingPx(30, 51.5, 16)}px`);

	place.remove();
	assert.equal(removed, true);
	assert.equal(listeners.size, 0);
});
