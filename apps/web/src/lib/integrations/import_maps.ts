import { TrackTooLargeError } from '../core/run_track_attach';
import { newImportFailureLog, recordImportFailure, type ImportFailureLog, type RecordedImportFailure } from './import_failures';

/// What an import could not, and could, do about the maps of runs that are on
/// the account.
export interface MapReport {
	/// Choosing the same file again tries these again.
	missingMaps: ImportFailureLog;
	/// The map is larger than the account can hold. Choosing the file again
	/// changes nothing.
	tooLargeMaps: ImportFailureLog;
	/// The run has no map, and the file's was refused: it is not the one of a run
	/// with this start, time and distance (`mapFitsRun`).
	unfitMaps: ImportFailureLog;
	/// The run has a map that is only the first track of the file's, and other
	/// people can see the run, so it keeps that one (decisions § 3764).
	sharedMaps: ImportFailureLog;
	/// Runs that were already here without a map, and have one now.
	filledMaps: number;
	/// Those of `filledMaps` that people other than the runner can see.
	shownMaps: number;
}

export function newMapReport(): MapReport {
	return {
		missingMaps: newImportFailureLog(),
		tooLargeMaps: newImportFailureLog(),
		unfitMaps: newImportFailureLog(),
		sharedMaps: newImportFailureLog(),
		filledMaps: 0,
		shownMaps: 0,
	};
}

/// Count a map given to a run already here, by what `attachRunTrack` answered.
export function countFilledMap(report: MapReport, attached: true | 'shown'): void {
	report.filledMaps++;
	if (attached === 'shown') report.shownMaps++;
}

export function recordUnfitMap(
	report: MapReport,
	entry: { name: string; startedAt: string | null },
): RecordedImportFailure {
	return recordImportFailure(report.unfitMaps, entry, new Error('the track does not match the run'));
}

export function recordSharedMap(
	report: MapReport,
	entry: { name: string; startedAt: string | null },
): RecordedImportFailure {
	return recordImportFailure(report.sharedMaps, entry, new Error('others can see the run, so its short map was kept'));
}

export function recordMapNotStored(
	report: MapReport,
	entry: { name: string; startedAt: string | null },
	err: unknown,
): RecordedImportFailure {
	return recordImportFailure(err instanceof TrackTooLargeError ? report.tooLargeMaps : report.missingMaps, entry, err);
}
