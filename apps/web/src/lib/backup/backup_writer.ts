/**
 * Streaming + parallel ZIP writer for the `run-app-backup` v1 format.
 *
 * Extracted from `backup.ts` so the writer is unit-testable without
 * importing supabase-js (which transitively pulls in SvelteKit's
 * `$app/env` virtual module, unavailable to `node --test` / `tsx --test`).
 *
 * Mirrors the mobile fix in
 * [decisions.md § 66](../../../docs/architecture/decisions.md#66-backup-zip-writes-stream-to-disk-and-download-tracks-in-bounded-batches):
 * each `add()` flushes the entry's compressed bytes to the underlying
 * `BlobWriter` and drops the JS-side copy, so peak heap is
 * `O(concurrency × avg-track-size)` rather than `O(total-archive-size)`.
 */

import {
	BlobWriter,
	TextReader,
	Uint8ArrayReader,
	ZipWriter
} from '@zip.js/zip.js';

export const BACKUP_FORMAT = 'run-app-backup';
export const BACKUP_VERSION = 1;

export interface BackupProgress {
	stage: 'runs' | 'tracks' | 'routes' | 'logs' | 'profile' | 'writing' | 'done';
	current: number;
	total: number;
}

/**
 * Bounded concurrency for parallel track downloads. Six matches the
 * mobile fix's `_kTrackDownloadConcurrency` — enough to amortize
 * per-request latency, low enough that peak in-flight memory is
 * small and the browser connection pool isn't saturated.
 */
export const TRACK_DOWNLOAD_CONCURRENCY = 6;

/**
 * What the writer put in an archive it just finished.
 *
 * The row reads that feed the writer are uncapped keyset walks
 * (`walkKeyset`), so apart from a read that died half-way — which the
 * caller reports through `incompleteSections` — the only way a web
 * archive can come up short of the account is a blob whose download
 * failed. `incomplete` names the sections that did, in the same
 * vocabulary the Go writer publishes (`BuildBackupZip` in
 * `apps/job_worker/internal/dataexport/server.go`) and the mobile writer
 * mirrors ([decisions.md § 668](../../../../docs/architecture/decisions.md)),
 * so one reader understands an archive from any writer.
 */
export interface BackupArchive {
	blob: Blob;
	/** Sorted section identifiers that came up short. Empty when whole. */
	incomplete: string[];
	blobsWanted: number;
	blobsWritten: number;
}

export interface BuildBackupZipOptions {
	runsOut: Record<string, unknown>[];
	routesOut: Record<string, unknown>[];
	profile: Record<string, unknown> | null;
	settingsPrefs: Record<string, unknown>;
	userId: string;
	exportedFrom: string;
	runsWithTracks: { id: string; track_url: string }[];
	/// Indoor runs, whose heart rate is a file beside the row instead of on a
	/// track.
	runsWithHeartRate?: { id: string; hr_series_url: string }[];
	gymWorkoutsOut?: Record<string, unknown>[];
	gymSetsOut?: Record<string, unknown>[];
	foodLogOut?: Record<string, unknown>[];
	fetchTrackBytes: (trackUrl: string) => Promise<Uint8Array>;
	/// Sections the CALLER already knows came up short — a row read that
	/// died half-way. Merged with the writer's own findings, mirroring the
	/// Go writer's `ExportCompleteness.Merge`.
	incompleteSections?: string[];
	concurrency?: number;
	onProgress?: (p: BackupProgress) => void;
}

export async function buildBackupZip(
	opts: BuildBackupZipOptions
): Promise<BackupArchive> {
	const concurrency = opts.concurrency ?? TRACK_DOWNLOAD_CONCURRENCY;
	if (concurrency < 1) {
		throw new Error('concurrency must be >= 1');
	}
	const onProgress = opts.onProgress;
	// `BlobWriter` accumulates the final ZIP to a Blob the browser
	// keeps disk-backed once it crosses the engine's blob-spill
	// threshold (~250 KB on Chrome). The JS heap doesn't grow with
	// total archive size.
	const blobWriter = new BlobWriter('application/zip');
	const zipWriter = new ZipWriter(blobWriter, { level: 6 });

	// Metadata first — small + cheap.
	await zipWriter.add('runs.json', new TextReader(JSON.stringify(opts.runsOut, null, 2)));
	await zipWriter.add('routes.json', new TextReader(JSON.stringify(opts.routesOut, null, 2)));
	await zipWriter.add(
		'profile.json',
		new TextReader(
			JSON.stringify(
				{
					profile: opts.profile ? stripId(opts.profile) : null,
					settings_prefs: opts.settingsPrefs
				},
				null,
				2
			)
		)
	);

	const logs: [string, Record<string, unknown>[]][] = [
		['gym_workouts.json', opts.gymWorkoutsOut ?? []],
		['gym_sets.json', opts.gymSetsOut ?? []],
		['food_log.json', opts.foodLogOut ?? []]
	];
	for (const [name, rows] of logs) {
		if (rows.length > 0) await zipWriter.add(name, new TextReader(JSON.stringify(rows, null, 2)));
	}

	// Tracks and heart-rate files — parallel batches of `concurrency`. Each
	// one's bytes flow `fetcher → ZipWriter.add → BlobWriter` and the JS-side
	// `Uint8Array` is unreferenced by the time the next batch fires.
	const addFiles = async (
		files: { key: string; entry: string }[],
		onBatch?: (done: number) => void
	): Promise<number> => {
		let added = 0;
		for (let i = 0; i < files.length; i += concurrency) {
			const batch = files.slice(i, i + concurrency);
			const pulls = await Promise.allSettled(
				batch.map(async (f) => ({ entry: f.entry, bytes: await opts.fetchTrackBytes(f.key) }))
			);
			for (const result of pulls) {
				if (result.status !== 'fulfilled') {
					// One dead download must not sink the archive — the run
					// row still ships in `runs.json` and restore lands it
					// without the file. But that is also the only way this file
					// can now be short of the account, so the shortfall leaves
					// the function in the returned summary and in the
					// manifest rather than stopping at a console line.
					console.warn('track download failed', result.reason);
					continue;
				}
				await zipWriter.add(
					result.value.entry,
					new Uint8ArrayReader(result.value.bytes),
					// Already gzipped — STORE rather than DEFLATE means no
					// wasted CPU on a re-compress that can't shrink the bytes
					// further.
					{ level: 0 }
				);
				added++;
			}
			onBatch?.(Math.min(i + batch.length, files.length));
		}
		return added;
	};
	const total = opts.runsWithTracks.length;
	onProgress?.({ stage: 'tracks', current: 0, total });
	const tracksAdded = await addFiles(
		opts.runsWithTracks.map((r) => ({ key: r.track_url, entry: `tracks/${r.id}.json.gz` })),
		(current) => onProgress?.({ stage: 'tracks', current, total })
	);
	const withHeartRate = opts.runsWithHeartRate ?? [];
	const hrAdded = await addFiles(
		withHeartRate.map((r) => ({ key: r.hr_series_url, entry: `hr/${r.id}.hr.json.gz` }))
	);

	const incomplete = [
		...new Set([
			...(opts.incompleteSections ?? []),
			...(tracksAdded < opts.runsWithTracks.length ? ['tracks'] : []),
			...(hrAdded < withHeartRate.length ? ['hr_series'] : [])
		])
	].sort();
	const manifest = {
		format: BACKUP_FORMAT,
		version: BACKUP_VERSION,
		exported_at: new Date().toISOString(),
		exported_by_user_id: opts.userId,
		exported_from: opts.exportedFrom,
		counts: {
			runs: opts.runsOut.length,
			routes: opts.routesOut.length,
			goals: 0,
			tracks: tracksAdded,
			hr_series: hrAdded,
			gym_workouts: opts.gymWorkoutsOut?.length ?? 0,
			food_log: opts.foodLogOut?.length ?? 0
		},
		complete: incomplete.length === 0,
		incomplete,
		// Said only when known (decisions § 3454): undefined writes no key.
		gym_history_complete:
			(opts.incompleteSections &&
				!incomplete.includes('gym_workouts') &&
				!incomplete.includes('gym_sets')) ||
			undefined
	};
	await zipWriter.add('manifest.json', new TextReader(JSON.stringify(manifest, null, 2)));

	onProgress?.({ stage: 'writing', current: 0, total: 1 });
	const blob = await zipWriter.close();
	onProgress?.({ stage: 'done', current: 1, total: 1 });
	return {
		blob,
		incomplete,
		blobsWanted: opts.runsWithTracks.length,
		blobsWritten: tracksAdded
	};
}

function stripId(row: Record<string, unknown>): Record<string, unknown> {
	const { id: _id, ...rest } = row;
	return rest;
}
