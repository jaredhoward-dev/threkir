import type { MessageKey } from '../i18n/messages.ts';
import type { RunParkCourseTime } from './park_courses.ts';

// Why a park course time the runner set is not on the board (issue #1455):
// the effort's own state (decisions § 2626), or the run-level rule every
// board asks. Whether a time counts comes from the server
// (`run_park_course_times.counts_on_boards`, decisions § 2629), so the rule
// itself lives only in SQL; this only words the reason. Pure, so it tests
// without the runes modules `tsx --test` cannot compile; the run detail card
// (`RunParkCourseAttempts.svelte`) renders what it returns.
//
// Mirrors `parkCourseStandingNotes` in
// `apps/mobile_android/lib/widgets/run_park_course_attempts.dart`.

type Translate = (key: MessageKey, params?: Record<string, string | number>) => string;

/** Why the run-level rule leaves an `ok` time off the boards. */
export type RunBoardBlock = 'activity' | 'manual' | 'trainer' | 'flagged' | 'imported';

/**
 * Words the server's "does not count" for an `ok` time. The run-level rule
 * has two parts (on foot, and an import the source did not mark, decisions
 * § 2617 and § 2623): a provenance other than absent or `recorded` names its
 * own reason, and otherwise the activity type is the one left.
 */
export function runBoardBlock(metadata: unknown): RunBoardBlock {
	const raw =
		metadata !== null && typeof metadata === 'object'
			? (metadata as Record<string, unknown>)['import_provenance']
			: undefined;
	if (raw === undefined || raw === null || raw === 'recorded') return 'activity';
	if (raw === 'manual' || raw === 'trainer' || raw === 'flagged') return raw;
	return 'imported';
}

const BLOCK_KEY = {
	activity: 'runDetail.parkCourseOffBoardActivity',
	manual: 'runDetail.parkCourseOffBoardManual',
	trainer: 'runDetail.parkCourseOffBoardTrainer',
	flagged: 'runDetail.parkCourseOffBoardFlagged',
	imported: 'runDetail.parkCourseOffBoardImported',
} as const satisfies Record<RunBoardBlock, MessageKey>;

export interface StandingNote {
	/** Stable per note: the effort id, or `run` for the run-level note. */
	id: string;
	text: string;
}

/**
 * The notes run detail shows its owner: one per course time that is
 * excluded or under review, with the reason the decider wrote, then one for
 * the whole run when an `ok` time does not count. A counted `ok` time says
 * nothing. A state this build does not know is left out rather than guessed
 * at.
 */
export function parkCourseStandingNotes(
	times: readonly RunParkCourseTime[],
	metadata: unknown,
	opts: { activityLabel: string; formatTime: (seconds: number) => string },
	t: Translate,
): StandingNote[] {
	const out: StandingNote[] = [];
	let runBlocked = false;
	for (const time of times) {
		if (time.state === 'ok') {
			if (!time.counts_on_boards) runBlocked = true;
			continue;
		}
		if (time.state !== 'excluded' && time.state !== 'under_review') continue;
		const params = {
			course: time.course_name,
			time: opts.formatTime(time.time_seconds),
			reason: time.state_reason?.trim() ?? '',
		};
		const key: MessageKey =
			time.state === 'excluded'
				? params.reason
					? 'runDetail.parkCourseExcluded'
					: 'runDetail.parkCourseExcludedNoReason'
				: params.reason
					? 'runDetail.parkCourseUnderReview'
					: 'runDetail.parkCourseUnderReviewNoReason';
		out.push({ id: time.effort_id, text: t(key, params) });
	}
	if (runBlocked) {
		out.push({ id: 'run', text: t(BLOCK_KEY[runBoardBlock(metadata)], { activity: opts.activityLabel }) });
	}
	return out;
}

/** A park course times read, tagged with the run it was made for. */
export interface RunParkCourseTimesRead {
	runId: string;
	times: RunParkCourseTime[];
}

/**
 * The times run detail may explain for `runId`: the last read only when it was
 * made for that run, else none. Run A's off-board notes must never print on
 * run B, whether B replaced A in place or A's read landed late.
 */
export function parkCourseTimesFor(read: RunParkCourseTimesRead | null, runId: string | null): RunParkCourseTime[] {
	return read && runId && read.runId === runId ? read.times : [];
}
