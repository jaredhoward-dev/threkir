import 'package:flutter_test/flutter_test.dart';

import 'recording_shell.dart';

void main() {
  useRecordingShell();
  for (final (name, body) in statsPanelCases(sidewaysPhones)) {
    testWidgets(name, body);
  }
}
