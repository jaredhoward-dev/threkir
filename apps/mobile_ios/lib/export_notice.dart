import 'l10n/gen/app_localizations.dart';

/// The inbox line for an export notice that says which export it is about
/// (notifications.export_format, migration 20280803100000, decisions § 3618).
/// TS↔Dart parity pair with apps/web/src/lib/social/export_notice.ts.
///
/// Null when the row is another kind, carries no format (a row written before
/// the column) or carries one this build has no name for; the caller then
/// keeps its unnamed line.
String? exportNoticeLine(AppLocalizations l10n, String kind, String? format) {
  final name = exportName(l10n, format);
  if (name == null || name.isEmpty) return null;
  switch (kind) {
    case 'data_export_ready':
      return l10n.profileNotifExportNamedReady(name);
    case 'data_export_failed':
      return l10n.profileNotifExportNamedFailed(name);
    case 'data_export_expired':
      return l10n.profileNotifExportNamedExpired(name);
    default:
      return null;
  }
}

/// The Download my data screen's own label for a format a person can ask for.
String? exportName(AppLocalizations l10n, String? format) {
  switch (format) {
    case 'backup':
      return l10n.dataDownloadEverything;
    case 'csv':
      return l10n.dataDownloadList;
    case 'gpx':
      return l10n.exportNameGpxZip;
    default:
      return null;
  }
}
