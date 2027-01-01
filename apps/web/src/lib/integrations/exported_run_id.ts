import { restoredCopyId } from '../backup/copy_id';
import { isEntityId } from '../core/entity_id';
import type { AlreadyHere } from '../core/imported_run_save';
import type { DeletedRun } from '../settings/recently_deleted';
import { isDeletedRun, type ImportedFileRun } from './garmin_dedupe';

/// The namespace of the one element this app adds to a run's GPX or TCX:
/// `<threkir:run>` holding the run's id, among the track's or the activity's
/// extensions. Written by `toRunGpx` here, `runToGpx` and `runToTcx` on the
/// phone, `buildGpxDoc` in the export worker and `buildGpx` in the export Edge
/// Function (decisions § 3417). `exported_run_id.test.ts` holds the five to it.
export const RUN_ID_NAMESPACE = 'https://threkir.com/xmlschemas/run/1';

/// The id of the run this app wrote `doc` from, or null for any other file.
/// Something that names two is not one run's export. Takes one activity's
/// element too, for a file that holds several.
export function exportedRunId(doc: Pick<Document, 'getElementsByTagNameNS'>): string | null {
	const named = doc.getElementsByTagNameNS(RUN_ID_NAMESPACE, 'run');
	return asRunId(named.length === 1 ? named[0].textContent : null);
}

/// The developer field the phone's FIT export names its run in
/// (`run_share_card.dart`, decisions § 3432).
export const FIT_RUN_ID_FIELD = 'threkir_run_id';

export function asRunId(value: unknown): string | null {
	const id = typeof value === 'string' ? value.trim().toLowerCase() : '';
	return isEntityId(id) ? id : null;
}

/// What the account has of the run a file names: the run, or a deleted one it
/// can still restore (`trashed`). A run brought here by another
/// account's backup, or by a CSV, has the copy's id (decisions § 3378).
async function exportedRunHere(
	userId: string,
	exportedId: string,
	owned: { has(id: string): boolean },
	deleted: { has(id: string): boolean },
): Promise<AlreadyHere | 'trashed' | null> {
	const ids = [exportedId, await restoredCopyId(userId, exportedId)];
	const held = ids.find((id) => owned.has(id));
	if (held !== undefined) return { alreadyHere: held };
	return ids.some((id) => deleted.has(id)) ? 'trashed' : null;
}

/// What the account has of a run an import is about to add: the run itself, or
/// one in Recently deleted. A file this app wrote names it; any other is known
/// by its start, distance and duration.
export async function knownRun(
	userId: string,
	file: ImportedFileRun & { exportedRunId: string | null },
	owned: { has(id: string): boolean },
	deleted: ReadonlyMap<string, DeletedRun>,
): Promise<AlreadyHere | 'trashed' | null> {
	const here = file.exportedRunId === null ? null : await exportedRunHere(userId, file.exportedRunId, owned, deleted);
	return here ?? (isDeletedRun(file, deleted.values()) ? 'trashed' : null);
}
