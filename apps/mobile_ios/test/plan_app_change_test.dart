import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import '../lib/l10n/gen/app_localizations.dart';
import '../lib/plan_app_change.dart';
import '../lib/plan_app_change_api.dart';
import '../lib/plan_draft_start.dart';
import '../lib/widgets/plan_app_changes.dart';

Map<String, Object?> _w(String date, {String kind = 'easy', num? m = 8000, bool skipped = false}) => {
      'scheduled_date': date,
      'kind': kind,
      'target_distance_m': m,
      'target_duration_seconds': null,
      'skipped_at': skipped ? '2027-11-15T00:00:00Z' : null,
    };

final _moveLines = planAppChangeLines([
  {'id': 'w1', 'before': _w('2027-11-18'), 'after': _w('2027-11-17')},
]);

PlanAppChangeRow _change({String? app = 'Claude', DateTime? undoneAt}) =>
    PlanAppChangeRow(
      id: 'chg-1',
      appName: app,
      createdAt: DateTime.utc(2027, 11, 15, 9),
      undoneAt: undoneAt,
      lines: _moveLines,
    );

class _FakeApi implements PlanAppChangeApi {
  List<PlanAppChangeRow> changeRows = [];
  List<PlanAppDraftRow> draftRows = [];
  Object? undoError;
  Completer<void>? undoGate;
  int reads = 0;
  final List<String> undone = [];
  final List<String> discarded = [];

  @override
  Future<List<PlanAppChangeRow>> changes(String planId) async {
    reads++;
    return changeRows;
  }

  @override
  Future<List<PlanAppDraftRow>> openDrafts(String planId, DateTime now) async => draftRows;

  @override
  Future<void> undo(String changeId) async {
    final e = undoError;
    if (e != null) throw e;
    await undoGate?.future;
    undone.add(changeId);
    changeRows = [_change(undoneAt: DateTime.utc(2027, 11, 15, 10))];
  }

  @override
  Future<void> discardDraft(String draftId) async {
    discarded.add(draftId);
    draftRows = [];
  }

  @override
  Future<List<WholePlanDraftRow>> wholePlanDrafts(DateTime now) async => const [];

  @override
  Future<PlanDraftStartResult?> startWholePlan(String draftId, {required bool confirmed, bool applyWithoutCoach = false}) async => null;

  @override
  Future<void> discardWholePlan(String draftId) async {}
}

Future<void> _pump(WidgetTester tester, _FakeApi api, {VoidCallback? onChanged, Listenable? reloadOn}) async {
  await tester.pumpWidget(MaterialApp(
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: Scaffold(
      body: SingleChildScrollView(
        child: PlanAppChangesSection(
          api: api,
          planId: 'plan-1',
          reloadOn: reloadOn,
          onChanged: onChanged,
          now: () => DateTime.utc(2027, 11, 15, 10),
        ),
      ),
    ),
  ));
  await tester.pump();
  await tester.pump();
}

Future<void> _confirm(WidgetTester tester, String label) async {
  await tester.pumpAndSettle();
  await tester.tap(find.descendant(of: find.byType(AlertDialog), matching: find.text(label)));
  await tester.pump();
  await tester.pump();
  await tester.pump();
}

Future<void> _settleBanner(WidgetTester tester) => tester.pump(const Duration(seconds: 5));

void main() {
  group('planAppChangeLines (web twin plan_app_change.ts)', () {
    test('reads each kind of change', () {
      final r = planAppChangeLines([
        {'id': 'n', 'before': null, 'after': _w('2027-11-20')},
        {'id': 'a', 'before': _w('2027-11-17'), 'after': _w('2027-11-17', skipped: true)},
        {'id': 'b', 'before': _w('2027-11-17', skipped: true), 'after': _w('2027-11-17')},
        {'id': 'c', 'before': _w('2027-11-18'), 'after': _w('2027-11-19')},
        {'id': 'd', 'before': _w('2027-11-18'), 'after': _w('2027-11-18', kind: 'tempo')},
      ]);
      expect([for (final l in r.lines) l.kind], [
        PlanAppChangeKind.added,
        PlanAppChangeKind.skipped,
        PlanAppChangeKind.unskipped,
        PlanAppChangeKind.moved,
        PlanAppChangeKind.changed,
      ]);
      expect(r.unreadable, 0);
    });

    test('counts what it cannot read and never guesses', () {
      final r = planAppChangeLines([
        'x',
        {'id': 'a', 'before': _w('2027-11-17'), 'after': {'scheduled_date': 'soon'}},
        {'id': 'b', 'before': {'kind': 'easy'}, 'after': _w('2027-11-17')},
      ]);
      expect(r.lines, isEmpty);
      expect(r.unreadable, 3);
      expect(planAppChangeLines(null).lines, isEmpty);
    });

    test('a zero or negative size reads as none', () {
      final r = planAppChangeLines([
        {'id': 'n', 'before': null, 'after': _w('2027-11-20', m: 0)},
      ]);
      expect(r.lines.single.after.distanceM, isNull);
    });
  });

  group('a goal time change', () {
    final goal = {
      'distance_m': 10000,
      'recent_5k': false,
      'before': {'goal_time_seconds': 3000, 'vdot': 40},
      'after': {'goal_time_seconds': 2700, 'vdot': 45.4},
    };
    final repaced = [
      {'id': 'w1', 'before': _w('2027-11-18'), 'after': _w('2027-11-18')},
    ];

    test('is one entry with the paces that follow it, not a line a workout', () {
      final r = planAppChangeLines(repaced, goal);
      expect(r.lines, isEmpty);
      expect((r.goal!.beforeS, r.goal!.afterS, r.goal!.pacesFollow), (3000, 2700, true));
      expect(planAppChangeLines(<Object>[], goal).goal!.pacesFollow, isFalse);
      expect(planAppChangeLines(repaced, {...goal, 'recent_5k': true}).goal!.pacesFollow, isFalse);
      expect(planAppChangeLines(repaced).goal, isNull);
      expect(planAppChangeLines(repaced).lines, hasLength(1));
    });

    test('reads as its times, and says when there was none', () {
      final l10n = lookupAppLocalizations(const Locale('en'));
      expect(planAppChangeLineTexts(l10n, 'en', planAppChangeLines(repaced, goal)),
          ['Goal time: 50:00 → 45:00', 'The paces of coming workouts follow it.']);
      final first = {...goal, 'before': {'goal_time_seconds': null, 'vdot': null}};
      expect(planAppChangeLineTexts(l10n, 'en', planAppChangeLines(<Object>[], first)), ['Goal time: none → 45:00']);
    });

    test('an undo refused for the goal time is told from one for a workout', () {
      expect(undoRefusal("The plan's goal time was changed again since, so this change cannot be undone.")!.reason,
          UndoRefusalReason.goalChanged);
    });
  });

  test('a race is named', () async {
    await initializeDateFormatting('en');
    final l10n = lookupAppLocalizations(const Locale('en'));
    final lines = planAppChangeLines([
      {'id': 'w1', 'before': null, 'after': {..._w('2027-11-18', kind: 'race', m: 5000), 'race_name': ' Harbour 5K '}},
    ]);
    expect(planAppChangeLineTexts(l10n, 'en', lines).single, contains('· Harbour 5K · '));
  });

  test('a race whose goal time or priority alone changed says which, in every language', () async {
    final race = {
      ..._w('2027-11-18', kind: 'race', m: 5000),
      'race_name': 'Harbour 5K',
      'target_duration_seconds': 1500,
      'race_priority': 'B',
    };
    final lines = planAppChangeLines([
      {'id': 'w1', 'before': race, 'after': {...race, 'target_duration_seconds': 1440}},
      {'id': 'w1', 'before': race, 'after': {...race, 'race_priority': 'C'}},
    ]);
    await initializeDateFormatting();
    for (final locale in AppLocalizations.supportedLocales) {
      final texts = planAppChangeLineTexts(lookupAppLocalizations(locale), locale.toLanguageTag(), lines);
      expect(texts.first, allOf(contains('25:00'), contains('24:00')), reason: '$locale');
      expect(texts.last, allOf(matches(r'B →'), endsWith('C')), reason: '$locale');
    }
    final en = planAppChangeLineTexts(lookupAppLocalizations(const Locale('en')), 'en', lines);
    expect(en.first, endsWith('Goal 24:00 · Priority B'));
  });

  group('undoRefusal', () {
    test('maps each refusal the database gives', () {
      final done = undoRefusal('The workout on 2027-11-17 was done since, so this change cannot be undone.')!;
      expect(done.reason, UndoRefusalReason.done);
      expect(done.date, '2027-11-17');
      expect(undoRefusal('The workout on 2027-11-17 was changed again since, so x')!.reason, UndoRefusalReason.changed);
      expect(undoRefusal('A workout in this change was removed since, so it cannot be undone.')!.reason,
          UndoRefusalReason.removed);
      expect(undoRefusal('A day this change used is taken by another workout now')!.reason, UndoRefusalReason.dayTaken);
      expect(undoRefusal('had steps that Threkir no longer accepts')!.reason, UndoRefusalReason.steps);
      expect(undoRefusal('This change was already undone.')!.reason, UndoRefusalReason.alreadyUndone);
      expect(undoRefusal('No saved plan change of yours has that id.')!.reason, UndoRefusalReason.notFound);
      expect(undoRefusal('Failed host lookup'), isNull);
    });
  });

  test('appNameFor falls back to another change from the same app', () {
    expect(appNameFor('c1', ' Claude ', const {}), 'Claude');
    expect(appNameFor('c1', 'Cla\u200bude\u202e', const {}), 'Claude');
    expect(appNameFor('c1', null, const {'c1': 'Claude'}), 'Claude');
    expect(appNameFor('c2', '', const {'c1': 'Claude'}), isNull);
    expect(appNameFor(null, null, const {}), isNull);
  });

  testWidgets('nothing is drawn when no app changed the plan', (tester) async {
    await _pump(tester, _FakeApi());
    expect(find.byKey(const ValueKey('plan-app-changes')), findsNothing);
  });

  testWidgets('a saved change says which app made it; Undo asks, then puts it back', (tester) async {
    final api = _FakeApi()..changeRows = [_change()];
    var changed = 0;
    await _pump(tester, api, onChanged: () => changed++);

    expect(find.text('Made with Claude'), findsOneWidget);
    expect(find.textContaining('Moved: '), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('plan-app-change-undo-chg-1')));
    await tester.pumpAndSettle();
    expect(find.text('Undo the change made with Claude?'), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
    await tester.pumpAndSettle();
    expect(api.undone, isEmpty);

    await tester.tap(find.byKey(const ValueKey('plan-app-change-undo-chg-1')));
    await _confirm(tester, 'Undo');

    expect(api.undone, ['chg-1']);
    expect(changed, 1);
    expect(find.text('Change undone. Your plan is back as it was.'), findsOneWidget);
    expect(find.byKey(const ValueKey('plan-app-change-undone-chg-1')), findsOneWidget);
    expect(find.byKey(const ValueKey('plan-app-change-undo-chg-1')), findsNothing);
    await _settleBanner(tester);
  });

  testWidgets('a refresh while Undo asks, or while it is out, does not lose it', (tester) async {
    final server = ValueNotifier(0);
    addTearDown(server.dispose);
    final api = _FakeApi()
      ..changeRows = [_change()]
      ..undoGate = Completer<void>();
    await _pump(tester, api, reloadOn: server);
    expect(api.reads, 1);

    await tester.tap(find.byKey(const ValueKey('plan-app-change-undo-chg-1')));
    await tester.pumpAndSettle();
    server.value++;
    await tester.pump();
    expect(api.reads, 2);
    await _confirm(tester, 'Undo');
    server.value++;
    await tester.pump();
    api.undoGate!.complete();
    await tester.pump();
    await tester.pump();

    expect(api.undone, ['chg-1']);
    expect(find.text('Change undone. Your plan is back as it was.'), findsOneWidget);
    expect(find.byKey(const ValueKey('plan-app-change-undone-chg-1')), findsOneWidget);
    await _settleBanner(tester);
    await tester.pumpWidget(const SizedBox());
    final reads = api.reads;
    server.value++;
    expect(api.reads, reads, reason: 'a closed section stops listening');
  });

  testWidgets('a change from an app with no name still says where it came from', (tester) async {
    await _pump(tester, _FakeApi()..changeRows = [_change(app: null)]);
    expect(find.text('Made with a connected app'), findsOneWidget);
  });

  testWidgets('an Undo the plan has moved past says why', (tester) async {
    final api = _FakeApi()
      ..changeRows = [_change()]
      ..undoError = const PostgrestException(
          message: 'The workout on 2027-11-17 was done since, so this change cannot be undone.', code: 'MCPV1');
    var changed = 0;
    await _pump(tester, api, onChanged: () => changed++);

    await tester.tap(find.byKey(const ValueKey('plan-app-change-undo-chg-1')));
    await _confirm(tester, 'Undo');

    expect(find.textContaining('has been done since'), findsOneWidget);
    expect(changed, 0);
    await _settleBanner(tester);
  });

  testWidgets('a draft says nothing moved yet, and Discard asks first', (tester) async {
    final api = _FakeApi()
      ..draftRows = [
        PlanAppDraftRow(id: 'drf-1', appName: 'Claude', createdAt: DateTime.utc(2027, 11, 15, 8), lines: _moveLines),
      ];
    await _pump(tester, api);

    expect(find.text('Not saved yet: a change from Claude'), findsOneWidget);
    expect(find.textContaining('Nothing in your plan has moved'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('plan-app-draft-discard-drf-1')));
    await _confirm(tester, 'Discard');

    expect(api.discarded, ['drf-1']);
    expect(find.byKey(const ValueKey('plan-app-changes')), findsNothing);
    await _settleBanner(tester);
  });
}
