import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';

import 'recording_shell.dart';

void main() {
  useRecordingShell();
  for (final (name, body) in heldShareCases(const [
    Size(320, 568),
    Size(360, 640),
    Size(390, 844),
    Size(568, 320),
    Size(640, 360),
  ])) {
    testWidgets(name, body);
  }
}
