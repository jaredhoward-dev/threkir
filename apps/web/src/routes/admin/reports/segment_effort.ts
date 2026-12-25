// The admin exclude / restore decision on one catalogue effort (issue #1455,
// decisions § 2630). The server holds every rule; this decides which actions
// the panel offers and whether the reason can be sent, so the button and the
// RPC refuse the same things.
import type { MessageKey } from '#lib/i18n/messages.ts';
import type { ReadSegmentEffortState } from '#lib/segments/effort_state.ts';
import type { SegmentEffortDecision } from '#lib/types.ts';

/** `private.set_segment_effort_state`'s bound on the reason, after trimming. */
export const EFFORT_REASON_MAX = 500;

export interface EffortAction {
	state: SegmentEffortDecision;
	labelKey: MessageKey;
	/** An action that takes the time off the boards revokes what it earned. */
	destructive: boolean;
}

const ACTIONS: Record<SegmentEffortDecision, EffortAction> = {
	excluded: { state: 'excluded', labelKey: 'admin.reports.effort.exclude', destructive: true },
	under_review: { state: 'under_review', labelKey: 'admin.reports.effort.hold', destructive: true },
	ok: { state: 'ok', labelKey: 'admin.reports.effort.restore', destructive: false },
};

export const EFFORT_STATE_LABELS: Record<ReadSegmentEffortState, MessageKey> = {
	ok: 'admin.reports.effort.stateOk',
	excluded: 'admin.reports.effort.stateExcluded',
	under_review: 'admin.reports.effort.stateUnderReview',
	unclaimed: 'courseClaim.adminState',
	unknown: 'admin.reports.effort.stateUnknown',
};

const NO_DECISION_NOTES: Partial<Record<ReadSegmentEffortState, MessageKey>> = {
	unclaimed: 'courseClaim.adminNote',
	unknown: 'admin.reports.effort.unknownNote',
};

/**
 * The sentence shown in place of the reason box and every action, appeal
 * answers included, for a time there is nothing to decide about: an
 * `unclaimed` time is on no board, and putting it on one is its runner's
 * choice alone (decisions § 3095); a state this build cannot name is not
 * acted on blind. Null when the panel takes decisions.
 */
export function effortNoDecisionNote(current: ReadSegmentEffortState): MessageKey | null {
	return NO_DECISION_NOTES[current] ?? null;
}

/** Every state but the current one: a decision always changes the state. */
export function effortActions(current: ReadSegmentEffortState): EffortAction[] {
	if (effortNoDecisionNote(current) !== null) return [];
	return (['excluded', 'under_review', 'ok'] as const).filter((s) => s !== current).map((s) => ACTIONS[s]);
}

/**
 * The reason as the server stores it: trimmed with the same whitespace class
 * as `private.set_segment_effort_state` (`^\s+|\s+$`), so a reason the button
 * accepts is one the RPC accepts.
 */
export function trimEffortReason(reason: string): string {
	return reason.replace(/^\s+|\s+$/g, '');
}

/**
 * 1-500 characters after trimming. Counted in code points (`[...s]`), as
 * Postgres `length()` counts characters, so an emoji is one, not two UTF-16
 * units.
 */
export function effortReasonValid(reason: string): boolean {
	const chars = [...trimEffortReason(reason)].length;
	return chars >= 1 && chars <= EFFORT_REASON_MAX;
}

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

/** The effort id from the lookup field or `?effort=`, or null. */
export function parseEffortId(raw: string | null | undefined): string | null {
	const trimmed = (raw ?? '').trim();
	return UUID.test(trimmed) ? trimmed.toLowerCase() : null;
}
