/// Giving a run that has no map, or whose stored map is lost, the track an
/// import found for it. The phone's `ApiClient.attachImportedTrack` has the same
/// rule.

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
}

/// Room for a figure rounded elsewhere; a crop worth hiding moves it by more.
const FIGURES_TOLERANCE_M = 10;

/// Whether an archive's track may stand in for a lost map. Cropping an activity
/// on Strava rewrites the track and its figures and leaves no other mark
/// (decisions § 3412), and an archive downloaded before it holds the part the
/// runner took off. So a run from Strava must still have the start, time and
/// distance the archive states. A run from elsewhere cannot be cropped.
export function mapFitsRun(
	run: { source: string; started_at: string; duration_s: number | null; distances_m: (number | null)[] },
	from: RunFigures,
): boolean {
	if (run.source !== 'strava') return true;
	return (
		Math.abs(Date.parse(run.started_at) - Date.parse(from.startedAt)) < 1000 &&
		Math.abs((run.duration_s ?? 0) - from.durationS) <= 1 &&
		run.distances_m.some((m) => m !== null && Math.abs(m - from.distanceM) <= FIGURES_TOLERANCE_M)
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
	/// certain. Throws when it is not known.
	map(): Promise<'good' | 'gone' | 'corrupt'>;
	/// Whether the corrupt file is still the one that was read.
	unchanged(): Promise<boolean>;
	upload(replace: boolean): Promise<'stored' | 'taken'>;
	/// Whether the run still names the file.
	named(): Promise<boolean>;
	remove(): Promise<void>;
}

/// Put a track back where a run's map was lost. True when it is now the run's
/// map. A map that can be read is never replaced, nor one written meanwhile.
export async function repairTrack(store: TrackRepairStore): Promise<boolean> {
	const map = await store.map();
	if (map === 'good') return false;
	if (map === 'corrupt' && !(await store.unchanged())) return false;
	if ((await store.upload(map === 'corrupt')) === 'taken') return false;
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
