/// Strava bulk-export zip importer.
///
/// Strava's "Request your archive" download is a zip with an `activities.csv`
/// (the index) and an `activities/` folder of per-run files: GPX, TCX or FIT
/// (binary, routed through the shared `garmin-fit` parser). The csv carries
/// scalar fields (name, type, times, distance, avg HR, notes, gear) that
/// aren't necessarily present in the activity file; the two are combined so
/// they survive the round trip.
///
/// Running the same archive again is how an import is finished. A run already
/// here is not added again, whichever source brought it, but it is given what
/// it is still missing.
///
/// Everything that reaches the account goes through `StravaArchiveStore`, so
/// the rules here run under `npx tsx --test` (`strava_archive_store.ts` is the
/// real one).

import { ZipTooLargeError } from '../core/unpack_limit';
import { openZip, type ZipArchive } from '../core/zip_archive';
import { parseActivityFile } from './import';
import {
	loadFitParser,
	parseFitActivity,
	computeEmbeddedBests,
	importedDistanceMetres,
	withDeviceDistances,
	type EmbeddedBestColumn,
} from './garmin-fit';
import { closestRun, type AlreadyHere } from '../core/imported_run_save';
import {
	heartRateReadings,
	mayLackHeartRate,
	mayLackReadings,
	storedReadings,
	type FileHeartRate,
	type HeartRateReading,
} from '../core/run_heart_rate';
import type { RecordedFigures, RunFigures } from '../core/run_track_attach';
import { haversineMetres } from '../runs/run_stats';
import type { JsonObject, TrackPoint } from '../types';
import { METADATA_KEYS } from '../core/schema';
import { countFilledMap, recordMapNotStored, recordSharedMap, recordUnfitMap } from './import_maps';
import { isDuplicateKeyError, thrownMessage } from '../core/supabase_error';
import { parseStravaMediaPaths, STRAVA_PHOTO_MIME } from './strava_media';
import { isStoredCopy } from './garmin_dedupe';
import { isOtherUpload, storedDurationS, type StravaEffort } from './strava_other_upload';
import { resolveStravaTrackMember } from './strava_track_member';
import {
	classifyStravaActivity,
	stravaActivityIndoor,
	type StravaFootActivity,
	type StravaLeftOutKind,
} from './strava_activity_kind';
import {
	readStravaExportHeader,
	readStravaExportRow,
	type StravaExportRow,
} from './strava_export_csv';
import { matchStravaShoe, type ShoeLike } from './strava_gear';
import { stravaArchiveRoot } from './strava_archive_layout';
import {
	newImportFailureLog,
	recordImportFailure,
	withdrawImportFailure,
	type ImportFailureLog,
	type RecordedImportFailure,
} from './import_failures';
import { ImportRefusedError } from './import_refusal';
import { ownDownloadFormat } from './own_download';

/// Most photos kept for one activity.
const MAX_PHOTOS_PER_ACTIVITY = 10;

export interface StravaZipProgress {
	total: number;
	imported: number;
	/// Already here, from Strava or from anywhere else.
	skipped: number;
	/// Deleted by the runner, who can still restore them. Not added again.
	trashed: number;
	/// Activities of a kind this app does not import.
	leftOut: Partial<Record<StravaLeftOutKind, number>>;
	/// Photos past the per-activity limit.
	droppedPhotos: number;
	/// Photos running this archive again will not bring: one it does not hold,
	/// or a file that can never be stored.
	lostPhotos: number;
	/// Runs imported without their heart rate: the runner has no health-data
	/// consent (decisions § 2514). The rest of each run was imported.
	droppedHeartRate: number;
	failed: number;
	/// Per-activity detail behind `failed`: name, start, reason, log-safe
	/// message.
	failures: ImportFailureLog;
	/// Runs that are here but whose map or photos did not land this time.
	/// Running the archive again tries just those again.
	missingMaps: ImportFailureLog;
	missingPhotos: ImportFailureLog;
	/// Runs that are here without a map because the archive's own file for
	/// them cannot be read. Running the archive again changes nothing.
	unreadableMaps: ImportFailureLog;
	/// Runs that are here without a map because it is larger than the account
	/// can hold. Running the archive again changes nothing.
	tooLargeMaps: ImportFailureLog;
	/// Runs that are here without a map because the archive's is not the one of a
	/// run with this start, time and distance. Another go changes nothing.
	unfitMaps: ImportFailureLog;
	sharedMaps: ImportFailureLog;
	/// Runs that were already here without a map, and have one now.
	filledMaps: number;
	/// Those of `filledMaps` that people other than the runner can see.
	shownMaps: number;
	filledPhotos: number;
	/// Runs that were already here without heart rate, or part of it, or
	/// without a shoe, and were given the archive's.
	filledHeartRate: number;
	filledShoes: number;
	/// Runs already here whose heart rate from the archive did not land.
	/// Running the archive again tries just those again.
	missingHeartRate: number;
	/// The earliest and latest start among the runs added or already here.
	firstStart: string | null;
	lastStart: string | null;
	currentName: string | null;
}

/// A run already in the account.
export interface ExistingRun {
	id: string;
	source: string;
	started_at: string;
	distance_m: number | null;
	duration_s: number | null;
	/// Its Strava activity id, under either key it is stored by.
	stravaId: string | null;
	hasTrack: boolean;
	/// The server brought it over the runner's Strava link.
	linked?: boolean;
	/// It names a map whose file does not look to be there. The account is asked.
	mapMayBeLost?: boolean;
	/// Left out when not known; the account is then asked.
	hasAverageHeartRate?: boolean;
	hasHeartRateSeries?: boolean;
	hasGear?: boolean;
	/// Whether it has readings, when this import added it (`HeldHeartRate`).
	hasReadings?: boolean;
	pendingPhotos: string[];
}

export interface StravaRunInput {
	started_at: string;
	distance_m: number;
	duration_s: number;
	elevation_m: number | null;
	source: 'strava';
	activity_type: StravaFootActivity;
	metadata: JsonObject;
	track?: TrackPoint[];
	hrSeries?: { bpm: number; ts?: string }[];
	embedded_bests?: Partial<Record<EmbeddedBestColumn, number>>;
	title: string | null;
	external_id: string;
	isPublic: false;
	followersOnly: false;
}

export interface StravaArchiveStore {
	/// False once the account the import started for is no longer signed in.
	signedIn(): boolean;
	/// Every run in the account. Throws when the read did not reach the end, or
	/// Recently deleted could not be read: a partial list would import what it
	/// could not see a second time.
	existingRuns(): Promise<ExistingRun[]>;
	shoes(): Promise<ShoeLike[]>;
	/// What the account has of an activity nothing in `existingRuns` matched.
	knownRun(file: {
		/// The run this app wrote the activity's file from.
		exportedRunId: string | null;
		startedAt: string;
		distancesM: readonly number[];
		durationS: number;
	}): Promise<AlreadyHere | 'trashed' | null>;
	/// Null when the runner deleted the activity and can still restore it;
	/// `alreadyHere` is the run the account got after `existingRuns` was read.
	saveRun(
		run: StravaRunInput,
	): Promise<
		{ id: string; trackUploaded: boolean; trackError?: unknown; heartRateDropped: boolean } | AlreadyHere | null
	>;
	/// False when the run has a map by now, or is gone. A map whose file is gone
	/// or corrupt is none, and one that is only `firstTrack` is not the run's.
	/// 'unfit' when the run has none and may not have this one (`mapFitsRun`).
	/// 'shared' when it has only `firstTrack` and keeps it because people other
	/// than the runner can see the run, 'shown' when it was given the map and
	/// they can.
	attachTrack(
		runId: string,
		input: {
			track: TrackPoint[];
			embedded_bests: Partial<Record<EmbeddedBestColumn, number>>;
			recorded: RecordedFigures;
			/// The first of the tracks `track` was joined from. A map that is only
			/// that one is replaced.
			firstTrack?: TrackPoint[];
		},
	): Promise<boolean | 'shown' | 'unfit' | 'shared'>;
	/// True when the run was given heart rate it did not have. [putBack] is
	/// called when its own map is lost, and answers whether the one put there
	/// has heart rate.
	giveHeartRate(runId: string, file: FileHeartRate, putBack: () => Promise<boolean>): Promise<boolean>;
	/// True when the run had no gear and now has this shoe.
	giveShoe(runId: string, shoeId: string): Promise<boolean>;
	/// Uploading the same archive path to the same run twice adds it once.
	/// 'unusable' is a file that can never be stored; a failed upload throws.
	addPhoto(runId: string, archivePath: string, file: File): Promise<'added' | 'already_there' | 'unusable'>;
	/// With [own], metadata the run is also given where it has none.
	setPendingPhotos(runId: string, archivePaths: readonly string[], own?: JsonObject): Promise<void>;
	setShoe(runId: string, shoeId: string): Promise<void>;
}

type ProgressHandler = (p: StravaZipProgress) => void;

export function newStravaZipProgress(currentName: string | null = null): StravaZipProgress {
	return {
		total: 0,
		imported: 0,
		skipped: 0,
		trashed: 0,
		leftOut: {},
		droppedPhotos: 0,
		lostPhotos: 0,
		droppedHeartRate: 0,
		failed: 0,
		failures: newImportFailureLog(),
		missingMaps: newImportFailureLog(),
		missingPhotos: newImportFailureLog(),
		unreadableMaps: newImportFailureLog(),
		tooLargeMaps: newImportFailureLog(),
		unfitMaps: newImportFailureLog(),
		sharedMaps: newImportFailureLog(),
		filledMaps: 0,
		shownMaps: 0,
		filledPhotos: 0,
		filledHeartRate: 0,
		filledShoes: 0,
		missingHeartRate: 0,
		firstStart: null,
		lastStart: null,
		currentName,
	};
}

export function leftOutTotal(p: StravaZipProgress): number {
	return Object.values(p.leftOut).reduce((a, n) => a + n, 0);
}

interface Archive {
	zip: ZipArchive;
	/// The folder the export sits in; every path the csv names is below it.
	root: string;
	/// The runs this import has reported as without a map, by id. Another row's
	/// file for the same run may still give it one.
	mapless: Map<string, RecordedImportFailure>;
}

/// Import every run-type activity of a Strava export. The zip is read a
/// member at a time, so its size is not a limit. Reports progress through
/// `onProgress` and returns the final summary.
export async function importStravaZip(
	file: Blob,
	store: StravaArchiveStore,
	onProgress?: ProgressHandler,
): Promise<StravaZipProgress> {
	if (!store.signedIn()) throw new ImportRefusedError('not_signed_in');

	const zip = await openZip(file);
	const root = stravaArchiveRoot(zip.paths);
	if (root === null) {
		if ((await ownDownloadFormat(zip)) !== null) throw new ImportRefusedError('threkir_download');
		throw new ImportRefusedError('strava_zip_not_an_export');
	}
	const rows = parseCsv((await zip.text(`${root}activities.csv`)) ?? '').filter(
		(r) => r.length > 1 || r[0].trim() !== '',
	);
	const dataRows = rows.slice(1);
	if (dataRows.length === 0) throw new ImportRefusedError('strava_zip_no_rows');

	const { layout, missing } = readStravaExportHeader(rows[0], dataRows);
	if (layout === null) throw new ImportRefusedError('strava_zip_missing_columns', { columns: missing });
	const archive: Archive = { zip, root, mapless: new Map() };

	const byId = new Map<string, ExistingRun>();
	const byStravaId = new Map<string, ExistingRun>();
	const fromElsewhere: ExistingRun[] = [];
	const fromStrava: HeldUpload[] = [];
	const fromOtherUploads: Array<() => Promise<void>> = [];
	for (const run of await store.existingRuns()) {
		byId.set(run.id, run);
		if (run.stravaId !== null) byStravaId.set(run.stravaId, run);
		const startedAtMs = Date.parse(run.started_at);
		// A run stored with no distance matches nothing but another one.
		if (!Number.isFinite(startedAtMs) || (run.distance_m ?? 0) <= 0) continue;
		if (run.source === 'strava') {
			fromStrava.push(heldUpload({ startedAtMs, distanceM: run.distance_m as number, durationS: run.duration_s ?? 0 }, run));
		} else fromElsewhere.push(run);
	}
	const shoes = layout.columns.gear === undefined ? [] : await store.shoes();

	const progress = newStravaZipProgress();
	progress.total = dataRows.length;
	onProgress?.(progress);

	for (const cells of dataRows) {
		if (!store.signedIn()) throw new ImportRefusedError('not_signed_in');
		const row = readStravaExportRow(cells, layout);
		const { startedAt } = row;
		const entry = { name: row.name || row.id, startedAt };
		progress.currentName = entry.name;

		const { activityType, leftOut } = classifyStravaActivity(row.type);
		if (activityType === null) {
			progress.leftOut[leftOut] = (progress.leftOut[leftOut] ?? 0) + 1;
			onProgress?.(progress);
			continue;
		}

		try {
			if (!row.id) throw new Error('Malformed export: the row has no Activity ID.');
			// Never filed under today: an unreadable start would corrupt every
			// window that reads `started_at`.
			if (startedAt === null) {
				throw new Error(`Could not parse the Activity Date "${row.rawDate}".`);
			}
			const sameActivity = byStravaId.get(row.id);
			const effort =
				sameActivity || (row.distanceM ?? 0) > 0
					? effortOf(row, startedAt)
					: await effortOfFile(archive, row, startedAt);
			const existing =
				sameActivity ??
				closestRun(
					{ started_at: startedAt, distance_m: effort.distanceM },
					fromElsewhere.filter((run) =>
						isStoredCopy(effort, [
							{ startedAtMs: Date.parse(run.started_at), distanceM: run.distance_m!, durationS: run.duration_s ?? 0 },
						]),
					),
				);
			const uploads = existing ? [] : fromStrava.filter((held) => isOtherUpload(effort, [held]));
			if (existing) {
				await fillGaps(store, archive, row, activityType, existing, shoes, progress);
				progress.skipped++;
			} else if (uploads.length > 0) {
				const run = closestRun({ started_at: startedAt, distance_m: effort.distanceM }, uploads)!.run;
				// The photos it is owed are those of its own row.
				fromOtherUploads.push(() =>
					fillGaps(store, archive, row, activityType, { ...run, pendingPhotos: [] }, shoes, progress),
				);
				progress.skipped++;
			} else {
				const added = await importOne(store, archive, row, activityType, startedAt, byId, shoes, progress);
				if (added !== null && effort.distanceM > 0) {
					fromStrava.push(heldUpload({ ...effort, durationS: added.duration_s ?? 0 }, added));
				}
			}
			if (progress.firstStart === null || startedAt < progress.firstStart) progress.firstStart = startedAt;
			if (progress.lastStart === null || startedAt > progress.lastStart) progress.lastStart = startedAt;
		} catch (err) {
			progress.failed++;
			recordImportFailure(progress.failures, entry, err);
		}
		onProgress?.(progress);
	}

	// After every row, so a run's own row gives it a shoe or a map first.
	for (const fill of fromOtherUploads) {
		if (!store.signedIn()) throw new ImportRefusedError('not_signed_in');
		await fill();
	}

	progress.currentName = null;
	onProgress?.(progress);
	return progress;
}

/// A row being read, before its file is opened: a row with no time of its own
/// is under way with nothing that starts after it. Once the run is stored, the
/// duration it was stored with stands in ([storedDurationS]).
function effortOf(row: StravaExportRow, startedAt: string): StravaEffort {
	return {
		startedAtMs: Date.parse(startedAt),
		distanceM: Math.round(row.distanceM ?? 0),
		durationS: row.durationS ?? 0,
	};
}

/// The figures a row's run is stored with, its file's where the row has none.
function storedFigures(
	row: StravaExportRow,
	startedAt: string,
	{ track, deviceDistance, fileDistanceM }: ActivityTrack,
): RunFigures {
	return {
		startedAt,
		// Strava's own figure for the activity, as the mobile importer and the
		// Strava API ingest store it; the file's only when the CSV has none.
		distanceM: importedDistanceMetres(row.distanceM, deviceDistance, track?.length ?? 0, fileDistanceM),
		durationS: storedDurationS(row.durationS, track),
	};
}

/// A row with no distance is compared by its file's: the start alone does not
/// say (decisions § 3657). One whose file cannot be read matches nothing.
async function effortOfFile(archive: Archive, row: StravaExportRow, startedAt: string): Promise<StravaEffort> {
	const file = await readTrack(archive, row).catch(() => null);
	if (file === null) return effortOf(row, startedAt);
	const { distanceM, durationS } = storedFigures(row, startedAt, file);
	return { startedAtMs: Date.parse(startedAt), distanceM: Math.round(distanceM), durationS };
}

/// A Strava run an upload is compared with, and the run as the account had it
/// when the import began or as this import added it.
type HeldUpload = StravaEffort & { started_at: string; distance_m: number; run: ExistingRun };

function heldUpload(effort: StravaEffort, run: ExistingRun): HeldUpload {
	return { ...effort, started_at: new Date(effort.startedAtMs).toISOString(), distance_m: effort.distanceM, run };
}

interface ActivityTrack {
	track: TrackPoint[] | null;
	/// The first of the tracks `track` was joined from, when there were several.
	firstTrack?: TrackPoint[];
	deviceDistance: number[] | null;
	fileDistanceM: number | null;
	hrSeries: { bpm: number; ts?: string }[];
	/// The file itself says it was a treadmill, indoor or virtual session (a
	/// FIT session's `sub_sport`). A file that merely has no positions does
	/// not: it may be an outdoor run recorded with GPS off (decisions § 3128).
	indoor: boolean;
	/// Why the file, though there, gave nothing: it cannot be unpacked, it is
	/// too large to be, or it is a FIT with no session and fewer than two
	/// positions. The csv row is still a whole run, so it is kept and reported
	/// as a map the archive cannot give.
	unreadable: Error | null;
	/// The run this app wrote the file from, before it was uploaded to Strava.
	exportedRunId: string | null;
}

const NO_TRACK: ActivityTrack = {
	track: null,
	deviceDistance: null,
	fileDistanceM: null,
	hrSeries: [],
	indoor: false,
	unreadable: null,
	exportedRunId: null,
};

/// The recording behind a csv row, or none when the row names no file or the
/// file was recorded without GPS. Throws when the archive does not hold the
/// file it names, or holds one no parser can read (decisions § 676).
async function readTrack(archive: Archive, row: StravaExportRow): Promise<ActivityTrack> {
	try {
		return await readTrackFile(archive, row);
	} catch (err) {
		if (err instanceof ZipTooLargeError) return { ...NO_TRACK, unreadable: err };
		throw err;
	}
}

async function readTrackFile({ zip, root }: Archive, { filename }: StravaExportRow): Promise<ActivityTrack> {
	const member = resolveStravaTrackMember(filename, (name) => zip.has(root + name));
	if (member.kind === 'none') return NO_TRACK;
	const blob = member.gzipped ? await zip.gunzipped(root + filename) : await zip.blob(root + filename);
	if (blob === null) return { ...NO_TRACK, unreadable: new Error('Corrupt gzip member') };
	const innerName = filename.split('/').pop()!.replace(/\.gz$/i, '');
	if (member.parser === 'fit') {
		const { run: parsed, records, exportedRunId } = await parseFitActivity(await blob.arrayBuffer()).catch((err: unknown) => {
			throw new Error(`Corrupt FIT file: ${thrownMessage(err)}`);
		});
		if (!parsed) {
			if (records.track.length < 2) {
				return { ...NO_TRACK, exportedRunId, hrSeries: records.hr_series, unreadable: new Error('Corrupt FIT file: no session') };
			}
			return {
				...NO_TRACK,
				track: records.track,
				deviceDistance: records.distance_stream,
				fileDistanceM: positionsMetres(records.track),
				exportedRunId,
			};
		}
		const hasLine = parsed.track.length >= 2;
		return {
			...NO_TRACK,
			...(hasLine ? { track: parsed.track, deviceDistance: parsed.distance_stream } : {}),
			// The session's total, else the hop-sum, as the phone stores it.
			fileDistanceM: parsed.distance_m || (hasLine ? positionsMetres(parsed.track) : null),
			hrSeries: parsed.hr_series,
			indoor: parsed.indoor,
			exportedRunId,
		};
	}
	const { route, hrSeries, indoor, exportedRunId, parts } = await parseActivityFile(new File([blob], innerName));
	if (route === null || route.waypoints.length < 2) {
		return { ...NO_TRACK, fileDistanceM: indoor?.distanceM ?? null, hrSeries, exportedRunId };
	}
	return {
		...NO_TRACK,
		// A TCX carries the device's own distance per point; stamped as `distM`
		// the same way the FIT path is, so the splits land on the watch's laps
		// (#1387).
		track: withDeviceDistances(route.waypoints, route.distance_stream),
		firstTrack: parts?.[0].route?.waypoints,
		deviceDistance: route.distance_stream,
		fileDistanceM: route.distance_m,
		exportedRunId,
	};
}

/// Whether the file a row names is a GPX with more than one track in it, by its
/// text: parsing every file of a long history takes minutes.
async function hasSeveralTracks({ zip, root }: Archive, { filename }: StravaExportRow): Promise<boolean> {
	const member = resolveStravaTrackMember(filename, (name) => zip.has(root + name));
	if (member.kind === 'none' || !/\.gpx(\.gz)?$/i.test(filename)) return false;
	const blob = member.gzipped ? await zip.gunzipped(root + filename) : await zip.blob(root + filename);
	return ((await blob?.text())?.match(/<(?:[\w.-]+:)?trk[\s>]/g)?.length ?? 0) > 1;
}

/// The hop-sum of the positions, metres. The phone's `positionsMetres`.
function positionsMetres(track: readonly TrackPoint[]): number {
	let sum = 0;
	for (let i = 1; i < track.length; i++) {
		sum += haversineMetres(track[i - 1].lat, track[i - 1].lng, track[i].lat, track[i].lng);
	}
	return sum;
}

/// The run it added, or null when it added none.
async function importOne(
	store: StravaArchiveStore,
	archive: Archive,
	row: StravaExportRow,
	activityType: StravaFootActivity,
	startedAt: string,
	byId: ReadonlyMap<string, ExistingRun>,
	shoes: readonly ShoeLike[],
	progress: StravaZipProgress,
): Promise<ExistingRun | null> {
	const file = await readTrack(archive, row);
	const { track, deviceDistance, hrSeries, indoor, unreadable, exportedRunId } = file;
	const { distanceM: runDistanceM, durationS } = storedFigures(row, startedAt, file);
	const known = await store.knownRun({ exportedRunId, startedAt, distancesM: [runDistanceM], durationS });
	if (known === 'trashed') {
		progress.trashed++;
		return null;
	}
	if (known !== null) {
		const held = byId.get(known.alreadyHere);
		if (held) await fillGaps(store, archive, row, activityType, held, shoes, progress);
		progress.skipped++;
		return null;
	}
	const photos = photoPaths(archive, row);
	const entry = { name: row.name || row.id, startedAt };

	const metadata: JsonObject = {
		[METADATA_KEYS.strava_id]: row.id,
		[METADATA_KEYS.imported_from]: 'strava',
		[METADATA_KEYS.imported_at]: new Date().toISOString(),
	};
	if (row.averageHeartRate !== null) metadata[METADATA_KEYS.avg_bpm] = Math.round(row.averageHeartRate);
	if (row.maxHeartRate !== null) metadata[METADATA_KEYS.max_bpm] = Math.round(row.maxHeartRate);
	// Strava counts one foot; a step rate counts both.
	if (row.averageCadence !== null) metadata[METADATA_KEYS.cadence_spm] = Math.round(row.averageCadence * 2);
	if (row.type) metadata[METADATA_KEYS.strava_activity_type] = row.type;
	if (row.description) metadata[METADATA_KEYS.notes] = row.description;
	if (stravaActivityIndoor({ sport: row.type, fileIndoor: indoor })) metadata[METADATA_KEYS.indoor] = true;
	// Written with the run and cleared once they are all up, so a tab closed in
	// between leaves the run saying which photos it is owed.
	if (photos.kept.length > 0) metadata[METADATA_KEYS.import_pending_photos] = photos.kept;

	let saved: Awaited<ReturnType<StravaArchiveStore['saveRun']>>;
	try {
		saved = await store.saveRun({
			started_at: startedAt,
			distance_m: Math.max(0, Math.round(runDistanceM)),
			duration_s: durationS,
			elevation_m: row.elevationGainM !== null && row.elevationGainM > 0 ? Math.round(row.elevationGainM) : null,
			source: 'strava',
			activity_type: activityType,
			metadata,
			track: track ?? undefined,
			hrSeries: !track && hrSeries.length > 0 ? hrSeries : undefined,
			// The promoted fastest-window columns `refresh_personal_records_for_user`
			// reads. Without them an imported long run can never yield the 5K/10K PR
			// hiding inside its track.
			...(track ? { embedded_bests: computeEmbeddedBests(track, activityType, deviceDistance) } : {}),
			title: row.name || null,
			// Cross-source dedupe, as the mobile ZIP and Strava OAuth writers
			// store it. /audit/strava M3.
			external_id: `strava:${row.id}`,
			isPublic: false,
			followersOnly: false,
		});
	} catch (err) {
		// Another tab, or the connected account, added it since this import
		// read the list.
		if (isDuplicateKeyError(err)) {
			progress.skipped++;
			return null;
		}
		throw err;
	}
	if (saved === null) {
		progress.trashed++;
		return null;
	}
	if ('alreadyHere' in saved) {
		const id = saved.alreadyHere;
		const notRecorded = await store
			.setPendingPhotos(id, photos.kept, {
				[METADATA_KEYS.title]: row.name,
				[METADATA_KEYS.notes]: row.description,
			})
			.then(() => null, (err: unknown) => ({ err }));
		await fillGaps(store, archive, row, activityType, { id, hasTrack: false, pendingPhotos: photos.kept }, shoes, progress);
		if (notRecorded) throw notRecorded.err;
		progress.skipped++;
		progress.droppedPhotos += photos.dropped;
		return null;
	}
	progress.imported++;
	progress.droppedPhotos += photos.dropped;
	if (saved.heartRateDropped) progress.droppedHeartRate++;
	if (unreadable !== null) {
		archive.mapless.set(saved.id, recordImportFailure(progress.unreadableMaps, entry, unreadable));
	} else if (track && !saved.trackUploaded) {
		archive.mapless.set(saved.id, recordMapNotStored(progress, entry, saved.trackError));
	}

	const shoe = matchStravaShoe(row.gear, shoes);
	let hasGear = false;
	if (shoe !== null) {
		try {
			await store.setShoe(saved.id, shoe);
			hasGear = true;
		} catch (e) {
			console.warn('strava import: the shoe was not set', e);
		}
	}
	await uploadPhotos(store, archive, saved.id, photos.kept, entry, progress);
	return {
		id: saved.id,
		source: 'strava',
		started_at: startedAt,
		distance_m: Math.max(0, Math.round(runDistanceM)),
		duration_s: durationS,
		stravaId: row.id,
		hasTrack: saved.trackUploaded,
		hasAverageHeartRate: row.averageHeartRate !== null && !saved.heartRateDropped,
		hasReadings: storedReadings(track, saved),
		hasGear,
		pendingPhotos: [],
	};
}

/// A run already here, given what an earlier import, a rate-limited sync or a
/// Strava event could not bring.
async function fillGaps(
	store: StravaArchiveStore,
	archive: Archive,
	row: StravaExportRow,
	activityType: StravaFootActivity,
	existing: Omit<ExistingRun, 'source' | 'started_at' | 'distance_m' | 'duration_s' | 'stravaId'> &
		Partial<Pick<ExistingRun, 'source' | 'stravaId'>>,
	shoes: readonly ShoeLike[],
	progress: StravaZipProgress,
): Promise<void> {
	const entry = { name: row.name || row.id, startedAt: row.startedAt };
	let readings: HeartRateReading[] = [];
	const withdrawReport = () => {
		const reported = archive.mapless.get(existing.id);
		if (reported) withdrawImportFailure(reported);
		archive.mapless.delete(existing.id);
	};
	const giveMap = async (file: ActivityTrack): Promise<boolean> => {
		if (!file.track || row.startedAt === null) return false;
		const attached = await store.attachTrack(existing.id, {
			track: file.track,
			embedded_bests: computeEmbeddedBests(file.track, activityType, file.deviceDistance),
			recorded: { ...storedFigures(row, row.startedAt, file), elapsedS: row.elapsedS, source: 'strava' },
			...(file.firstTrack && { firstTrack: file.firstTrack }),
		});
		if (attached === 'unfit') {
			if (!archive.mapless.has(existing.id)) archive.mapless.set(existing.id, recordUnfitMap(progress, entry));
			return false;
		}
		if (attached === 'shared') {
			recordSharedMap(progress, entry);
			return false;
		}
		if (!attached) return false;
		countFilledMap(progress, attached);
		withdrawReport();
		return true;
	};
	const givesReadings = (file: ActivityTrack) => file.track?.some((p) => p.bpm != null) ?? false;
	const putBack = async (file: ActivityTrack): Promise<boolean> => {
		try {
			return (await giveMap(file)) && givesReadings(file);
		} catch (err) {
			archive.mapless.set(existing.id, recordMapNotStored(progress, entry, err));
			return false;
		}
	};
	if (!existing.hasTrack || existing.mapMayBeLost) {
		try {
			if (/\.fit(\.gz)?$/i.test(row.filename)) await loadFitParser();
			const file = await readTrack(archive, row).catch((err: unknown) => ({ ...NO_TRACK, unreadable: err as Error }));
			const { unreadable } = file;
			readings = heartRateReadings(file.track, file.hrSeries);
			if (unreadable !== null) {
				if (!archive.mapless.has(existing.id)) {
					archive.mapless.set(existing.id, recordImportFailure(progress.unreadableMaps, entry, unreadable));
				}
			} else if ((await giveMap(file)) && givesReadings(file)) {
				readings = [];
			}
		} catch (err) {
			withdrawReport();
			archive.mapless.set(existing.id, recordMapNotStored(progress, entry, err));
		}
	} else if (existing.source === 'strava' && existing.stravaId === row.id && !existing.linked) {
		// The run has a map, so nothing here is one that is missing.
		try {
			if (await hasSeveralTracks(archive, row)) {
				const file = await readTrack(archive, row);
				if (file.firstTrack) await giveMap(file);
			}
		} catch (err) {
			console.warn('strava import: whether a map is whole was not read', err);
		}
	}
	await fillHeartRate(store, archive, row, existing, readings, putBack, progress);
	const shoe = existing.hasGear ? null : matchStravaShoe(row.gear, shoes);
	if (shoe !== null) {
		try {
			if (await store.giveShoe(existing.id, shoe)) progress.filledShoes++;
		} catch (e) {
			console.warn('strava import: the shoe was not set', e);
		}
	}
	progress.filledPhotos += await uploadPhotos(
		store,
		archive,
		existing.id,
		existing.pendingPhotos,
		entry,
		progress,
	);
}

/// [readings] are the file's when it was opened for its map. A run that has a
/// map has its file opened only when the csv says there was heart rate.
async function fillHeartRate(
	store: StravaArchiveStore,
	archive: Archive,
	row: StravaExportRow,
	existing: Parameters<typeof fillGaps>[4],
	readings: HeartRateReading[],
	putBack: (file: ActivityTrack) => Promise<boolean>,
	progress: StravaZipProgress,
): Promise<void> {
	const held = {
		hasAverage: existing.hasAverageHeartRate,
		hasSeries: existing.hasHeartRateSeries,
		hasTrack: existing.hasTrack,
		sameSource: existing.source === 'strava',
		hasReadings: existing.hasReadings,
	};
	let series = readings;
	let read: ActivityTrack = NO_TRACK;
	try {
		if (existing.hasTrack && row.averageHeartRate !== null && mayLackReadings(held)) {
			if (/\.fit(\.gz)?$/i.test(row.filename)) await loadFitParser();
			read = await readTrack(archive, row).catch((err: unknown) => {
				console.warn('strava import: a file was not read for its heart rate', err);
				return NO_TRACK;
			});
			series = heartRateReadings(read.track, read.hrSeries);
		}
		const file: FileHeartRate = {
			avgBpm: row.averageHeartRate === null ? null : Math.round(row.averageHeartRate),
			maxBpm: row.maxHeartRate === null ? null : Math.round(row.maxHeartRate),
			series,
		};
		if (mayLackHeartRate(held, file) && (await store.giveHeartRate(existing.id, file, () => putBack(read)))) {
			progress.filledHeartRate++;
		}
	} catch (err) {
		console.warn('strava import: the heart rate was not added', err);
		progress.missingHeartRate++;
	}
}

/// The photos of a csv row this import can bring: in the archive, in a format
/// whose location data can be stripped, and within the limit.
function photoPaths({ zip, root }: Archive, row: StravaExportRow): { kept: string[]; dropped: number } {
	const all = parseStravaMediaPaths(row.media).filter((p) => zip.has(root + p));
	const kept = all.slice(0, MAX_PHOTOS_PER_ACTIVITY);
	return { kept, dropped: all.length - kept.length };
}

/// Upload what is still owed, record what is owed after it, and answer how many
/// were added. A photo this archive does not hold stays owed, since another
/// download may have it; one that can never be stored does not. Auxiliary: a
/// photo that fails never fails its run.
async function uploadPhotos(
	store: StravaArchiveStore,
	{ zip, root }: Archive,
	runId: string,
	owed: readonly string[],
	entry: { name: string; startedAt: string | null },
	progress: StravaZipProgress,
): Promise<number> {
	if (owed.length === 0) return 0;
	const left: string[] = [];
	let added = 0;
	let failed = false;
	let firstError: unknown = null;
	for (const p of owed) {
		try {
			const blob = await zip.blob(root + p);
			if (blob === null) {
				progress.lostPhotos++;
				left.push(p);
				continue;
			}
			const ext = (p.split('.').pop() ?? '').toLowerCase();
			const outcome = await store.addPhoto(
				runId,
				p,
				new File([blob], p.split('/').pop()!, { type: STRAVA_PHOTO_MIME[ext] }),
			);
			if (outcome === 'added') added++;
			else if (outcome === 'unusable') progress.lostPhotos++;
		} catch (err) {
			failed = true;
			firstError ??= err;
			left.push(p);
		}
	}
	if (left.length < owed.length) {
		await store
			.setPendingPhotos(runId, left)
			.catch(() => store.setPendingPhotos(runId, left))
			.catch((e: unknown) => console.warn('strava import: the photos still owed were not recorded', e));
	}
	if (failed) recordImportFailure(progress.missingPhotos, entry, firstError);
	return added;
}

// --- CSV parsing ---

/// Minimal CSV parser — handles quoted fields with embedded commas and
/// double-quote escapes (`""`). That's the shape Strava emits; we
/// don't try to support every RFC 4180 edge case.
export function parseCsv(text: string): string[][] {
	const out: string[][] = [];
	let row: string[] = [];
	let field = '';
	let inQuotes = false;
	for (let i = 0; i < text.length; i++) {
		const c = text[i];
		if (inQuotes) {
			if (c === '"') {
				if (text[i + 1] === '"') {
					field += '"';
					i++;
				} else {
					inQuotes = false;
				}
			} else {
				field += c;
			}
		} else {
			if (c === '"') {
				inQuotes = true;
			} else if (c === ',') {
				row.push(field);
				field = '';
			} else if (c === '\n') {
				row.push(field);
				out.push(row);
				row = [];
				field = '';
			} else if (c === '\r') {
				// swallow — handled on the \n
			} else {
				field += c;
			}
		}
	}
	if (field.length > 0 || row.length > 0) {
		row.push(field);
		out.push(row);
	}
	return out;
}
