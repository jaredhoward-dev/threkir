// The admin exclude / restore decision on one catalogue effort (issue #1455,
// decisions § 2630). The server holds every rule; this decides which actions
// the panel offers and whether the reason can be sent, so the button and the
// RPC refuse the same things.
import type { MessageKey } from '#lib/i18n/messages.ts';
import type { SegmentEffortDecision, SegmentEffortState } from '#lib/types.ts';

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

export const EFFORT_STATE_LABELS: Record<SegmentEffortState, MessageKey> = {
	ok: 'admin.reports.effort.stateOk',
	excluded: 'admin.reports.effort.stateExcluded',
	under_review: 'admin.reports.effort.stateUnderReview',
	unclaimed: 'courseClaim.adminState',
};

/**
 * Every state but the current one: a decision always changes the state. An
 * `unclaimed` time has none: it is on no board, and putting it on one is its
 * runner's choice alone (decisions § 3095).
 */
export function effortActions(current: SegmentEffortState): EffortAction[] {
	if (current === 'unclaimed') return [];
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
