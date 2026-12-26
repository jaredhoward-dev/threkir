import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../lib/l10n/gen/app_localizations.dart';
import '../lib/manual_duration_input.dart';
import '../lib/widgets/activity_waiver_dialog.dart';
import 'worst_case_layout.dart';

/// Questions that delete nothing, at the size that used to hide their text
/// (decisions § 3371). `delete_dialog_guard_test.dart` holds every other
/// dialog to the same shape.
void main() {
  for (final (name, ask, body) in <(
    String,
    Future<bool> Function(BuildContext),
    String Function(AppLocalizations),
  )>[
    (
      'the slow-duration question',
      confirmImplausiblySlowDuration,
      (l) => l.manualDurationSlowBody,
    ),
    ('the club waiver', confirmActivityWaiver, (l) => l.clubWaiverBody),
  ]) {
    worstCaseTestWidgets(name, (tester, locale) async {
      await tester.pumpWidget(worstCaseApp(
        locale: locale,
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => ask(context),
            child: const Text('open'),
          ),
        ),
      ));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await expectDialogReadable(tester, body(l10nFor(locale)));
    });
  }
}
