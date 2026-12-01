import 'dart:convert';
import 'dart:io';

import 'package:integration_test/integration_test_driver.dart';

// Host-side entry for the App Preview script (app_preview_capture.dart). It
// writes the suite's scene marks to `$STORE_PREVIEW_DIR/marks.json`
// (`build/store_preview/` when unset): each scene's start, in seconds after
// the suite printed THREKIR_PREVIEW_READY. A run that fails writes nothing,
// so assets/store/gen-app-preview.sh never cuts footage the script did not
// finish.
Future<void> main() async {
  final dir = Directory(
      Platform.environment['STORE_PREVIEW_DIR'] ?? 'build/store_preview');
  await integrationDriver(
    responseDataCallback: (data) async {
      final marks = data?['preview_marks'];
      if (marks is! Map || marks.isEmpty) {
        throw StateError('the App Preview script reported no scene marks');
      }
      await dir.create(recursive: true);
      await File('${dir.path}/marks.json')
          .writeAsString('${const JsonEncoder.withIndent(' ').convert(marks)}\n');
      stdout.writeln('store preview: ${dir.path}/marks.json');
    },
  );
}
