import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import '../lib/l10n/gen/app_localizations.dart';
import '../lib/plan_app_change_api.dart';
import '../lib/plan_draft_start.dart';
import '../lib/widgets/plan_app_changes.dart';

WholePlanDraftRow _draft({String verdict = 'confirm', String name = 'Half marathon base', List<PlanDraftReason>? reasons}) => WholePlanDraftRow(
      id: 'wp-1',
      appName: 'Claude',
      verdict: verdict,
      summary: planDraftSummary({'name': name, 'start_date': '2027-11-22'}, [
        {'week_index': 1, 'workouts': []},
        {'week_index': 2, 'workouts': []},
      ]),
      reasons: reasons ?? planDraftReasons([
        {'code': 'replaces_plan', 'level': 'confirm', 'plan_id': 'p0', 'name': 'Old plan'},
      ]),
    );

class _FakeApi implements PlanAppChangeApi {
  List<WholePlanDraftRow> rows;
  _FakeApi(this.rows);
  Object? startError;
  String outcome = 'started';
  final List<(String, bool)> started = [];
  final List<String> discarded = [];

  @override
  Future<List<PlanAppChangeRow>> changes(String planId) async => const [];
  @override
  Future<List<PlanAppDraftRow>> openDrafts(String planId, DateTime now) async => const [];
  @override
  Future<void> undo(String changeId) async {}
  @override
  Future<void> discardDraft(String draftId) async {}

  @override
  Future<List<WholePlanDraftRow>> wholePlanDrafts(DateTime now) async => rows;

  @override
  Future<PlanDraftStartResult?> startWholePlan(String draftId, {required bool confirmed}) async {
    final e = startError;
    if (e != null) throw e;
    started.add((draftId, confirmed));
    rows = [];
    return PlanDraftStartResult(outcome, outcome == 'started' ? 'plan-new' : null);
  }

  @override
  Future<void> discardWholePlan(String draftId) async {
    discarded.add(draftId);
    rows = [];
  }
}

Future<void> _pump(WidgetTester tester, _FakeApi api, {void Function(String?)? onStarted}) async {
  await tester.pumpWidget(MaterialApp(
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: Scaffold(
      body: SingleChildScrollView(
        child: WholePlanDraftsSection(api: api, onStarted: onStarted, now: () => DateTime.utc(2027, 11, 15)),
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
  group('plan_draft_start (web twin plan_draft_start.ts)', () {
    test('summary counts weeks and planned distance, falling back to the week target', () {
      final s = planDraftSummary({'name': 'Base', 'days_per_week': 4.4, 'start_date': 'soon'}, [
        {
          'workouts': [
            {'kind': 'easy', 'target_distance_m': 8000},
            {'kind': 'rest', 'target_distance_m': 5000},
          ],
        },
        {'workouts': [], 'target_volume_m': 20000},
        'x',
      ]);
      expect(s.weeks, 2);
      expect(s.totalM, 28000);
      expect(s.daysPerWeek, 4);
      expect(s.startDate, isNull);
    });

    test('reasons map to known codes, and anything else is other', () {
      final r = planDraftReasons([
        {'code': 'week_load_high', 'week': 3},
        {'code': 'hard_days_adjacent', 'dates': ['2027-11-17', '2027-11-18']},
        {'code': 'trims_plan', 'name': 'Old', 'ends_on': '2027-11-21'},
        {'code': 'race_moved', 'from': 'x', 'to': '2027-11-21'},
        {'code': 'mystery'},
      ]);
      expect([for (final x in r) x.code], [
        PlanDraftReasonCode.weekLoadElevated,
        PlanDraftReasonCode.hardDaysAdjacent,
        PlanDraftReasonCode.trimsPlan,
        PlanDraftReasonCode.other,
        PlanDraftReasonCode.other,
      ]);
      expect(r[2].endsOn, '2027-11-21');
    });

    test('a plan the draft would end is named even with no reason for it', () {
      final replaces = [
        {'plan_id': 'p0', 'name': 'Old plan', 'action': 'replace', 'ends_on': null},
        {'plan_id': 'p1', 'name': 'Old plan', 'action': 'trim', 'ends_on': '2027-11-21'},
        'x',
      ];
      final both = planDraftReasonsWithEnds(const [], replaces);
      expect([for (final r in both) (r.code, r.name, r.endsOn)], [
        (PlanDraftReasonCode.replacesPlan, 'Old plan', null),
        (PlanDraftReasonCode.trimsPlan, 'Old plan', '2027-11-21'),
      ]);
      final one = planDraftReasonsWithEnds([
        {'code': 'history_too_short'},
        {'code': 'replaces_plan', 'plan_id': 'p0', 'name': 'Old plan'},
      ], replaces);
      expect([for (final r in one) r.code], [
        PlanDraftReasonCode.historyTooShort,
        PlanDraftReasonCode.replacesPlan,
        PlanDraftReasonCode.trimsPlan,
      ]);
      expect(planDraftReasonsWithEnds([{'code': 'replaces_plan', 'name': 'Old plan'}], [replaces.first]), hasLength(1),
          reason: 'with no id on one side the name decides');
      expect(planDraftReasonsWithEnds(null, null), isEmpty);
    });

    test('refusals are read from PLND1 and its details only', () {
      expect(planDraftRefusal('PLND1', 'expired'), PlanDraftRefusal.expired);
      expect(planDraftRefusal('PLND1', 'not_found'), PlanDraftRefusal.gone);
      expect(planDraftRefusal('PLND1', 'needs_yes'), PlanDraftRefusal.needsYes);
      expect(planDraftRefusal('PLND1', 'other'), isNull);
      expect(planDraftRefusal('42501', 'expired'), isNull);
    });

    test('the start answer is read or refused', () {
      expect(parsePlanDraftStart({'outcome': 'started', 'plan_id': 'p'})!.planId, 'p');
      expect(parsePlanDraftStart({'outcome': 'sent_to_coach', 'plan_id': null})!.planId, isNull);
      expect(parsePlanDraftStart({'outcome': 'nope'}), isNull);
    });
  });

  testWidgets('a drafted plan starts only on Start plan, with its reasons as the yes', (tester) async {
    final api = _FakeApi([_draft()]);
    String? startedPlan;
    await _pump(tester, api, onStarted: (id) => startedPlan = id);

    expect(find.text('Half marathon base'), findsOneWidget);
    expect(find.textContaining('Made with Claude'), findsOneWidget);
    expect(find.textContaining('2 weeks'), findsOneWidget);
    expect(api.started, isEmpty);

    await tester.tap(find.byKey(const ValueKey('whole-plan-start-wp-1')));
    await tester.pumpAndSettle();
    expect(find.text('Start this plan?'), findsOneWidget);
    expect(find.textContaining('Old plan'), findsOneWidget);
    await _confirm(tester, 'Start plan');

    expect(api.started, [('wp-1', true)]);
    expect(startedPlan, 'plan-new');
    expect(find.text('Plan started.'), findsOneWidget);
    expect(find.byKey(const ValueKey('whole-plan-drafts')), findsNothing);
    await _settleBanner(tester);
  });

  testWidgets('a plan graded ok starts without claiming a yes it did not need', (tester) async {
    final api = _FakeApi([_draft(verdict: 'ok', reasons: const [])]);
    await _pump(tester, api);
    await tester.tap(find.byKey(const ValueKey('whole-plan-start-wp-1')));
    await _confirm(tester, 'Start plan');
    expect(api.started, [('wp-1', false)]);
    await _settleBanner(tester);
  });

  testWidgets('a draft graded ok that would end a plan names it and carries the yes', (tester) async {
    final api = _FakeApi([
      _draft(
        verdict: 'ok',
        reasons: planDraftReasonsWithEnds(const [], [
          {'plan_id': 'p0', 'name': 'Autumn base', 'action': 'trim', 'ends_on': '2027-11-21'},
        ]),
      ),
    ]);
    await _pump(tester, api);
    await tester.tap(find.byKey(const ValueKey('whole-plan-start-wp-1')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Your plan "Autumn base" ends on'), findsOneWidget);
    final start = find.descendant(of: find.byType(AlertDialog), matching: find.byType(FilledButton));
    expect(tester.widget<FilledButton>(start).style?.backgroundColor?.resolve({}),
        Theme.of(tester.element(start)).colorScheme.error,
        reason: 'ending a plan early deletes its later workouts');
    await _confirm(tester, 'Start plan');
    expect(api.started, [('wp-1', true)]);
    await _settleBanner(tester);
  });

  testWidgets('a plan that replaces a coach plan says it went to the coach', (tester) async {
    final api = _FakeApi([_draft()])..outcome = 'sent_to_coach';
    await _pump(tester, api);
    await tester.tap(find.byKey(const ValueKey('whole-plan-start-wp-1')));
    await _confirm(tester, 'Start plan');
    expect(find.textContaining('Sent to your coach'), findsOneWidget);
    await _settleBanner(tester);
  });

  testWidgets('a refused start says why and keeps the draft', (tester) async {
    final api = _FakeApi([_draft(name: '')])
      ..startError = const PostgrestException(message: 'expired', code: 'PLND1', details: 'expired');
    await _pump(tester, api);
    expect(find.text('Untitled plan'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('whole-plan-start-wp-1')));
    await _confirm(tester, 'Start plan');

    expect(find.text('This draft has expired. Ask for the plan again.'), findsOneWidget);
    expect(find.byKey(const ValueKey('whole-plan-draft-wp-1')), findsOneWidget);
    await _settleBanner(tester);
  });

  testWidgets('Discard asks first', (tester) async {
    final api = _FakeApi([_draft()]);
    await _pump(tester, api);
    await tester.tap(find.byKey(const ValueKey('whole-plan-discard-wp-1')));
    await tester.pumpAndSettle();
    expect(find.text('Discard this plan?'), findsOneWidget);
    await tester.tap(find.descendant(of: find.byType(AlertDialog), matching: find.text('Discard')));
    await tester.pump();
    await tester.pump();
    expect(api.discarded, ['wp-1']);
    await _settleBanner(tester);
  });
}
