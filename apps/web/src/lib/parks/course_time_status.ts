import type { MessageKey } from '../i18n/messages.ts';
import { METADATA_KEYS } from '../core/schema.ts';
import type { RunParkCourseTime } from './park_courses.ts';

// The one line run detail shows the owner about a park course time that is
// not there yet (issue #1584, decisions § 2922). Pure, and a parity pair with
// `apps/mobile_android/lib/course_time_status.dart`.

export const COURSE_TIMING_VALUES = ['not_started', 'started', 'finished'] as const;
export type CourseTiming = (typeof COURSE_TIMING_VALUES)[number];

export type CourseTimeStatus = 'none' | 'pending' | 'notStarted';

/** `runs.metadata.course_timing`, or null when absent or not a known value. */
export function readCourseTiming(metadata: unknown): CourseTiming | null {
	if (metadata == null || typeof metadata !== 'object' || Array.isArray(metadata)) return null;
	const value = (metadata as Record<string, unknown>)[METADATA_KEYS.course_timing];
	return COURSE_TIMING_VALUES.find((v) => v === value) ?? null;
}

export interface CourseTimeInput {
	/** What the recorder wrote when the run stopped; null for a run on no course. */
	timing: CourseTiming | null;
	/** The run's park course times and attempts have been read. */
	read: boolean;
	/** The matcher has scored this run. */
	scored: boolean;
	/**
	 * The run's park course times. One that is `unclaimed`, or that the runner
	 * added to the board, is on a course the run did not choose, so it never
	 * answers for the one it did (§ 3172, § 3404).
	 */
	times: readonly Pick<RunParkCourseTime, 'state' | 'added_by_runner'>[];
	/** How many park courses the run started and got no time on. */
	attempts: number;
}

export function courseTimeStatus(input: CourseTimeInput): CourseTimeStatus {
	if (input.timing == null || !input.read) return 'none';
	if (input.times.some((t) => t.state !== 'unclaimed' && !t.added_by_runner) || input.attempts > 0) return 'none';
	if (input.timing === 'not_started') return 'notStarted';
	return input.scored ? 'none' : 'pending';
}

export function courseTimeLineKey(status: CourseTimeStatus): MessageKey | null {
	if (status === 'pending') return 'runDetail.courseTimePending';
	if (status === 'notStarted') return 'runDetail.courseTimeNotStarted';
	return null;
}

/**
 * What tells a finished re-score from a queued one: `server_matched_at` on
 * the run's efforts, by effort id. Every pass rewrites it on each effort it
 * times again and deletes the efforts it refuses, while `counts_on_boards`
 * reads the run's live activity type and turns true before the pass has run
 * (decisions § 3369).
 */
export type CourseEffortStamps = Readonly<Record<string, string | null>>;

export function courseStampsChanged(before: CourseEffortStamps, now: CourseEffortStamps): boolean {
	const ids = Object.keys(before);
	return ids.length !== Object.keys(now).length || ids.some((id) => !(id in now) || now[id] !== before[id]);
}
