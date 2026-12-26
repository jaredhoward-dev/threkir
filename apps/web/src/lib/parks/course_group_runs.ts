// Upcoming group runs that name a park course (issue #1627, decisions § 3023,
// § 3028 and § 3339), for the course page and the park page. A group run is a
// club event or a runner's posted run (decisions § 2982) whose
// `events.park_course_id` is the course. The read is the
// `park_course_group_runs` RPC, which runs under the reader's own row
// security, so a signed-out reader gets public events of public clubs and a
// member also gets their club's members-only ones, and which leaves a posted
// run out while posted runs are off and when the reader and its host are
// blocked either way. A series is listed once, as its next occurrence not
// called off (`nextLiveInstance`, the `event_occurrence` pair), the way every
// other event list picks it.

import type { SupabaseClient } from '@supabase/supabase-js';
import type { AppDatabase } from '../core/database';
import type { Event } from '../types';
import { nextLiveInstance } from '../social/event_occurrence';
import { FEED_FOLLOWEE_CHUNK } from '../social/feed_merge';
import { eventPath } from '../social/group_run';

/** A page lists this many at first; a busy course stays one short block. */
export const COURSE_GROUP_RUNS_SHOWN = 5;

/** Each "Show more" press reveals up to this many. */
export const COURSE_GROUP_RUNS_PAGE = 10;

/** The most rows, and the most courses, one `park_course_group_runs` call covers. */
export const COURSE_GROUP_RUNS_READ_MAX = 100;

/** How many runs the next "Show more" press adds; 0 when nothing is left to show. */
export function courseGroupRunsMore(total: number, shown: number): number {
	return Math.max(0, Math.min(COURSE_GROUP_RUNS_PAGE, total - shown));
}

/** Whether a read met either server bound, so runs it does not hold may exist. */
export function courseGroupRunsCapped(rowCount: number, courseCount: number): boolean {
	return rowCount >= COURSE_GROUP_RUNS_READ_MAX || courseCount > COURSE_GROUP_RUNS_READ_MAX;
}

interface GroupRunClub {
	name: string;
	slug: string | null;
	kind: string;
}

export interface CourseGroupRunRow {
	id: string;
	title: string;
	starts_at: string;
	timezone: string | null;
	recurrence_freq: string | null;
	recurrence_byday: string[] | null;
	recurrence_until: string | null;
	recurrence_count: number | null;
	park_course_id: string | null;
	clubs: GroupRunClub | GroupRunClub[] | null;
}

export interface CourseGroupRun {
	id: string;
	title: string;
	/** The next occurrence not called off. */
	next: Date;
	timezone: string | null;
	courseId: string;
	/** The club's name, or the host's name for a posted run. */
	hostName: string;
	/** A runner's posted run: `hostName` is a person, and the run has no club page. */
	hostRun: boolean;
	href: string;
}

export interface CourseGroupRunFilters {
	/** Occurrences called off (`event_exceptions`), by event id. */
	cancelled?: ReadonlyMap<string, readonly string[]>;
}

export interface CourseGroupRunList {
	/** Every upcoming run the read holds, soonest first. */
	runs: CourseGroupRun[];
	/** The server's bound was met: there may be runs beyond these. */
	capped: boolean;
}

function clubOf(row: CourseGroupRunRow): GroupRunClub | null {
	return Array.isArray(row.clubs) ? (row.clubs[0] ?? null) : row.clubs;
}

/**
 * The rows that still have an occurrence ahead, soonest first (ties by id).
 * A one-off that has started, a series that has ended and a series
 * whose every remaining occurrence is called off are dropped, as is a row
 * with no course or no readable club.
 */
export function upcomingCourseGroupRuns(
	rows: readonly CourseGroupRunRow[],
	now: Date = new Date(),
	filters: CourseGroupRunFilters = {},
): CourseGroupRun[] {
	const { cancelled } = filters;
	const runs: CourseGroupRun[] = [];
	const seen = new Set<string>();
	for (const r of rows) {
		if (seen.has(r.id) || !r.park_course_id) continue;
		const club = clubOf(r);
		if (!club) continue;
		const next = nextLiveInstance(
			{
				starts_at: r.starts_at,
				timezone: r.timezone,
				recurrence_freq: r.recurrence_freq,
				recurrence_byday: r.recurrence_byday,
				recurrence_until: r.recurrence_until,
				recurrence_count: r.recurrence_count,
			} as unknown as Event,
			cancelled?.get(r.id) ?? [],
			now,
		);
		if (!next) continue;
		seen.add(r.id);
		runs.push({
			id: r.id,
			title: r.title,
			next,
			timezone: r.timezone,
			courseId: r.park_course_id,
			hostName: club.name,
			hostRun: club.kind === 'host',
			href: eventPath(r.id, club),
		});
	}
	runs.sort((a, b) => a.next.getTime() - b.next.getTime() || (a.id === b.id ? 0 : a.id < b.id ? -1 : 1));
	return runs;
}

/**
 * The upcoming group runs on these courses. The candidate set is a one-off
 * still ahead or a series not past its until-date, already without the posted
 * runs this reader is not shown, all decided on the server. Throws on a failed
 * read of the runs or of the called-off occurrences.
 */
export async function fetchCourseGroupRuns(
	client: SupabaseClient<AppDatabase>,
	courseIds: readonly string[],
	now: Date = new Date(),
): Promise<CourseGroupRunList> {
	if (courseIds.length === 0) return { runs: [], capped: false };
	const { data, error } = await client.rpc('park_course_group_runs', {
		p_course_ids: courseIds.slice(0, FEED_FOLLOWEE_CHUNK),
	});
	if (error) throw new Error(error.message);
	const rows = (data ?? []) as unknown as CourseGroupRunRow[];
	const capped = courseGroupRunsCapped(rows.length, courseIds.length);
	if (rows.length === 0) return { runs: [], capped };

	const cancelled = await readCancelled(client, rows.map((r) => r.id), now.toISOString());
	if (cancelled === null) throw new Error('event_exceptions read failed');

	return { runs: upcomingCourseGroupRuns(rows, now, { cancelled }), capped };
}

async function readCancelled(
	client: SupabaseClient<AppDatabase>,
	eventIds: string[],
	nowIso: string,
): Promise<Map<string, string[]> | null> {
	const { data, error } = await client
		.from('event_exceptions')
		.select('event_id, instance_start')
		.in('event_id', eventIds)
		.gte('instance_start', nowIso);
	if (error) return null;
	const byEvent = new Map<string, string[]>();
	for (const x of data ?? []) {
		const list = byEvent.get(x.event_id);
		if (list) list.push(x.instance_start);
		else byEvent.set(x.event_id, [x.instance_start]);
	}
	return byEvent;
}
