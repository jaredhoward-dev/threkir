// The admin exclude / restore decision on one catalogue effort (issue #1455,
// decisions § 2630). The server holds every rule; this decides which actions
// the panel offers and whether the reason can be sent, so the button and the
// RPC refuse the same things.
import type { MessageKey } from '#lib/i18n/messages.ts';
import type { SegmentEffortState } from '#lib/types.ts';

/** `private.set_segment_effort_state`'s bound on the reason, after trimming. */
export const EFFORT_REASON_MAX = 500;

export interface EffortAction {
	state: SegmentEffortState;
	labelKey: MessageKey;
	/** An action that takes the time off the boards revokes what it earned. */
	destructive: boolean;
}

const ACTIONS: Record<SegmentEffortState, EffortAction> = {
	excluded: { state: 'excluded', labelKey: 'admin.reports.effort.exclude', destructive: true },
	under_review: { state: 'under_review', labelKey: 'admin.reports.effort.hold', destructive: true },
	ok: { state: 'ok', labelKey: 'admin.reports.effort.restore', destructive: false },
};

export const EFFORT_STATE_LABELS: Record<SegmentEffortState, MessageKey> = {
	ok: 'admin.reports.effort.stateOk',
	excluded: 'admin.reports.effort.stateExcluded',
	under_review: 'admin.reports.effort.stateUnderReview',
};

/** Every state but the current one: a decision always changes the state. */
export function effortActions(current: SegmentEffortState): EffortAction[] {
	return (['excluded', 'under_review', 'ok'] as const).filter((s) => s !== current).map((s) => ACTIONS[s]);
}

export function effortReasonValid(reason: string): boolean {
	const trimmed = reason.trim();
	return trimmed.length >= 1 && trimmed.length <= EFFORT_REASON_MAX;
}

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

/** The effort id from the lookup field or `?effort=`, or null. */
export function parseEffortId(raw: string | null | undefined): string | null {
	const trimmed = (raw ?? '').trim();
	return UUID.test(trimmed) ? trimmed.toLowerCase() : null;
}
