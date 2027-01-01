import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';

import 'recording_shell.dart';

void main() {
  useRecordingShell();
  for (final (name, body) in topBandCases({
    const Size(320, 568): (shared: [1.0], alone: [1.0]),
    const Size(360, 640): (shared: [1.0, 1.3], alone: [1.0, 1.3]),
    const Size(375, 667): (shared: [1.0, 1.3], alone: [1.0, 1.3]),
    const Size(390, 844): (shared: [1.0, 1.3, 2.0], alone: [1.0, 1.3, 2.0]),
  })) {
    testWidgets(name, body);
  }
}
