/// What the "Download my data" screen says about a finished download
/// (issue #1638, decisions § 3083). Pure, so `tsx --test` can run it; the
/// phone's `download_my_data.dart` says the same.

/// Days an archive is kept after it was built: `ExportReapRetentionDays` in
/// the Go worker, which removes it then.
export const EXPORT_KEPT_DAYS = 7;

/// How many GPX files Strava takes in one upload.
export const STRAVA_FILES_PER_UPLOAD = 15;

/// When a download built at `finishedAt` goes, or null when that is unknown.
export function exportKeptUntil(finishedAt: string | null | undefined): Date | null {
	const t = typeof finishedAt === 'string' ? Date.parse(finishedAt) : NaN;
	return Number.isFinite(t) ? new Date(t + EXPORT_KEPT_DAYS * 86_400_000) : null;
}

/// A file's size in the reader's language: kilobytes under one megabyte,
/// megabytes under one gigabyte, gigabytes above, one decimal at most.
export function formatExportSize(bytes: number, locale: string | undefined): string {
	const [value, unit] =
		bytes >= 1e9 ? [bytes / 1e9, 'gigabyte'] : bytes >= 1e6 ? [bytes / 1e6, 'megabyte'] : [Math.max(bytes, 1) / 1e3, 'kilobyte'];
	return new Intl.NumberFormat(locale, { style: 'unit', unit, maximumFractionDigits: 1 }).format(value);
}

/// The `Content-Length` a signed URL answers a HEAD with, or null. Only for
/// the screen: a size it cannot read is left off.
export function contentLength(header: string | null): number | null {
	const n = header === null ? NaN : Number(header);
	return Number.isSafeInteger(n) && n > 0 ? n : null;
}
