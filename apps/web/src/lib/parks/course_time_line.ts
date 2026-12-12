import type { MessageKey } from '../i18n/messages.ts';
import { courseTimeLineKey, type CourseTimeStatus, type CourseTiming } from './course_time_status.ts';

// What web run detail's course time line renders. Web-only: the page runs its
// own scoring pass, which can fail, and a failed pass is neither "pending" nor
// "nothing matched" (decisions § 2922). The phone scores nothing, so the
// `course_time_status` pair carries no such state.

export interface CourseTimeLineView {
	key: MessageKey;
	/** `data-status` on the line. */
	state: 'pending' | 'notStarted' | 'failed';
	/** Whether the line offers the scoring pass again. */
	retry: boolean;
}

export function courseTimeLineView(status: CourseTimeStatus, failed: boolean): CourseTimeLineView | null {
	if (status === 'pending' && failed) {
		return { key: 'runDetail.courseTimeCheckFailed', state: 'failed', retry: true };
	}
	const key = courseTimeLineKey(status);
	if (key == null || status === 'none') return null;
	return { key, state: status, retry: false };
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
 * What the page hands `courseTimeStatus` as `scored`: its own pass held for
 * this run, or the server says its pass has written the run's times and
 * attempts. `serverScored` is null when the answer has not been read or the
 * read failed, and that is unknown, never "not scored" and never "scored".
 */
export function courseTimeScored(pagePassHeld: boolean, serverScored: boolean | null): boolean {
	return pagePassHeld || serverScored === true;
}

/**
 * While the line is not settled the page asks the server again this often,
 * at most this many times (ten minutes), so a run the server scores while the
 * page is open drops the line without Retry. The phone's
 * `kCourseTimeRecheckInterval` and `kCourseTimeRecheckCap`.
 */
export const COURSE_TIME_RECHECK_INTERVAL_MS = 30_000;
export const COURSE_TIME_RECHECK_CAP = 20;
