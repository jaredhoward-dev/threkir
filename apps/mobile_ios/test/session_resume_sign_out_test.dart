import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

// The unfinished-session record can carry a check-in score (health data), so
// it leaves with the account that wrote it: main.dart's signedOut branch
// clears it for the departing user, beside the other per-account wipes.
void main() {
  test('sign-out clears the departing user\'s unfinished-session record', () {
    final source = File('lib/main.dart').readAsStringSync();
    final start = source.indexOf('event.event == AuthChangeEvent.signedOut');
    expect(start, greaterThan(0));
    final branch = source.substring(start, source.indexOf('} else', start + 1));
    expect(
      branch,
      contains('const SessionResumeStore().clear(departingUserId)'),
    );
  });
}
