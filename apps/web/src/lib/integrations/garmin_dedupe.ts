/// Pure dedupe-key helper for the Garmin bulk importer, split out of
/// `garmin-zip.ts` so it can be unit-tested without pulling in that
/// module's Svelte / Supabase dependency graph.

import type { DeletedRun } from '../settings/recently_deleted';
import { KEYSET_WALK_PAGE_SIZE, walkKeyset, type KeysetKey } from '../core/keyset_page';

/// Canonical dedupe key for the `started_at + distance` fallback path.
/// The three sources that feed the importer's `seenComposite` set format
/// these fields differently — the DB serialises `started_at` as a
/// timestamptz (`2026-01-01T09:00:00+00:00`) while parsed imports carry a
/// `Z`-suffixed ISO string, and distances arrive as floats from the DB
/// but rounded ints from the GPX/TCX path. Left un-normalised the same
/// logical run never matched itself across a re-import, so every GPX/TCX
/// re-import duplicated. Normalise both (parse → toISOString, round
/// metres) so all three paths produce the same key.
export function compositeKey(startedAt: string, distanceM: number | null | undefined): string {
	const parsed = Date.parse(startedAt);
	const ts = Number.isFinite(parsed) ? new Date(parsed).toISOString() : startedAt;
	return `${ts}|${Math.round(distanceM ?? 0)}`;
}

/// Cross-provider near-duplicate guard.
///
/// `compositeKey` above only matches EXACT (rounded) start + distance, and
/// the importer's `garmin_id` key only matches the same FIT file. Neither
/// catches the same physical activity that already arrived under another
/// source: a Garmin watch that auto-uploaded to Strava lands a
/// `source='strava'` row, then the user imports the Garmin bulk-export ZIP
/// and the `source='garmin'`-scoped dedupe never sees the Strava row — so the
/// run duplicates. Two recordings of one effort start within seconds and
/// cover ~the same distance. Two short laps can pass that too, so
/// `isStoredCopy` below is what decides. Keep in lockstep with the Deno twin
/// `isCrossProviderDuplicate` in
/// `apps/backend/supabase/functions/_shared/strava.ts`.

/// A run's identity for cross-provider matching: start instant (epoch ms)
/// and total distance (metres).
export interface RunIdentity {
	startedAtMs: number;
	distanceM: number;
}

/// A run an import is compared with. No duration, or 0, is unknown.
export interface ImportedEffort extends RunIdentity {
	durationS?: number;
}

/// A run read from a file, as the check against Recently deleted takes it. Its
/// duration is the one it would be stored with, 0 when the file has none.
export interface ImportedFileRun {
	startedAt: string;
	distancesM: readonly number[];
	durationS: number;
}

/// Max start-time gap (seconds) for two rows to be the same effort.
export const CROSS_PROVIDER_START_TOLERANCE_S = 180;
/// Max relative distance difference for two rows to be the same effort.
export const CROSS_PROVIDER_DISTANCE_FRACTION = 0.05;

/// True when `candidate` is a near-duplicate of any row in `existing` —
/// start within the tolerance AND distance within the fraction. A run with no
/// distance is never one: the start alone does not say (decisions § 3433).
export function isCrossProviderDuplicate(
	candidate: RunIdentity,
	existing: readonly RunIdentity[],
): boolean {
	if (!Number.isFinite(candidate.startedAtMs)) return false;
	for (const row of existing) {
		if (!Number.isFinite(row.startedAtMs) || !Number.isFinite(row.distanceM)) continue;
		const dtS = Math.abs(candidate.startedAtMs - row.startedAtMs) / 1000;
		if (dtS > CROSS_PROVIDER_START_TOLERANCE_S) continue;
		const larger = Math.max(Math.abs(candidate.distanceM), Math.abs(row.distanceM));
		const diff = Math.abs(candidate.distanceM - row.distanceM);
		if (larger > 0 && diff <= larger * CROSS_PROVIDER_DISTANCE_FRACTION) return true;
	}
	return false;
}

/// Whether [candidate] is one of [existing]: about the same start and distance,
/// and under way at the same moment. Each repeat of a track session is a file of
/// its own, two 400 m repeats start within the window and measure the same, and
/// nobody is on two runs at once. A run that does not say how long it lasted is
/// judged by the first two alone. Twins: `isStoredCopy` in `core_models` and in
/// `_shared/strava.ts`, and the worker's `IsStoredCopy`; all replay
/// `stored_copy_cases` in `fixtures/strava_other_upload_cases.json`.
export function isStoredCopy(candidate: ImportedEffort, existing: readonly ImportedEffort[]): boolean {
	return existing.some((held) => {
		const [first, second] = candidate.startedAtMs < held.startedAtMs ? [candidate, held] : [held, candidate];
		return (
			(!first.durationS || second.startedAtMs < first.startedAtMs + first.durationS * 1000) &&
			isCrossProviderDuplicate(candidate, [held])
		);
	});
}

/// Whether a file that names no run holds one of [deleted], the runs in Recently
/// deleted: it started in the same second, which two runs cannot do, or it
/// is an `isStoredCopy` of it under any of its distances. A false start the
/// runner deleted can sit that close to the run they kept, so the distance has
/// to agree, and a lap that began after the deleted one ended is a run of its
/// own. A database older than the distance answers by the second alone, one
/// older than the duration by start and distance (decisions § 3417, § 3432,
/// § 3469). Dart twin: `isDeletedEffort`; both replay `deleted_run_cases` in
/// `fixtures/strava_other_upload_cases.json`.
export function isDeletedRun(file: ImportedFileRun, deleted: Iterable<DeletedRun>): boolean {
	const startedAtMs = Date.parse(file.startedAt);
	for (const { itemDate, distanceM, durationS } of deleted) {
		const run = {
			startedAtMs: Date.parse(itemDate ?? ''),
			distanceM: distanceM ?? NaN,
			durationS: durationS ?? undefined,
		};
		if (Math.abs(startedAtMs - run.startedAtMs) < 1000) return true;
		if (file.distancesM.some((d) => isStoredCopy({ startedAtMs, distanceM: d, durationS: file.durationS }, [run]))) return true;
	}
	return false;
}

/// Whether an import is already present under any of [distancesM]: its
/// normalised `compositeKey` is in [seenComposite], or it is a
/// `isStoredCopy` of [existing]. An importer whose distance rule
/// changed passes what it stores now and what it stored before, so a run
/// imported under the old rule is still the same run: a Garmin TCX was stored
/// at the hop-sum of its positions until #1387 and at its device distance
/// since, and on a city start the two differ by more than the 5 % the
/// cross-provider guard allows.
export function isImportDuplicate(
	startedAt: string,
	distancesM: readonly number[],
	seenComposite: ReadonlySet<string>,
	existing: readonly ImportedEffort[],
	durationS?: number,
): boolean {
	const startedAtMs = Date.parse(startedAt);
	for (const distanceM of distancesM) {
		if (!Number.isFinite(distanceM)) continue;
		if (seenComposite.has(compositeKey(startedAt, distanceM))) return true;
		if (
			Number.isFinite(startedAtMs) &&
			isStoredCopy({ durationS, startedAtMs, distanceM: Math.round(distanceM) }, existing)
		) {
			return true;
		}
	}
	return false;
}

/// Whether [parts], tracks of a file that together are one recording [whole],
/// have to come in one by one because the account has some of them and not the
/// whole. Joined, a part already here would be here twice. [runs] are the
/// account's, with those in Recently deleted: restoring one brings it back.
///
/// The whole being here wins, or its last track would be added beside it. A
/// short track moves the total by less than the 5 % two devices may differ by,
/// so one run can pass for the whole and for a part at once. Exact figures
/// settle it, as this importer stored them. After that it is the whole, unless
/// it starts and measures nearer a later track. How long it lasted is no help:
/// some sources leave the pauses out.
export function heldInParts(
	whole: ImportedFileRun,
	parts: readonly ImportedFileRun[],
	runs: readonly ImportedEffort[],
): boolean {
	const dated = runs.filter((run) => Number.isFinite(run.startedAtMs));
	if (dated.some((run) => isExactly(whole, run))) return false;
	let partHere = false;
	for (const run of dated) {
		if (parts.some((part) => isExactly(part, run))) {
			partHere = true;
			continue;
		}
		const copied = parts.filter((part) => isCopyOf(part, run));
		if (isCopyOf(whole, run) && !copied.some((part) => isNearer(part, whole, run))) return false;
		if (copied.length > 0) partHere = true;
	}
	return partHere;
}

function isExactly(file: ImportedFileRun, run: ImportedEffort): boolean {
	const key = compositeKey(new Date(run.startedAtMs).toISOString(), run.distanceM);
	return file.distancesM.some((distanceM) => compositeKey(file.startedAt, distanceM) === key);
}

function isCopyOf(file: ImportedFileRun, run: ImportedEffort): boolean {
	const startedAtMs = Date.parse(file.startedAt);
	return file.distancesM.some((distanceM) => isStoredCopy({ startedAtMs, distanceM, durationS: file.durationS }, [run]));
}

function isNearer(part: ImportedFileRun, whole: ImportedFileRun, run: ImportedEffort): boolean {
	const startGap = (file: ImportedFileRun) => Math.abs(Date.parse(file.startedAt) - run.startedAtMs);
	const distanceGap = (file: ImportedFileRun) => Math.min(...file.distancesM.map((d) => Math.abs(d - run.distanceM)));
	return startGap(part) < startGap(whole) && distanceGap(part) < distanceGap(whole);
}

/// A raw `runs` row as PostgREST returns it; `id`
/// and `started_at` are the walk's cursor.
export interface RawRunRow {
	id: string;
	started_at: string | null;
	distance_m: number | null;
	duration_s?: number | null;
}

/// The order both ZIP importers walk the existing runs in: newest first, `id`
/// breaking a `started_at` tie so the order is total. Both NOT NULL.
export const RUN_DEDUPE_ORDER: readonly KeysetKey[] = [
	{ column: 'started_at', ascending: false, nullsFirst: true },
	{ column: 'id', ascending: false, nullsFirst: true },
];

/// One keyset page of the existing runs: apply `after` (null on the first
/// page), sort by `RUN_DEDUPE_ORDER`, take `limit`.
export type DedupePage<R> = (
	after: string | null,
	limit: number,
) => PromiseLike<{ data: R[] | null; error: unknown }>;

/// Pull every existing run's start + distance identity across ALL sources.
/// PostgREST caps an unbounded SELECT at 1000 rows, which for the high-volume
/// pros the cross-provider guard exists to protect (1000+ runs) would compare
/// against an arbitrary slice and re-import duplicates anyway — so the read
/// is walked, and walked by keyset cursor: an OFFSET walk over a history that
/// a sync changes mid-import drops a row at a page boundary, and a dropped
/// identity is a run imported twice (§ 1936). A page error ends the walk with
/// what it has and calls [onShort], which an importer uses to refuse: a run
/// the walk never reached would be imported a second time (§ 3209).
export async function collectRunIdentities(
	fetchPage: DedupePage<RawRunRow>,
	pageSize: number = KEYSET_WALK_PAGE_SIZE,
	onShort?: (error: unknown) => void,
): Promise<ImportedEffort[]> {
	const walk = await walkKeyset(RUN_DEDUPE_ORDER, fetchPage, { pageSize });
	if (!walk.complete) {
		console.warn('collectRunIdentities: the walk ended short', walk.error);
		onShort?.(walk.error);
	}
	const out: ImportedEffort[] = [];
	for (const r of walk.rows) {
		const ms = Date.parse(r.started_at ?? '');
		if (!Number.isFinite(ms)) continue;
		out.push({
			startedAtMs: ms,
			distanceM: Number(r.distance_m ?? 0),
			durationS: Number(r.duration_s ?? 0),
		});
	}
	return out;
}
