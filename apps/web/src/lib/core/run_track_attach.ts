/// Giving a run that has no map, or whose stored map is lost, the track an
/// import found for it. The phone's `ApiClient.attachImportedTrack` has the same
/// rule.

import { haversineMetres } from '../geo/haversine';

/// The `runs` bucket's `file_size_limit`, in bytes. The phone's is
/// `StorageBuckets.runsBucketMaxBytes`.
export const RUNS_BUCKET_MAX_BYTES = 26214400;

/// A map the bucket will never take: the same points make the same bytes on
/// every try.
export class TrackTooLargeError extends Error {
	constructor() {
		super('the map is over the maximum allowed size');
	}
}

/// Send a gzipped track, and answer Storage's error or null. Throws
/// `TrackTooLargeError`, before sending anything when the size already says so.
export async function sendTrack<E>(
	gzipped: Uint8Array,
	send: () => Promise<{ error: E | null }>,
): Promise<E | null> {
	if (gzipped.byteLength > RUNS_BUCKET_MAX_BYTES) throw new TrackTooLargeError();
	const { error } = await send();
	if ((error as { statusCode?: unknown } | null)?.statusCode === '413') throw new TrackTooLargeError();
	return error;
}

export interface TrackAttachStore {
	row(): Promise<'gone' | 'mapped' | 'no_map'>;
	/// 'taken' when a file is already stored there and `replace` is false.
	/// Throws when the file did not land.
	upload(replace: boolean): Promise<'stored' | 'taken'>;
	/// When the stored file was last written, or null when there is none.
	storedAt(): Promise<Date | null>;
	/// Name the file on the run only while it has no map. False when it did not.
	link(): Promise<boolean>;
	remove(): Promise<void>;
}

/// Whether the file a run names as its map is gone from Storage, by the answer
/// [error] to its download. Storage says the same of a file the caller may not
/// see, so only a file in the owner's own folder counts, one the folder's list
/// does not have either, while the run still names it. Anything else is not
/// knowing. The phone's `ApiClient._mapIsGone` has the same rule.
export async function storedTrackIsGone(
	error: unknown,
	store: { own: boolean; listed(): Promise<boolean>; named(): Promise<boolean> },
): Promise<boolean> {
	const { statusCode, message } = (error ?? {}) as { statusCode?: unknown; message?: unknown };
	if (String(statusCode) !== '404' || !/object not found/i.test(String(message))) return false;
	return store.own && !(await store.listed()) && (await store.named());
}

/// The figures of the run a map is for.
export interface RunFigures {
	startedAt: string;
	distanceM: number;
	durationS: number;
	/// From start to finish with the stops, when the archive states it.
	elapsedS?: number | null;
}

/// The figures an import states for a track, and the service whose file it is.
export interface RecordedFigures extends RunFigures {
	source: 'strava' | 'garmin';
	/// Other distances the same file gives, as a TCX has the watch's and its line's.
	otherDistancesM?: number[];
}

/// Room for a figure rounded elsewhere; a crop worth hiding moves it by more.
const FIGURES_TOLERANCE_M = 10;

/// Room for a watch that writes its first or last point just outside the run.
const TIMES_TOLERANCE_MS = 5000;

/// The points of a track, as far as its extent needs them.
type MeasuredPoint = { lat: number; lng: number; ts?: string | null; distM?: number };

/// Whether [track], measured itself, holds nothing outside the run [figures]
/// describe. The figures stated beside a track do not say: an archive can hold
/// the file as it was recorded next to the figures of the cropped activity.
/// The phone's `trackWithinRun` has the same rule.
export function trackWithinRun(track: readonly MeasuredPoint[], figures: RunFigures): boolean {
	const start = Date.parse(figures.startedAt);
	let first = Infinity;
	let last = -Infinity;
	let metres = 0;
	track.forEach((p, i) => {
		const at = p.ts ? Date.parse(p.ts) : NaN;
		if (!Number.isNaN(at)) {
			first = Math.min(first, at);
			last = Math.max(last, at);
		}
		if (i > 0) metres += haversineMetres(track[i - 1].lat, track[i - 1].lng, p.lat, p.lng);
	});
	if (first < start - TIMES_TOLERANCE_MS) return false;
	const seconds = figures.elapsedS ?? figures.durationS;
	if (first !== Infinity && last <= start + seconds * 1000 + TIMES_TOLERANCE_MS) return true;
	// Stops the figures do not state, or no times: its length is what is left.
	if (first !== Infinity && figures.elapsedS != null) return false;
	return (track.at(-1)?.distM ?? metres) <= figures.distanceM + FIGURES_TOLERANCE_M;
}

/// A run as the account has it, with the distance it came with when that was
/// recomputed here.
interface StoredFigures {
	source: string;
	started_at: string;
	duration_s: number | null;
	distances_m: (number | null)[];
	/// The server brought it over the runner's Strava link, so a crop made there
	/// has rewritten its map.
	linked?: boolean;
	/// Its map is the track a later sync took from Strava, maybe cropped, under
	/// figures that did not follow (`metadata.strava_track`).
	stravaMap?: boolean;
}

/// Whether [run] still starts, lasts and measures what [from] states.
function hasFigures(run: StoredFigures, from: RecordedFigures): boolean {
	return (
		Math.abs(Date.parse(run.started_at) - Date.parse(from.startedAt)) < 1000 &&
		Math.abs((run.duration_s ?? 0) - from.durationS) <= 1 &&
		[from.distanceM, ...(from.otherDistancesM ?? [])].some((stated) =>
			run.distances_m.some((m) => m !== null && Math.abs(m - stated) <= FIGURES_TOLERANCE_M),
		)
	);
}

/// Whether [track] may be the map of a run that has none, or has lost it.
/// Cropping an activity on Strava rewrites the track and its figures and leaves
/// no other mark (decisions § 3412), and an archive downloaded before it holds
/// the part the runner took off. So for a run from Strava the figures the track
/// came with, when Strava states them, must still be the run's, and the track
/// itself must lie within them. Another service's figures were never this run's,
/// so its track has to lie within the run's own. A run from elsewhere cannot be
/// cropped.
export function mapFitsRun(run: StoredFigures, track: readonly MeasuredPoint[], from?: RecordedFigures): boolean {
	if (run.source !== 'strava') return true;
	if (from?.source === 'strava') return hasFigures(run, from) && trackWithinRun(track, from);
	return trackWithinRun(track, {
		startedAt: run.started_at,
		distanceM: Math.max(0, ...run.distances_m.filter((m) => m !== null)),
		durationS: run.duration_s ?? 0,
	});
}

/// Whether [track] may stand in for a map the run has lost. Besides fitting,
/// a run from the service the file is from must still have the file's figures:
/// one edited here since is not repaired. Nor is one whose lost map was
/// Strava's own: the file may hold what a crop took off.
export function mapMayBePutBack(run: StoredFigures, track: readonly MeasuredPoint[], from: RecordedFigures): boolean {
	return !run.stravaMap && mapFitsRun(run, track, from) && (run.source !== from.source || hasFigures(run, from));
}

/// Whether [track] may stand in for a map that can be read and is only the
/// first track of the same file. Not on a run from the Strava link: a crop that
/// stored its track and not its figures would look the same.
export function mapMayBeCompleted(run: StoredFigures, track: readonly MeasuredPoint[], from: RecordedFigures): boolean {
	return run.source === 'strava' && from.source === 'strava' && !run.linked && mapMayBePutBack(run, track, from);
}

/// Room for a position written out with fewer decimals, about a centimetre.
const SAME_DEGREES = 1e-7;

/// Whether the map [stored] is [part] and nothing else: every point, at its
/// place and its time. The phone's `isSameTrack` has the same rule.
export function isSameTrack(stored: readonly MeasuredPoint[], part: readonly MeasuredPoint[]): boolean {
	const time = (p: MeasuredPoint) => (p.ts ? Date.parse(p.ts) : NaN);
	return (
		part.length >= 2 &&
		stored.length === part.length &&
		part.every((p, i) => {
			const s = stored[i];
			return (
				Math.abs(s.lat - p.lat) <= SAME_DEGREES &&
				Math.abs(s.lng - p.lng) <= SAME_DEGREES &&
				Object.is(time(s), time(p))
			);
		})
	);
}

/// The fewest bytes a gzipped track can have: an empty gzip stream is 20.
export const SMALLEST_TRACK_BYTES = 21;

/// Whether bytes that were downloaded and give no track are the stored file as
/// it is, rather than a download cut short: the folder's list states the same
/// size.
export function storedTrackIsCorrupt(downloadedBytes: number, stored: { size: number | null } | null): boolean {
	return stored !== null && stored.size === downloadedBytes;
}

export interface TrackRepairStore {
	/// 'good' for a map that can be read, 'gone' and 'corrupt' only when that is
	/// certain, 'short' for one that is only the first track of the file the
	/// import has. Throws when it is not known.
	map(): Promise<'good' | 'gone' | 'corrupt' | 'short'>;
	/// Whether the corrupt or short file is still the one that was read.
	unchanged(): Promise<boolean>;
	upload(replace: boolean): Promise<'stored' | 'taken'>;
	/// Whether the run still names the file.
	named(): Promise<boolean>;
	remove(): Promise<void>;
}

/// Put a track back where a run's map was lost, or is short. True when it is now
/// the run's map. Any other map that can be read is never replaced, nor one
/// written meanwhile.
export async function repairTrack(store: TrackRepairStore): Promise<boolean> {
	const map = await store.map();
	if (map === 'good') return false;
	if (map !== 'gone' && !(await store.unchanged())) return false;
	if ((await store.upload(map !== 'gone')) === 'taken') return false;
	if (await store.named()) return true;
	await store.remove();
	return false;
}

/// How old a stored track that no row names must be to count as left by an
/// upload that was cut off, rather than one about to be linked.
const LEFT_OVER_MS = 15 * 60_000;

/// Every client stores a run's track at the same path, so the file goes up
/// without replacing one: a map attached meanwhile keeps its own. True when
/// this track is now the run's map, false when the run has one or is gone.
export async function attachTrackWhereNone(store: TrackAttachStore, now = Date.now()): Promise<boolean> {
	if ((await store.row()) !== 'no_map') return false;
	if ((await store.upload(false)) === 'taken') {
		if ((await store.row()) !== 'no_map') return false;
		const at = await store.storedAt();
		if (at !== null && !(now - at.getTime() > LEFT_OVER_MS)) {
			throw new Error('another upload of this map is under way');
		}
		await store.upload(true);
	}
	if (await store.link()) return true;
	if ((await store.row()) === 'gone') await store.remove();
	return false;
}
