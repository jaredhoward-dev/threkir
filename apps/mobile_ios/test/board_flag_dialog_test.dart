// "Flag this time" on a park course board entry (issue #1455, decisions
// § 2634): who is offered the action, the note bound the button holds, and
// the copy each refusal of `flag_segment_effort` gets.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import '../lib/l10n/gen/app_localizations.dart';
import '../lib/l10n/gen/app_localizations_en.dart';
import '../lib/widgets/board_flag_dialog.dart';

final _l10n = AppLocalizationsEn();

Widget _host(
  Future<void> Function(String) submit, {
  void Function(bool)? onResult,
}) {
  return MaterialApp(
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: Builder(
      builder: (context) => Scaffold(
        body: TextButton(
          onPressed: () async {
            final sent = await showBoardFlagDialog(
              context,
              runnerName: 'Ada',
              timeLabel: '5:00',
              submit: submit,
            );
            onResult?.call(sent);
          },
          child: const Text('open'),
        ),
      ),
    ),
  );
}

FilledButton _submitButton(WidgetTester tester) =>
    tester.widget<FilledButton>(find.byKey(const Key('board-flag-submit')));

void main() {
  group('canFlagEntry', () {
    test('a signed-in runner may flag another runner', () {
      expect(canFlagEntry('a', 'b'), isTrue);
    });
    test('never your own time', () {
      expect(canFlagEntry('a', 'a'), isFalse);
    });
    test('signed out offers nothing', () {
      expect(canFlagEntry('a', null), isFalse);
      expect(canFlagEntry('a', ''), isFalse);
    });
  });

  group('flagNoteValid', () {
    test('trims edge whitespace, newlines included', () {
      expect(trimFlagNote('\n\t  GPS jumps  \n'), 'GPS jumps');
    });
    test('1 to 500 characters after trimming', () {
      expect(flagNoteValid('   '), isFalse);
      expect(flagNoteValid('x'), isTrue);
      expect(flagNoteValid('x' * kFlagNoteMax), isTrue);
      expect(flagNoteValid('x' * (kFlagNoteMax + 1)), isFalse);
    });
    test('counts code points, as Postgres length() does', () {
      expect(flagNoteValid('\u{1F3C3}' * kFlagNoteMax), isTrue);
      expect(flagNoteValid('\u{1F3C3}' * (kFlagNoteMax + 1)), isFalse);
    });
  });

  testWidgets(
    'the flag stays disabled until a note is written, then sends it trimmed',
    (tester) async {
      final sentNotes = <String>[];
      bool? result;
      await tester.pumpWidget(
        _host((note) async => sentNotes.add(note), onResult: (r) => result = r),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();

      expect(find.text(_l10n.boardFlagTitle), findsOneWidget);
      expect(find.text(_l10n.boardFlagReason), findsOneWidget);
      expect(_submitButton(tester).onPressed, isNull);

      await tester.enterText(
        find.byKey(const Key('board-flag-note')),
        '  Looks like a bike ride.  ',
      );
      await tester.pump();
      expect(_submitButton(tester).onPressed, isNotNull);

      await tester.tap(find.byKey(const Key('board-flag-submit')));
      await tester.pumpAndSettle();
      expect(sentNotes, ['Looks like a bike ride.']);
      expect(result, isTrue);
      expect(find.text(_l10n.boardFlagTitle), findsNothing);
    },
  );

  testWidgets('cancel sends nothing', (tester) async {
    final sentNotes = <String>[];
    bool? result;
    await tester.pumpWidget(
      _host((note) async => sentNotes.add(note), onResult: (r) => result = r),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.text(_l10n.reportCancel));
    await tester.pumpAndSettle();
    expect(sentNotes, isEmpty);
    expect(result, isFalse);
  });

  for (final (code, message) in [
    ('23505', _l10n.boardFlagErrorAlreadyFlagged),
    ('P0002', _l10n.boardFlagErrorGone),
    ('XX000', _l10n.boardFlagErrorFailed),
  ]) {
    testWidgets('a $code refusal keeps the dialog open with its copy', (
      tester,
    ) async {
      await tester.pumpWidget(
        _host((_) async => throw PostgrestException(message: 'no', code: code)),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('board-flag-note')),
        'Too fast.',
      );
      await tester.pump();
      await tester.tap(find.byKey(const Key('board-flag-submit')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('board-flag-error')), findsOneWidget);
      expect(find.text(message), findsOneWidget);
      expect(find.text(_l10n.boardFlagTitle), findsOneWidget);
    });
  }

  testWidgets(
    'a flag in flight keeps the dialog up against the scrim and back, and '
    'shows the failure that lands after',
    (tester) async {
      final gate = Completer<void>();
      bool? result;
      await tester.pumpWidget(
        _host((_) => gate.future, onResult: (r) => result = r),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('board-flag-note')),
        'Too fast.',
      );
      await tester.pump();
      await tester.tap(find.byKey(const Key('board-flag-submit')));
      await tester.pump();

      await tester.tapAt(const Offset(4, 4));
      await tester.pumpAndSettle();
      expect(find.text(_l10n.boardFlagTitle), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text(_l10n.boardFlagTitle), findsOneWidget);
      expect(result, isNull);

      gate.completeError(PostgrestException(message: 'no', code: 'XX000'));
      await tester.pumpAndSettle();
      expect(find.text(_l10n.boardFlagErrorFailed), findsOneWidget);

      // Once the answer is in, the scrim closes it as before.
      await tester.tapAt(const Offset(4, 4));
      await tester.pumpAndSettle();
      expect(find.text(_l10n.boardFlagTitle), findsNothing);
      expect(result, isFalse);
    },
  );
}
