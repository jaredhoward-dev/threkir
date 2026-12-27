/// Recognises a zip this app wrote, so an importer for another app's export
/// can refuse it. Every download here carries a `manifest.json` naming its
/// `format`, except the GPX-only download from before it had one, which is
/// known by its files; the Garmin importer would otherwise read the `.gpx`
/// files in one as Garmin runs, and the runner's own history would arrive a
/// second time.

import type { ZipArchive } from '../core/zip_archive';
import { GPX_DOWNLOAD_FORMAT, isManifestlessGpxDownload } from '../backup/backup_reader';
import { BACKUP_FORMAT } from '../backup/backup_writer';

/// Every `format` a manifest written by the web, the phones, the export
/// worker or the export Edge Function has carried. `own_download.test.ts`
/// reads those builders and fails when one writes a format missing here.
export const OWN_DOWNLOAD_FORMATS: readonly string[] = [BACKUP_FORMAT, GPX_DOWNLOAD_FORMAT];

/// The manifest sits at the root; one folder down covers a download that was
/// unpacked and zipped again, as `stravaArchiveRoot` allows for Strava's.
function manifestPaths(paths: readonly string[]): string[] {
	return paths.filter((p) => p === 'manifest.json' || /^[^/]+\/manifest\.json$/.test(p));
}

/// The `format` of the download `zip` is, or null when it is not one of ours.
/// A `manifest.json` that is not JSON, or names any other format, is someone
/// else's file and says nothing.
export async function ownDownloadFormat(
	zip: Pick<ZipArchive, 'paths' | 'text' | 'size' | 'head'>,
): Promise<string | null> {
	for (const path of manifestPaths(zip.paths)) {
		let manifest: unknown;
		try {
			manifest = JSON.parse((await zip.text(path)) ?? '');
		} catch (_e) {
			continue;
		}
		if (manifest === null || typeof manifest !== 'object') continue;
		const format = (manifest as { format?: unknown }).format;
		if (typeof format === 'string' && OWN_DOWNLOAD_FORMATS.includes(format)) return format;
	}
	return (await isManifestlessGpxDownload(zip)) ? GPX_DOWNLOAD_FORMAT : null;
}
