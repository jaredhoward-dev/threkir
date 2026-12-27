import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../lib/l10n/gen/app_localizations.dart';
import '../lib/manual_duration_input.dart';
import '../lib/widgets/activity_waiver_dialog.dart';
import '../lib/widgets/option_dialog.dart';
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

  // Spanish `prefsDefaultRunVisibility` is the longest title a picker has.
  worstCaseTestWidgets('a picker with a long title and many options',
      (tester, locale) async {
    String? picked;
    await tester.pumpWidget(worstCaseApp(
      locale: locale,
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () async => picked = await showDialog<String>(
            context: context,
            builder: (ctx) => OptionDialog(
              title: l10nFor(locale).prefsDefaultRunVisibility,
              options: [
                for (var i = 0; i < 12; i++)
                  SimpleDialogOption(
                    onPressed: () => Navigator.pop(ctx, '$i'),
                    child: Text('option $i'),
                  ),
              ],
            ),
          ),
          child: const Text('open'),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    final title = find.text(l10nFor(locale).prefsDefaultRunVisibility);
    final dialog = tester.getRect(
        find.descendant(of: find.byType(Dialog), matching: find.byType(Material)).first);
    expect(tester.getRect(title).top, greaterThanOrEqualTo(dialog.top));

    final before = tester.getRect(title).top;
    await tester.drag(find.byType(OptionDialog), const Offset(0, -2000));
    await tester.pumpAndSettle();
    expect(tester.getRect(title).top, lessThan(before),
        reason: 'the title keeps its room and the options lose theirs');
    await tester.tap(find.text('option 11'));
    await tester.pumpAndSettle();
    expect(picked, '11');
  });
}
