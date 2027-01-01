import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';

import 'recording_shell.dart';

void main() {
  useRecordingShell();
  for (final (name, body) in topBandCases({
    const Size(640, 360): (shared: [1.0], alone: [1.0]),
    const Size(667, 375): (shared: [1.0], alone: [1.0]),
  })) {
    testWidgets(name, body);
  }
}
