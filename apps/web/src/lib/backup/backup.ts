import { supabase } from '../core/supabase';
import { dbError } from '../core/supabase_error';
import { queryChunked } from '../social/feed_merge';
import type { JsonObject } from '../types';
import type { Insertable } from '../core/database';
import type { Json } from '../database.types';

/// A jsonb column read back as the bag it is supposed to be. `Json` admits a
/// string, a number, a boolean and an array as well as an object, and none of
/// those is a preferences bag; the archive reader discards them on the way back
/// in, so the writer refuses to put one in.
function prefsBagOf(value: Json | null | undefined): JsonObject {
	return value != null && typeof value === 'object' && !Array.isArray(value) ? value : {};
}
import { TABLES, BUCKETS } from '../core/schema';
import { markListsStale } from '../core/list_freshness';
import { auth } from '../stores/auth.svelte';
import { fetchHealthDataConsented } from '../core/data';
import { trashedRuns } from '../settings/recently_deleted_api';
import { trackBytesWithoutBpm } from '../core/heart_rate_consent';
import { walkKeyset, type KeysetKey, type KeysetWalk } from '../core/keyset_page';
import {
	buildBackupZip,
	BACKUP_FORMAT,
	BACKUP_VERSION
} from './backup_writer';
import type { BackupArchive, BackupProgress } from './backup_writer';
import { parseBackupArchive } from './backup_reader';
import {
	restoreOrchestrate,
	RUN_FILL_COLUMNS,
	type RestoreBackend,
	type RestoreProgress,
	type RestoreResult
} from './restore_orchestrator';

/**
 * Backup + restore for a user's runs, routes, and profile. See
 * `docs/ops/backup_restore.md` for the on-disk format.
 *
 * The archive keeps GPS tracks pre-gzipped so restore can upload them
 * straight into the `runs` Storage bucket without a re-encode step.
 *
 * **Streaming construction (May 2026):** the write side delegates to
 * `buildBackupZip` in `./backup_writer.ts`, which uses
 * `@zip.js/zip.js`'s `ZipWriter` + `BlobWriter`. Each entry's bytes
 * flush to the underlying Blob and the JS-side copy drops; the write
 * path was the heap hot-spot. Restore reads through the same library
 * (`openZip` in core/zip_archive.ts), member by member by name. Mirrors the mobile fix in
 * [decisions.md § 66](../../../docs/architecture/decisions.md#66-backup-zip-writes-stream-to-disk-and-download-tracks-in-bounded-batches).
 */

export { BACKUP_FORMAT, BACKUP_VERSION };
export type { BackupArchive, BackupProgress };

export type { RestoreProgress, RestoreResult } from './restore_orchestrator';

/// Newest run first, `id` breaking a `started_at` tie so the walk's order is
/// total. Both NOT NULL.
const BACKUP_RUN_ORDER: readonly KeysetKey[] = [
	{ column: 'started_at', ascending: false, nullsFirst: true },
	{ column: 'id', ascending: false, nullsFirst: true },
];

/// `routes` has no natural sort, so the walk orders on the primary key alone.
const BACKUP_ROUTE_ORDER: readonly KeysetKey[] = [
	{ column: 'id', ascending: true, nullsFirst: false },
];

/// A whole table walked on its primary key.
function walkById<T extends object>(
	fetchPage: (
		after: string | null,
		limit: number
	) => PromiseLike<{ data: T[] | null; error: unknown }>
): Promise<KeysetWalk<T>> {
	return walkKeyset<T>(BACKUP_ROUTE_ORDER, fetchPage);
}

async function wholeWalk<T extends object>(walk: Promise<KeysetWalk<T>>): Promise<T[]> {
	const read = await walk;
	if (read.error) throw dbError(read.error as Parameters<typeof dbError>[0]);
	if (!read.complete) throw new Error('a list could not be read in full');
	return read.rows;
}

/**
 * Build the account's local backup archive.
 *
 * Returns the writer's own verdict alongside the bytes, not just the
 * bytes: a track whose download failed is skipped so one dead blob
 * can't sink the file, which makes the returned `incomplete` and the
 * archive's manifest the only record that it is short. The caller has
 * to disclose that — an archive that reads as whole is what someone
 * wipes a device on.
 */
export async function createBackup(
	onProgress?: (p: BackupProgress) => void
): Promise<BackupArchive> {
	const userId = auth.user?.id;
	if (!userId) throw new Error('Not authenticated');

	// WALKED, and uncapped. An unranged select is clamped to `db-max-rows`
	// (1000) and answered 200 with no flag, so a deep history backed itself
	// up, was told it succeeded, and found out at restore. Walked by keyset
	// cursor, not by OFFSET: a run synced or deleted while the backup is
	// between two pages moves every later position, and an OFFSET walk then
	// archives one run twice or not at all under a manifest saying `complete`
	// (§ 1936).
	onProgress?.({ stage: 'runs', current: 0, total: 1 });
	const runsRead = await walkRunRows(userId);
	// Nothing at all is a failed backup, not a short one — the runner gets
	// the error rather than a file with no runs in it. A read that died
	// PART-way still holds runs worth keeping, so it ships flagged.
	if (runsRead.error && runsRead.rows.length === 0) throw dbError(runsRead.error);
	const runRows = runsRead.rows;

	onProgress?.({ stage: 'routes', current: 0, total: 1 });
	const routesRead = await walkKeyset<Record<string, unknown>>(BACKUP_ROUTE_ORDER, (after, limit) => {
		let q = supabase.from('routes').select('*').eq('user_id', userId);
		if (after) q = q.or(after);
		for (const k of BACKUP_ROUTE_ORDER) {
			q = q.order(k.column, { ascending: k.ascending, nullsFirst: k.nullsFirst });
		}
		return q.limit(limit);
	});
	const routes = routesRead.rows;

	onProgress?.({ stage: 'logs', current: 0, total: 1 });
	const gymRead = await walkById<Record<string, unknown>>((after, limit) => {
		const q = supabase.from(TABLES.gym_workouts).select('*').eq('user_id', userId);
		return (after ? q.or(after) : q).order('id', { ascending: true }).limit(limit);
	});
	const setsRead = await walkById<Record<string, unknown>>((after, limit) => {
		const q = supabase
			.from(TABLES.gym_sets)
			.select('*, gym_workouts!inner(user_id)')
			.eq('gym_workouts.user_id', userId);
		return (after ? q.or(after) : q).order('id', { ascending: true }).limit(limit);
	});
	const foodRead = await walkById<Record<string, unknown>>((after, limit) => {
		const q = supabase.from(TABLES.food_log).select('*').eq('user_id', userId);
		return (after ? q.or(after) : q).order('id', { ascending: true }).limit(limit);
	});

	onProgress?.({ stage: 'profile', current: 0, total: 1 });
	// Use the get_my_profile RPC because subscription_tier / parkrun_number
	// / subscription_at are column-level revoked from authenticated direct
	// reads (migration 20260707_001).
	//
	// Graded, not discarded. These two reads are the rest of the archive,
	// and an error here used to leave `profile: null` / an empty prefs bag
	// under a manifest still claiming `complete: true` — the same false
	// all-clear the paged row reads were fixed for. A missing settings ROW
	// is not a shortfall (a runner who never changed a preference has
	// none); only an error is.
	const { data: profile, error: profileErr } = await supabase.rpc('get_my_profile', undefined, { get: true }).maybeSingle();
	const { data: userSettings, error: settingsErr } = await supabase
		.from('user_settings')
		.select('prefs')
		.eq('user_id', userId)
		.maybeSingle();

	// Strip user_id from rows so the archive is re-homeable.
	const runsOut = runRows.map((r) => {
		const { user_id: _uid, ...rest } = r;
		return rest;
	});
	const routesOut = routes.map((r) => {
		const { user_id: _uid, ...rest } = r;
		return rest;
	});

	const runsWithTracks = runRows.filter(
		(r): r is JsonObject & { id: string; track_url: string } =>
			typeof r.id === 'string' &&
			typeof r.track_url === 'string' &&
			r.track_url.length > 0
	);

	const runsWithHeartRate = runRows.filter(
		(r): r is JsonObject & { id: string; hr_series_url: string } =>
			typeof r.id === 'string' &&
			typeof r.hr_series_url === 'string' &&
			r.hr_series_url.length > 0
	);
	const ownRow = ({ user_id: _uid, gym_workouts: _parent, ...rest }: Record<string, unknown>) => rest;

	return buildBackupZip({
		runsOut,
		routesOut,
		gymWorkoutsOut: gymRead.rows.map(ownRow),
		gymSetsOut: setsRead.rows.map(ownRow),
		foodLogOut: foodRead.rows.map(ownRow),
		runsWithHeartRate,
		profile: profile ?? null,
		// `user_settings.prefs` is jsonb, so the column can legitimately hold a
		// scalar or an array. Anything but an object is not a prefs bag, and
		// the archive's own reader already discards one; narrowing here keeps
		// the writer from putting a shape the reader will drop into the file.
		settingsPrefs: prefsBagOf(userSettings?.prefs),
		userId,
		exportedFrom: 'web',
		runsWithTracks,
		fetchTrackBytes: defaultTrackFetcher,
		// A row read that came up short is the caller's finding, not the
		// writer's; the manifest merges both.
		incompleteSections: [
			...(runsRead.complete ? [] : ['runs']),
			...(routesRead.complete ? [] : ['routes']),
			...(gymRead.complete ? [] : ['gym_workouts']),
			...(setsRead.complete ? [] : ['gym_sets']),
			...(foodRead.complete ? [] : ['food_log']),
			...(profileErr ? ['profile'] : []),
			...(settingsErr ? ['settings_prefs'] : [])
		],
		onProgress,
	});
}

function walkRunRows(userId: string): Promise<KeysetWalk<Record<string, unknown>>> {
	return walkKeyset<Record<string, unknown>>(BACKUP_RUN_ORDER, (after, limit) => {
		let q = supabase.from(TABLES.runs).select('*').eq('user_id', userId);
		if (after) q = q.or(after);
		for (const k of BACKUP_RUN_ORDER) {
			q = q.order(k.column, { ascending: k.ascending, nullsFirst: k.nullsFirst });
		}
		return q.limit(limit);
	});
}

/// Every run on the account, for the CSV and JSON files. Throws rather than
/// hand back a part: neither file has anywhere to say it is short.
export async function fetchAllRunRows(): Promise<Record<string, unknown>[]> {
	const userId = auth.user?.id;
	if (!userId) throw new Error('Not authenticated');
	return wholeWalk(walkRunRows(userId));
}

/**
 * Default Storage-backed track fetcher. Pulled out as a function so
 * tests can substitute a deterministic in-memory fake without booting
 * supabase-js.
 */
async function defaultTrackFetcher(trackUrl: string): Promise<Uint8Array> {
	const { data, error } = await supabase.storage.from(BUCKETS.runs).download(trackUrl, {}, { cache: 'no-store' });
	if (error || !data) {
		throw error ? dbError(error) : new Error('track download returned no body');
	}
	return new Uint8Array(await data.arrayBuffer());
}

// `buildBackupZip` lives in `./backup_writer.ts` so the streaming +
// parallel-download contract is unit-testable without supabase-js.
// Re-exported here for callers that still import from `./backup`.
export { buildBackupZip } from './backup_writer';
export type { BuildBackupZipOptions } from './backup_writer';

export async function restoreBackup(
	file: File | Blob,
	opts: { onProgress?: (p: RestoreProgress) => void } = {}
): Promise<RestoreResult> {
	const userId = auth.user?.id;
	if (!userId) throw new Error('Not authenticated');
	const onProgress = opts.onProgress;

	onProgress?.({ stage: 'reading', current: 0, total: 1 });
	const parsed = await parseBackupArchive(file);

	return restoreOrchestrate(parsed, userId, supabaseRestoreBackend(), { onProgress });
}

/**
 * Production [RestoreBackend] adapter — thin wrappers around the
 * existing supabase-js calls. Tests substitute a counter-tracking
 * fake; see `restore_orchestrator.test.ts`.
 */
// Each `as Insertable<...>` below narrows a VALUE shape, not a column set: the
// orchestrator has already filtered every row against the generated Insert
// keys (`restore_columns.ts`), so a name this build's schema has no home for
// never reaches here. What no client can check is the values — an archived row
// is JSON out of a file the user supplied, so a `distance_m` of `"far"` is
// still the server's to refuse, and it comes back as a PostgREST 400 the
// restore loop records in `result.warnings` rather than aborting on.
function supabaseRestoreBackend(): RestoreBackend {
	return {
		async upsertProfile(row) {
			const { error } = await supabase
				.from('user_profiles')
				.upsert(row as Insertable<'user_profiles'>);
			if (error) throw dbError(error);
		},
		async upsertSettings(prefs) {
			const userId = auth.user?.id;
			if (!userId) throw new Error('Not authenticated');
			const { error } = await supabase.from('user_settings').upsert({
				user_id: userId,
				prefs,
				updated_at: new Date().toISOString()
			});
			if (error) throw dbError(error);
		},
		healthDataConsented: fetchHealthDataConsented,
		async uploadTrack(path, bytes) {
			// A restored track carries whatever bpm the archive held; without
			// health-data consent it is uploaded without it (decisions § 2514).
			const body = (await fetchHealthDataConsented()) ? bytes : await trackBytesWithoutBpm(bytes);
			const { error } = await supabase.storage.from(BUCKETS.runs).upload(path, body, {
				contentType: 'application/gzip',
				upsert: true,
				cacheControl: '0'
			});
			if (error) throw dbError(error);
		},
		async uploadHeartRate(path, bytes) {
			const { error } = await supabase.storage.from(BUCKETS.runs).upload(path, new Blob([bytes as BlobPart]), {
				contentType: 'application/gzip',
				upsert: true,
				cacheControl: '0'
			});
			if (error) throw dbError(error);
		},
		async fetchOwned() {
			const userId = auth.user?.id;
			if (!userId) throw new Error('Not authenticated');
			const [runs, routes, gym, food, trashed] = await Promise.all([
				wholeWalk(walkById((after, limit) => {
					const q = supabase.from(TABLES.runs).select('id, external_id, started_at, distance_m, duration_s, track_url, hr_series_url, route_id, event_id, race_listing_id, restored_at:metadata->>restored_at').eq('user_id', userId);
					return (after ? q.or(after) : q).order('id', { ascending: true }).limit(limit);
				})),
				wholeWalk(walkById((after, limit) => {
					const q = supabase.from('routes').select('id').eq('user_id', userId);
					return (after ? q.or(after) : q).order('id', { ascending: true }).limit(limit);
				})),
				wholeWalk(walkById((after, limit) => {
					const q = supabase.from(TABLES.gym_workouts).select('id, set_count, last_modified_at').eq('user_id', userId);
					return (after ? q.or(after) : q).order('id', { ascending: true }).limit(limit);
				})),
				wholeWalk(walkById((after, limit) => {
					const q = supabase.from(TABLES.food_log).select('id').eq('user_id', userId);
					return (after ? q.or(after) : q).order('id', { ascending: true }).limit(limit);
				})),
				trashedRuns()
			]);
			const runIdByExternalId = new Map<string, string>();
			for (const r of runs) if (r.external_id) runIdByExternalId.set(r.external_id, r.id);
			return {
				runIds: new Set(runs.map((r) => r.id)),
				trashedRuns: trashed,
				runIdByExternalId,
				runIdentities: runs.map((r) => ({
					startedAtMs: Date.parse(r.started_at),
					distanceM: Number(r.distance_m ?? 0),
					durationS: Number(r.duration_s ?? 0)
				})),
				restoredAtByRunId: new Map(
					runs.flatMap((r) => (r.restored_at ? [[r.id, r.restored_at] as const] : []))
				),
				filledByRunId: new Map(
					runs.map((r) => [r.id, new Set(RUN_FILL_COLUMNS.filter((key) => r[key]))] as const)
				),
				routeIds: new Set(routes.map((r) => r.id)),
				gymWorkoutIds: new Set(gym.map((r) => r.id)),
				gymVersionsWithoutSets: new Map(
					gym.flatMap((r) => (r.set_count === 0 ? [[r.id, r.last_modified_at] as const] : []))
				),
				foodIds: new Set(food.map((r) => r.id))
			};
		},
		async upsertGymWorkout(row) {
			markListsStale('history');
			const { data, error } = await supabase.rpc('restore_gym_workout_row', {
				p_row: row as Json,
			});
			if (error) throw dbError(error);
			// Skipped: it is in Recently deleted.
			if (!data) throw new Error('gym workout not saved');
		},
		async upsertGymSets(rows) {
			const send = async (sets: JsonObject[]) => {
				const { error } = await supabase
					.from(TABLES.gym_sets)
					.upsert(sets as Insertable<'gym_sets'>[], { onConflict: 'id' });
				if (error) throw dbError(error);
			};
			try {
				await send(rows);
			} catch (e) {
				// The catalogue no longer has one of the exercises. The set keeps
				// its own name for it, so only the link goes.
				if ((e as { code?: unknown }).code !== '23503') throw e;
				await send(rows.map((set) => ({ ...set, exercise_id: null })));
			}
		},
		async fillGymSets(id, version, sets) {
			markListsStale('history');
			const send = async (rows: JsonObject[]) => {
				const { data, error } = await supabase.rpc('save_gym_workout_edit', {
					p_id: id,
					p_expected_last_modified_at: version,
					p_expected_sets: [],
					p_patch: {},
					p_sets: rows as Json
				});
				if (error) throw dbError(error);
				return (data as { status?: unknown } | null)?.status === 'saved';
			};
			// The server gives each set its own id.
			const rows = sets.map(({ id: _id, workout_id: _workout, ...set }) => set);
			try {
				return await send(rows);
			} catch (e) {
				if ((e as { code?: unknown }).code !== '23503') throw e;
				return await send(rows.map((set) => ({ ...set, exercise_id: null })));
			}
		},
		async upsertFood(rows) {
			markListsStale('history');
			const { error } = await supabase
				.from(TABLES.food_log)
				.upsert(rows as Insertable<'food_log'>[], { onConflict: 'id' });
			if (error) throw dbError(error);
		},
		async upsertRun(row) {
			markListsStale('runs', 'history', 'routes');
			const { data, error } = await supabase
				.from(TABLES.runs)
				.upsert(row as Insertable<'runs'>, { onConflict: 'id' })
				.select('id');
			if (error) throw dbError(error);
			return data.length > 0;
		},
		async fillRun(id, fill) {
			const userId = auth.user?.id;
			if (!userId) throw new Error('Not authenticated');
			markListsStale('runs', 'history', 'routes');
			const { data, error } = await supabase
				.from(TABLES.runs)
				.update(fill)
				.eq('id', id)
				.eq('user_id', userId)
				.select('id');
			if (error) throw dbError(error);
			return data.length > 0;
		},
		async upsertRoute(row) {
			markListsStale('routes');
			const { error } = await supabase
				.from('routes')
				.upsert(row as Insertable<'routes'>, { onConflict: 'id' });
			if (error) throw dbError(error);
		},
		async fetchGoneOnStrava(ids) {
			const { data, error } = await queryChunked(ids, (part) =>
				supabase.from('run_deletions').select('run_id').eq('gone_on_strava', true).in('run_id', part)
			);
			if (error) throw dbError(error);
			return new Set((data ?? []).map((r) => r.run_id));
		},
		async fetchValidEventIds(ids) {
			const { data } = await queryChunked(ids, (part) =>
				supabase.from('events').select('id').in('id', part)
			);
			const valid = new Set<string>();
			for (const e of data ?? []) valid.add(e.id);
			return valid;
		}
	};
}
