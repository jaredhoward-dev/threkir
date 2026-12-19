/// What the Download my data screen says about a finished download (issue
/// #1638, decisions § 3083). Twin of
/// `apps/web/src/lib/backup/download_my_data.ts`.
library;

import 'package:intl/intl.dart';

/// Days an archive is kept after it was built: `ExportReapRetentionDays` in
/// the Go worker, which removes it then.
const int kExportKeptDays = 7;

/// How many GPX files Strava takes in one upload.
const int kStravaFilesPerUpload = 15;

/// When a download built at [finishedAt] goes, or null when that is unknown.
DateTime? exportKeptUntil(String? finishedAt) {
  final t = finishedAt == null ? null : DateTime.tryParse(finishedAt);
  return t?.toUtc().add(const Duration(days: kExportKeptDays));
}

/// A file's size in the reader's language: kilobytes under one megabyte,
/// megabytes under one gigabyte, gigabytes above, one decimal at most.
String formatExportSize(int bytes, String locale) {
  final (value, unit) = bytes >= 1e9
      ? (bytes / 1e9, 'GB')
      : bytes >= 1e6
          ? (bytes / 1e6, 'MB')
          : ((bytes < 1 ? 1 : bytes) / 1e3, 'kB');
  final n = NumberFormat('0.#', locale).format(value);
  return '$n\u00A0$unit';
}

/// The `Content-Length` a signed URL answers a HEAD with, or null. Only for
/// the screen: a size it cannot read is left off.
int? contentLength(String? header) {
  final n = header == null ? null : int.tryParse(header.trim());
  return n != null && n > 0 ? n : null;
}
