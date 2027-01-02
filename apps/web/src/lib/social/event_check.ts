/// Whether an event open on screen is still there, asked now and then while the
/// tab is visible: realtime carries changes to what hangs off an event, not its
/// deletion, so a page nobody touches would go on showing it
/// (decisions § 3768).

import { startRacePoll, type RacePollDeps } from '../runs/race_poll';

/// The pace at which both event pages already re-read a finished race's
/// results: one row by its id, thirty asks an hour at most.
export const EVENT_CHECK_MS = 120_000;
export const EVENT_CHECK_CAP_MS = 600_000;

export function startEventCheck(
	o: {
		/// When the event was last asked for by any path; a younger ask stands.
		askedAt: () => number;
		/// Draws its own answer, and throws when it got none.
		ask: () => Promise<unknown>;
	},
	deps?: RacePollDeps,
): () => void {
	return startRacePoll(
		{
			baseMs: EVENT_CHECK_MS,
			capMs: EVENT_CHECK_CAP_MS,
			freshAt: o.askedAt,
			ask: o.ask,
			apply: () => {},
			onFail: (_, e) => console.warn('event check failed', e),
		},
		deps,
	);
}
