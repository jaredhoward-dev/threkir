import type { MessageKey } from '../i18n/messages.ts';
import { courseTimeLineKey, type CourseTimeStatus, type CourseTiming } from './course_time_status.ts';

// What web run detail's course time line renders (decisions § 2922). The
// server's `segment-match` pass is the only scorer (decisions § 2987), so the
// line waits on its answer, with the phone's 24-hour backstop, and has no
// failed state of its own.

export interface CourseTimeLineView {
	key: MessageKey;
	/** `data-status` on the line. */
	state: 'pending' | 'notStarted';
}

export function courseTimeLineView(status: CourseTimeStatus): CourseTimeLineView | null {
	const key = courseTimeLineKey(status);
	if (key == null || status === 'none') return null;
	return { key, state: status };
}

/**
 * Whether both reads the line is derived from have landed for the run on
 * screen. A read that failed, has not come back, or was made for another run
 * is passed as null or under its own run id, and then no line shows: an empty
 * list from a failed read is not "no time and no attempt".
 */
export function courseReadsLanded(
	runId: string | null,
	timesReadFor: string | null,
	attemptsReadFor: string | null,
): boolean {
	return runId != null && timesReadFor === runId && attemptsReadFor === runId;
}

/**
 * Whether run detail asks the server if the run was scored
 * (`run_park_courses_scored`): only a run the recorder timed on a course can
 * show the pending line. The phone's `courseTimeNeedsScoredRead`.
 */
export function courseTimeNeedsScoredRead(timing: CourseTiming | null): boolean {
	return timing === 'started' || timing === 'finished';
}

/**
 * How long after a run ended the line stops saying its time is on the way.
 * The backstop for a run the server never records a pass for (a track it
 * cannot read, a pass that never ran), where "not ready yet" would otherwise
 * stay for good. The phone's `kCourseTimePendingWindow`.
 */
export const COURSE_TIME_PENDING_WINDOW_MS = 24 * 60 * 60 * 1000;

/**
 * When the run ended on the wall clock, in ms: the later of start plus
 * duration (which leaves out the time the recording was paused) and the last
 * fix's own time. Null when the start cannot be read. The phone's
 * `courseRunEndedAt`.
 */
export function courseRunEndedAtMs(
	startedAt: string,
	durationS: number,
	lastFixTs: string | null | undefined,
): number | null {
	const start = Date.parse(startedAt);
	if (!Number.isFinite(start)) return null;
	const byDuration = start + (Number.isFinite(durationS) ? durationS : 0) * 1000;
	const lastFix = lastFixTs ? Date.parse(lastFixTs) : Number.NaN;
	return Number.isFinite(lastFix) && lastFix > byDuration ? lastFix : byDuration;
}

/**
 * What the page hands `courseTimeStatus` as `scored`: the server says its
 * pass has written the run's times and attempts, or the run ended more than
 * `COURSE_TIME_PENDING_WINDOW_MS` ago. `serverScored` is null when the answer
 * has not been read or the read failed, which is unknown, never "scored". A
 * run with no readable end is not held as pending. The phone's
 * `courseTimeTreatedAsScored`.
 */
export function courseTimeScored(serverScored: boolean | null, endedAtMs: number | null, nowMs: number): boolean {
	if (serverScored === true) return true;
	if (endedAtMs == null) return true;
	return nowMs - endedAtMs >= COURSE_TIME_PENDING_WINDOW_MS;
}

/**
 * While the line is not settled the page asks the server again this often,
 * at most this many times (ten minutes), so a run the server scores while the
 * page is open drops the line without Retry. The phone's
 * `kCourseTimeRecheckInterval` and `kCourseTimeRecheckCap`.
 */
export const COURSE_TIME_RECHECK_INTERVAL_MS = 30_000;
export const COURSE_TIME_RECHECK_CAP = 20;
