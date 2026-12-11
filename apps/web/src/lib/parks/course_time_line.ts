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
