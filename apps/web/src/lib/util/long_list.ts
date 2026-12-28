import { fold } from '../segments/catalogue_browse.ts';

// Which rows of a long list are drawn. A race of several thousand runners drew
// every one of them, and drew them again on each refresh (decisions § 3511).
// The list keeps its order and each row its true place in it, so a row drawn
// from far down still says it is 3,412th.

/// Rows drawn at first; each "Show more" doubles what is drawn, so the end of
/// a field of 5,000 is six presses away.
export const LONG_LIST_FIRST = 100;

/// How far behind the clock a row off the screen may run. It still moves: a
/// screen reader and find-in-page reach rows nobody has scrolled to.
export const OFF_SCREEN_TICK_MS = 30_000;

export interface DrawnRow<T> {
	item: T;
	/// Its place in the whole list, from 0.
	index: number;
	/// Drawn from past the cut because it is pinned.
	held: boolean;
}

export interface DrawnRows<T> {
	rows: DrawnRow<T>[];
	/// How many match the search: all of them when there is none.
	matched: number;
	/// How many the next "Show more" adds: 0 when every match is drawn.
	next: number;
}

export function drawRows<T>(
	items: readonly T[],
	opts: {
		limit: number;
		query: string;
		textOf: (item: T) => string;
		isPinned: (item: T) => boolean;
	},
): DrawnRows<T> {
	const needle = fold(opts.query.trim());
	const rows: DrawnRow<T>[] = [];
	let matched = 0;
	let next = 0;
	for (const [index, item] of items.entries()) {
		if (needle !== '' && !fold(opts.textOf(item)).includes(needle)) continue;
		const held = matched >= opts.limit;
		matched++;
		if (!held || opts.isPinned(item)) rows.push({ item, index, held });
		else if (matched <= opts.limit * 2) next++;
	}
	return { rows, matched, next };
}

/// The clock a row reads its age from: every tick while it is on the screen,
/// and `OFF_SCREEN_TICK_MS` steps of it otherwise.
export function steppedClock(nowMs: number): number {
	return Math.floor(nowMs / OFF_SCREEN_TICK_MS) * OFF_SCREEN_TICK_MS;
}
