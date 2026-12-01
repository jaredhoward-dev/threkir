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

/** The two reads the page makes; the summary resolves the newest version. */
export interface SignalQualityReads {
	summary(): Promise<SignalQualityMetricRow[]>;
	flagged: FlaggedReader;
}

export type RunsResult =
	| { kind: 'page'; runs: SignalQualityFlaggedRun[]; hasMore: boolean }
	| { kind: 'error'; error: unknown }
	| { kind: 'stale' };

/** The page's whole data flow, without the component: the summary fixes the
 *  version, and every flagged-runs page after it (first, filter change, "load
 *  more") is read for that version. `runsPage` answers `stale` for a response
 *  a newer request has replaced, which the page ignores. */
export class SignalQualityLoader {
	version: number | null = null;
	private runs: SignalQualityFlaggedRun[] = [];
	private readonly requests = latestOnly();

	constructor(
		private readonly reads: SignalQualityReads,
		private readonly limit: number,
	) {}

	async summary(): Promise<SignalQualityMetricRow[]> {
		const rows = await this.reads.summary();
		this.version = summaryVersion(rows);
		this.runs = [];
		return rows;
	}

	async runsPage(flag: string | null, append: boolean): Promise<RunsResult> {
		const isCurrent = this.requests.begin();
		if (this.version === null) return { kind: 'page', runs: [], hasMore: false };
		const last = append && this.runs.length > 0 ? this.runs[this.runs.length - 1] : null;
		try {
			const page = await readFlaggedPage(this.reads.flagged, this.version, {
				flag,
				limit: this.limit,
				before: last ? { computed_at: last.computed_at, run_id: last.run_id } : null,
			});
			if (!isCurrent()) return { kind: 'stale' };
			this.runs = append ? [...this.runs, ...page.runs] : page.runs;
			return { kind: 'page', runs: this.runs, hasMore: page.hasMore };
		} catch (error) {
			return isCurrent() ? { kind: 'error', error } : { kind: 'stale' };
		}
	}
}
