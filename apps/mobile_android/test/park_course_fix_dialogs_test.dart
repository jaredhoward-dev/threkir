// "Ask for a review" of a park course time that is off the board (issue
// #1455, decisions § 2669): an appeal in flight keeps the dialog up, so the
// answer that lands after, a failure included, is seen where it was asked.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import '../lib/l10n/gen/app_localizations.dart';
import '../lib/l10n/gen/app_localizations_en.dart';
import '../lib/widgets/park_course_fix_dialogs.dart';

final _l10n = AppLocalizationsEn();

void main() {
  testWidgets(
    'an appeal in flight keeps the dialog up against the scrim and back, and '
    'shows the failure that lands after',
    (tester) async {
      final gate = Completer<void>();
      bool? result;
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () async => result = await showParkCourseAppealDialog(
                  context,
                  label: 'Lake Loop · 21:42',
                  submit: (_) => gate.future,
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('park-course-appeal-submit')));
      await tester.pump();

      await tester.tapAt(const Offset(4, 4));
      await tester.pumpAndSettle();
      expect(find.text(_l10n.runDetailParkCourseAppealTitle), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text(_l10n.runDetailParkCourseAppealTitle), findsOneWidget);
      expect(result, isNull);

      gate.completeError(PostgrestException(message: 'no', code: 'XX000'));
      await tester.pumpAndSettle();
      expect(
        find.text(_l10n.runDetailParkCourseAppealErrorFailed),
        findsOneWidget,
      );

      await tester.tapAt(const Offset(4, 4));
      await tester.pumpAndSettle();
      expect(find.text(_l10n.runDetailParkCourseAppealTitle), findsNothing);
      expect(result, isFalse);
    },
  );
}
