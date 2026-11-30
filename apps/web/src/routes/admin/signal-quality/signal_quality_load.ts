/// The data flow of /admin/signal-quality (issue #1455, decisions § 2657):
/// one detector version governs both reads.
///
/// The summary RPC resolves the newest version itself (null asks for the
/// newest). The flagged-runs RPC would resolve it again on its own if it were
/// called with null, so a version bump landing between the two calls would
/// list the new version's runs under the old version's summary and judge them
/// against the old version's thresholds. The page therefore reads the summary
/// first, takes the version every one of its rows carries, and pins every
/// flagged-runs page (the first, each filter change, each "load more") to
/// that number; a page whose rows carry another version is refused rather
/// than shown. A second guard drops a superseded response: the flag filter
/// can change while a page is in flight, and the older answer must not
/// overwrite the newer one.

import type { SignalQualityFlaggedRun, SignalQualityMetricRow } from '#lib/core/data.ts';

export interface FlaggedPageRequest {
	flag: string | null;
	detectorVersion: number;
	limit: number;
	before: { computed_at: string; run_id: string } | null;
}

/** The flagged-runs read, with the version always given (never null). */
export type FlaggedReader = (opts: FlaggedPageRequest) => Promise<SignalQualityFlaggedRun[]>;

/** The page's version: the one the summary resolved. Null when nothing is
 *  logged (the summary is empty). Every row of one summary carries the same
 *  version; a summary that mixes them is refused. */
export function summaryVersion(summary: readonly SignalQualityMetricRow[]): number | null {
	if (summary.length === 0) return null;
	const version = summary[0].detector_version;
	const other = summary.find((r) => r.detector_version !== version);
	if (other) throw new SignalQualityVersionMismatch(version, other.detector_version);
	return version;
}

export class SignalQualityVersionMismatch extends Error {
	constructor(
		readonly expected: number,
		readonly got: number,
	) {
		super(`signal quality: expected detector version ${expected}, got ${got}`);
		this.name = 'SignalQualityVersionMismatch';
	}
}

/** One page of flagged runs for exactly `version`. */
export async function readFlaggedPage(
	read: FlaggedReader,
	version: number,
	opts: { flag: string | null; limit: number; before: FlaggedPageRequest['before'] },
): Promise<{ runs: SignalQualityFlaggedRun[]; hasMore: boolean }> {
	const runs = await read({ flag: opts.flag, detectorVersion: version, limit: opts.limit, before: opts.before });
	const other = runs.find((r) => r.detector_version !== version);
	if (other) throw new SignalQualityVersionMismatch(version, other.detector_version);
	return { runs, hasMore: runs.length === opts.limit };
}

/** Last request wins: `begin()` returns a check that stays true only until
 *  the next `begin()`. */
export function latestOnly(): { begin(): () => boolean } {
	let seq = 0;
	return {
		begin() {
			const mine = ++seq;
			return () => mine === seq;
		},
	};
}
