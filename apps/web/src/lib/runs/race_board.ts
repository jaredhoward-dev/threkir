/// The live board between two whole reads: only the runners with a ping
/// received since the last one are asked for, and merged (decisions § 3544).

import { compareLeaderboard, type LeaderboardSortable } from './race_leaderboard';
import { LIVE_BOARD_POLL_MS } from './race_poll';

/// How far each read goes back over the one before it. A ping is stamped before
/// it commits, so one can appear after a read that began later. One held up
/// longer is on the board with the next whole read.
export const RACE_CHANGES_OVERLAP_MS = 2_000;
/// The board is read whole this often: a privacy zone, a deleted account or a
/// host's cleanup takes pings away and leaves nothing new to ask for.
export const RACE_BOARD_WHOLE_MS = LIVE_BOARD_POLL_MS;

export interface BoardChanges<P> {
	/// The server's clock when the read began.
	as_of: string;
	/// Null when the server was given no time, or one too old to go on from.
	pings: P[] | null;
}

/// Where the next read goes on from. It moves only with an answer that was
/// put on the board, so a dropped one is asked for again.
export interface BoardMark {
	asOf: string | null;
	wholeAt: number;
	/// The database is older than the read of changes.
	wholeOnly: boolean;
}

export const NO_BOARD_MARK: BoardMark = { asOf: null, wholeAt: -Infinity, wholeOnly: false };

type BoardPing = LeaderboardSortable & { at: string };

/// The newest `at` of each runner, compared as the server's own string: `Date`
/// would drop the microseconds. The same array when nothing moved.
export function mergeBoard<P extends BoardPing>(held: P[], changed: readonly P[]): P[] {
	const byRunner = new Map(held.map((p) => [p.user_id, p]));
	let moved = false;
	for (const p of changed) {
		const had = byRunner.get(p.user_id);
		if (had && had.at >= p.at) continue;
		byRunner.set(p.user_id, p);
		moved = true;
	}
	return moved ? [...byRunner.values()].sort(compareLeaderboard) : held;
}

export async function readBoard<P extends BoardPing>(o: {
	held: () => P[];
	mark: BoardMark;
	/// Nothing is new on the board of a race that takes no pings.
	running: boolean;
	whole: () => Promise<P[]>;
	/// Undefined from a database without the read.
	changes: (since: string | null) => Promise<BoardChanges<P> | undefined>;
	now?: () => number;
}): Promise<{ board: P[]; mark: BoardMark }> {
	const startedAt = (o.now ?? Date.now)();
	const age = startedAt - o.mark.wholeAt;
	const goOn = o.mark.asOf !== null && age >= 0 && age < RACE_BOARD_WHOLE_MS;
	let got: BoardChanges<P> | null | undefined = null;
	if (o.running && !o.mark.wholeOnly) {
		const since = goOn ? new Date(Date.parse(o.mark.asOf!) - RACE_CHANGES_OVERLAP_MS).toISOString() : null;
		try {
			got = await o.changes(since);
		} catch (err) {
			console.warn('race board: changes read failed, reading it whole', err);
		}
		if (got?.pings) {
			return { board: mergeBoard(o.held(), got.pings), mark: { ...o.mark, asOf: got.as_of } };
		}
	}
	// `as_of` is from before this read began, so nothing falls between the two.
	const board = await o.whole();
	return {
		board,
		mark: { asOf: got?.as_of ?? null, wholeAt: startedAt, wholeOnly: o.mark.wholeOnly || got === undefined }
	};
}
