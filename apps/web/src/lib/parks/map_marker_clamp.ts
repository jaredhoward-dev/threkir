import type { ScreenPoint } from './park_map.ts';

/**
 * How far to slide a map marker's chip sideways so it stays inside the map
 * (decisions § 2663, issue #1508). A marker is a chip over a stem and a dot;
 * the dot stays on the park's true point and only the chip moves. The chip
 * is centred on the point when it fits, else pushed in to the margin from the
 * nearer edge. It never slides more than `maxShift`, which keeps the stem under the
 * chip, so a park whose point is off screen keeps its chip
 * off screen too rather than parking it at the edge with nothing under it.
 * A chip wider than the space between the margins is centred in the map.
 */
export function chipEdgeShift(
	anchorX: number,
	chipWidth: number,
	viewportWidth: number,
	margin: number,
	maxShift: number,
): number {
	const left = anchorX - chipWidth / 2;
	const lo = margin;
	const hi = viewportWidth - margin - chipWidth;
	const target = hi < lo ? (viewportWidth - chipWidth) / 2 : Math.min(hi, Math.max(lo, left));
	const limit = Math.max(0, maxShift);
	const shift = Math.min(limit, Math.max(-limit, target - left));
	return shift === 0 ? 0 : shift;
}

/**
 * The sizes a marker is built from, in step with the `.park-marker*` rules in
 * ParksMap.svelte: the chip is at most 10.5rem wide and at least the 48 px
 * tap target tall, its tallest content (the crowd's 2rem disc) padded by
 * 0.25rem each side inside a 1 px edge; the stem is 0.5rem, the dot 10 px.
 */
export const MARKER_SIZES = {
	chipMaxRem: 10.5,
	chipMinPx: 48,
	chipContentRem: 2.5,
	stemRem: 0.5,
	dotPx: 10,
	airPx: 8,
	stemInsetPx: 16,
};

/**
 * How near a chip's end its stem may sit, for a chip `chipHeight` tall: a
 * third of the height, 16 px on the 48 px chip. The chip is a pill whose
 * ends are half its height in radius, so the inset grows with it and the
 * stem always meets the underside at the same fraction of the rounding:
 * 1.4 px from flat on a 48 px chip, 2.4 px on the 82 px chip of a 32 px
 * root, where a fixed 16 px inset would sit 8.5 px up the curve (decisions
 * § 2663).
 */
export function stemInset(chipHeight: number): number {
	return (chipHeight * MARKER_SIZES.stemInsetPx) / MARKER_SIZES.chipMinPx;
}

/**
 * The screen box one marker may take at a root font size, for
 * `groupOverlapping`, and the widest and tallest its chip can be. Read from the root font
 * size, not fixed, so a reader who enlarges the browser's text gets boxes as
 * large as the chips they see and crowded parks still merge rather than
 * overlap (decisions § 2663).
 */
export function markerBox(rootFontPx: number): { width: number; height: number; chipWidth: number; chipHeight: number } {
	const s = MARKER_SIZES;
	const chipWidth = s.chipMaxRem * rootFontPx;
	const chipHeight = Math.max(s.chipMinPx, s.chipContentRem * rootFontPx + 2);
	return {
		width: chipWidth + s.airPx,
		height: chipHeight + s.stemRem * rootFontPx + s.dotPx + 2,
		chipWidth,
		chipHeight,
	};
}

/**
 * Where each marker's chip centre sits once `chipEdgeShift` has slid it in,
 * taking every chip at the widest a chip can be. Grouping reads these rather
 * than the raw points, so two chips that would meet only after sliding in
 * from an edge are merged like any other crowd. A real chip is never wider
 * than `chipWidth`, so it slides no further than this and stays inside the
 * box grouping placed (decisions § 2663).
 */
export function clampedCentres(
	points: readonly ScreenPoint[],
	chipWidth: number,
	viewportWidth: number,
	margin: number,
	stemInset: number,
): ScreenPoint[] {
	return points.map((p) => ({
		x: p.x + chipEdgeShift(p.x, chipWidth, viewportWidth, margin, chipWidth / 2 - stemInset),
		y: p.y,
	}));
}
