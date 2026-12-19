import 'package:flutter_test/flutter_test.dart';

import '../lib/download_my_data.dart';

/// Twin of `apps/web/src/lib/backup/download_my_data.test.ts`.
void main() {
  test('a download is kept seven days from when it was built', () {
    expect(exportKeptUntil('2026-12-01T10:00:00Z'),
        DateTime.utc(2026, 12, 8, 10));
    for (final v in [null, '', 'soon']) {
      expect(exportKeptUntil(v), isNull, reason: '$v');
    }
  });

  test('a size reads in kilobytes, megabytes or gigabytes', () {
    expect(formatExportSize(512, 'en'), '0.5\u00A0kB');
    expect(formatExportSize(2340000, 'en'), '2.3\u00A0MB');
    expect(formatExportSize(1500000000, 'en'), '1.5\u00A0GB');
  });

  test('only a positive whole Content-Length is a size', () {
    expect(contentLength('1048576'), 1048576);
    for (final v in [null, '', '0', '-3', '1.5', 'abc']) {
      expect(contentLength(v), isNull, reason: '$v');
    }
  });

  test('Strava takes fifteen files an upload', () {
    expect(kStravaFilesPerUpload, 15);
  });
}
