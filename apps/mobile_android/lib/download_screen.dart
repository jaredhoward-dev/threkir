/// Which of its five states the Download my data screen is in (issue #1638,
/// decisions § 3083), from the latest export job and whether the last request
/// was refused before a job existed. Twin of
/// `apps/web/src/lib/backup/download_screen.ts`.
library;

import 'export_job.dart';

enum DownloadScreenKind { idle, gettingReady, ready, failed, expired }

enum DownloadFailure { notStarted, tooLarge, stalled, notMade }

class DownloadScreen {
  final DownloadScreenKind kind;

  /// The signed link of a ready download; null in every other state.
  final String? url;

  /// Whether a ready download is Everything, not one of the other formats.
  final bool everything;

  /// Why a failed download failed; null in every other state.
  final DownloadFailure? why;

  const DownloadScreen.idle()
      : kind = DownloadScreenKind.idle,
        url = null,
        everything = false,
        why = null;
  const DownloadScreen.gettingReady()
      : kind = DownloadScreenKind.gettingReady,
        url = null,
        everything = false,
        why = null;
  const DownloadScreen.ready({required String this.url, required this.everything})
      : kind = DownloadScreenKind.ready,
        why = null;
  const DownloadScreen.failed(DownloadFailure this.why)
      : kind = DownloadScreenKind.failed,
        url = null,
        everything = false;
  const DownloadScreen.expired()
      : kind = DownloadScreenKind.expired,
        url = null,
        everything = false,
        why = null;

  @override
  bool operator ==(Object other) =>
      other is DownloadScreen &&
      other.kind == kind &&
      other.url == url &&
      other.everything == everything &&
      other.why == why;

  @override
  int get hashCode => Object.hash(kind, url, everything, why);

  @override
  String toString() => 'DownloadScreen($kind, $url, $everything, $why)';
}

/// A refused request never hides a download that is building or ready: the
/// one already there is still the runner's to save.
DownloadScreen downloadScreen(ExportJob? job, bool startRefused) {
  final status = job?.status ?? ExportJobStatus.none;
  if (isExportJobActive(status)) return const DownloadScreen.gettingReady();
  final url = job?.url;
  if (status == ExportJobStatus.ready && url != null && url.isNotEmpty) {
    return DownloadScreen.ready(
      url: url,
      everything: job?.format == null || job?.format == 'backup',
    );
  }
  if (startRefused) return const DownloadScreen.failed(DownloadFailure.notStarted);
  if (status == ExportJobStatus.none) return const DownloadScreen.idle();
  if (status == ExportJobStatus.expired) return const DownloadScreen.expired();
  if (job?.errorCode == 'too_large') {
    return const DownloadScreen.failed(DownloadFailure.tooLarge);
  }
  return DownloadScreen.failed(
    status == ExportJobStatus.stalled
        ? DownloadFailure.stalled
        : DownloadFailure.notMade,
  );
}

/// Whether a refused request shows on the screen itself. When it does, the
/// failed state is the one announcement; a banner is only for the refusal the
/// screen cannot show, beside a building or ready download.
bool refusalShownOnScreen(ExportJob? job) =>
    downloadScreen(job, true).kind == DownloadScreenKind.failed;

enum DownloadPrimary { download, save, retry }

/// The one filled button a state shows; every other button is outlined.
DownloadPrimary downloadPrimary(DownloadScreen screen) {
  if (screen.kind == DownloadScreenKind.ready) return DownloadPrimary.save;
  return screen.kind == DownloadScreenKind.failed
      ? DownloadPrimary.retry
      : DownloadPrimary.download;
}

/// What Try again and Make a new one ask for: the refused request, else the
/// last job's format, else Everything.
String downloadAgainFormat(ExportJob? job, String? refused) =>
    refused ?? job?.format ?? 'backup';
