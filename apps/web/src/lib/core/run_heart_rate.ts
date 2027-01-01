/// Giving a run already on the account the heart rate of a file an import
/// matched to it, where the run has none of its own (decisions § 3448, § 3495).

export interface HeartRateReading {
	bpm: number;
	ts?: string;
}

/// The heart rate a file holds: the figures it states, and its readings.
export interface FileHeartRate {
	avgBpm: number | null;
	maxBpm: number | null;
	series: HeartRateReading[];
}

/// The readings of a file, from its track when that has any, as `saveRun`
/// chooses between the two.
export function heartRateReadings(
	track: ReadonlyArray<{ bpm?: number | null; ts?: string }> | null | undefined,
	hrSeries: readonly HeartRateReading[],
): HeartRateReading[] {
	const along: HeartRateReading[] = [];
	for (const { bpm, ts } of track ?? []) {
		if (bpm != null) along.push(ts === undefined ? { bpm } : { bpm, ts });
	}
	return along.length > 0 ? along : [...hrSeries];
}

/// What an import has read of a stored run. A field left out is not known.
export interface HeldHeartRate {
	hasAverage?: boolean;
	hasSeries?: boolean;
	hasTrack: boolean;
	/// It came from the provider being imported, which brings a map with the
	/// heart rate along it.
	sameSource: boolean;
	/// Whether it has readings, when this import stored them itself.
	hasReadings?: boolean;
}

/// Whether a run an import has just stored has readings, or undefined when that
/// cannot be told: `saveRun` does not say if a series apart from the track landed.
export function storedReadings(
	track: ReadonlyArray<{ bpm?: number | null }> | null | undefined,
	saved: { trackUploaded: boolean; heartRateDropped: boolean },
): boolean | undefined {
	if (!saved.trackUploaded || saved.heartRateDropped) return undefined;
	return track?.some((p) => p.bpm != null) ?? false;
}

/// Whether [held] may lack readings. A map from elsewhere has to be opened to
/// know, which `fillHeartRateWhereNone` does.
export function mayLackReadings(held: HeldHeartRate): boolean {
	if (held.hasReadings !== undefined) return !held.hasReadings;
	if (held.hasSeries) return false;
	return !held.hasTrack || !held.sameSource || !held.hasAverage;
}

export function mayLackHeartRate(held: HeldHeartRate, file: FileHeartRate): boolean {
	return (file.avgBpm !== null && !held.hasAverage) || (file.series.length > 0 && mayLackReadings(held));
}

export interface HeartRateStore {
	consented(): Promise<boolean>;
	/// The run as it is now, or null when it is gone.
	row(): Promise<{ hasAverage: boolean; hasSeries: boolean; hasTrack: boolean } | null>;
	/// False too when the map's file is gone or corrupt (`storedTrackIsGone`,
	/// `storedTrackIsCorrupt`). Throws when the map did not load: not knowing is
	/// not "no".
	trackHasHeartRate(): Promise<boolean>;
	/// False when the run has an average by now, or the account kept none.
	giveAverage(): Promise<boolean>;
	/// False when the run has a series by now, or the account kept none.
	giveSeries(): Promise<boolean>;
}

/// True when the run was given something. An average and the readings are each
/// given only where the run has none, and nothing is without health-data
/// consent. Throws when something could not be read or stored; choosing the
/// file again then tries what is left. The average is given last: a run that has
/// one is not looked at again, so the readings must have landed before it.
export async function fillHeartRateWhereNone(store: HeartRateStore, file: FileHeartRate): Promise<boolean> {
	if (file.avgBpm === null && file.series.length === 0) return false;
	if (!(await store.consented())) return false;
	const run = await store.row();
	if (run === null) return false;
	const series =
		file.series.length > 0 &&
		!run.hasSeries &&
		!(run.hasTrack && (await store.trackHasHeartRate())) &&
		(await store.giveSeries());
	const average = file.avgBpm !== null && !run.hasAverage && (await store.giveAverage());
	// A withdrawal part-way takes back what was given before it.
	return (series || average) && (await store.consented());
}
