import 'package:flutter_test/flutter_test.dart';

import '../lib/download_screen.dart';
import '../lib/export_job.dart';

const _url = 'https://files.example/a.zip';
const _ready =
    ExportJob(status: ExportJobStatus.ready, format: 'backup', url: _url);

/// Twin of `apps/web/src/lib/backup/download_screen.test.ts`, case for case.
void main() {
  test('nothing asked for yet is idle', () {
    expect(downloadScreen(null, false), const DownloadScreen.idle());
    expect(downloadScreen(ExportJob.none, false), const DownloadScreen.idle());
  });

  test('a queued or running job is getting ready', () {
    for (final status in [ExportJobStatus.queued, ExportJobStatus.running]) {
      expect(
        downloadScreen(ExportJob(status: status, format: 'backup'), false),
        const DownloadScreen.gettingReady(),
        reason: '$status',
      );
    }
  });

  test('a ready job with a link is ready, and says whether it is Everything',
      () {
    expect(downloadScreen(_ready, false),
        const DownloadScreen.ready(url: _url, everything: true));
    expect(
      downloadScreen(
          const ExportJob(status: ExportJobStatus.ready, url: _url), false),
      const DownloadScreen.ready(url: _url, everything: true),
    );
    expect(
      downloadScreen(
        const ExportJob(status: ExportJobStatus.ready, format: 'gpx', url: _url),
        false,
      ),
      const DownloadScreen.ready(url: _url, everything: false),
    );
  });

  test('a ready job without a link is a failure, never a dead button', () {
    expect(
      downloadScreen(
          const ExportJob(status: ExportJobStatus.ready, format: 'backup'),
          false),
      const DownloadScreen.failed(DownloadFailure.notMade),
    );
  });

  test('a failed job says why in one of three ways', () {
    expect(
      downloadScreen(const ExportJob(status: ExportJobStatus.failed), false),
      const DownloadScreen.failed(DownloadFailure.notMade),
    );
    expect(
      downloadScreen(
        const ExportJob(status: ExportJobStatus.failed, errorCode: 'too_large'),
        false,
      ),
      const DownloadScreen.failed(DownloadFailure.tooLarge),
    );
    expect(
      downloadScreen(const ExportJob(status: ExportJobStatus.stalled), false),
      const DownloadScreen.failed(DownloadFailure.stalled),
    );
    expect(
      downloadScreen(
        const ExportJob(
            status: ExportJobStatus.failed, errorCode: 'unknown_status'),
        false,
      ),
      const DownloadScreen.failed(DownloadFailure.notMade),
    );
  });

  test('a download that has gone is expired', () {
    expect(
      downloadScreen(
          const ExportJob(status: ExportJobStatus.expired, format: 'backup'),
          false),
      const DownloadScreen.expired(),
    );
  });

  test('a refused request is a failure that stays on the screen', () {
    for (final job in [
      null,
      ExportJob.none,
      const ExportJob(status: ExportJobStatus.expired),
      const ExportJob(status: ExportJobStatus.failed),
    ]) {
      expect(
        downloadScreen(job, true),
        const DownloadScreen.failed(DownloadFailure.notStarted),
        reason: '${job?.status}',
      );
    }
  });

  test('a refused request never hides a download that is building or ready',
      () {
    expect(
      downloadScreen(const ExportJob(status: ExportJobStatus.running), true)
          .kind,
      DownloadScreenKind.gettingReady,
    );
    expect(downloadScreen(_ready, true).kind, DownloadScreenKind.ready);
  });

  test('a refusal is shown on the screen unless a download is building or ready',
      () {
    expect(refusalShownOnScreen(null), isTrue);
    for (final status in [
      ExportJobStatus.none,
      ExportJobStatus.failed,
      ExportJobStatus.stalled,
      ExportJobStatus.expired,
    ]) {
      expect(
        refusalShownOnScreen(ExportJob(status: status, format: 'backup')),
        isTrue,
        reason: '$status',
      );
    }
    expect(
      refusalShownOnScreen(
          const ExportJob(status: ExportJobStatus.ready, format: 'backup')),
      isTrue,
      reason: 'ready without a link',
    );
    for (final status in [ExportJobStatus.queued, ExportJobStatus.running]) {
      expect(
        refusalShownOnScreen(ExportJob(status: status, format: 'backup')),
        isFalse,
        reason: '$status',
      );
    }
    expect(refusalShownOnScreen(_ready), isFalse, reason: 'ready');
  });

  test('each state has one filled button', () {
    expect(downloadPrimary(const DownloadScreen.idle()),
        DownloadPrimary.download);
    expect(downloadPrimary(const DownloadScreen.gettingReady()),
        DownloadPrimary.download);
    expect(downloadPrimary(const DownloadScreen.expired()),
        DownloadPrimary.download);
    expect(
      downloadPrimary(const DownloadScreen.ready(url: _url, everything: true)),
      DownloadPrimary.save,
    );
    expect(
      downloadPrimary(const DownloadScreen.failed(DownloadFailure.notMade)),
      DownloadPrimary.retry,
    );
  });

  test(
      'asking again repeats the refused request, else the last job, else Everything',
      () {
    expect(downloadAgainFormat(null, null), 'backup');
    const failedGpx = ExportJob(status: ExportJobStatus.failed, format: 'gpx');
    expect(downloadAgainFormat(failedGpx, null), 'gpx');
    expect(downloadAgainFormat(failedGpx, 'backup'), 'backup');
    expect(
      downloadAgainFormat(
          const ExportJob(status: ExportJobStatus.expired), null),
      'backup',
    );
  });
}
