import { MAP_ARROW_INK, MAP_ARROW_OUTLINE, MAP_READER_PLACE } from './basemap_contrast.ts';

/** The reader's place as a locate found it: where, and the browser's
 *  accuracy radius in metres (0 when it gave none). */
export type ReaderFix = { lat: number; lng: number; accuracyM: number };

/** WGS84 equatorial circumference, the Web Mercator world's width in metres. */
const EARTH_CIRCUMFERENCE_M = 40_075_016.686;
/** MapLibre's tile size: the world is `512 * 2^zoom` pixels wide. */
const MAPLIBRE_TILE_PX = 512;
/** The largest ring drawn. A ring wider than any screen reads the same as
 *  this one, and a DOM circle tens of thousands of pixels across costs
 *  every frame of a zoom. */
export const ACCURACY_RING_MAX_PX = 4096;

/** Metres one screen pixel spans at a latitude and MapLibre zoom. */
export function metresPerPixel(lat: number, zoom: number): number {
	return (EARTH_CIRCUMFERENCE_M * Math.cos((lat * Math.PI) / 180)) / (MAPLIBRE_TILE_PX * 2 ** zoom);
}

/** The accuracy ring's diameter in pixels: the radius in metres, as the
 *  phone's `CircleMarker(useRadiusInMeter: true)` draws it, scaled to the
 *  zoom. 0 for no accuracy, as the phone draws no ring; capped at
 *  `ACCURACY_RING_MAX_PX`. */
export function accuracyRingPx(accuracyM: number, lat: number, zoom: number): number {
	if (!(accuracyM > 0) || !Number.isFinite(accuracyM)) return 0;
	return Math.min(ACCURACY_RING_MAX_PX, (2 * accuracyM) / metresPerPixel(lat, zoom));
}

/** The dot a map's Show my location leaves at the reader's place: blue,
 *  ringed white and edged navy (`basemap_contrast.test.ts` grades the three
 *  on every ground), over its accuracy ring in metres, which
 *  `sizeReaderPlaceRing` sizes. A MapLibre marker's element; the ring is
 *  centred on the dot and drawn under it, outside the element's box, so the
 *  marker anchors on the dot alone. */
export function readerPlaceElement(): HTMLDivElement {
	const place = document.createElement('div');
	place.dataset.testid = 'map-reader-place';
	place.style.position = 'relative';
	place.style.width = '16px';
	place.style.height = '16px';
	place.style.pointerEvents = 'none';

	const ring = document.createElement('div');
	ring.dataset.testid = 'map-reader-place-ring';
	ring.style.position = 'absolute';
	ring.style.left = '50%';
	ring.style.top = '50%';
	ring.style.transform = 'translate(-50%, -50%)';
	ring.style.boxSizing = 'border-box';
	ring.style.borderRadius = '50%';
	ring.style.background = `color-mix(in srgb, ${MAP_READER_PLACE} 15%, transparent)`;
	ring.style.border = `1px solid color-mix(in srgb, ${MAP_READER_PLACE} 40%, transparent)`;
	ring.style.display = 'none';

	const dot = document.createElement('div');
	dot.style.position = 'relative';
	dot.style.boxSizing = 'border-box';
	dot.style.width = '16px';
	dot.style.height = '16px';
	dot.style.borderRadius = '50%';
	dot.style.background = MAP_READER_PLACE;
	dot.style.border = `3px solid ${MAP_ARROW_OUTLINE}`;
	dot.style.boxShadow = `0 0 0 1px ${MAP_ARROW_INK}`;

	place.append(ring, dot);
	return place;
}

/** Sizes the ring inside a `readerPlaceElement` for a fix at a zoom; no
 *  accuracy hides it. */
export function sizeReaderPlaceRing(element: HTMLElement, fix: ReaderFix, zoom: number): void {
	const ring = element.querySelector<HTMLElement>('[data-testid="map-reader-place-ring"]');
	if (!ring) return;
	const px = accuracyRingPx(fix.accuracyM, fix.lat, zoom);
	ring.style.display = px > 0 ? 'block' : 'none';
	ring.style.width = `${px}px`;
	ring.style.height = `${px}px`;
}

/** The parts of a MapLibre map and marker the reader's place uses. */
export type ReaderPlaceMap = {
	getZoom(): number;
	on(type: 'zoom', listener: () => void): unknown;
	off(type: 'zoom', listener: () => void): unknown;
};
export type ReaderPlaceMarker = {
	setLngLat(at: [number, number]): unknown;
	getElement(): HTMLElement;
	remove(): unknown;
};

/** The reader's place on one map: the dot at the latest fix, its ring
 *  resized on every zoom. `show` moves it; `remove` takes it and its
 *  listener off. */
export type ReaderPlace = { show(fix: ReaderFix): void; remove(): void };

export function readerPlace(map: ReaderPlaceMap, marker: ReaderPlaceMarker): ReaderPlace {
	let fix: ReaderFix | null = null;
	const resize = () => {
		if (fix) sizeReaderPlaceRing(marker.getElement(), fix, map.getZoom());
	};
	map.on('zoom', resize);
	return {
		show(next) {
			fix = next;
			marker.setLngLat([next.lng, next.lat]);
			resize();
		},
		remove() {
			map.off('zoom', resize);
			marker.remove();
		},
	};
}
