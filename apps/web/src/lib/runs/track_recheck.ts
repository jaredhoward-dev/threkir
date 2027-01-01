/// Reading a run again before its track leaves the page that shows it, by a
/// share, an export or a route made of it (decisions § 3697). A page open
/// since before a crop still holds what the runner took off. The phone's run
/// page does the same over its own store.

import { dbError } from '../core/supabase_error.ts';

/// How long the action waits for the account. No answer is not a change, so
/// past it the track on the page goes ahead, as it does offline. Short enough
/// that a browser still takes the tap for the runner's when the share opens.
export const TRACK_RECHECK_WAIT_MS = 3000;

export interface RunTrackFigures {
	started_at: string;
	duration_s: number;
	distance_m: number;
	track_url: string | null;
}

/// `unread`: the track has moved and the new one did not load.
export type TrackCheck = 'unchanged' | 'replaced' | 'held_back' | 'unread';

/// Whether the track read with [shown] may no longer be the run's: a crop
/// stores the new track at the same path and moves the figures. The room is
/// the one a figure rounded elsewhere gets.
export function trackMayHaveMoved(shown: RunTrackFigures, now: RunTrackFigures): boolean {
	return (
		shown.track_url !== now.track_url ||
		Math.abs(Date.parse(shown.started_at) - Date.parse(now.started_at)) >= 1000 ||
		Math.abs(shown.duration_s - now.duration_s) > 1 ||
		Math.abs(shown.distance_m - now.distance_m) > 10
	);
}

/// Check [shown]'s track against the account, and give the run the page should
/// show from now on when it has moved. `held_back` and `unread` are no track to
/// act on; an unread one leaves [shown] on the page, so the next tap asks again.
export async function recheckTrack<R extends RunTrackFigures & { track: readonly unknown[] | null }>(
	shown: R,
	account: {
		figures(): Promise<RunTrackFigures | null>;
		run(): Promise<{ run: R | null; error: unknown; trackUnread?: boolean }>;
	},
): Promise<{ check: TrackCheck; run: R }> {
	let now: RunTrackFigures | null;
	try {
		now = await account.figures();
	} catch (e) {
		console.warn('run not read again before its track is used', e);
		return { check: 'unchanged', run: shown };
	}
	if (!now || !trackMayHaveMoved(shown, now)) return { check: 'unchanged', run: shown };
	let fresh: R | null;
	try {
		const read = await account.run();
		if (read.error) throw dbError(read.error);
		if (read.trackUnread) throw new Error('the track did not load');
		fresh = read.run;
	} catch (e) {
		console.warn('moved run not read', e);
		return { check: 'unread', run: shown };
	}
	const run = fresh ?? { ...shown, ...now, track: null };
	return { check: (run.track?.length ?? 0) >= 2 ? 'replaced' : 'held_back', run };
}
