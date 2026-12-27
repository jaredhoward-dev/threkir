import { TrackTooLargeError } from '../core/run_track_attach';
import { newImportFailureLog, recordImportFailure, type ImportFailureLog } from './import_failures';

/// What an import could not, and could, do about the maps of runs that are on
/// the account.
export interface MapReport {
	/// Choosing the same file again tries these again.
	missingMaps: ImportFailureLog;
	/// The map is larger than the account can hold. Choosing the file again
	/// changes nothing.
	tooLargeMaps: ImportFailureLog;
	/// Runs that were already here without a map, and have one now.
	filledMaps: number;
}

export function newMapReport(): MapReport {
	return { missingMaps: newImportFailureLog(), tooLargeMaps: newImportFailureLog(), filledMaps: 0 };
}

export function recordMapNotStored(
	report: MapReport,
	entry: { name: string; startedAt: string | null },
	err: unknown,
): void {
	recordImportFailure(err instanceof TrackTooLargeError ? report.tooLargeMaps : report.missingMaps, entry, err);
}
