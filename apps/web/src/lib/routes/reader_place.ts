import { MAP_ARROW_INK, MAP_ARROW_OUTLINE, MAP_READER_PLACE } from './basemap_contrast.ts';

/** The dot a map's Show my location leaves at the reader's place: blue,
 *  ringed white and edged navy (`basemap_contrast.test.ts` grades the three
 *  on every ground). A MapLibre marker's element. */
export function readerPlaceElement(): HTMLDivElement {
	const dot = document.createElement('div');
	dot.dataset.testid = 'map-reader-place';
	dot.style.width = '16px';
	dot.style.height = '16px';
	dot.style.borderRadius = '50%';
	dot.style.background = MAP_READER_PLACE;
	dot.style.border = `3px solid ${MAP_ARROW_OUTLINE}`;
	dot.style.boxShadow = `0 0 0 1px ${MAP_ARROW_INK}`;
	dot.style.pointerEvents = 'none';
	return dot;
}
