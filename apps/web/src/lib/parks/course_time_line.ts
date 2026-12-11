import type { MessageKey } from '../i18n/messages.ts';
import { courseTimeLineKey, type CourseTimeStatus } from './course_time_status.ts';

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
