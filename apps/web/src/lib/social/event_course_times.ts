import { fetchGroupProfiles } from '#lib/core/data.ts';
import { dbError } from '#lib/core/supabase_error.ts';
import { supabase } from '#lib/core/supabase.ts';
import {
	eventCourseDistanceM,
	eventCourseTimesFromRows,
	type EventCourseTime,
} from '#lib/social/event_park_course.ts';

export interface EventCourseTimeEntry extends EventCourseTime {
	name: string | null;
	avatarUrl: string | null;
}

/**
 * The course's length for an event that gives no distance of its own
 * (`event_distance_m`); null when the event has one, or nothing was derived.
 */
export async function fetchEventCourseDistanceM(
	eventId: string,
	ownDistanceM: number | null | undefined,
): Promise<number | null> {
	if (ownDistanceM != null) return null;
	const { data, error } = await supabase.rpc('event_distance_m', { p_event_id: eventId }, { get: true });
	if (error) throw dbError(error);
	return eventCourseDistanceM(ownDistanceM, data);
}

/**
 * Course times from one occurrence of a run (`event_course_times`), with the
 * runners' names. The server applies the window, the going list and the
 * reader's row security, so every row here is a run the reader may open.
 */
export async function fetchEventCourseTimes(
	eventId: string,
	instanceStart: string,
): Promise<EventCourseTimeEntry[]> {
	const { data, error } = await supabase.rpc(
		'event_course_times',
		{ p_event_id: eventId, p_instance: instanceStart },
		{ get: true },
	);
	if (error) throw dbError(error);
	const times = eventCourseTimesFromRows(data);
	if (times.length === 0) return [];
	const profiles = await fetchGroupProfiles(times.map((t) => t.userId));
	return times.map((t) => ({
		...t,
		name: profiles.get(t.userId)?.name ?? null,
		avatarUrl: profiles.get(t.userId)?.avatarUrl ?? null,
	}));
}
