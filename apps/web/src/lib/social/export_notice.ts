// The inbox line for an export notice that says which export it is about
// (notifications.export_format, migration 20280803100000, decisions § 3618).
// TS↔Dart parity pair with apps/mobile_android/lib/export_notice.dart.

import type { MessageKey } from '#lib/i18n/messages.ts';

type Translate = (key: MessageKey, params?: Record<string, string | number>) => string;

/** The Download my data screen's own label for each format a person can ask for. */
const EXPORT_NAME_KEYS = {
	backup: 'dataDownload.everything',
	csv: 'dataDownload.list',
	gpx: 'settingsAccount.cloudExport',
} as const satisfies Record<string, MessageKey>;

const EXPORT_NOTICE_KEYS = {
	data_export_ready: 'notificationsList.exportNamedReady',
	data_export_failed: 'notificationsList.exportNamedFailed',
	data_export_expired: 'notificationsList.exportNamedExpired',
} as const satisfies Record<string, MessageKey>;

/**
 * The named line, or null when the row is another kind, carries no format (a
 * row written before the column) or carries one this build has no name for.
 * Null means the caller keeps its unnamed line.
 */
export function exportNoticeLine(
	row: { kind: string; export_format?: string | null },
	m: Translate,
): string | null {
	const format = row.export_format;
	if (typeof format !== 'string') return null;
	if (!Object.hasOwn(EXPORT_NOTICE_KEYS, row.kind) || !Object.hasOwn(EXPORT_NAME_KEYS, format)) return null;
	const name = m(EXPORT_NAME_KEYS[format as keyof typeof EXPORT_NAME_KEYS]);
	if (!name) return null;
	return m(EXPORT_NOTICE_KEYS[row.kind as keyof typeof EXPORT_NOTICE_KEYS], { name });
}
