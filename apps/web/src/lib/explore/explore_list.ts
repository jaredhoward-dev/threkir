// The list column of Explore under the Routes tab (issue #1642): on a wide
// screen the list is the page's content beside the map, so its rows are
// cards and its empty state is short. A phone keeps the map-first page and
// its sheet, whatever the link says.

/** The Routes tab view the list column stands in for. */
export type ListColumnView = 'routes' | 'segments';

/**
 * The view whose list column is drawn as cards, or null for the sheet's
 * plain rows: only a wide screen under the Routes tab has the column.
 */
export function listColumnView(wide: boolean, tabView: ListColumnView | null): ListColumnView | null {
	return wide ? tabView : null;
}

/**
 * What the column's empty state names: the nearest item of the view's own
 * layer. Another layer's nearest item is not offered in its place, and a
 * nearest read that failed or found nothing leaves null, a plain message.
 */
export function closestForView<T extends { layer: string; distanceM: number }>(
	view: ListColumnView,
	closest: readonly T[],
): T | null {
	let best: T | null = null;
	for (const c of closest) {
		if (c.layer !== view || !Number.isFinite(c.distanceM)) continue;
		if (!best || c.distanceM < best.distanceM) best = c;
	}
	return best;
}
