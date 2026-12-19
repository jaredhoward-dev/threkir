/// The reads behind the event editor's "Runs a park course" picker (issue
/// #1627): a name search over the listed courses and the one course an event
/// already names. A staged park's courses and a pulled segment's course are
/// hidden by RLS, so the inner joins drop them here.

import type { SupabaseClient } from '@supabase/supabase-js';
import type { AppDatabase } from '../core/database';
import { literalSubstringPattern } from '../core/keyset_page';
import { TABLES } from '../core/schema';
import { dbError } from '../core/supabase_error';
import {
	PARK_COURSE_SEARCH_FETCH,
	mergeParkCourseOptions,
	parkCourseOptionFromRow,
	parkCourseSearchTerm,
	type ParkCourseOption,
} from './event_park_course_picker';

const OPTION_COLS = 'id, status, parks!inner(name), global_segments!inner(name, distance_m)' as const;

/// Courses whose name or whose park's name contains the query, closed ones
/// left out. An empty list for a query too short to search on. Throws on a
/// failed read.
export async function searchParkCoursesForEvent(
	client: SupabaseClient<AppDatabase>,
	query: string,
): Promise<ParkCourseOption[]> {
	const term = parkCourseSearchTerm(query);
	if (!term) return [];
	const pattern = literalSubstringPattern(term);
	const [byCourse, byPark] = await Promise.all([
		client
			.from(TABLES.park_courses)
			.select(OPTION_COLS)
			.neq('status', 'closed')
			.regexIMatch('global_segments.name', pattern)
			.limit(PARK_COURSE_SEARCH_FETCH),
		client
			.from(TABLES.park_courses)
			.select(OPTION_COLS)
			.neq('status', 'closed')
			.regexIMatch('parks.name', pattern)
			.limit(PARK_COURSE_SEARCH_FETCH),
	]);
	if (byCourse.error) throw dbError(byCourse.error);
	if (byPark.error) throw dbError(byPark.error);
	const options = (rows: typeof byCourse.data) =>
		rows.flatMap((r) => {
			const o = parkCourseOptionFromRow(r);
			return o ? [o] : [];
		});
	return mergeParkCourseOptions(options(byCourse.data), options(byPark.data), query);
}

/// The course an event names, whatever its status now, or null when the
/// reader can no longer see it. Throws on a failed read.
export async function fetchParkCourseOption(
	client: SupabaseClient<AppDatabase>,
	id: string,
): Promise<ParkCourseOption | null> {
	const { data, error } = await client
		.from(TABLES.park_courses)
		.select(OPTION_COLS)
		.eq('id', id)
		.maybeSingle();
	if (error) throw dbError(error);
	return data ? parkCourseOptionFromRow(data) : null;
}
