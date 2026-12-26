import { restoredCopyId } from '../backup/copy_id';
import { isEntityId } from '../core/entity_id';

/// The namespace of the one element this app adds to a run's GPX or TCX:
/// `<threkir:run>` holding the run's id, among the track's or the activity's
/// extensions. Written by `toRunGpx` here, `runToGpx` and `runToTcx` on the
/// phone, `buildGpxDoc` in the export worker and `buildGpx` in the export Edge
/// Function (decisions § 3417). `exported_run_id.test.ts` holds the five to it.
export const RUN_ID_NAMESPACE = 'https://threkir.com/xmlschemas/run/1';

/// The id of the run this app wrote `doc` from, or null for any other file.
/// A file that names two is not one run's export.
export function exportedRunId(doc: Pick<Document, 'getElementsByTagNameNS'>): string | null {
	const named = doc.getElementsByTagNameNS(RUN_ID_NAMESPACE, 'run');
	const id = named.length === 1 ? named[0].textContent?.trim().toLowerCase() : undefined;
	return id !== undefined && isEntityId(id) ? id : null;
}

/// What the account has of the run a file names: the run (`skipped`), or a
/// deleted one it can still restore (`trashed`). A run brought here by another
/// account's backup, or by a CSV, has the copy's id (decisions § 3378).
export async function exportedRunHere(
	userId: string,
	exportedId: string,
	owned: { has(id: string): boolean },
	deleted: { has(id: string): boolean },
): Promise<'skipped' | 'trashed' | null> {
	const ids = [exportedId, await restoredCopyId(userId, exportedId)];
	if (ids.some((id) => owned.has(id))) return 'skipped';
	return ids.some((id) => deleted.has(id)) ? 'trashed' : null;
}
