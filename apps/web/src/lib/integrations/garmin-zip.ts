/// Garmin bulk-export importer.
///
/// Two user paths land here:
///   - A single `.fit` file from "Export Original" on a Garmin Connect
///     activity page.
///   - A `.zip` from Garmin's "Account → Account Management → Request
///     Your Data" download — a multi-GB bundle whose activity files
///     live in `DI_CONNECT/DI-Connect-Fitness/` and (as originals
///     uploaded by the user) `DI_CONNECT/DI-Connect-Fitness-Uploaded-Files/`.
///     Some entries are themselves `.zip` files holding one activity or
///     many; we open those one level deep and import every member.
///
/// GPX / TCX entries inside the bundle, loose or wrapped in a `.zip`, are
/// read by `parseActivities`, so a user-uploaded `.gpx` original still
/// hydrates a track, a treadmill `.tcx` with no positions still becomes a
/// run, and every activity in a file is a run of its own.
///
/// Dedupe is keyed on `metadata.garmin_id = '<time_created>-<serial>'`
/// pulled from the FIT `file_id` message. Falls back to a
/// `started_at + distance` composite for non-FIT entries.

import { openZip, type ZipArchive } from '../core/zip_archive';
import { parseActivities, tracklessActivityKind, type ActivityFile, type ImportedRoute, type TcxIndoorSummary } from './import';
import { attachRunTrack, fetchStoredMapIds, fillRunHeartRate, saveRun, type SavedRun } from '../core/data';
import { closestRun } from '../core/imported_run_save';
import { heartRateReadings, mayLackHeartRate, storedReadings, type FileHeartRate, type HeldHeartRate } from '../core/run_heart_rate';
import type { JsonObject, TrackPoint } from '../types';
import { supabase } from '../core/supabase';
import { TABLES, METADATA_KEYS } from '../core/schema';
import { auth } from '../stores/auth.svelte';
import {
	activityTypeForNamedSport,
	parseFitActivity,
	garminExternalId,
	computeEmbeddedBests,
	importedDistanceMetres,
	withDeviceDistances,
	type FitHrZones,
	type ParsedFitRun,
} from './garmin-fit';
import { loadSettings, effective, updateUniversal } from '../settings/settings';
import {
	compositeKey,
	collectRunIdentities,
	heldInParts,
	isStoredCopy,
	isImportDuplicate,
	RUN_DEDUPE_ORDER,
	type ImportedEffort,
	type ImportedFileRun,
} from './garmin_dedupe';
import { walkKeyset } from '../core/keyset_page';
import {
	newImportFailureLog,
	recordImportFailure,
	withdrawImportFailure,
	type ImportFailureLog,
	type RecordedImportFailure,
} from './import_failures';
import { countFilledMap, newMapReport, recordMapNotStored, recordUnfitMap, type MapReport } from './import_maps';
import { ImportRefusedError } from './import_refusal';
import { ownDownloadFormat } from './own_download';
import { knownRun } from './exported_run_id';
import { NEAR_RUN_RULE } from './strava_other_upload';
import type { RecordedFigures } from '../core/run_track_attach';
import type { DeletedRun } from '../settings/recently_deleted';
import { trashedRuns } from '../settings/recently_deleted_api';

export interface GarminZipProgress extends MapReport {
	total: number;
	imported: number;
	/// Already here, from Garmin or from anywhere else.
	skipped: number;
	/// Activities in a sport this app does not record.
	otherSports: number;
	/// Files with no activity in them: the settings, health and course FIT
	/// files a bundle also holds, and a recording of a single position.
	noActivity: number;
	failed: number;
	// Per-entry detail behind `failed` — name, reason, log-safe message. A
	// bare count can't tell a migrant whether re-running the import will
	// land the missing runs or never will.
	failures: ImportFailureLog;
	currentName: string | null;
	/// True when the import seeded the user's HR zones from a FIT file's
	/// `hr_zone` messages (only happens when the user had none set).
	hrZonesImported?: boolean;
	/// Runs imported without their heart rate: the runner has no health-data
	/// consent (decisions § 2514). The rest of each run was imported.
	heartRateDropped?: number;
	/// Activities the runner deleted and can still restore. Not added again.
	trashed?: number;
	/// Runs that were already here without heart rate, or part of it, and were
	/// given the file's.
	filledHeartRate?: number;
	/// Runs already here whose heart rate from the file did not land. Choosing
	/// the same file again tries these again.
	missingHeartRate?: number;
}

/// A run the account had when the import began, or one this import added since.
/// With no id it is one the runner deleted, which nothing is given to.
interface HeldRun extends HeldHeartRate {
	id: string | null;
	garminId: string | null;
	started_at: string;
	distance_m: number | null;
	duration_s: number | null;
	/// It names a map whose file does not look to be there. The account is asked.
	mapMayBeLost?: boolean;
}

/// What a file says of its run. A TCX has two distances, the device's and the
/// line's, and runs have been stored with either.
interface FileEffort {
	garminId?: string | null;
	startedAt: string;
	distancesM: readonly number[];
	durationS: number;
}

/// The map and heart rate of a file, for a run already here.
interface FileExtras {
	track: TrackPoint[];
	bests: () => ReturnType<typeof computeEmbeddedBests>;
	heartRate: FileHeartRate;
}

/// Every run from a Garmin file is private, whatever the runner's default. The
/// file does not say who could see the activity on Garmin Connect, so a public
/// default would publish years of runs kept private there (decisions § 3209).
const GARMIN_IMPORT_AUDIENCE = { isPublic: false, followersOnly: false } as const;

/// Collects the first HR-zone set seen across an import so it can seed the
/// user's settings once (only when they have none), and counts the runs that
/// were imported without their heart rate because the runner has no
/// health-data consent (decisions § 2514).
interface ImportCollector {
	uid: string;
	hrZones: FitHrZones | null;
	heartRateDropped: number;
	maps: MapReport;
	/// The ids of every run the account has.
	ownedIds: ReadonlySet<string>;
	/// The runs in Recently deleted, by id.
	deleted: ReadonlyMap<string, DeletedRun>;
	held: HeldRun[];
	/// The runs this import has given a map, or failed to for now.
	mapsTried: Set<string>;
	/// The runs reported as refusing a file's map, which another file may fit.
	unfitMaps: Map<string, RecordedImportFailure>;
	filledHeartRate: number;
	missingHeartRate: number;
}

/// A map that did not reach the account leaves its run here without one, so it
/// is reported, not failed (decisions § 3399).
function noteMap(
	saved: SavedRun | null,
	track: TrackPoint[],
	entry: { name: string; startedAt: string },
	collector: ImportCollector,
): void {
	if (!saved || saved.trackUploaded || track.length < 2) return;
	recordMapNotStored(collector.maps, entry, saved.trackError);
}

/// Give a run already here the file's map where it has none. True when it was
/// given it. With [recorded], a map the run has lost is put back.
async function attachMap(
	id: string,
	{ track, bests }: FileExtras,
	recorded: RecordedFigures | undefined,
	entry: { name: string; startedAt: string },
	{ maps, mapsTried, unfitMaps }: ImportCollector,
): Promise<boolean> {
	// The bundle can hold the activity twice; one try is enough for one report.
	if (track.length < 2 || mapsTried.has(id)) return false;
	const withdrawReport = () => {
		const reported = unfitMaps.get(id);
		if (reported) withdrawImportFailure(reported);
		unfitMaps.delete(id);
	};
	try {
		const attached = await attachRunTrack(id, { track, embedded_bests: bests(), recorded });
		if (attached === 'unfit') {
			if (!unfitMaps.has(id)) unfitMaps.set(id, recordUnfitMap(maps, entry));
			return false;
		}
		mapsTried.add(id);
		// Only asked of a file with a first track, which a Strava archive has.
		if (!attached || attached === 'shared') return false;
		countFilledMap(maps, attached);
		withdrawReport();
		return true;
	} catch (err) {
		mapsTried.add(id);
		withdrawReport();
		recordMapNotStored(maps, entry, err);
		return false;
	}
}

/// The figures the file states. A run may have been stored with either of a
/// TCX's distances.
function recordedFigures({ startedAt, distancesM: [distanceM, ...otherDistancesM], durationS }: FileEffort): RecordedFigures {
	return { source: 'garmin', startedAt, distanceM, otherDistancesM, durationS };
}

/// The run already here that a skipped file is: the one with its Garmin id, or
/// else the closest one it is a copy of, whichever source brought it.
function heldRunOf(run: FileEffort, { held }: ImportCollector): HeldRun | undefined {
	const startedAtMs = Date.parse(run.startedAt);
	const composites = run.distancesM.map((distanceM) => compositeKey(run.startedAt, distanceM));
	return (
		(run.garminId ? held.find((h) => h.garminId === run.garminId) : undefined) ??
		closestRun(
			{ started_at: run.startedAt, distance_m: run.distancesM[0] },
			held.filter((h) => {
				if (h.sameSource && composites.includes(compositeKey(h.started_at, h.distance_m))) return true;
				const stored = {
					startedAtMs: Date.parse(h.started_at),
					distanceM: h.distance_m ?? 0,
					durationS: h.duration_s ?? 0,
				};
				return run.distancesM.some((distanceM) =>
					isStoredCopy({ startedAtMs, distanceM, durationS: run.durationS }, [stored]),
				);
			}),
		)
	);
}

/// Give a run already here the map and the heart rate of the file, each only
/// where it has none. Its map may turn out to be corrupt only when it is opened
/// for heart rate; it is put back then.
async function fillHeld(
	held: HeldRun | undefined,
	file: FileExtras,
	effort: FileEffort,
	entry: { name: string; startedAt: string },
	collector: ImportCollector,
): Promise<void> {
	if (!held || held.id === null) return;
	const { id } = held;
	const giveMap = () => attachMap(id, file, recordedFigures(effort), entry, collector);
	if (!held.hasTrack || held.mapMayBeLost) await giveMap();
	if (mayLackHeartRate(held, file.heartRate)) {
		await giveHeartRate(id, file.heartRate, collector, async () => (await giveMap()) && file.track.some((p) => p.bpm != null));
	}
}

/// Keep a run just added among those a later file of the bundle is compared
/// with, and may give what this one's file lacked. A map that did not upload
/// has been reported, so another file does not try it again.
function noteAdded(
	run: { garminId?: string | null; startedAt: string; distanceM: number; durationS: number },
	file: { saved: SavedRun | null; track: TrackPoint[]; avgBpm: number | null },
	existingIdentities: ImportedEffort[],
	{ held, mapsTried }: ImportCollector,
): void {
	const { saved, track } = file;
	const startedAtMs = Date.parse(run.startedAt);
	if (!Number.isFinite(startedAtMs)) return;
	existingIdentities.push({ startedAtMs, distanceM: run.distanceM, durationS: run.durationS });
	held.push({
		id: saved?.id ?? null,
		garminId: run.garminId ?? null,
		started_at: run.startedAt,
		distance_m: run.distanceM,
		duration_s: run.durationS,
		hasTrack: saved?.trackUploaded ?? false,
		hasAverage: file.avgBpm !== null && saved?.heartRateDropped === false,
		hasReadings: saved ? storedReadings(track, saved) : undefined,
		sameSource: true,
	});
	if (saved && !saved.trackUploaded && track.length >= 2) mapsTried.add(saved.id);
}

async function giveHeartRate(
	id: string,
	file: FileHeartRate,
	collector: ImportCollector,
	putBack?: () => Promise<boolean>,
): Promise<void> {
	try {
		if (await fillRunHeartRate(id, file, putBack)) collector.filledHeartRate++;
	} catch (err) {
		console.warn('garmin import: the heart rate was not added', err);
		collector.missingHeartRate++;
	}
}

/// One-time seed of the user's HR zones from a parsed FIT file. No-op when
/// the file carried no zones, the user already has zones configured, or the
/// account's settings could not be read (a saved copy may lack zones set on
/// another device) — we never clobber an existing set. Sets
/// `progress.hrZonesImported` so the caller can surface a toast.
async function seedHrZonesIfUnset(
	uid: string,
	collector: ImportCollector,
	progress: GarminZipProgress,
): Promise<void> {
	if (!collector.hrZones) return;
	try {
		const settings = await loadSettings(uid);
		if (settings.fromCache || settings.universalUnknown || effective<Record<string, number>>(settings, 'hr_zones')) return;
		await updateUniversal(uid, { hr_zones: collector.hrZones });
		progress.hrZonesImported = true;
	} catch (_e) {
		// Best-effort — a failed seed must not fail the whole import.
	}
}

/// `trashed`: the runner deleted this activity and can still restore it, so the
/// database did not add it again (decisions § 3224, § 3237).
type Disposition = 'imported' | 'skipped' | 'trashed' | 'otherSport' | 'noActivity';

function countDisposition(progress: GarminZipProgress, handled: Disposition): void {
	if (handled === 'imported') progress.imported++;
	else if (handled === 'trashed') progress.trashed = (progress.trashed ?? 0) + 1;
	else if (handled === 'otherSport') progress.otherSports++;
	else if (handled === 'noActivity') progress.noActivity++;
	else progress.skipped++;
}

type ProgressHandler = (p: GarminZipProgress) => void;

/// Top-level entry point. Accepts either a single `.fit` file or a
/// `.zip` bundle. Reports progress so the UI can render a bar without
/// blocking the main thread.
export async function importGarminBundle(
	file: File,
	onProgress?: ProgressHandler,
): Promise<GarminZipProgress> {
	const uid = auth.user?.id;
	if (!uid) throw new ImportRefusedError('not_signed_in');

	const lower = file.name.toLowerCase();

	// Existing Garmin-sourced runs → dedupe key. `metadata.garmin_id`
	// is the canonical identity for FIT-sourced runs; the normalised
	// `compositeKey` (started_at + distance) catches the GPX/TCX
	// fallback path against DB rows, the FIT entries, and other entries
	// in the same bundle. Walked like every every-row read: an unranged
	// select is capped at 1000 rows, so a Garmin history past that
	// compared against a slice and re-imported the rest (§ 1936).
	const garminRuns = await walkKeyset(RUN_DEDUPE_ORDER, (after, limit) => {
		let q = supabase
			.from(TABLES.runs)
			.select('id, metadata, started_at, distance_m')
			.eq('user_id', uid)
			.eq('source', 'garmin');
		if (after) q = q.or(after);
		for (const k of RUN_DEDUPE_ORDER) {
			q = q.order(k.column, { ascending: k.ascending, nullsFirst: k.nullsFirst });
		}
		return q.limit(limit);
	});
	if (!garminRuns.complete) {
		console.warn('importGarminBundle: the Garmin-run walk ended short', garminRuns.error);
		throw new ImportRefusedError('existing_runs_unread');
	}
	const seenIds = new Set<string>();
	const seenComposite = new Set<string>();
	for (const r of garminRuns.rows) {
		const md = r.metadata as Record<string, unknown> | null;
		const gid = md?.garmin_id;
		if (gid) seenIds.add(String(gid));
		seenComposite.add(compositeKey(r.started_at, r.distance_m));
	}

	// Cross-provider near-duplicate guard. `seenIds` / `seenComposite` above
	// are scoped to `source='garmin'`, so the same activity that already
	// arrived under another source (a Garmin watch auto-uploaded to Strava,
	// an Apple HealthKit copy) is invisible to them and re-imports. Pull every
	// existing run's start time + distance ACROSS ALL SOURCES so an import
	// skips a run already present under any provider. `collectRunIdentities`
	// walks the whole history by keyset cursor — PostgREST caps an unbounded
	// SELECT at 1000 rows, the very histories this guard exists to protect.
	const ownedIds = new Set<string>();
	const held: HeldRun[] = [];
	const existingIdentities = await collectRunIdentities(async (after, limit) => {
		let q = supabase
			.from(TABLES.runs)
			.select('id, source, started_at, distance_m, duration_s, track_url, hr_series_url, avg_bpm:metadata->>avg_bpm, garmin_id:metadata->>garmin_id')
			.eq('user_id', uid);
		if (after) q = q.or(after);
		for (const k of RUN_DEDUPE_ORDER) {
			q = q.order(k.column, { ascending: k.ascending, nullsFirst: k.nullsFirst });
		}
		const page = await q.limit(limit);
		for (const r of page.data ?? []) {
			ownedIds.add(r.id);
			held.push({
				id: r.id,
				garminId: r.garmin_id ?? null,
				started_at: r.started_at,
				distance_m: r.distance_m,
				duration_s: r.duration_s,
				hasAverage: r.avg_bpm != null,
				hasSeries: r.hr_series_url != null,
				hasTrack: r.track_url !== null,
				sameSource: r.source === 'garmin',
			});
		}
		return page;
	}, undefined, () => {
		throw new ImportRefusedError('existing_runs_unread');
	});
	const maps = held.some((h) => h.hasTrack) ? await fetchStoredMapIds() : null;
	for (const h of held) h.mapMayBeLost = h.hasTrack && maps !== null && !maps.has(h.id!);
	// The database knows a deleted run by the id its file carries. The same run
	// recorded here, or brought from elsewhere, has another.
	const deleted = await trashedRuns().catch((err: unknown) => {
		console.warn('importGarminBundle: Recently deleted could not be read', err);
		throw new ImportRefusedError('existing_runs_unread');
	});
	const collector: ImportCollector = {
		uid,
		hrZones: null,
		heartRateDropped: 0,
		maps: newMapReport(),
		ownedIds,
		deleted,
		held,
		mapsTried: new Set(),
		unfitMaps: new Map(),
		filledHeartRate: 0,
		missingHeartRate: 0,
	};

	if (lower.endsWith('.fit')) {
		const progress: GarminZipProgress = {
			total: 1,
			imported: 0,
			skipped: 0,
			otherSports: 0,
			noActivity: 0,
			failed: 0,
			failures: newImportFailureLog(),
			...collector.maps,
			currentName: file.name,
		};
		onProgress?.(progress);
		try {
			const handled = await importFitFile(
				new Uint8Array(await file.arrayBuffer()),
				file.name,
				seenIds,
				seenComposite,
				existingIdentities,
				collector,
			);
			countDisposition(progress, handled);
		} catch (err) {
			progress.failed++;
			recordImportFailure(progress.failures, { name: file.name }, err);
		}
		await seedHrZonesIfUnset(uid, collector, progress);
		progress.heartRateDropped = collector.heartRateDropped;
		progress.filledHeartRate = collector.filledHeartRate;
		progress.missingHeartRate = collector.missingHeartRate;
		progress.filledMaps = collector.maps.filledMaps;
		progress.shownMaps = collector.maps.shownMaps;
		progress.currentName = null;
		onProgress?.(progress);
		return progress;
	}

	if (!lower.endsWith('.zip')) {
		throw new ImportRefusedError('garmin_unsupported_file');
	}

	const zip = await openZip(file);
	if ((await ownDownloadFormat(zip)) !== null) throw new ImportRefusedError('threkir_download');

	// Collect every importable entry first so we can report a real total.
	// `._name` is what macOS writes beside a file it zips, not an activity.
	type Entry = { path: string; name: string; kind: 'fit' | 'route' | 'zip' };
	const importable = (paths: readonly string[]): Entry[] =>
		paths.flatMap((path): Entry[] => {
			const name = path.split('/').pop() ?? path;
			const ext = /\.(fit|gpx|tcx|zip)$/i.exec(name)?.[1].toLowerCase();
			if (ext === undefined || name.startsWith('._')) return [];
			return [{ path, name, kind: ext === 'fit' || ext === 'zip' ? ext : 'route' }];
		});
	const entries = importable(zip.paths);

	const progress: GarminZipProgress = {
		total: entries.length,
		imported: 0,
		skipped: 0,
		otherSports: 0,
		noActivity: 0,
		failed: 0,
		failures: newImportFailureLog(),
		...collector.maps,
		currentName: null,
	};
	onProgress?.(progress);

	const attempt = async (reportedAs: string, importOne: () => Promise<Disposition>) => {
		try {
			countDisposition(progress, await importOne());
		} catch (err) {
			progress.failed++;
			recordImportFailure(progress.failures, { name: reportedAs }, err);
		}
		onProgress?.(progress);
	};
	const importEntry = async (archive: ZipArchive, { path, name, kind }: Entry, reportedAs: string) => {
		progress.currentName = name;
		onProgress?.(progress);
		if (kind !== 'route') {
			await attempt(reportedAs, async () => {
				if (kind === 'zip') throw new Error('not a valid activity: a zip inside a wrapped zip is not opened');
				return importFitFile((await archive.bytes(path))!, path, seenIds, seenComposite, existingIdentities, collector);
			});
			return;
		}
		let activities: ActivityFile[];
		try {
			activities = (await parseActivities(new File([(await archive.blob(path))!], name))).flatMap((activity) =>
				asHeld(activity, existingIdentities, collector.deleted),
			);
		} catch (err) {
			return attempt(reportedAs, () => Promise.reject(err));
		}
		progress.total += activities.length - 1;
		for (const [i, activity] of activities.entries()) {
			await attempt(activities.length === 1 ? reportedAs : `${reportedAs} #${i + 1}`, () =>
				importRouteActivity(name, activity, seenComposite, existingIdentities, collector),
			);
		}
	};

	for (const e of entries) {
		if (e.kind !== 'zip') {
			await importEntry(zip, e, e.name);
			continue;
		}
		progress.currentName = e.name;
		onProgress?.(progress);
		let wrapper: ZipArchive;
		let members: Entry[];
		try {
			wrapper = (await zip.nested(e.path))!;
			if ((await ownDownloadFormat(wrapper)) !== null) {
				throw new Error('not a valid Garmin file: this zip was downloaded from Threkir');
			}
			members = importable(wrapper.paths);
			if (members.length === 0) throw new Error('Archive member contains no FIT file');
		} catch (err) {
			progress.failed++;
			recordImportFailure(progress.failures, { name: e.name }, err);
			onProgress?.(progress);
			continue;
		}
		progress.total += members.length - 1;
		for (const m of members) await importEntry(wrapper, m, `${e.name}/${m.name}`);
	}

	await seedHrZonesIfUnset(uid, collector, progress);
	progress.heartRateDropped = collector.heartRateDropped;
	progress.filledHeartRate = collector.filledHeartRate;
	progress.missingHeartRate = collector.missingHeartRate;
	progress.filledMaps = collector.maps.filledMaps;
	progress.shownMaps = collector.maps.shownMaps;
	progress.currentName = null;
	onProgress?.(progress);
	return progress;
}

/// Parse a FIT buffer, dedupe, and persist. Returns the disposition.
async function importFitFile(
	buf: Uint8Array,
	displayName: string,
	seenIds: Set<string>,
	seenComposite: Set<string>,
	existingIdentities: ImportedEffort[],
	collector: ImportCollector,
): Promise<Disposition> {
	// A parse error propagates so the caller's single catch can record WHY
	// this member failed; a swallowed 'failed' disposition carried no reason.
	// TS 6 typed Uint8Array.buffer as ArrayBufferLike (union with
	// SharedArrayBuffer); parseFitActivity wants a concrete ArrayBuffer.
	// .slice() always returns a fresh ArrayBuffer either way.
	const { run: parsed, exportedRunId } = await parseFitActivity(
		buf.buffer.slice(buf.byteOffset, buf.byteOffset + buf.byteLength) as ArrayBuffer,
	);
	if (!parsed) return 'noActivity';

	// Capture HR zones even from a duplicate/skipped run — the zones are
	// the same regardless of whether this particular activity is new.
	if (!collector.hrZones && parsed.hr_zones) {
		collector.hrZones = parsed.hr_zones;
	}

	// Skip non-foot/cycle activities — we don't model swim, ski, etc.
	if (!parsed.activity_type) return 'otherSport';

	const entry = { name: displayName.split('/').pop() ?? displayName, startedAt: parsed.startedAt };
	// Embedded best efforts (the promoted fastest_{5k,10k,half_marathon,
	// marathon}_s columns, 20270325_001) so a fast sub-distance inside a long
	// imported run reaches personal_records. Empty {} → nothing written for
	// indoor/trackless or too-short runs; no fake bests.
	const bests = () => computeEmbeddedBests(parsed.track, parsed.activity_type!, parsed.distance_stream);
	const heartRate: FileHeartRate = {
		avgBpm: parsed.avg_bpm ?? null,
		maxBpm: parsed.max_bpm ?? null,
		series: heartRateReadings(parsed.track, parsed.hr_series),
	};
	const file = { track: parsed.track, bests, heartRate };
	const effort: FileEffort = {
		garminId: parsed.garmin_file_id,
		startedAt: parsed.startedAt,
		distancesM: [parsed.distance_m],
		durationS: parsed.duration_s,
	};
	const composite = compositeKey(parsed.startedAt, parsed.distance_m);
	if ((parsed.garmin_file_id && seenIds.has(parsed.garmin_file_id)) || seenComposite.has(composite)) {
		await fillHeld(heldRunOf(effort, collector), file, effort, entry, collector);
		return 'skipped';
	}

	// Cross-provider near-duplicate: this same activity may already exist
	// under another source (e.g. auto-uploaded to Strava). The garmin_id /
	// composite checks above are garmin-scoped and never see it.
	const startMs = Date.parse(parsed.startedAt);
	if (
		Number.isFinite(startMs) &&
		isStoredCopy(
			{ startedAtMs: startMs, distanceM: parsed.distance_m, durationS: parsed.duration_s },
			existingIdentities,
		)
	) {
		await fillHeld(heldRunOf(effort, collector), file, effort, entry, collector);
		return 'skipped';
	}
	const known = await knownRun(
		collector.uid,
		{ exportedRunId, startedAt: parsed.startedAt, distancesM: [parsed.distance_m], durationS: parsed.duration_s },
		collector.ownedIds,
		collector.deleted,
	);
	if (known === 'trashed') return known;
	if (known !== null) {
		await fillHeld(collector.held.find((h) => h.id === known.alreadyHere), file, effort, entry, collector);
		return 'skipped';
	}

	const metadata: JsonObject = {
		[METADATA_KEYS.imported_from]: 'garmin',
		[METADATA_KEYS.imported_at]: new Date().toISOString(),
		[METADATA_KEYS.source_file]: displayName,
	};
	if (parsed.garmin_file_id) metadata[METADATA_KEYS.garmin_id] = parsed.garmin_file_id;
	if (parsed.avg_bpm != null) metadata[METADATA_KEYS.avg_bpm] = parsed.avg_bpm;
	if (parsed.max_bpm != null) metadata[METADATA_KEYS.max_bpm] = parsed.max_bpm;
	if (parsed.avg_cadence_spm != null) metadata[METADATA_KEYS.cadence_spm] = parsed.avg_cadence_spm;
	if (parsed.laps.length > 0) metadata[METADATA_KEYS.laps] = parsed.laps;
	if (parsed.indoor) metadata[METADATA_KEYS.indoor] = true;
	if (parsed.sub_sport) metadata[METADATA_KEYS.sub_sport] = parsed.sub_sport;
	if (parsed.running_dynamics) metadata[METADATA_KEYS.running_dynamics] = parsed.running_dynamics;

	const saved = await saveRun({
		...GARMIN_IMPORT_AUDIENCE,
		near: NEAR_RUN_RULE,
		embedded_bests: bests(),
		started_at: parsed.startedAt,
		distance_m: parsed.distance_m,
		duration_s: parsed.duration_s,
		elevation_m: parsed.elevation_m,
		source: 'garmin',
		activity_type: parsed.activity_type,
		metadata,
		track: parsed.track.length > 0 ? parsed.track : undefined,
		// Indoor / treadmill runs have no track but carry per-point HR; saveRun
		// uploads it as a sidecar so the HR-zone chart renders (decisions §116).
		hrSeries: parsed.hr_series.length > 0 ? parsed.hr_series : undefined,
		title: null,
		// Cross-source dedupe key so a re-import (ZIP or future OAuth) of the
		// same FIT activity is skipped by the per-user runs.external_id unique
		// index. metadata.garmin_id alone never engaged that guard. (#18)
		external_id: garminExternalId(parsed.garmin_file_id),
	});
	if (saved && 'alreadyHere' in saved) {
		await attachMap(saved.alreadyHere, file, undefined, entry, collector);
		await giveHeartRate(saved.alreadyHere, heartRate, collector);
		return 'skipped';
	}
	if (saved?.heartRateDropped) collector.heartRateDropped++;
	noteMap(saved, parsed.track, entry, collector);

	if (parsed.garmin_file_id) seenIds.add(parsed.garmin_file_id);
	seenComposite.add(composite);
	noteAdded(
		{ garminId: parsed.garmin_file_id, startedAt: parsed.startedAt, distanceM: parsed.distance_m, durationS: parsed.duration_s },
		{ saved, track: parsed.track, avgBpm: heartRate.avgBpm },
		existingIdentities,
		collector,
	);
	return saved ? 'imported' : 'trashed';
}

/// A line as a run: its points, start, length and time. A TCX's own distance
/// stream, when it validates, is stamped on the track as `distM` and gives the
/// run's distance, as on the FIT path (#1387). Start and duration come from
/// the points' times; null when they carry none.
function lineEffort(r: ImportedRoute) {
	const waypoints = withDeviceDistances(r.waypoints, r.distance_stream);
	const distanceM = importedDistanceMetres(null, r.distance_stream, r.waypoints.length, r.distance_m);
	const firstTs = waypoints.find((w) => typeof w.ts === 'string')?.ts;
	if (firstTs === undefined) return null;
	const lastTs = [...waypoints].reverse().find((w) => typeof w.ts === 'string')!.ts!;
	const durationS = Math.max(0, Math.round((Date.parse(lastTs) - Date.parse(firstTs)) / 1000));
	return { waypoints, startedAt: firstTs, distanceM, durationS };
}

/// The runs of a joined recording to import: itself, or its tracks one by one
/// when the account has some of them (`heldInParts`).
function asHeld(activity: ActivityFile, existing: readonly ImportedEffort[], deleted: ReadonlyMap<string, DeletedRun>): ActivityFile[] {
	const { route, parts } = activity;
	if (parts === undefined) return [activity];
	const figures = (r: ImportedRoute): ImportedFileRun => {
		const { startedAt, distanceM, durationS } = lineEffort(r)!;
		return { startedAt, distancesM: [distanceM, r.distance_m], durationS };
	};
	const runs = [
		...existing,
		...[...deleted.values()].map((d) => ({
			startedAtMs: Date.parse(d.itemDate ?? ''),
			distanceM: d.distanceM ?? NaN,
			durationS: d.durationS ?? undefined,
		})),
	];
	return heldInParts(figures(route!), parts.map((p) => figures(p.route!)), runs) ? parts : [activity];
}

/// GPX / TCX fallback path — Garmin exports include user-uploaded
/// originals in those formats. Synthesises a Run with the basic
/// distance/duration/track, or, for a TCX recorded without GPS, from its
/// laps. No FIT file_id, so dedupe is composite-key only: each activity of a
/// file is known by its own start and distance, wherever it stands in it.
async function importRouteActivity(
	fileName: string,
	activity: ActivityFile,
	seenComposite: Set<string>,
	existingIdentities: ImportedEffort[],
	collector: ImportCollector,
): Promise<Disposition> {
	const { route: r, hrSeries, indoor } = activity;
	const activityType = activityTypeForNamedSport(activity.sport);
	if (activityType === null) return 'otherSport';
	if (r === null) {
		if (tracklessActivityKind(activity) === 'lone_fix') return 'noActivity';
		if (indoor === null) throw new Error('File contains no track points');
		return importIndoorTcx(fileName, activity.exportedRunId, activityType, indoor, hrSeries, seenComposite, existingIdentities, collector);
	}
	const line = lineEffort(r);
	// Stamped with now, it counted towards today, and again on every re-import.
	if (line === null) throw new Error('not a valid activity: no start time');
	const { waypoints, startedAt, durationS, distanceM: routeDistanceM } = line;

	// A TCX imported before #1387 was stored at the hop-sum of its positions,
	// up to several percent off its device distance, so a re-import is matched
	// under both.
	const composite = compositeKey(startedAt, routeDistanceM);
	const distanceM = Math.max(0, Math.round(routeDistanceM));
	// Embedded best efforts off the GPX/TCX per-point timestamps, measured on
	// the TCX device distance when it validates and the positions otherwise,
	// same as the FIT path — written to the promoted runs columns. {} when
	// the original carried no per-point times.
	const bests = () => computeEmbeddedBests(waypoints, activityType, r.distance_stream);
	const entry = { name: fileName, startedAt };
	const heartRate: FileHeartRate = { avgBpm: null, maxBpm: null, series: heartRateReadings(waypoints, hrSeries) };
	const activityFile = { track: waypoints, bests, heartRate };
	const effort: FileEffort = { startedAt, distancesM: [routeDistanceM, r.distance_m], durationS };
	if (
		isImportDuplicate(
			startedAt,
			[routeDistanceM, r.distance_m],
			seenComposite,
			existingIdentities,
			durationS,
		)
	) {
		await fillHeld(heldRunOf(effort, collector), activityFile, effort, entry, collector);
		return 'skipped';
	}
	const known = await knownRun(
		collector.uid,
		{ exportedRunId: activity.exportedRunId, startedAt, distancesM: [routeDistanceM, r.distance_m], durationS },
		collector.ownedIds,
		collector.deleted,
	);
	if (known === 'trashed') return known;
	if (known !== null) {
		await fillHeld(collector.held.find((h) => h.id === known.alreadyHere), activityFile, effort, entry, collector);
		return 'skipped';
	}

	const metadata: JsonObject = {
		imported_from: 'garmin',
		imported_at: new Date().toISOString(),
		source_file: fileName,
	};
	const saved = await saveRun({
		...GARMIN_IMPORT_AUDIENCE,
		near: NEAR_RUN_RULE,
		embedded_bests: bests(),
		started_at: new Date(startedAt).toISOString(),
		distance_m: distanceM,
		duration_s: durationS,
		elevation_m: r.elevation_m ?? null,
		source: 'garmin',
		activity_type: activityType,
		metadata,
		track: waypoints.length > 0 ? waypoints : undefined,
		title: activity.name,
	});
	if (saved && 'alreadyHere' in saved) {
		await attachMap(saved.alreadyHere, activityFile, undefined, entry, collector);
		await giveHeartRate(saved.alreadyHere, heartRate, collector);
		return 'skipped';
	}
	if (saved?.heartRateDropped) collector.heartRateDropped++;
	noteMap(saved, waypoints, entry, collector);

	seenComposite.add(composite);
	noteAdded({ startedAt, distanceM, durationS }, { saved, track: waypoints, avgBpm: null }, existingIdentities, collector);
	return saved ? 'imported' : 'trashed';
}

/// A TCX recorded without GPS, on a treadmill or a trainer: no positions, so
/// the activity is what its laps total.
async function importIndoorTcx(
	fileName: string,
	exportedId: string | null,
	activityType: NonNullable<ParsedFitRun['activity_type']>,
	summary: TcxIndoorSummary,
	hrSeries: { bpm: number; ts?: string }[],
	seenComposite: Set<string>,
	existingIdentities: ImportedEffort[],
	collector: ImportCollector,
): Promise<Disposition> {
	const startMs = summary.startedAt ? Date.parse(summary.startedAt) : NaN;
	if (!Number.isFinite(startMs)) throw new Error('TCX activity has no start time');
	if (summary.durationS <= 0 && summary.distanceM <= 0) throw new Error('TCX activity has no time or distance');
	const startedAt = new Date(startMs).toISOString();
	const distanceM = Math.max(0, Math.round(summary.distanceM));
	const heartRate: FileHeartRate = { avgBpm: null, maxBpm: null, series: hrSeries };
	const activityFile = { track: [], bests: () => ({}), heartRate };
	const effort: FileEffort = { startedAt, distancesM: [summary.distanceM], durationS: summary.durationS };
	const entry = { name: fileName, startedAt };
	if (isImportDuplicate(startedAt, [summary.distanceM], seenComposite, existingIdentities, summary.durationS)) {
		await fillHeld(heldRunOf(effort, collector), activityFile, effort, entry, collector);
		return 'skipped';
	}
	const known = await knownRun(
		collector.uid,
		{ exportedRunId: exportedId, startedAt, distancesM: [summary.distanceM], durationS: summary.durationS },
		collector.ownedIds,
		collector.deleted,
	);
	if (known === 'trashed') return known;
	if (known !== null) {
		await fillHeld(collector.held.find((h) => h.id === known.alreadyHere), activityFile, effort, entry, collector);
		return 'skipped';
	}
	const saved = await saveRun({
		...GARMIN_IMPORT_AUDIENCE,
		near: NEAR_RUN_RULE,
		embedded_bests: {},
		started_at: startedAt,
		distance_m: distanceM,
		duration_s: summary.durationS,
		elevation_m: null,
		source: 'garmin',
		activity_type: activityType,
		metadata: {
			[METADATA_KEYS.imported_from]: 'garmin',
			[METADATA_KEYS.imported_at]: new Date().toISOString(),
			[METADATA_KEYS.source_file]: fileName,
			[METADATA_KEYS.indoor]: true,
		},
		// The heart-rate sidecar, as a treadmill FIT carries it (decisions § 116).
		hrSeries: hrSeries.length > 0 ? hrSeries : undefined,
		title: null,
	});
	if (saved && 'alreadyHere' in saved) {
		await giveHeartRate(saved.alreadyHere, heartRate, collector);
		return 'skipped';
	}
	if (saved?.heartRateDropped) collector.heartRateDropped++;
	seenComposite.add(compositeKey(startedAt, summary.distanceM));
	noteAdded({ startedAt, distanceM, durationS: summary.durationS }, { saved, track: [], avgBpm: null }, existingIdentities, collector);
	return saved ? 'imported' : 'trashed';
}
