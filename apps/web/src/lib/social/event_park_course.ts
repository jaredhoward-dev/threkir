import { regionSlug } from '#lib/parks/park_courses.ts';
import { seasonReopensLabel } from '#lib/parks/season_reopens.ts';
import { expandInstances } from '#lib/social/recurrence.ts';
import type { Event } from '#lib/types.ts';

/** The park course an event says it runs (issue #1627), as the event reads embed it. */
export interface EventParkCourse {
	id: string;
	slug: string;
	name: string;
	status: string;
	seasonReopensOn: string | null;
	distanceM: number | null;
	parkName: string;
	parkSlug: string;
	regionCode: string;
}

/** The embed every event read asks for; `parseEventParkCourse` reads its result. */
export const EVENT_PARK_COURSE_EMBED =
	'park_course:park_courses(id, slug, status, season_reopens_on, global_segments(name, distance_m), parks(name, slug, region_code))' as const;

function one(value: unknown): Record<string, unknown> | null {
	const v = Array.isArray(value) ? value[0] : value;
	return v != null && typeof v === 'object' ? (v as Record<string, unknown>) : null;
}

function text(value: unknown): string | null {
	return typeof value === 'string' && value.trim() !== '' ? value : null;
}

/**
 * Null for an event naming no course, and for one whose course, segment or
 * park the reader's row security hides: half a link is no link.
 */
export function parseEventParkCourse(raw: unknown): EventParkCourse | null {
	const course = one(raw);
	if (!course) return null;
	const segment = one(course.global_segments);
	const park = one(course.parks);
	const id = text(course.id);
	const slug = text(course.slug);
	const name = text(segment?.name);
	const parkName = text(park?.name);
	const parkSlug = text(park?.slug);
	const regionCode = text(park?.region_code);
	if (!id || !slug || !name || !parkName || !parkSlug || !regionCode) return null;
	const distance = Number(segment?.distance_m);
	return {
		id,
		slug,
		name,
		status: text(course.status) ?? 'open',
		seasonReopensOn: text(course.season_reopens_on),
		distanceM: segment?.distance_m != null && Number.isFinite(distance) && distance > 0 ? distance : null,
		parkName,
		parkSlug,
		regionCode,
	};
}

export function eventParkCourseHref(course: Pick<EventParkCourse, 'regionCode' | 'parkSlug' | 'slug'>): string {
	return `/parks/${regionSlug(course.regionCode)}/${course.parkSlug}/${course.slug}`;
}

export type EventCourseClosure =
	| { kind: 'closed' }
	| { kind: 'seasonal'; reopens: string | null };

/**
 * What the event says about its course's status: nothing while it is open,
 * the closure otherwise. The reopening day is the course page's own label.
 */
export function eventCourseClosure(
	course: Pick<EventParkCourse, 'status' | 'seasonReopensOn'>,
	locale: string | undefined,
): EventCourseClosure | null {
	if (course.status === 'closed') return { kind: 'closed' };
	if (course.status !== 'seasonal') return null;
	return {
		kind: 'seasonal',
		reopens: seasonReopensLabel({ status: course.status, season_reopens_on: course.seasonReopensOn }, locale),
	};
}

/**
 * The course's length, shown only when the event gives no distance of its
 * own: `derived` is `event_distance_m`, which answers the event's own
 * distance when it has one.
 */
export function eventCourseDistanceM(ownDistanceM: number | null | undefined, derived: unknown): number | null {
	if (ownDistanceM != null) return null;
	if (derived == null) return null;
	const metres = Number(derived);
	return Number.isFinite(metres) && metres > 0 ? metres : null;
}

export interface EventCourseTime {
	effortId: string;
	runId: string;
	userId: string;
	startedAt: string;
	seconds: number;
}

/**
 * `event_course_times` rows as the list shows them: fastest first, the
 * earlier start first on a tie, one line per runner, malformed rows dropped.
 */
export function eventCourseTimesFromRows(rows: readonly unknown[] | null | undefined): EventCourseTime[] {
	const out: EventCourseTime[] = [];
	for (const raw of rows ?? []) {
		const row = one(raw);
		if (!row) continue;
		const effortId = text(row.effort_id);
		const runId = text(row.run_id);
		const userId = text(row.user_id);
		const startedAt = text(row.started_at);
		const seconds = Number(row.time_seconds);
		if (!effortId || !runId || !userId || !startedAt) continue;
		if (row.time_seconds == null || !Number.isFinite(seconds) || seconds <= 0) continue;
		out.push({ effortId, runId, userId, startedAt, seconds });
	}
	out.sort((a, b) => a.seconds - b.seconds || Date.parse(a.startedAt) - Date.parse(b.startedAt));
	const seen = new Set<string>();
	return out.filter((t) => (seen.has(t.userId) ? false : (seen.add(t.userId), true)));
}

/** How long after an occurrence starts a page with no occurrence picker keeps showing its course times. */
export const COURSE_TIMES_RECENT_MS = 24 * 60 * 60 * 1000;

/**
 * The occurrence whose course times a page with no occurrence picker shows:
 * the one that started in the last day, so the times from this morning's run
 * are not replaced by next week's empty list the moment it starts; else the
 * next one; else, for a run that has ended, its last.
 */
export function courseTimesOccurrence(
	event: Event & { next_instance_start: string | null },
	now: Date,
): string {
	const recent = expandInstances(event, new Date(now.getTime() - COURSE_TIMES_RECENT_MS), now);
	const latest = recent[recent.length - 1];
	if (latest) return latest.toISOString();
	if (event.next_instance_start) return event.next_instance_start;
	const past = expandInstances(event, new Date(event.starts_at), now, 5000);
	return (past[past.length - 1] ?? new Date(event.starts_at)).toISOString();
}

/**
 * The occurrence whose course times a page with an occurrence picker shows.
 * The picker offers only occurrences still ahead, so until the reader picks
 * one that is not the next, the page falls back to `courseTimesOccurrence`.
 */
export function courseTimesPickedOccurrence(
	event: Event & { next_instance_start: string | null },
	picked: string | null,
	now: Date,
): string {
	const next = event.next_instance_start;
	const isNext = picked != null && next != null && Date.parse(picked) === Date.parse(next);
	return picked == null || isNext ? courseTimesOccurrence(event, now) : picked;
}
