/// The pure half of the event editor's "Runs a park course" picker (issue
/// #1627, decisions § 3023): what a search may send, how the two result sets
/// become one list, and how the server's refusal of a course that is not live
/// is recognised. The reads are in `event_park_course_read.ts`.

import type { EventCategory } from '../types';
import { isAthleticCategory } from './event_category';

export interface ParkCourseOption {
	id: string;
	name: string;
	parkName: string;
	distanceM: number;
	status: string;
}

export interface ParkCourseOptionRow {
	id: string;
	status: string;
	parks: { name: string } | null;
	global_segments: { name: string; distance_m: number } | null;
}

export const PARK_COURSE_SEARCH_MIN_CHARS = 2;
export const PARK_COURSE_SEARCH_LIMIT = 20;
/// Each read takes more than the list shows: the rows come back unordered and
/// the ranking happens after, so a cut at the shown length could drop the
/// course whose name starts with the query.
export const PARK_COURSE_SEARCH_FETCH = 200;

/// The `ilike` pattern for what the host typed, or null when it is too short
/// to search on. `%`, `_` and the escape character match themselves.
export function parkCourseSearchPattern(query: string): string | null {
	const q = query.trim();
	if (q.length < PARK_COURSE_SEARCH_MIN_CHARS) return null;
	return `%${q.replace(/[\\%_]/g, (c) => `\\${c}`)}%`;
}

/// Null for a course whose park or segment the reader cannot see: RLS hides a
/// staged park and a pulled segment, and such a course is not live.
export function parkCourseOptionFromRow(row: ParkCourseOptionRow): ParkCourseOption | null {
	if (!row.parks || !row.global_segments) return null;
	return {
		id: row.id,
		name: row.global_segments.name,
		parkName: row.parks.name,
		distanceM: row.global_segments.distance_m,
		status: row.status,
	};
}

/// A course the picker may offer: the client's copy of the trigger's rule for
/// the one part a reader can see (`events_park_course_live`).
export function parkCourseIsPickable(option: ParkCourseOption): boolean {
	return option.status !== 'closed';
}

function rank(option: ParkCourseOption, needle: string): number {
	const name = option.name.toLowerCase();
	if (name.startsWith(needle)) return 0;
	if (name.includes(needle)) return 1;
	return 2;
}

/// One list from the courses matched by name and the courses matched by park:
/// each course once, closed ones dropped, a name that starts with the query
/// first, then a name that contains it, then the park matches; by name within
/// each.
export function mergeParkCourseOptions(
	byCourse: readonly ParkCourseOption[],
	byPark: readonly ParkCourseOption[],
	query: string,
	limit: number = PARK_COURSE_SEARCH_LIMIT,
): ParkCourseOption[] {
	const needle = query.trim().toLowerCase();
	const seen = new Map<string, ParkCourseOption>();
	for (const o of [...byCourse, ...byPark]) {
		if (parkCourseIsPickable(o) && !seen.has(o.id)) seen.set(o.id, o);
	}
	return [...seen.values()]
		.sort(
			(a, b) =>
				rank(a, needle) - rank(b, needle) ||
				a.name.localeCompare(b.name) ||
				a.parkName.localeCompare(b.parkName) ||
				a.id.localeCompare(b.id),
		)
		.slice(0, limit);
}

/// The `park_course_id` a save writes: the picked course on an athletic event,
/// null otherwise, so a course picked before the category changed is not kept.
export function parkCourseIdForSave(category: EventCategory, pickedId: string): string | null {
	return isAthleticCategory(category) && pickedId ? pickedId : null;
}

/// Whether a failed event write is the trigger refusing a course that is not
/// live (SQLSTATE 23514, message `event_park_course_not_live`). The code alone
/// is not enough: every CHECK on `events` raises 23514 too.
export function isParkCourseNotLiveError(e: unknown): boolean {
	if (!e || typeof e !== 'object') return false;
	const { code, message } = e as { code?: unknown; message?: unknown };
	return code === '23514' && typeof message === 'string' && message.includes('event_park_course_not_live');
}
