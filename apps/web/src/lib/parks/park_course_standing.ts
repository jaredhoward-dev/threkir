import type { MessageKey } from '../i18n/messages.ts';
import { FLAG_NOTE_MAX, trimFlagNote } from './flag_time.ts';
import type { ParkCourseAppealStatus, RunParkCourseTime } from './park_courses.ts';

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

/**
 * The activity types the boards count, as `private.is_on_foot_activity`
 * lists them (decisions § 2617); `scripts/check_shared_constants.mjs` holds
 * this copy to the SQL. The activity self-fix offers these and nothing else.
 */
export const ON_FOOT_ACTIVITY_TYPES = ['run', 'walk', 'hike', 'stroller'] as const;

/** Whether the boards count [activityType]; a missing one is a run, as the column defaults. */
export function isOnFootActivity(activityType: string | null | undefined): boolean {
	return (ON_FOOT_ACTIVITY_TYPES as readonly string[]).includes(activityType ?? 'run');
}

/**
 * What a note offers the runner (decisions § 2635): ask for a review of an
 * excluded or under-review time, or change the run's activity type when that
 * is what keeps its times off.
 */
export type StandingAction = { kind: 'appeal'; effortId: string; label: string } | { kind: 'activity' };

export interface StandingNote {
	/** Stable per note: the effort id, or `run` for the run-level note. */
	id: string;
	text: string;
	action?: StandingAction;
	/** Where the runner's appeal on this time stands (decisions § 2669). */
	appealStatus?: ParkCourseAppealStatus | null;
}

/**
 * What an appeal note shows: the "Ask for a review" button, "Review
 * requested" (waiting on the server, or sent on this page), or "Reviewed"
 * (a person decided and kept it off, with nothing decided since; the note's
 * text already carries the reason they wrote).
 */
export type AppealView = 'ask' | 'requested' | 'reviewed';

export function appealView(note: StandingNote, sentHere: ReadonlySet<string>): AppealView {
	if (note.appealStatus === 'reviewed') return 'reviewed';
	if (note.appealStatus === 'pending' || sentHere.has(note.id)) return 'requested';
	return 'ask';
}

/** The appeal note is optional, at most 500 characters after trimming, as `appeal_segment_effort` counts them. */
export function appealNoteValid(note: string): boolean {
	return [...trimFlagNote(note)].length <= FLAG_NOTE_MAX;
}

/**
 * Whether the run note says the times are being checked again: an `ok` time
 * read as not counting, with nothing against the run but an activity type
 * that is already on foot.
 */
export function parkCourseTimesRechecking(
	times: readonly Pick<RunParkCourseTime, 'state' | 'counts_on_boards'>[],
	metadata: unknown,
	activityType: string | null,
): boolean {
	return (
		times.some((time) => time.state === 'ok' && !time.counts_on_boards) &&
		runBoardBlock(metadata) === 'activity' &&
		isOnFootActivity(activityType)
	);
}

/**
 * The notes run detail shows its owner: one per course time that is
 * excluded or under review, with the reason the decider wrote and an appeal,
 * then one for the whole run when an `ok` time does not count. A counted
 * `ok` time says nothing. A state this build does not know is left out
 * rather than guessed at.
 *
 * The run note offers the activity change only when the activity type is
 * what blocks it. When the run's type is already on foot, the server's
 * "does not count" predates a change the runner just made (the re-score is
 * a queued job), so the note says the times are being checked again and
 * offers nothing.
 */
export function parkCourseStandingNotes(
	times: readonly RunParkCourseTime[],
	metadata: unknown,
	opts: { activityType: string | null; activityLabel: string; formatTime: (seconds: number) => string },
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
		out.push({
			id: time.effort_id,
			text: t(key, params),
			action: { kind: 'appeal', effortId: time.effort_id, label: `${time.course_name} · ${params.time}` },
			appealStatus: time.appeal_status ?? null,
		});
	}
	if (runBlocked) {
		const block = runBoardBlock(metadata);
		if (block !== 'activity') {
			out.push({ id: 'run', text: t(BLOCK_KEY[block]) });
		} else if (parkCourseTimesRechecking(times, metadata, opts.activityType)) {
			out.push({ id: 'run', text: t('runDetail.parkCourseRechecking') });
		} else {
			out.push({
				id: 'run',
				text: t(BLOCK_KEY.activity, { activity: opts.activityLabel }),
				action: { kind: 'activity' },
			});
		}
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
