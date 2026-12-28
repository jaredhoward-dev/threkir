import type { MessageKey } from '../i18n/messages.ts';
import type { SegmentEffortState } from '../types.ts';

// What a catalogue effort's standing pill says on run detail (issue #1494).
// The owner can read their own `excluded` and `under_review` efforts
// (decisions § 2626), and for those the rank RPC has no place to give, so the
// pill used to read as "rank unknown" with nothing about why. A held effort
// now names its state in place of the rank, and the reason the decider wrote
// shows under the row. Pure, so it tests without the runes modules `tsx
// --test` cannot compile; `RunSegmentEfforts.svelte` renders what it returns.
//
// Mirrors `catalogueEffortHeld` in
// `apps/mobile_android/lib/widgets/run_segment_efforts.dart` (and its iOS twin).

export type EffortStanding =
	| { kind: 'rank'; rank: number | null }
	| {
			kind: 'held';
			labelKey: 'segmentEfforts.stateExcluded' | 'segmentEfforts.stateUnderReview';
			reason: string | null;
	  }
	| { kind: 'unclaimed'; labelKey: 'courseClaim.notOnBoard' }
	| { kind: 'unknown'; labelKey: 'segmentEfforts.rankUnknown' };

const HELD_KEY = {
	excluded: 'segmentEfforts.stateExcluded',
	under_review: 'segmentEfforts.stateUnderReview',
} as const satisfies Record<string, MessageKey>;

/**
 * The standing a catalogue effort's pill shows: its state when it is held
 * (`excluded` / `under_review`), with the trimmed reason or null, else its
 * rank. An `unclaimed` time (a park course the run did not choose, decisions
 * § 3095) is on no board until its runner adds it, so it says that and never
 * a rank the RPC cannot give. A state this build does not know says the rank
 * is unavailable, whatever rank arrives with it (decisions § 3498); a row
 * that carries no state at all is a board's, and keeps its rank.
 */
export function effortStanding(
	effort: { state?: string | null; state_reason?: string | null },
	rank: number | null,
): EffortStanding {
	const state = effort.state;
	if (state === 'excluded' || state === 'under_review') {
		const reason = effort.state_reason?.trim() ?? '';
		return { kind: 'held', labelKey: HELD_KEY[state], reason: reason === '' ? null : reason };
	}
	if (state === 'unclaimed') return { kind: 'unclaimed', labelKey: 'courseClaim.notOnBoard' };
	if (state != null && parseSegmentEffortState(state) !== 'ok') {
		return { kind: 'unknown', labelKey: 'segmentEfforts.rankUnknown' };
	}
	return { kind: 'rank', rank };
}

/**
 * An effort's state as the admin panel reads it. `unknown` is a value this
 * build has no name for (a state added by a later migration, or a malformed
 * answer): it must never read as `ok`, which would say the time is on the
 * boards and offer exclude and hold on it.
 */
export type ReadSegmentEffortState = SegmentEffortState | 'unknown';

const KNOWN_STATES: Record<SegmentEffortState, true> = {
	ok: true,
	excluded: true,
	under_review: true,
	unclaimed: true,
};

export function parseSegmentEffortState(raw: unknown): ReadSegmentEffortState {
	return typeof raw === 'string' && Object.hasOwn(KNOWN_STATES, raw) ? (raw as SegmentEffortState) : 'unknown';
}
