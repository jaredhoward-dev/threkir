/// Giving a run that has no map the track an import found for it. The phone's
/// `ApiClient.attachImportedTrack` has the same rule.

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
