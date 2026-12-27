import type { MessageKey } from '../i18n/messages.ts';
import type { RunParkCourseTime } from './park_courses.ts';

// Add to board on run detail (issue #1661, decisions § 3095). A run that did
// not choose a course still earns its time, stored `unclaimed`: on no board
// and read by nobody but its runner, until they add it. The server holds the
// rule (`claim_park_course_effort`); this splits what run detail lists, reads
// the state the claim answers and words a refusal. Pure, so it tests without
// the runes modules `tsx --test` cannot compile; `RunParkCourseChips.svelte`
// renders what it returns.

/** The state a claimed time is left in: the checks a new time gets may hold it. */
export type CourseClaimOutcome = 'ok' | 'under_review' | 'excluded';

/**
 * The state `claim_park_course_effort` answered. The function returns one of
 * three; anything else reads as `ok`, and the reload after the claim shows
 * what the server really holds.
 */
export function parseCourseClaimOutcome(raw: unknown): CourseClaimOutcome {
	return raw === 'under_review' || raw === 'excluded' ? raw : 'ok';
}

/// What a run's course time is called on run detail, on a chip and on the
/// "You also ran" line alike: the course's short name, else its full name.
export function courseTimeLabel(t: Pick<RunParkCourseTime, 'course_name' | 'course_short_name'>): string {
	return t.course_short_name ?? t.course_name;
}

export interface CourseTimeGroups<T> {
	/** The times the chips list: every one that is not waiting on the runner. */
	listed: T[];
	/** The times the run earned on a course it did not choose, each with Add to board. */
	unclaimed: T[];
}

export function groupCourseTimes<T extends Pick<RunParkCourseTime, 'state'>>(times: readonly T[]): CourseTimeGroups<T> {
	const listed: T[] = [];
	const unclaimed: T[] = [];
	for (const time of times) (time.state === 'unclaimed' ? unclaimed : listed).push(time);
	return { listed, unclaimed };
}

/**
 * The times once the claim on `effortId` answered `outcome`, before the
 * reload brings its places: the time leaves the unclaimed line at once, so a
 * failed reload cannot offer Add to board on a time that is already claimed.
 * A held outcome does not count on a board. An `ok` one is taken to count
 * until the reload answers: the stored row said it did not only because it
 * was unclaimed, and keeping that would show the run-level "off the board"
 * note on a time that was just added. It is marked as added by the runner, so
 * it does not end the line about the course the run chose (§ 3404).
 */
export function withClaimOutcome<T extends Pick<RunParkCourseTime, 'effort_id' | 'state' | 'counts_on_boards' | 'added_by_runner'>>(
	times: readonly T[],
	effortId: string,
	outcome: CourseClaimOutcome,
): T[] {
	return times.map((time) =>
		time.effort_id === effortId
			? { ...time, state: outcome, counts_on_boards: outcome === 'ok', added_by_runner: true }
			: time,
	);
}

/**
 * What is said once Add to board went through (WCAG 4.1.3: the line turns
 * into a chip and nothing else tells a screen reader). It reads the time as
 * the reload left it, because "on the board" is true only of a time that is
 * `ok` and that the run-level rule lets count; a held time and one a private
 * run keeps off the boards each get their own sentence.
 */
export function courseClaimAnnouncementKey(
	time: Pick<RunParkCourseTime, 'state' | 'counts_on_boards'> | undefined,
): MessageKey {
	if (time?.state === 'under_review') return 'courseClaim.addedUnderReview';
	if (time?.state === 'ok' && time.counts_on_boards) return 'courseClaim.addedOnBoard';
	return 'courseClaim.addedOffBoard';
}

/**
 * The line a refused claim shows under the time. `55000` is a closed course,
 * whose board is frozen; `P0002` is a time that is not the caller's or is no
 * longer waiting (claimed in another tab, or re-scored away). Everything else
 * is a failure worth another press.
 */
export function courseClaimRefusalKey(e: unknown): MessageKey {
	const code = e !== null && typeof e === 'object' ? (e as { code?: unknown }).code : undefined;
	if (code === '55000') return 'courseClaim.closed';
	if (code === 'P0002') return 'courseClaim.gone';
	return 'courseClaim.failed';
}

/** Whether another press can succeed: a refusal on the time itself cannot. */
export function courseClaimCanRetry(key: MessageKey): boolean {
	return key !== 'courseClaim.gone';
}
