/**
 * Pure-logic orchestrator extracted from `restoreBackup` so the
 * profile / runs / routes / tracks upsert loop is unit-testable
 * without booting supabase-js. The Supabase-bound surface lives
 * behind the [RestoreBackend] interface; production wires a
 * thin adapter, tests wire a counting fake.
 *
 * Mirrors the mobile shape — the load-bearing logic is the same,
 * but the wire to Supabase differs (JS supabase-js vs Dart
 * supabase_flutter). Cross-platform on-disk format is pinned by
 * `apps/mobile_android/test/backup_format_compat_test.dart`.
 */

import type { JsonObject } from '../types';
import {
	coalesceRunActivity,
	extractEventIds,
	HEALTH_CONSENT_PROFILE_FIELDS,
	stripServerManagedProfileFields,
	type ParsedBackup
} from './backup_reader';
import { backupOwner } from './backup_reader';
import { restoredCopyId } from './copy_id';
import {
	FOOD_LOG_RESTORE_COLUMNS,
	GYM_SET_RESTORE_COLUMNS,
	GYM_WORKOUT_RESTORE_COLUMNS,
	keepKnownColumns,
	PROFILE_RESTORE_COLUMNS,
	ROUTE_COPY_LEFT_BEHIND,
	ROUTE_RESTORE_COLUMNS,
	RUN_RESTORE_COLUMNS
} from './restore_columns';
import { thrownMessage } from '../core/supabase_error';
import { loggableMessage } from '../util/loggable_message';
import { isEntityId } from '../core/entity_id';
import { withoutHealthConsentPrefs } from '../settings/settings_write';
import { routeLinePoints } from '../routes/route_line_points';
import { METADATA_KEYS } from '../core/schema';
import { isDeletedRun, isStoredCopy, type ImportedEffort } from '../integrations/garmin_dedupe';
import type { DeletedRun } from '../settings/recently_deleted';

export interface RestoreProgress {
	stage: 'reading' | 'profile' | 'tracks' | 'runs' | 'routes' | 'logs' | 'done';
	current: number;
	total: number;
}

/**
 * One part of the restore that did not land, as data rather than a sentence.
 *
 * It used to be `` `run ${origId}: ${thrownMessage(e)}` ``: PostgREST's English
 * (table and constraint names) in a field a page could render. The account
 * page shows only the count today, and the mobile twin renders each one
 * through localized copy (`restore_warning.dart`, decisions § 2320), so the
 * caught failure rides in `error` for the log and never as text.
 */
export type RestoreWarningKind =
	| 'profile'
	| 'settings'
	| 'runUnreadable'
	| 'routeUnreadable'
	| 'runNoId'
	| 'routeNoId'
	| 'runUnusableId'
	| 'routeUnusableId'
	| 'track'
	| 'heartRate'
	| 'run'
	| 'route'
	| 'gym'
	| 'food'
	| 'columnsDropped';

export type RestoreSection = 'profile' | 'runs' | 'routes' | 'gym' | 'food';

export interface RestoreWarning {
	kind: RestoreWarningKind;
	/** The archive's id for the row, when it had one. */
	itemId?: string;
	/** The row's zero-based position in its section of the archive. */
	index?: number;
	/** The section a `columnsDropped` warning is about, and the names it dropped. */
	section?: RestoreSection;
	columns?: string[];
	/** The caught failure. For the log only, never rendered as text. */
	error?: unknown;
}

export interface RestoreResult {
	runsImported: number;
	routesImported: number;
	tracksUploaded: number;
	gymWorkoutsImported: number;
	foodLogImported: number;
	/** Runs the account already has under another id or in Recently deleted, left as they are. */
	runsAlreadyHere: number;
	/** Runs the runner deleted and can still restore. Not added again. */
	runsInTrash: number;
	/** Runs left out because their activity was deleted on Strava. Nothing here brings them back. */
	runsGoneOnStrava: number;
	/** The archive came from another account, so its rows got new ids. */
	copied: boolean;
	profileRestored: boolean;
	warnings: RestoreWarning[];
	/** The archive's own `complete: false` verdict, carried to the UI. */
	archiveIncomplete: boolean;
	/** Section identifiers the archive named as short. May be empty. */
	archiveIncompleteSections: string[];
}

/**
 * Carry an archive's own completeness verdict into the restore result.
 *
 * Restore is additive — the upsert re-homes rows rather than replacing an
 * account — so a short archive cannot delete anything. What it CAN do is
 * read as a full history to someone about to wipe a device on the strength
 * of it, which is why the verdict has to reach the runner rather than
 * stopping at the manifest.
 *
 * Only an explicit `complete: false` claims a shortfall, matching
 * `cloudExportShortfall` and the mobile reader
 * ([decisions.md § 668](../../../../docs/architecture/decisions.md)): an
 * archive from a writer that predates the field says nothing about its own
 * completeness, and warning on every one of those would be its own
 * dishonesty.
 */
export function noteIncompleteArchive(
	manifest: unknown,
	result: RestoreResult
): void {
	if (!manifest || typeof manifest !== 'object') return;
	const m = manifest as { complete?: unknown; incomplete?: unknown };
	if (m.complete !== false) return;
	result.archiveIncomplete = true;
	result.archiveIncompleteSections = Array.isArray(m.incomplete)
		? m.incomplete.filter((s): s is string => typeof s === 'string')
		: [];
}

/**
 * What a restore may add to a copy the account already has, and only where the
 * copy has none. Nothing here is a value the runner types.
 */
export const RUN_FILL_COLUMNS = [
	'track_url',
	'hr_series_url',
	'route_id',
	'event_id',
	'race_listing_id'
] as const;
export type RunFillColumn = (typeof RUN_FILL_COLUMNS)[number];
export type RunFill = Partial<Record<RunFillColumn, string>>;

/** The rows an account already has, which decide the id a restored row gets. */
export interface OwnedRows {
	runIds: ReadonlySet<string>;
	/** Runs in Recently deleted, by the id they had. */
	trashedRuns: ReadonlyMap<string, DeletedRun>;
	/** `external_id` → run id, for the per-account unique index on it. */
	runIdByExternalId: ReadonlyMap<string, string>;
	/** Start, distance and duration of every run, to tell one that came by another way. */
	runIdentities: readonly Required<ImportedEffort>[];
	/** When a backup brought each run back, for the runs one did. */
	restoredAtByRunId: ReadonlyMap<string, string>;
	/** Which of {@link RUN_FILL_COLUMNS} each run has a value in. */
	filledByRunId: ReadonlyMap<string, ReadonlySet<RunFillColumn>>;
	routeIds: ReadonlySet<string>;
	gymWorkoutIds: ReadonlySet<string>;
	/** `last_modified_at` of each gym workout that has no sets. */
	gymVersionsWithoutSets: ReadonlyMap<string, string>;
	foodIds: ReadonlySet<string>;
}

/**
 * The link column of `runs` a foreign-key refusal names, or null. The row or
 * the list it pointed at is gone, and that is no reason to lose the run.
 */
export function deadRunLink(error: unknown): 'route_id' | 'race_listing_id' | 'event_id' | null {
	const e = error as { code?: unknown; message?: unknown } | null;
	if (e?.code !== '23503' || typeof e.message !== 'string') return null;
	const m = /runs_(route_id|race_listing_id|event_id)_fkey/.exec(e.message);
	return m ? (m[1] as 'route_id' | 'race_listing_id' | 'event_id') : null;
}

async function sendWithoutDeadLinks<Row extends JsonObject | RunFill>(
	send: (row: Row) => Promise<boolean>,
	row: Row
): Promise<boolean> {
	let next = row;
	for (;;) {
		try {
			return await send(next);
		} catch (e) {
			const link = deadRunLink(e);
			if (link === null || !(link in next)) throw e;
			next = { ...next };
			delete (next as JsonObject)[link];
		}
	}
}

/**
 * Minimal interface the orchestrator needs to talk to Supabase.
 * Production wires a real supabase-js adapter; tests substitute a
 * counter-tracking fake.
 *
 * Every method may reject — the orchestrator catches and records
 * the failure as a `warning` rather than aborting the whole
 * restore. A backup that lands 95 of 100 runs is far more useful
 * than one that fails entirely on the 6th.
 */
export interface RestoreBackend {
	upsertProfile(row: JsonObject): Promise<void>;
	upsertSettings(prefs: JsonObject): Promise<void>;
	/** Whether the destination account has health-data consent on record. */
	healthDataConsented(): Promise<boolean>;
	uploadTrack(path: string, bytes: Uint8Array): Promise<void>;
	/** Called only for an account with health-data consent. */
	uploadHeartRate(path: string, bytes: Uint8Array): Promise<void>;
	/** What the destination account holds now, read whole or rejected. */
	fetchOwned(): Promise<OwnedRows>;
	upsertGymWorkout(row: JsonObject): Promise<void>;
	upsertGymSets(rows: JsonObject[]): Promise<void>;
	/**
	 * Give a workout these sets, only while it has none and is still `version`.
	 * False when it is not, and then nothing is written.
	 */
	fillGymSets(id: string, version: string, sets: JsonObject[]): Promise<boolean>;
	upsertFood(rows: JsonObject[]): Promise<void>;
	/**
	 * False when the database skipped the run because it is in Recently
	 * deleted, found by its id or by its `external_id`.
	 */
	upsertRun(row: JsonObject): Promise<boolean>;
	/** Set only these columns of a run already held. False when it is gone. */
	fillRun(id: string, fill: RunFill): Promise<boolean>;
	upsertRoute(row: JsonObject): Promise<void>;
	/**
	 * Returns the subset of `ids` that exist in the destination
	 * `events` table. Runs whose `event_id` doesn't resolve get
	 * their event_id nulled so a cross-account import doesn't
	 * FK-fail.
	 */
	fetchValidEventIds(ids: string[]): Promise<Set<string>>;
	/** Which of `ids` the account lost because Strava deleted the activity. */
	fetchGoneOnStrava(ids: string[]): Promise<Set<string>>;
}

/**
 * One warning per section naming every column the archive carried that this
 * build's schema has no home for — not one per row.
 *
 * The account page renders the warning COUNT, not the text, so a stale archive
 * of 500 runs used to read as "500 warnings" beside an import of zero. The
 * names are what a reader can act on, and they are the same handful on every
 * row of a section by construction.
 */
function noteDroppedColumns(
	section: RestoreSection,
	dropped: readonly string[],
	result: RestoreResult
): void {
	if (dropped.length === 0) return;
	warn(result, { kind: 'columnsDropped', section, columns: [...dropped].sort() });
}

/**
 * What the log records for a warning: nothing the archive could have written.
 *
 * Console output becomes a Sentry breadcrumb once the reader consents, and the
 * archive is a file anyone can hand-edit, so its row ids and its JSON keys are
 * free text a stranger chose. An id is kept only when it is shaped like one
 * of our row ids; dropped columns are counted, never named; the caught
 * failure goes through `loggableMessage`. `kind`, `index` and `section` are
 * the orchestrator's own values. The warning itself still carries the raw id
 * and names for the page.
 */
export function restoreWarningLogFields(w: RestoreWarning): Record<string, unknown> {
	return {
		itemId: w.itemId === undefined ? undefined : isEntityId(w.itemId) ? w.itemId : '<invalid>',
		index: w.index,
		section: w.section,
		columnsDropped: w.columns?.length,
		error: w.error === undefined ? undefined : loggableMessage(thrownMessage(w.error))
	};
}

function warn(result: RestoreResult, w: RestoreWarning): void {
	console.warn('[restore]', w.kind, restoreWarningLogFields(w));
	result.warnings.push(w);
}

/// The archive is a file from disk, so a list entry can be any JSON value. A
/// null or a string reaching `r.id` used to throw out of the whole restore,
/// taking every later run and the routes section with it.
function isRowObject(r: unknown): r is JsonObject {
	return typeof r === 'object' && r !== null && !Array.isArray(r);
}

/// Why a run or route row cannot be told apart from the rest, or null when its
/// id will do. An id names the run's files here and in the archive, so one that
/// names a path is refused before anything is sent. The phone's restore applies
/// the same rule (`RestoreWarning.unusableId`, decisions § 3267, § 3417).
function idProblem(id: unknown): 'NoId' | 'UnusableId' | null {
	if (typeof id !== 'string' || id === '') return 'NoId';
	return /[/\\]/.test(id) ? 'UnusableId' : null;
}

/// Who may see a row. A run or route the account still holds keeps the
/// audience it has now: an old file must not show again what its owner has
/// hidden since (decisions § 3193). A row the restore adds takes the file's.
const AUDIENCE_COLUMNS = ['is_public', 'followers_only', 'safety_audience'] as const;

export interface RestoreOrchestrateOptions {
	onProgress?: (p: RestoreProgress) => void;
}

const NOTHING_OWNED: OwnedRows = {
	runIds: new Set(),
	trashedRuns: new Map(),
	runIdByExternalId: new Map(),
	runIdentities: [],
	restoredAtByRunId: new Map(),
	filledByRunId: new Map(),
	routeIds: new Set(),
	gymWorkoutIds: new Set(),
	gymVersionsWithoutSets: new Map(),
	foodIds: new Set()
};

function hasRows(parsed: ParsedBackup): boolean {
	return [parsed.runs, parsed.routes, parsed.gymWorkouts, parsed.foodLog].some((l) => l.length > 0);
}

export async function restoreOrchestrate(
	parsed: ParsedBackup,
	userId: string,
	backend: RestoreBackend,
	opts: RestoreOrchestrateOptions = {}
): Promise<RestoreResult> {
	const onProgress = opts.onProgress;
	const result: RestoreResult = {
		runsImported: 0,
		routesImported: 0,
		tracksUploaded: 0,
		gymWorkoutsImported: 0,
		foodLogImported: 0,
		runsAlreadyHere: 0,
		runsInTrash: 0,
		runsGoneOnStrava: 0,
		copied: false,
		profileRestored: false,
		warnings: [],
		archiveIncomplete: false,
		archiveIncompleteSections: []
	};
	noteIncompleteArchive(parsed.manifest, result);

	// The consent-gated values are restored only into an account that has
	// consent (decisions § 2542); consent itself never comes from the archive.
	// An unreadable consent state is treated as none.
	const consented = await backend.healthDataConsented().catch(() => false);

	// An id in the archive belongs to the account it was taken from. Into that
	// account it is the same row; into any other the database refuses it, so
	// the row goes in as a copy under its own new id, and every link between
	// rows follows. An id this account already holds stays as it is.
	const owner = backupOwner(parsed.manifest);
	const foreign = owner !== null && owner !== userId;
	result.copied = foreign;
	const owned = hasRows(parsed) ? await backend.fetchOwned() : NOTHING_OWNED;
	const idFor = async (original: string, held: ReadonlySet<string>): Promise<string> =>
		foreign && !held.has(original) ? restoredCopyId(userId, original) : original;
	// The phone's CSV import saves a run of this very account under its copy's id
	// (decisions § 3378), so a copy that is here or in Recently deleted is the
	// run, whichever account the file is from.
	const runIdFor = async (original: string): Promise<string> => {
		if (owned.runIds.has(original)) return original;
		const copy = await restoredCopyId(userId, original);
		return foreign || owned.runIds.has(copy) || owned.trashedRuns.has(copy) ? copy : original;
	};

	// The database skips such a run whether or not this is known, so a failed
	// read costs only the reason given.
	const goneOnStravaOf = async (runs: readonly unknown[]): Promise<Set<string>> => {
		const ids: string[] = [];
		for (const r of runs) {
			if (!isRowObject(r) || r.source !== 'strava' || !isEntityId(r.id as string)) continue;
			const id = await runIdFor(r.id as string);
			if (!owned.runIds.has(id)) ids.push(id);
		}
		if (ids.length === 0) return new Set();
		return backend.fetchGoneOnStrava(ids).catch((e: unknown) => {
			console.warn('[restore] runs deleted on Strava not read', loggableMessage(thrownMessage(e)));
			return new Set<string>();
		});
	};

	// Profile + settings first — later rows may reference preferences.
	if (parsed.profile) {
		onProgress?.({ stage: 'profile', current: 0, total: 1 });
		try {
			const portableProfile = stripServerManagedProfileFields(parsed.profile);
			if (!consented) {
				for (const key of HEALTH_CONSENT_PROFILE_FIELDS) delete portableProfile[key];
			}
			const known = keepKnownColumns(
				{ ...portableProfile, id: userId },
				PROFILE_RESTORE_COLUMNS
			);
			noteDroppedColumns('profile', known.dropped, result);
			await backend.upsertProfile(known.row);
			result.profileRestored = true;
		} catch (e) {
			warn(result, { kind: 'profile', error: e });
		}
	}
	if (Object.keys(parsed.settingsPrefs).length > 0) {
		try {
			// The database refuses a weight without consent, and that one key
			// used to fail the whole bag.
			const prefs = consented
				? parsed.settingsPrefs
				: (withoutHealthConsentPrefs(parsed.settingsPrefs) ?? parsed.settingsPrefs);
			if (Object.keys(prefs).length > 0) await backend.upsertSettings(prefs);
		} catch (e) {
			warn(result, { kind: 'settings', error: e });
		}
	}

	// Routes before runs: a run names the route it followed, and the database
	// refuses a run whose route is not there yet.
	const routeIds = new Map<string, string>();
	if (parsed.routes.length > 0) {
		const routes = parsed.routes;
		let i = 0;
		const droppedRouteColumns = new Set<string>();
		for (const r of routes) {
			onProgress?.({ stage: 'routes', current: i, total: routes.length });
			if (!isRowObject(r)) {
				warn(result, { kind: 'routeUnreadable', index: i });
				i++;
				continue;
			}
			const problem = idProblem(r.id);
			if (problem !== null) {
				warn(result, { kind: `route${problem}`, index: i });
				i++;
				continue;
			}
			const origId = r.id as string;
			const newId = await idFor(origId, owned.routeIds);
			const row: JsonObject = { ...r, id: newId, user_id: userId };
			if (newId !== origId) for (const key of ROUTE_COPY_LEFT_BEHIND) delete row[key];
			if (owned.routeIds.has(newId)) for (const key of AUDIENCE_COLUMNS) delete row[key];
			const known = keepKnownColumns(row, ROUTE_RESTORE_COLUMNS);
			for (const name of known.dropped) droppedRouteColumns.add(name);
			if (Array.isArray(known.row.waypoints)) known.row.waypoints = routeLinePoints(known.row.waypoints);
			try {
				await backend.upsertRoute(known.row);
				result.routesImported++;
				routeIds.set(origId, newId);
			} catch (e) {
				warn(result, {
					kind: 'route',
					itemId: typeof r.id === 'string' ? r.id : undefined,
					index: i,
					error: e
				});
			}
			i++;
		}
		noteDroppedColumns('routes', [...droppedRouteColumns], result);
	}

	// Runs + tracks.
	if (parsed.runs.length > 0) {
		const runs = parsed.runs;
		const incomingEventIds = extractEventIds(runs);
		const validEventIds =
			incomingEventIds.length > 0
				? await backend.fetchValidEventIds(incomingEventIds)
				: new Set<string>();

		let i = 0;
		const droppedRunColumns = new Set<string>();
		const restoredAt = new Date().toISOString();
		const goneOnStrava = await goneOnStravaOf(runs);
		for (const r of runs) {
			onProgress?.({ stage: 'runs', current: i, total: runs.length });
			if (!isRowObject(r)) {
				warn(result, { kind: 'runUnreadable', index: i });
				i++;
				continue;
			}
			const problem = idProblem(r.id);
			if (problem !== null) {
				warn(result, { kind: `run${problem}`, index: i });
				i++;
				continue;
			}
			const origId = r.id as string;
			const newId = await runIdFor(origId);
			const holder =
				typeof r.external_id === 'string' ? owned.runIdByExternalId.get(r.external_id) : undefined;
			const here = owned.runIds.has(newId);
			const cameAnotherWay =
				!here &&
				isStoredCopy(
					{
						startedAtMs: Date.parse(String(r.started_at)),
						distanceM: Number(r.distance_m ?? 0),
						durationS: Number(r.duration_s ?? 0)
					},
					owned.runIdentities
				);
			if ((holder !== undefined && holder !== newId) || cameAnotherWay) {
				result.runsAlreadyHere++;
				i++;
				continue;
			}

			// First: one still in Recently deleted is erased soon, restored or not.
			if (!here && goneOnStrava.has(newId)) {
				result.runsGoneOnStrava++;
				i++;
				continue;
			}
			// Before its files: Storage refuses those of a run in the trash.
			if (
				!here &&
				(owned.trashedRuns.has(newId) ||
					isDeletedRun(
						{
							startedAt: String(r.started_at),
							distancesM: [Number(r.distance_m ?? 0)],
							durationS: Number(r.duration_s ?? 0)
						},
						owned.trashedRuns.values()
					))
			) {
				result.runsInTrash++;
				i++;
				continue;
			}

			// The copy may have been edited since, so it only gains what it lacks. A
			// file it has is not sent either: it would replace the one in Storage.
			const filling = here && newId !== origId;
			const has: ReadonlySet<RunFillColumn> =
				(filling ? owned.filledByRunId.get(newId) : undefined) ?? new Set();

			const sendFiles = async (): Promise<RunFill> => {
				const sent: RunFill = {};
				const trackBytes = has.has('track_url') ? null : await parsed.getTrackBytes(origId);
				if (trackBytes) {
					const path = `${userId}/${newId}.json.gz`;
					try {
						await backend.uploadTrack(path, trackBytes);
						sent.track_url = path;
						result.tracksUploaded++;
					} catch (e) {
						warn(result, { kind: 'track', itemId: origId, error: e });
					}
				}
				const hrBytes = consented && !has.has('hr_series_url') ? await parsed.getHrBytes(origId) : null;
				if (hrBytes) {
					const path = `${userId}/${newId}.hr.json.gz`;
					try {
						await backend.uploadHeartRate(path, hrBytes);
						sent.hr_series_url = path;
					} catch (e) {
						warn(result, { kind: 'heartRate', itemId: origId, error: e });
					}
				}
				return sent;
			};

			const eventId =
				typeof r.event_id === 'string' && validEventIds.has(r.event_id)
					? r.event_id
					: null;
			// Not the file's own id unless the route is this account's: another
			// account's exists too, so the database would take the link.
			const route =
				typeof r.route_id === 'string'
					? (routeIds.get(r.route_id) ??
						[r.route_id, await restoredCopyId(userId, r.route_id)].find((id) =>
							owned.routeIds.has(id)
						))
					: undefined;

			if (filling) {
				const files = await sendFiles();
				const offered: Record<RunFillColumn, unknown> = {
					track_url: files.track_url,
					hr_series_url: files.hr_series_url,
					route_id: route,
					event_id: eventId,
					race_listing_id: r.race_listing_id
				};
				const fill: RunFill = {};
				for (const key of RUN_FILL_COLUMNS) {
					const value = offered[key];
					if (!has.has(key) && typeof value === 'string' && value !== '') fill[key] = value;
				}
				let filled = false;
				try {
					const still = await sendWithoutDeadLinks(async (next: RunFill) => {
						filled = Object.keys(next).length > 0;
						return !filled || (await backend.fillRun(newId, next));
					}, fill);
					if (!still) {
						result.runsInTrash++;
						if (files.track_url) result.tracksUploaded--;
					} else if (filled) result.runsImported++;
					else result.runsAlreadyHere++;
				} catch (e) {
					warn(result, { kind: 'run', itemId: origId, error: e });
				}
				i++;
				continue;
			}

			const { activity_type, metadata: archived } = coalesceRunActivity(r);
			// The database announces a run it has not seen before. Stamped, one
			// brought back is treated as an import instead (`run_is_import`).
			// The upsert replaces the whole bag, so a stamp the account's own row
			// has is carried: an archive made before then does not know it.
			const stamp = here ? owned.restoredAtByRunId.get(newId) : restoredAt;
			const metadata =
				stamp === undefined ? archived : { ...archived, [METADATA_KEYS.restored_at]: stamp };
			const row: JsonObject = {
				...r,
				id: newId,
				user_id: userId,
				event_id: eventId,
				activity_type,
				metadata
			};
			// The row goes first and its files after it, so a run the account
			// skips or refuses, or a restore cut off, leaves no file that no run
			// names (decisions § 3403). A storage path is therefore OMITTED here,
			// never nulled: PostgREST leaves an absent column alone, so a run
			// already held keeps its own path, and the archived one names the
			// previous owner and run id.
			delete row.track_url;
			delete row.hr_series_url;
			if (owned.runIds.has(newId)) for (const key of AUDIENCE_COLUMNS) delete row[key];
			if (route !== undefined) row.route_id = route;
			else if (foreign) delete row.route_id;

			const known = keepKnownColumns(row, RUN_RESTORE_COLUMNS);
			for (const name of known.dropped) droppedRunColumns.add(name);

			let saved = false;
			try {
				saved = await sendWithoutDeadLinks((next: JsonObject) => backend.upsertRun(next), known.row);
				if (saved) result.runsImported++;
				else result.runsInTrash++;
			} catch (e) {
				warn(result, { kind: 'run', itemId: origId, error: e });
			}
			if (saved) {
				const files = await sendFiles();
				const named = owned.filledByRunId.get(newId);
				const links: RunFill = { ...files };
				if (named?.has('track_url')) delete links.track_url;
				if (named?.has('hr_series_url')) delete links.hr_series_url;
				try {
					if (Object.keys(links).length > 0 && !(await backend.fillRun(newId, links))) {
						throw new Error('the run is gone');
					}
				} catch (e) {
					if (links.track_url) result.tracksUploaded--;
					warn(result, { kind: links.track_url ? 'track' : 'heartRate', itemId: origId, error: e });
				}
			}
			i++;
		}
		noteDroppedColumns('runs', [...droppedRunColumns], result);
	}

	await restoreLogs(parsed, userId, backend, { consented, owned, idFor, result, onProgress });

	onProgress?.({ stage: 'done', current: 1, total: 1 });
	return result;
}

/**
 * Gym workouts and the food log. Only what the account does not hold: a
 * workout edited since the backup stays as it is now, and one an earlier
 * restore left without its sets gets them. The food log is health data and is
 * left out without consent, as the database would refuse it.
 */
async function restoreLogs(
	parsed: ParsedBackup,
	userId: string,
	backend: RestoreBackend,
	ctx: {
		consented: boolean;
		owned: OwnedRows;
		idFor: (original: string, held: ReadonlySet<string>) => Promise<string>;
		result: RestoreResult;
		onProgress?: (p: RestoreProgress) => void;
	}
): Promise<void> {
	const { consented, owned, idFor, result } = ctx;
	const dropped = { gym: new Set<string>(), food: new Set<string>() };
	const known = (row: JsonObject, columns: Readonly<Record<string, true>>, section: 'gym' | 'food') => {
		const out = keepKnownColumns(row, columns);
		for (const name of out.dropped) {
			if (!SERVER_DERIVED_LOG_COLUMNS.has(name)) dropped[section].add(name);
		}
		return out.row;
	};

	const food = consented ? parsed.foodLog : [];
	const total = parsed.gymWorkouts.length + food.length;
	if (total > 0) ctx.onProgress?.({ stage: 'logs', current: 0, total });
	for (const { row, sets } of parsed.gymWorkouts) {
		const origId = row.id;
		if (typeof origId !== 'string' || origId === '') {
			warn(result, { kind: 'gym' });
			continue;
		}
		const id = await idFor(origId, owned.gymWorkoutIds);
		try {
			if (owned.gymWorkoutIds.has(id)) {
				const version = versionLackingSets(row, sets, owned.gymVersionsWithoutSets.get(id));
				if (version !== null && (await backend.fillGymSets(id, version, sets))) {
					result.gymWorkoutsImported++;
				}
				continue;
			}
			await backend.upsertGymWorkout(
				known({ ...row, id, user_id: userId }, GYM_WORKOUT_RESTORE_COLUMNS, 'gym')
			);
			const rows: JsonObject[] = [];
			for (const [index, set] of sets.entries()) {
				const setId =
					typeof set.id === 'string' && set.id !== '' && id === origId
						? set.id
						: await restoredCopyId(userId, `${id}/${index}`);
				rows.push(
					known({ set_index: index, ...set, id: setId, workout_id: id }, GYM_SET_RESTORE_COLUMNS, 'gym')
				);
			}
			if (rows.length > 0) await backend.upsertGymSets(rows);
			result.gymWorkoutsImported++;
		} catch (e) {
			warn(result, { kind: 'gym', itemId: origId, error: e });
		}
	}
	const foodRows: JsonObject[] = [];
	for (const row of food) {
		if (typeof row.id !== 'string' || row.id === '') {
			warn(result, { kind: 'food' });
			continue;
		}
		const id = await idFor(row.id, owned.foodIds);
		if (owned.foodIds.has(id)) continue;
		foodRows.push(known({ ...row, id, user_id: userId }, FOOD_LOG_RESTORE_COLUMNS, 'food'));
	}
	for (let i = 0; i < foodRows.length; i += LOG_CHUNK) {
		const chunk = foodRows.slice(i, i + LOG_CHUNK);
		try {
			await backend.upsertFood(chunk);
			result.foodLogImported += chunk.length;
		} catch (e) {
			warn(result, { kind: 'food', error: e });
		}
	}
	noteDroppedColumns('gym', [...dropped.gym], result);
	noteDroppedColumns('food', [...dropped.food], result);
}

/**
 * The version at which a workout the account holds is missing the sets the
 * backup has for it, or null when that is not certain. Every change to a
 * workout's sets moves its `last_modified_at`, so none there at the version the
 * backup has with sets means they never arrived; at any other version the
 * runner may have taken them away (decisions § 3464). A list shorter than the
 * row's own count is not the whole of it. The phone's `_fillHeldGymSets`
 * applies the same rule.
 */
function versionLackingSets(
	row: JsonObject,
	sets: readonly JsonObject[],
	held: string | undefined
): string | null {
	if (held === undefined || sets.length === 0) return null;
	if (typeof row.set_count === 'number' && row.set_count !== sets.length) return null;
	const archived = row.last_modified_at;
	if (typeof archived !== 'string' || Date.parse(archived) !== Date.parse(held)) return null;
	// The backup's own, so the server compares the two past the millisecond.
	return archived;
}

const LOG_CHUNK = 200;

/// Columns the server works out for itself. Every archive carries them, and
/// leaving them out is no loss to report.
const SERVER_DERIVED_LOG_COLUMNS: ReadonlySet<string> = new Set([
	'set_count',
	'volume_kg',
	'exercise_key'
]);
