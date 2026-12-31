/**
 * Pure ZIP-archive parsing for the `run-app-backup` v1 format.
 *
 * Extracted from `backup.ts` so the parsing + manifest-validation +
 * profile-field-stripping logic is unit-testable without booting
 * supabase-js. The Supabase upserts that follow stay in
 * `restoreBackup` — those need a live client.
 *
 * Mirrors the writer side at `backup_writer.ts`; both must stay in
 * lockstep on the on-disk format. The manifest validation logic
 * here is the single source of truth for "what is a valid v1
 * backup" on the web; mobile applies the same logic in
 * `apps/mobile_android/lib/backup.dart`.
 */

import type { JsonObject } from '../types';
import { AppError } from '../core/app_error';
import { MAX_MEMBER_BYTES, openZip, type ZipArchive } from '../core/zip_archive';

import { BACKUP_FORMAT, BACKUP_VERSION } from './backup_writer';

export interface ParsedBackup {
	/** The parsed manifest. Guaranteed `format == BACKUP_FORMAT` and `version <= BACKUP_VERSION`. */
	manifest: { format: string; version: number; [k: string]: unknown };
	/** Rows from `runs.json`. Empty array when the file is absent. */
	runs: JsonObject[];
	/** Rows from `routes.json`. Empty array when the file is absent. */
	routes: JsonObject[];
	/** Parsed `profile` field from `profile.json`. Null when absent. */
	profile: JsonObject | null;
	/** Parsed `settings_prefs` field from `profile.json`. Empty when absent. */
	settingsPrefs: JsonObject;
	/** Gym workouts with their sets, whichever of the two layouts the archive used. */
	gymWorkouts: ArchivedGymWorkout[];
	/** Food log rows, whichever of the two layouts the archive used. */
	foodLog: JsonObject[];
	/** Lazy fetch of `tracks/<runId>.json.gz` as raw bytes; null when absent. */
	getTrackBytes(runId: string): Promise<Uint8Array | null>;
	/** Lazy fetch of `hr/<runId>.hr.json.gz`, an indoor run's heart rate. */
	getHrBytes(runId: string): Promise<Uint8Array | null>;
}

export interface ArchivedGymWorkout {
	row: JsonObject;
	sets: JsonObject[];
}

/// The `format` in the manifest of the GPX-only download the export worker
/// and the export Edge Function build. It holds a GPX file per run and no
/// copy to restore, so Restore names it instead of calling it unexpected.
export const GPX_DOWNLOAD_FORMAT = 'threkir-gpx';

/// The folder a backup sits in: `''` at the root, `name/` one level down, or
/// null when the zip holds no manifest. Unpacking a backup and zipping the
/// folder again puts every member one folder down; `__MACOSX` is where a Mac
/// keeps its own copies of file attributes. The phone's `backupRoot` in
/// `backup.dart` applies the same rule.
export function backupRoot(paths: readonly string[]): string | null {
	if (paths.includes('manifest.json')) return '';
	const nested = paths.filter((p) => /^(?!__MACOSX\/)[^/]+\/manifest\.json$/.test(p));
	return nested.length === 1 ? nested[0].slice(0, -'manifest.json'.length) : null;
}

/// The `creator` the GPX-only download's writers have put on each file: the
/// worker and the Edge Function wrote the first until the download gained its
/// manifest, and the second since.
const GPX_DOWNLOAD_CREATORS: readonly string[] = ['Runonward', 'Threkir'];

/// Where the GPX-only download has always put a run: `runs/<run id>.gpx`, at
/// the root or one folder down.
const GPX_DOWNLOAD_MEMBER = /^(?:[^/]+\/)?runs\/[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}\.gpx$/i;

/// The largest `runs/<id>.gpx` the probe will open, by the size the zip
/// declares, and how much of it the probe reads: the root element opens the
/// file. The phone's `kGpxProbeMaxMemberBytes` and `kGpxProbeHeadBytes` in
/// `backup.dart` are the same figures.
export const GPX_PROBE_MAX_MEMBER_BYTES = 16 * 1024 * 1024;
export const GPX_PROBE_HEAD_BYTES = 4096;

/// The `creator` on the root element of the GPX that `head` opens, or null.
/// Reads the first `<gpx` only and stops at its `>`, so a file of many
/// unclosed `<gpx ` costs one pass. The phone's `gpxCreatorIn` applies the
/// same rule.
export function gpxCreatorIn(head: string): string | null {
	const open = /<gpx\b/.exec(head);
	if (open === null) return null;
	const close = head.indexOf('>', open.index);
	if (close < 0) return null;
	return /\screator="([^"]*)"/.exec(head.slice(open.index, close + 1))?.[1] ?? null;
}

/// Whether `zip` is a GPX-only download written before it carried a
/// `manifest.json`. Both the member name and the file's own `creator` must be
/// this app's: another service's export can hold a GPX this app wrote, as a
/// file the runner once uploaded there, and that export is not ours. A member
/// too large to open is not recognised, never an error: the zip is then
/// whatever it was before this probe existed.
export async function isManifestlessGpxDownload(
	zip: Pick<ZipArchive, 'paths' | 'size' | 'head'>
): Promise<boolean> {
	const member = zip.paths.find((p) => GPX_DOWNLOAD_MEMBER.test(p));
	if (member === undefined) return false;
	const size = zip.size(member);
	if (size === null || size > GPX_PROBE_MAX_MEMBER_BYTES) return false;
	const head = await zip.head(member, GPX_PROBE_HEAD_BYTES);
	if (head === null) return false;
	const creator = gpxCreatorIn(new TextDecoder().decode(head));
	return creator !== null && GPX_DOWNLOAD_CREATORS.includes(creator);
}

/// A whole history is one member (`runs.json`), so it gets twice what an
/// activity file does, which is about the longest string Chrome can hold.
const BACKUP_ZIP_LIMITS = { memberBytes: 2 * MAX_MEMBER_BYTES };

type BackupZip = Pick<ZipArchive, 'text' | 'bytes'>;

function backupZipIn(zip: ZipArchive): BackupZip | null {
	const root = backupRoot(zip.paths);
	if (root === null) return null;
	return { text: (path) => zip.text(root + path), bytes: (path) => zip.bytes(root + path) };
}

/// The archive read from the folder its manifest sits in, or null when it
/// has no manifest.
async function openBackupZip(file: File | Blob | Uint8Array | ArrayBuffer): Promise<BackupZip | null> {
	return backupZipIn(await openZip(file, BACKUP_ZIP_LIMITS));
}

/**
 * The account the archive was taken from, or null when it does not say.
 * A row id in the archive belongs to that account.
 */
export function backupOwner(manifest: { [k: string]: unknown }): string | null {
	const id = manifest.exported_by_user_id;
	return typeof id === 'string' && id !== '' ? id : null;
}

/** Whether `file` is a backup taken from an account other than `userId`. */
export async function isBackupFromAnotherAccount(
	file: File | Blob | Uint8Array | ArrayBuffer,
	userId: string
): Promise<boolean> {
	const zip = await openBackupZip(file);
	const text = zip === null ? null : await zip.text('manifest.json');
	const manifest: unknown = text === null ? null : JSON.parse(text);
	const owner = isPlainObject(manifest) ? backupOwner(manifest) : null;
	return owner !== null && owner !== userId;
}

/**
 * Open + validate a backup archive. Throws on invalid manifest;
 * everything else is best-effort (missing files → empty defaults).
 *
 * Accepts a zip as a `Blob` or as bytes: production calls hand a `File`
 * or `Blob` from the file picker; tests can pass `Uint8Array` or
 * `ArrayBuffer` directly so `node --test` doesn't need a `Blob`
 * polyfill round-trip.
 */
export async function parseBackupArchive(
	file: File | Blob | Uint8Array | ArrayBuffer
): Promise<ParsedBackup> {
	let opened: ZipArchive;
	try {
		opened = await openZip(file, BACKUP_ZIP_LIMITS);
	} catch (_e) {
		throw new AppError('settingsAccount.restoreNotZip', { message: 'Not a zip file' });
	}
	const zip = backupZipIn(opened);

	const manifestText = zip === null ? null : await zip.text('manifest.json');
	if (zip === null || manifestText === null) {
		if (await isManifestlessGpxDownload(opened)) {
			throw new AppError('settingsAccount.restoreGpxOnly', {
				message: 'A GPX-only download cannot be restored'
			});
		}
		throw new AppError('settingsAccount.restoreNotBackup', {
			message: 'Not a backup: no manifest.json'
		});
	}
	let rawManifest: unknown;
	try {
		rawManifest = JSON.parse(manifestText);
	} catch (_e) {
		rawManifest = null;
	}
	if (!isPlainObject(rawManifest)) {
		throw new AppError('settingsAccount.restoreNotBackup', {
			message: 'Not a backup: manifest.json is not an object'
		});
	}
	const manifest = rawManifest as {
		format?: unknown;
		version?: unknown;
		[k: string]: unknown;
	};
	if (manifest.format === GPX_DOWNLOAD_FORMAT) {
		throw new AppError('settingsAccount.restoreGpxOnly', {
			message: 'A GPX-only download cannot be restored'
		});
	}
	if (manifest.format !== BACKUP_FORMAT) {
		throw new AppError('settingsAccount.restoreNotBackup', {
			message: `Not a backup: format ${String(manifest.format).slice(0, 40)}`
		});
	}
	const version = typeof manifest.version === 'number' ? manifest.version : 0;
	if (version > BACKUP_VERSION) {
		throw new AppError('settingsAccount.restoreTooNew', {
			params: { version },
			message: `Backup is from a newer version (${version}). Update the app before restoring.`
		});
	}

	const runs = await readRowList(zip, 'runs.json');
	const routes = await readRowList(zip, 'routes.json');
	const gymWorkouts = joinGymSets(
		await readRowList(zip, 'gym_workouts.json'),
		await readRowList(zip, 'gym_sets.json')
	);
	const foodLog = (await readRowList(zip, 'food_log.json')).filter(isPlainObject).map(storedRow);

	let profile: JsonObject | null = null;
	let settingsPrefs: JsonObject = {};
	const profileText = await zip.text('profile.json');
	if (profileText !== null) {
		const parsed = JSON.parse(profileText) as {
			profile?: unknown;
			settings_prefs?: unknown;
		};
		if (isPlainObject(parsed?.profile)) {
			profile = parsed.profile as JsonObject;
		}
		if (isPlainObject(parsed?.settings_prefs)) {
			settingsPrefs = parsed.settings_prefs as JsonObject;
		}
	}

	return {
		manifest: {
			...manifest,
			format: manifest.format as string,
			version
		},
		runs,
		routes,
		profile,
		settingsPrefs,
		gymWorkouts,
		foodLog,
		async getTrackBytes(runId: string): Promise<Uint8Array | null> {
			return zip.bytes(`tracks/${runId}.json.gz`);
		},
		async getHrBytes(runId: string): Promise<Uint8Array | null> {
			return zip.bytes(`hr/${runId}.hr.json.gz`);
		}
	};
}

/**
 * A row as the database holds it. Phone backups made before the layouts were
 * one wrapped it as the phone's own store does: `{row, sync_state, …}`.
 */
function storedRow(entry: JsonObject): JsonObject {
	return isPlainObject(entry.row) ? (entry.row as JsonObject) : entry;
}

function joinGymSets(workouts: JsonObject[], sets: JsonObject[]): ArchivedGymWorkout[] {
	const byWorkout = new Map<unknown, JsonObject[]>();
	for (const set of sets) {
		if (!isPlainObject(set)) continue;
		const of = byWorkout.get(set.workout_id);
		if (of) of.push(set);
		else byWorkout.set(set.workout_id, [set]);
	}
	return workouts.filter(isPlainObject).map((entry) => {
		const { sets: _nested, ...row } = storedRow(entry);
		const own = Array.isArray(entry.sets)
			? (entry.sets as unknown[]).filter(isPlainObject).map((x) => x as JsonObject)
			: (byWorkout.get(row.id) ?? []);
		// `gym_sets.json` is in id order, and a refill numbers the sets as given.
		return { row, sets: [...own].sort((a, b) => setIndex(a) - setIndex(b)) };
	});
}

function setIndex(set: JsonObject): number {
	return typeof set.set_index === 'number' ? set.set_index : 0;
}

function isPlainObject(v: unknown): v is Record<string, unknown> {
	return typeof v === 'object' && v !== null && !Array.isArray(v);
}

/// A section file that is present must be a JSON list. Anything else is a
/// damaged archive, and is refused here rather than handed to the restore
/// loop, which would throw part-way with nothing to say which file was wrong.
/// A non-object ELEMENT is left for the restore to skip with a warning, so
/// one bad row does not cost the rest of the section.
async function readRowList(zip: BackupZip, name: string): Promise<JsonObject[]> {
	const text = await zip.text(name);
	if (text === null) return [];
	const parsed: unknown = JSON.parse(text);
	if (!Array.isArray(parsed)) {
		throw new AppError('settingsAccount.restoreSectionNotList', {
			params: { name },
			message: `Not a valid backup — ${name} is not a list`
		});
	}
	return parsed as JsonObject[];
}

/**
 * Strip server-managed fields a client-controlled archive must not
 * round-trip. The 20260718_001 INSERT WITH CHECK + 20260624_001
 * UPDATE trigger reject these for non-service-role callers anyway;
 * stripping here means the rest of the profile (display_name,
 * avatar_url, preferred_unit, etc.) upserts cleanly instead of
 * failing the whole row.
 *
 * `handle` is here for a different reason and it is the interesting one.
 * `20270424000002` makes it a public identity claimed through `set_my_handle`
 * — SECURITY DEFINER, and named there as the ONLY write path — because that
 * function is what enforces the format and the case-insensitive uniqueness and
 * tells a caller which of the two it failed. A restore that upserts the column
 * directly answers neither question: into a DIFFERENT account it always
 * collides with `user_profiles_handle_lower_key`, into a FRESH one it silently
 * re-claims a name the deleted account released or collides with whoever took
 * it since, and either way it arrives as a 23505 that fails the WHOLE profile
 * row (§ 1563). The archive still carries the handle, so the runner can
 * re-claim it through the normal flow if it is free — which is the only path
 * that can tell them if it is not.
 */
export function stripServerManagedProfileFields(
	profile: Record<string, unknown>
): Record<string, unknown> {
	const rest = { ...profile };
	for (const key of SERVER_MANAGED_PROFILE_FIELDS) delete rest[key];
	return rest;
}

/**
 * The profile columns a restore never writes. Beside the subscription, parkrun
 * and handle columns above:
 *
 * - **Every consent and its stamp** (`health_data_consent_at`,
 *   `coach_consent_at`, `ai_disclosure_version`, `age_confirmed_at`,
 *   `terms_accepted_at`). Consent is given in the app, never restored from a
 *   file: `lock_consent_columns` refuses a changed coach / AI stamp and any
 *   non-null health stamp (42501), which failed the whole row, and an archive
 *   whose health stamp was null went through as a WITHDRAWAL, erasing the
 *   destination's heart rate, food log and body measurements (decisions §
 *   2514, § 2542). A null age or terms stamp would close the Art 8 write gate
 *   on every run the same restore then inserts.
 * - **The other server-owned columns** (`billing_issue_at`,
 *   `tier_updated_event_ts`, `shadow_hidden`): read-only to a client, so any
 *   difference failed the row the same way.
 */
export const SERVER_MANAGED_PROFILE_FIELDS: readonly string[] = [
	'subscription_tier',
	'subscription_at',
	'parkrun_number',
	'handle',
	'health_data_consent_at',
	'coach_consent_at',
	'ai_disclosure_version',
	'age_confirmed_at',
	'terms_accepted_at',
	'billing_issue_at',
	'tier_updated_event_ts',
	'shadow_hidden',
];

/**
 * The profile columns that are Art 9 health data, kept only with health-data
 * consent (decisions § 2542): restored only into an account that has it.
 * `date_of_birth` is not among them: the column is the child-safety age record
 * (§ 718).
 */
export const HEALTH_CONSENT_PROFILE_FIELDS: readonly string[] = ['height_cm', 'gender'];

/**
 * Resolve the run's activity from a backed-up row onto the real
 * `runs.activity_type` column (promoted out of metadata by 20261207_001).
 * New backups carry it as a top-level column; pre-promotion backups only
 * carry `metadata.activity_type`. Read the column first, fall back to the
 * legacy bag key, default to `'run'`, and drop the now-stale bag key so a
 * restored row doesn't double-store it. Returns the column value plus the
 * cleaned metadata bag.
 */
export function coalesceRunActivity(row: JsonObject): {
	activity_type: string;
	metadata: JsonObject | null;
} {
	const md =
		row.metadata && typeof row.metadata === 'object' && !Array.isArray(row.metadata)
			? { ...row.metadata }
			: null;
	let activityType =
		typeof row.activity_type === 'string' ? row.activity_type : undefined;
	if (activityType === undefined && md && typeof md.activity_type === 'string') {
		activityType = md.activity_type;
	}
	if (md) delete md.activity_type;
	return { activity_type: activityType ?? 'run', metadata: md };
}

/**
 * Distinct `event_id` strings across a list of run rows. Used to
 * pre-resolve which `event_id`s the destination account actually
 * owns — restore nulls any that don't resolve to avoid FK failures
 * on cross-account imports.
 */
export function extractEventIds(runs: Record<string, unknown>[]): string[] {
	return [
		...new Set(
			runs
				.map((r) => (isPlainObject(r) ? r.event_id : undefined))
				.filter((v): v is string => typeof v === 'string' && v.length > 0)
		)
	];
}
