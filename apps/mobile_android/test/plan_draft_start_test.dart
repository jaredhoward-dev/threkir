import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException, SupabaseClient;

import '../lib/l10n/gen/app_localizations.dart';
import '../lib/plan_app_change_api.dart';
import '../lib/plan_draft_start.dart';
import '../lib/widgets/plan_app_changes.dart';

WholePlanDraftRow _draft({String verdict = 'confirm', String name = 'Half marathon base', List<PlanDraftReason>? reasons, String status = 'open'}) => WholePlanDraftRow(
      id: 'wp-1',
      status: status,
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
  final List<bool> withoutCoach = [];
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
  Future<PlanDraftStartResult?> startWholePlan(String draftId, {required bool confirmed, bool applyWithoutCoach = false}) async {
    final e = startError;
    if (e != null) throw e;
    started.add((draftId, confirmed));
    withoutCoach.add(applyWithoutCoach);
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

  test('the phone reads drafts sent to the coach as well as open ones, and starts '
      'one without the coach when asked', () async {
    final requests = <http.Request>[];
    final client = SupabaseClient('http://localhost', 'anon', httpClient: MockClient((req) async {
      requests.add(req);
      final body = req.url.path.contains('/rpc/')
          ? {'outcome': 'started', 'plan_id': 'p'}
          : [
              {'id': 'wp-1', 'client_name': 'Claude', 'plan': {'name': 'Base'}, 'weeks': [], 'verdict': 'confirm', 'reasons': [], 'status': 'sent_to_coach'},
              {'id': 'wp-2', 'client_name': 'Claude', 'plan': {'name': 'Base'}, 'weeks': [], 'verdict': 'ok', 'reasons': [], 'status': 'open'},
            ];
      return http.Response(jsonEncode(body), 200, headers: {'content-type': 'application/json'}, request: req);
    }));
    addTearDown(client.dispose);
    final api = SupabasePlanAppChangeApi(client);

    final drafts = await api.wholePlanDrafts(DateTime.utc(2027, 11, 15));
    expect(requests.single.url.queryParameters['status'], 'in.("open","sent_to_coach")');
    expect([for (final d in drafts) d.sentToCoach], [true, false]);

    await api.startWholePlan('wp-1', confirmed: true, applyWithoutCoach: true);
    expect(jsonDecode(requests.last.body),
        {'p_draft_id': 'wp-1', 'p_confirmed': true, 'p_apply_without_coach': true});
  });

  testWidgets('a plan sent to the coach says so and starts only as Start it myself', (tester) async {
    final api = _FakeApi([_draft(status: 'sent_to_coach')]);
    await _pump(tester, api);
    expect(find.textContaining('This was sent to your coach'), findsOneWidget);
    expect(find.text('Start plan'), findsNothing);

    await tester.tap(find.text('Start it myself'));
    await tester.pumpAndSettle();
    expect(find.text('Your coach won\'t get a message that you started it.'), findsOneWidget);
    expect(find.textContaining('Old plan'), findsOneWidget);
    await _confirm(tester, 'Start plan');
    expect(api.started, [('wp-1', true)]);
    expect(api.withoutCoach, [true]);
    await _settleBanner(tester);
  });

  testWidgets('a plan sent to the coach keeps its card and buttons on a 320 dp phone at 2x text', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 640);
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await _pump(tester, _FakeApi([_draft(status: 'sent_to_coach')]));
    expect(tester.takeException(), isNull);
    expect(tester.getRect(find.byKey(const ValueKey('whole-plan-start-wp-1'))).right, lessThanOrEqualTo(320));
  });

  testWidgets('an open draft says nothing about the coach and starts with the coach asked', (tester) async {
    final api = _FakeApi([_draft()]);
    await _pump(tester, api);
    expect(find.byKey(const ValueKey('whole-plan-sent-to-coach-wp-1')), findsNothing);
    expect(find.text('Start it myself'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('whole-plan-start-wp-1')));
    await tester.pumpAndSettle();
    expect(find.text('Your coach won\'t get a message that you started it.'), findsNothing);
    await _confirm(tester, 'Start plan');
    expect(api.withoutCoach, [false]);
    await _settleBanner(tester);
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

  testWidgets('a draft that trims a plan names it, colours Start as an error and carries the yes', (tester) async {
    final api = _FakeApi([
      _draft(
        reasons: planDraftReasons([
          {'code': 'trims_plan', 'level': 'confirm', 'plan_id': 'p0', 'name': 'Autumn base', 'ends_on': '2027-11-21'},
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
