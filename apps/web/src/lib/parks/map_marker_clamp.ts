/**
 * How far to slide a map marker's chip sideways so it stays inside the map
 * (decisions § 2662, issue #1508). A marker is a chip over a stem and a dot;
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
