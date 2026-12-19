// Upcoming group runs that name a park course (issue #1627, decisions § 3023
// and § 3028), for the course page and the park page. A group run is a club
// event or a runner's posted run (decisions § 2982) whose
// `events.park_course_id` is the course. The read is a plain select under the
// reader's own row security, so a signed-out reader gets public events of
// public clubs and a member also gets their club's members-only ones. A
// series is listed once, as its next occurrence not called off
// (`nextLiveInstance`, the `event_occurrence` pair), the way every other
// event list picks it.

import type { SupabaseClient } from '@supabase/supabase-js';
import type { AppDatabase } from '../core/database';
import type { Event } from '../types';
import { nextLiveInstance } from '../social/event_occurrence';
import { FEED_FOLLOWEE_CHUNK } from '../social/feed_merge';
import { eventPath } from '../social/group_run';
import { TABLES } from '../core/schema';

/** A page lists this many; a busy course stays one short block. */
export const COURSE_GROUP_RUNS_SHOWN = 5;

/** Candidate rows read before the next occurrences are worked out. */
// One in-filter's ceiling: the candidates' ids feed two more reads.
const CANDIDATE_LIMIT = FEED_FOLLOWEE_CHUNK;

const GROUP_RUN_COLS =
	'id, title, starts_at, timezone, recurrence_freq, recurrence_byday, recurrence_until, recurrence_count, park_course_id, clubs(name, slug, kind, owner_id)' as const;

interface GroupRunClub {
	name: string;
	slug: string | null;
	kind: string;
	owner_id: string;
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
	/** False while `clubless_group_runs` is off: posted runs leave every list. */
	hostRunsShown?: boolean;
	/** Hosts the reader has blocked; their posted runs are left out. */
	blockedHostIds?: ReadonlySet<string>;
	limit?: number;
}

function clubOf(row: CourseGroupRunRow): GroupRunClub | null {
	return Array.isArray(row.clubs) ? (row.clubs[0] ?? null) : row.clubs;
}

/**
 * The rows that still have an occurrence ahead, soonest first (ties by id),
 * capped. A one-off that has started, a series that has ended and a series
 * whose every remaining occurrence is called off are dropped, as is a row
 * with no course or no readable club.
 */
export function upcomingCourseGroupRuns(
	rows: readonly CourseGroupRunRow[],
	now: Date = new Date(),
	filters: CourseGroupRunFilters = {},
): CourseGroupRun[] {
	const { cancelled, hostRunsShown = true, blockedHostIds, limit = COURSE_GROUP_RUNS_SHOWN } = filters;
	const runs: CourseGroupRun[] = [];
	const seen = new Set<string>();
	for (const r of rows) {
		if (seen.has(r.id) || !r.park_course_id) continue;
		const club = clubOf(r);
		if (!club) continue;
		const hostRun = club.kind === 'host';
		if (hostRun && (!hostRunsShown || blockedHostIds?.has(club.owner_id))) continue;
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
			hostRun,
			href: eventPath(r.id, club),
		});
	}
	runs.sort((a, b) => a.next.getTime() - b.next.getTime() || (a.id === b.id ? 0 : a.id < b.id ? -1 : 1));
	return runs.slice(0, Math.max(0, limit));
}

export interface CourseGroupRunsReader {
	/** The signed-in reader, or null. */
	userId: string | null;
	/** Whether posted runs are shown anywhere (`clubless_group_runs_enabled()`); asked only when one is a candidate. */
	hostRunsEnabled: () => Promise<boolean>;
}

/**
 * The upcoming group runs on these courses. The candidate set is a one-off
 * still ahead or a series not past its until-date, filtered on the server
 * (an ascending cap over every row would return the oldest finished ones).
 * Throws on a failed events read; a failed auxiliary read fails closed, so
 * the list shows fewer runs, never one it should not.
 */
export async function fetchCourseGroupRuns(
	client: SupabaseClient<AppDatabase>,
	courseIds: readonly string[],
	reader: CourseGroupRunsReader,
	now: Date = new Date(),
	limit: number = COURSE_GROUP_RUNS_SHOWN,
): Promise<CourseGroupRun[]> {
	if (courseIds.length === 0) return [];
	const nowIso = now.toISOString();
	const { data, error } = await client
		.from('events')
		.select(GROUP_RUN_COLS)
		.in('park_course_id', courseIds.slice(0, FEED_FOLLOWEE_CHUNK))
		.or(
			`starts_at.gte.${nowIso},` +
				`and(recurrence_freq.not.is.null,recurrence_until.is.null),` +
				`and(recurrence_freq.not.is.null,recurrence_until.gte.${nowIso})`,
		)
		.order('starts_at', { ascending: true })
		.limit(CANDIDATE_LIMIT);
	if (error) throw new Error(error.message);
	const rows = (data ?? []) as CourseGroupRunRow[];
	if (rows.length === 0) return [];

	const hostOwnerIds = [
		...new Set(
			rows
				.map(clubOf)
				.filter((c): c is GroupRunClub => c?.kind === 'host')
				.map((c) => c.owner_id),
		),
	];

	const [cancelled, hostRunsShown, blockedHostIds] = await Promise.all([
		readCancelled(client, rows.map((r) => r.id), nowIso),
		hostOwnerIds.length > 0 ? reader.hostRunsEnabled().catch(() => false) : Promise.resolve(true),
		reader.userId && hostOwnerIds.length > 0
			? readBlockedHosts(client, reader.userId, hostOwnerIds)
			: Promise.resolve<ReadonlySet<string> | null>(new Set<string>()),
	]);
	if (cancelled === null) throw new Error('event_exceptions read failed');

	return upcomingCourseGroupRuns(rows, now, {
		cancelled,
		hostRunsShown: hostRunsShown && blockedHostIds !== null,
		blockedHostIds: blockedHostIds ?? undefined,
		limit,
	});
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

async function readBlockedHosts(
	client: SupabaseClient<AppDatabase>,
	userId: string,
	hostOwnerIds: string[],
): Promise<Set<string> | null> {
	const { data, error } = await client
		.from(TABLES.user_blocks)
		.select('blocked_id')
		.eq('blocker_id', userId)
		.in('blocked_id', hostOwnerIds);
	if (error) return null;
	return new Set((data ?? []).map((b) => b.blocked_id));
}
