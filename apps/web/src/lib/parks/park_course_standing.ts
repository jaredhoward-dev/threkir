import type { MessageKey } from '../i18n/messages.ts';
import type { RunParkCourseTime } from './park_courses.ts';

// Why a park course time the runner set is not on the board (issue #1455):
// the effort's own state (decisions § 2626) or the run-level rule every board
// asks (`private.run_counts_on_boards`: on foot, and an import the source did
// not mark manual, trainer or flagged, decisions § 2617 and § 2623). Pure, so
// it tests without the runes modules `tsx --test` cannot compile; the run
// detail card (`RunParkCourseAttempts.svelte`) renders what it returns.
//
// Mirrors `parkCourseStandingNotes` in
// `apps/mobile_android/lib/widgets/run_park_course_attempts.dart`.

type Translate = (key: MessageKey, params?: Record<string, string | number>) => string;

/**
 * The activity types a board counts: `private.is_on_foot_activity`'s
 * allowlist. A null type reads as `run`, as the SQL's `coalesce` does.
 * `scripts/check_shared_constants.mjs` holds this to the SQL.
 */
export const ON_FOOT_ACTIVITIES: readonly string[] = ['run', 'walk', 'hike', 'stroller'];

/** Why every course time on the run is off the boards, or null when the run counts. */
export type RunBoardBlock =
	| { kind: 'activity' }
	| { kind: 'manual' }
	| { kind: 'trainer' }
	| { kind: 'flagged' }
	/** A provenance value no reader has classified: it counts nowhere, as the SQL's allowlist does. */
	| { kind: 'imported' };

/**
 * The run-level rule, as the board's SQL reads it: on foot, and
 * `metadata.import_provenance` absent, JSON null or `recorded`.
 */
export function runBoardBlock(activityType: string | null | undefined, metadata: unknown): RunBoardBlock | null {
	if (!ON_FOOT_ACTIVITIES.includes(activityType ?? 'run')) return { kind: 'activity' };
	const raw =
		metadata !== null && typeof metadata === 'object'
			? (metadata as Record<string, unknown>)['import_provenance']
			: undefined;
	if (raw === undefined || raw === null || raw === 'recorded') return null;
	if (raw === 'manual' || raw === 'trainer' || raw === 'flagged') return { kind: raw };
	return { kind: 'imported' };
}

const BLOCK_KEY = {
	activity: 'runDetail.parkCourseOffBoardActivity',
	manual: 'runDetail.parkCourseOffBoardManual',
	trainer: 'runDetail.parkCourseOffBoardTrainer',
	flagged: 'runDetail.parkCourseOffBoardFlagged',
	imported: 'runDetail.parkCourseOffBoardImported',
} as const satisfies Record<RunBoardBlock['kind'], MessageKey>;

export interface StandingNote {
	/** Stable per note: the effort id, or `run` for the run-level note. */
	id: string;
	text: string;
}

/**
 * The notes run detail shows its owner: one per course time that is
 * excluded or under review, with the reason the decider wrote, then one for
 * the whole run when the run-level rule keeps all its times off. An `ok` time
 * on a run that counts says nothing. A state this build does not know is left
 * out rather than guessed at.
 */
export function parkCourseStandingNotes(
	times: readonly RunParkCourseTime[],
	block: RunBoardBlock | null,
	opts: { activityLabel: string; formatTime: (seconds: number) => string },
	t: Translate,
): StandingNote[] {
	const out: StandingNote[] = [];
	for (const time of times) {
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
	if (block !== null && times.length > 0) {
		out.push({ id: 'run', text: t(BLOCK_KEY[block.kind], { activity: opts.activityLabel }) });
	}
	return out;
}
