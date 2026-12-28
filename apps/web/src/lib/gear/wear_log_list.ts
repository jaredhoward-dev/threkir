import { compareOrdinal } from '../util/ordinal_compare.ts';

interface WearLogRow {
	id: string;
	gear_id: string;
	logged_on: string;
	created_at: string;
}

/// One pair's observations as read, plus the rows of [saved] that belong to it
/// and the read does not hold: a read sent before a save landed answers without
/// it. Another pair's rows are never let in. Newest first, as the read is.
export function withSavedWearLogs<T extends WearLogRow>(
	gearId: string,
	read: readonly T[],
	saved: readonly T[],
): T[] {
	const held = new Set(read.map((row) => row.id));
	const missing = saved.filter((row) => row.gear_id === gearId && !held.has(row.id));
	if (missing.length === 0) return [...read];
	return [...missing, ...read].sort(
		(a, b) => compareOrdinal(b.logged_on, a.logged_on) || compareOrdinal(b.created_at, a.created_at),
	);
}
