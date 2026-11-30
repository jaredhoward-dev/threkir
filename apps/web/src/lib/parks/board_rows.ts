import type { GlobalSegmentEffort, GlobalSegmentLeaderboardEntry } from '../core/data';
import { assignCompetitionRanks } from '../segments/segments';

/** One row of `global_segment_leaderboard`, as PostgREST returns it. */
export interface GlobalSegmentBoardRow {
	effort_id: string;
	user_id: string;
	run_id: string;
	time_seconds: number;
	started_at: string;
	display_name: string | null;
	avatar_url: string | null;
	gender: string | null;
	age: number | null;
	verified?: boolean | null;
}

/// The board's rows as ranked entries. `verified` is the server's flag
/// (decisions § 2639): anything but `true`, including a row from a server
/// that predates the column, reads as not verified.
export function boardEntriesFromRows(
	rows: readonly GlobalSegmentBoardRow[],
	segmentId: string,
): GlobalSegmentLeaderboardEntry[] {
	return assignCompetitionRanks([...rows]).map(({ row, rank }) => ({
		effort: {
			id: row.effort_id,
			global_segment_id: segmentId,
			run_id: row.run_id,
			user_id: row.user_id,
			time_seconds: row.time_seconds,
			started_at: row.started_at,
			created_at: row.started_at,
		} as GlobalSegmentEffort,
		athlete: { id: row.user_id, display_name: row.display_name, avatar_url: row.avatar_url },
		rank,
		verified: row.verified === true,
	}));
}
