// ignore_for_file: avoid_relative_lib_imports
// The suggested-plan-change card on mobile (issue #1215 Phase 2, decisions
// § 2382): the coach approves the ticked lines or declines with a note; the
// athlete withdraws (after confirming) or applies it themselves. Mirrors the
// web Playwright spec plans/plan-change-request.spec.ts.
import 'dart:async';

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import '../lib/backend_timeout.dart' show kBackendLoadTimeout;
import '../lib/l10n/gen/app_localizations.dart';
import '../lib/widgets/plan_change_requests.dart';
import 'pump_until.dart';
import 'worst_case_layout.dart';

const _coach = 'coach-1';
const _athlete = 'athlete-1';

PlanChangeRequestRow _request({
  String status = 'pending',
  String? note,
  bool edited = false,
}) =>
    PlanChangeRequestRow(
      id: 'req-1',
      planId: 'plan-1',
      athleteId: _athlete,
      coachId: _coach,
      status: status,
      includeFollowing: false,
      workouts: const [
        {'id': 'w-easy', 'scheduled_date': '2027-11-17'},
        {'id': 'w-tempo', 'target_distance_m': 7000},
      ],
      weeks: const [],
      editedByCoach: edited,
      coachNote: note,
      createdAt: DateTime.utc(2027, 11, 15),
      decidedAt: status == 'pending' ? null : DateTime.utc(2027, 11, 15, 9),
    );

const _goalRace = {
  'operation': {'op': 'set_goal_time', 'goal_time_s': 2700},
  'changes': <Object?>[],
  'goal': {
    'distance_m': 10000,
    'recent_5k': false,
    'before': {'goal_time_seconds': 3000},
    'after': {'goal_time_seconds': 2700},
  },
  'fingerprint': 'x',
};

PlanChangeRequestRow _raceRequest(Object race) => PlanChangeRequestRow(
      id: 'req-1',
      planId: 'plan-1',
      athleteId: _athlete,
      coachId: _coach,
      status: 'pending',
      includeFollowing: false,
      workouts: const <Object?>[],
      weeks: const <Object?>[],
      editedByCoach: false,
      createdAt: DateTime.utc(2027, 11, 15),
      race: race,
    );

class _FakeApi extends ApiClient {
  _FakeApi(this.viewer, this.requests);

  final String viewer;
  List<PlanChangeRequestRow> requests;
  Object? loadError;
  Object? decideError;
  Object? warningsError;
  Object? warnings = const {'checked': true, 'reasons': <Object?>[]};
  Completer<void>? warningsWait;
  final List<Future<List<PlanChangeRequestRow>>> loadAnswers = [];
  final List<String> checked = [];
  final List<String> checkedOn = [];
  int loads = 0;
  final List<Map<String, Object?>> decisions = [];
  final List<String> withdrawn = [];
  final List<String> appliedMyself = [];

  @override
  String? get userId => viewer;

  @override
  Future<List<PlanChangeRequestRow>> fetchPlanChangeRequests({
    String? planId,
    String? partnerId,
  }) async {
    loads++;
    final e = loadError;
    if (e != null) throw e;
    if (loadAnswers.isNotEmpty) return loadAnswers.removeAt(0);
    return requests;
  }

  @override
  Future<({List<Map<String, dynamic>> workouts, List<Map<String, dynamic>> weeks})>
      fetchPlanChangeTargets(List<String> workoutIds, List<String> weekIds) async => (
            workouts: [
              {
                'id': 'w-easy',
                'scheduled_date': '2027-11-16',
                'kind': 'easy',
                'target_distance_m': 8000,
                'target_duration_seconds': null,
                'skipped_at': null,
              },
              {
                'id': 'w-tempo',
                'scheduled_date': '2027-11-18',
                'kind': 'tempo',
                'target_distance_m': 8000,
                'target_duration_seconds': null,
                'skipped_at': null,
              },
            ],
            weeks: const <Map<String, dynamic>>[],
          );

  @override
  Future<Object?> fetchPlanChangeWarnings(String requestId, String todayIso) async {
    checked.add(requestId);
    checkedOn.add(todayIso);
    final wait = warningsWait;
    if (wait != null) await wait.future;
    final e = warningsError;
    if (e != null) throw e;
    return warnings;
  }

  @override
  Future<void> decidePlanChange({
    required String requestId,
    required bool approve,
    required String todayIso,
    List<String>? workoutIds,
    List<String>? weekIds,
    String? note,
    bool race = false,
  }) async {
    final e = decideError;
    if (e != null) throw e;
    decisions.add({
      'id': requestId,
      'approve': approve,
      'today': todayIso,
      'workouts': workoutIds,
      'weeks': weekIds,
      'note': note,
      if (race) 'race': true,
    });
    requests = [_request(status: approve ? 'approved' : 'declined', note: note)];
  }

  @override
  Future<void> withdrawPlanChange(String requestId) async {
    withdrawn.add(requestId);
    requests = [_request(status: 'withdrawn')];
  }

  @override
  Future<void> applyPlanChangeMyself(String requestId, String todayIso) async {
    appliedMyself.add('$requestId@$todayIso');
    requests = [_request(status: 'overridden')];
  }
}

Future<void> _pump(WidgetTester tester, _FakeApi api) async {
  await tester.pumpWidget(MaterialApp(
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: Scaffold(
      body: SingleChildScrollView(
        child: PlanChangeRequestsSection(
          api: api,
          partnerId: api.viewer == _coach ? _athlete : _coach,
          now: () => DateTime(2027, 11, 15, 10),
        ),
      ),
    ),
  ));
  await pumpUntil(tester, () => find.byKey(const Key('plan-change-request')).evaluate().isNotEmpty ||
      find.byKey(const Key('plan-change-load-failed')).evaluate().isNotEmpty, describe: 'the card to settle');
}

Future<void> _settleBanner(WidgetTester tester) async {
  await tester.pump(const Duration(seconds: 5));
}

void main() {
  testWidgets('the coach approves only the lines left ticked', (tester) async {
    final api = _FakeApi(_coach, [_request()]);
    await _pump(tester, api);

    expect(find.text('Your athlete is waiting for your answer'), findsOneWidget);
    await tester.tap(find.byKey(const Key('plan-change-line-w-tempo')));
    await tester.pump();
    expect(find.text('Approve selected'), findsOneWidget);
    await tester.tap(find.byKey(const Key('plan-change-approve')));
    await pumpUntil(tester, () => find.text('Approved by the coach and applied').evaluate().isNotEmpty, describe: 'the card to settle');

    expect(api.decisions, [
      {
        'id': 'req-1',
        'approve': true,
        'today': '2027-11-15',
        'workouts': ['w-easy'],
        'weeks': <String>[],
        'note': '',
      },
    ]);
    expect(find.byKey(const Key('plan-change-approve')), findsNothing);
    await _settleBanner(tester);
  });

  testWidgets('the coach declines with a note, and the decided card shows it', (tester) async {
    final api = _FakeApi(_coach, [_request()]);
    await _pump(tester, api);

    await tester.enterText(find.byKey(const Key('plan-change-note-input')), 'Keep the tempo.');
    await tester.tap(find.byKey(const Key('plan-change-decline')));
    await pumpUntil(tester, () => find.text('Declined by the coach').evaluate().isNotEmpty, describe: 'the card to settle');

    expect(api.decisions.single['approve'], false);
    expect(api.decisions.single['note'], 'Keep the tempo.');
    expect(api.decisions.single['workouts'], isNull);
    expect(find.text("Coach's note: Keep the tempo."), findsOneWidget);
    await _settleBanner(tester);
  });

  testWidgets('unticking every line leaves nothing to approve', (tester) async {
    final api = _FakeApi(_coach, [_request()]);
    await _pump(tester, api);

    await tester.tap(find.byKey(const Key('plan-change-line-w-easy')));
    await tester.tap(find.byKey(const Key('plan-change-line-w-tempo')));
    await tester.pump();
    final approve = tester.widget<FilledButton>(find.byKey(const Key('plan-change-approve')));
    expect(approve.onPressed, isNull);
  });

  testWidgets('the athlete withdraws only after confirming', (tester) async {
    final api = _FakeApi(_athlete, [_request()]);
    await _pump(tester, api);

    expect(find.text('Waiting for your coach to answer'), findsOneWidget);
    expect(find.byKey(const Key('plan-change-line-w-easy')), findsNothing);
    await tester.tap(find.byKey(const Key('plan-change-withdraw')));
    await tester.pump();
    final dialog = find.byType(AlertDialog);
    expect(dialog, findsOneWidget);
    await tester.tap(find.descendant(of: dialog, matching: find.text('Keep it')));
    await tester.pump();
    expect(api.withdrawn, isEmpty);

    await tester.tap(find.byKey(const Key('plan-change-withdraw')));
    await tester.pump();
    await tester.tap(find.descendant(
      of: find.byType(AlertDialog),
      matching: find.text('Withdraw'),
    ));
    await pumpUntil(tester, () => find.text('Withdrawn by the athlete').evaluate().isNotEmpty, describe: 'the card to settle');
    expect(api.withdrawn, ['req-1']);
    await _settleBanner(tester);
  });

  testWidgets('the athlete applies it themselves', (tester) async {
    final api = _FakeApi(_athlete, [_request()]);
    await _pump(tester, api);

    await tester.tap(find.byKey(const Key('plan-change-apply-myself')));
    await pumpUntil(tester, () => find.text('Applied by the athlete without the coach').evaluate().isNotEmpty, describe: 'the card to settle');
    expect(api.appliedMyself, ['req-1@2027-11-15']);
    await _settleBanner(tester);
  });

  testWidgets('a goal time change is said in words, and approved as one', (tester) async {
    final api = _FakeApi(_coach, [_raceRequest(_goalRace)]);
    await _pump(tester, api);

    expect(find.textContaining('45:00'), findsOneWidget);
    expect(find.byType(Checkbox), findsNothing);
    await tester.tap(find.byKey(const Key('plan-change-approve')));
    await pumpUntil(tester, () => api.decisions.isNotEmpty, describe: 'the approval');
    expect(api.decisions.single['approve'], true);
    expect(api.decisions.single['race'], true);
    expect(api.decisions.single['workouts'], isNull);
    await _settleBanner(tester);
  });

  testWidgets('a race change this version cannot read is said, and not to be approved', (tester) async {
    final api = _FakeApi(_coach, [_raceRequest(const {'operation': <String, dynamic>{}})]);
    await _pump(tester, api);

    expect(find.text('Some of these changes can no longer be shown.'), findsOneWidget);
    expect(tester.widget<FilledButton>(find.byKey(const Key('plan-change-approve'))).onPressed, isNull);
    expect(tester.widget<OutlinedButton>(find.byKey(const Key('plan-change-decline'))).onPressed, isNotNull);
  });

  testWidgets('a plan that changed since says why the approval was refused', (tester) async {
    final api = _FakeApi(_coach, [_raceRequest(_goalRace)])
      ..decideError = const PostgrestException(message: 'changed', code: '55000');
    await _pump(tester, api);

    await tester.tap(find.byKey(const Key('plan-change-approve')));
    await pumpUntil(tester, () => find.textContaining('The plan has changed since this was sent').evaluate().isNotEmpty, describe: 'the reason');
    expect(api.decisions, isEmpty);
    await _settleBanner(tester);
  });

  const heavy = {
    'checked': true,
    'reasons': [
      {'code': 'race_week_load', 'week_start': '2027-11-15'},
      {'code': 'hard_days_adjacent', 'dates': ['2027-11-17', '2027-11-18']},
    ],
  };

  for (final (what, request) in [
    ('a goal time', _raceRequest(_goalRace)),
    ('ordinary workouts', _request()),
  ]) {
    testWidgets('the coach reads the load warnings on $what, and can still approve', (tester) async {
      final api = _FakeApi(_coach, [request])..warnings = heavy;
      await _pump(tester, api);

      expect(find.text('Warnings if you approve all of this:'), findsOneWidget);
      expect(find.textContaining('With this race, the week from Mon'), findsOneWidget);
      expect(find.textContaining('Two hard sessions would land on back-to-back days (Wed'), findsOneWidget);
      expect(find.byKey(const Key('plan-change-unchecked')), findsNothing);
      await tester.tap(find.byKey(const Key('plan-change-approve')));
      await pumpUntil(tester, () => api.decisions.isNotEmpty, describe: 'the approval');
      expect(api.decisions.single['approve'], true);
      await _settleBanner(tester);
    });
  }

  testWidgets('a check with nothing to say adds nothing', (tester) async {
    await _pump(tester, _FakeApi(_coach, [_request()]));

    expect(find.byKey(const Key('plan-change-warnings')), findsNothing);
    expect(find.byKey(const Key('plan-change-unchecked')), findsNothing);
  });

  testWidgets('a check that cannot be made is said, and does not block approving', (tester) async {
    final api = _FakeApi(_coach, [_request()])..warningsError = Exception('offline');
    await _pump(tester, api);

    expect(find.textContaining("Couldn't check the training load"), findsOneWidget);
    expect(
        find.ancestor(
            of: find.byKey(const Key('plan-change-unchecked')),
            matching: find.byWidgetPredicate((w) => w is Semantics && w.properties.liveRegion == true)),
        findsOneWidget);
    expect(tester.widget<FilledButton>(find.byKey(const Key('plan-change-approve'))).onPressed, isNotNull);

    api
      ..warningsError = null
      ..warnings = heavy;
    await tester.tap(find.text('Try again'));
    await pumpUntil(tester, () => find.byKey(const Key('plan-change-warnings')).evaluate().isNotEmpty, describe: 'the warnings');
    expect(find.byKey(const Key('plan-change-unchecked')), findsNothing);
  });

  testWidgets('the card can be answered while the check runs', (tester) async {
    final api = _FakeApi(_coach, [_request()])
      ..warnings = heavy
      ..warningsWait = Completer();
    await _pump(tester, api);

    expect(find.byKey(const Key('plan-change-checking')), findsOneWidget);
    expect(tester.widget<FilledButton>(find.byKey(const Key('plan-change-approve'))).onPressed, isNotNull);
    expect(tester.widget<OutlinedButton>(find.byKey(const Key('plan-change-decline'))).onPressed, isNotNull);

    api.warningsWait!.complete();
    await pumpUntil(tester, () => find.byKey(const Key('plan-change-warnings')).evaluate().isNotEmpty, describe: 'the warnings');
    expect(find.byKey(const Key('plan-change-checking')), findsNothing);
  });

  testWidgets('a check that never answers ends as not checked', (tester) async {
    final api = _FakeApi(_coach, [_request()])..warningsWait = Completer();
    await _pump(tester, api);
    await tester.pump(kBackendLoadTimeout);
    await tester.pump();

    expect(find.byKey(const Key('plan-change-unchecked')), findsOneWidget);
  });

  testWidgets('Try again waits for its answer, which cannot undo a later approval', (tester) async {
    final api = _FakeApi(_coach, [_request()])..warningsError = Exception('offline');
    await _pump(tester, api);

    final late = Completer<void>();
    api.warningsWait = late;
    await tester.tap(find.byKey(const Key('plan-change-recheck')));
    await tester.pump();
    expect(tester.widget<TextButton>(find.byKey(const Key('plan-change-recheck'))).onPressed, isNull);

    api.requests = [_request(status: 'approved')];
    await tester.tap(find.byKey(const Key('plan-change-approve')));
    await pumpUntil(tester, () => find.byKey(const Key('plan-change-approve')).evaluate().isEmpty, describe: 'the approved card');
    late.complete();
    await tester.pump();
    await tester.pump();
    expect(find.byKey(const Key('plan-change-approve')), findsNothing);
    expect(find.byKey(const Key('plan-change-unchecked')), findsNothing);
    await _settleBanner(tester);
  });

  testWidgets('an older load that answers last does not replace a newer one', (tester) async {
    final old = Completer<List<PlanChangeRequestRow>>();
    final decided = [_request(status: 'approved')];
    final api = _FakeApi(_coach, decided)..loadAnswers.add(old.future);
    Widget section(String planId) => MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(body: SingleChildScrollView(child: PlanChangeRequestsSection(api: api, planId: planId))),
        );
    await tester.pumpWidget(section('plan-1'));
    await tester.pumpWidget(section('plan-2'));
    await tester.pumpWidget(section('plan-1'));
    await pumpUntil(tester, () => find.text('Approved by the coach and applied').evaluate().isNotEmpty, describe: 'the decided card');

    old.complete([_request()]);
    await tester.pump();
    await tester.pump();
    expect(find.text('Approved by the coach and applied'), findsOneWidget);
    expect(find.byKey(const Key('plan-change-approve')), findsNothing);
  });

  testWidgets('days done or past are said, with the warnings for the rest', (tester) async {
    final api = _FakeApi(_coach, [_request()])..warnings = {...heavy, 'left_out': true};
    await _pump(tester, api);

    expect(find.textContaining('Some of these days are done or past'), findsOneWidget);
    expect(find.text('Warnings if you approve the rest:'), findsOneWidget);
    expect(find.text('Warnings if you approve all of this:'), findsNothing);
  });

  testWidgets('the check is made on the day an approval would send', (tester) async {
    final api = _FakeApi(_coach, [_request()]);
    await _pump(tester, api);
    await tester.tap(find.byKey(const Key('plan-change-approve')));
    await pumpUntil(tester, () => api.decisions.isNotEmpty, describe: 'the approval');
    expect(api.checkedOn.first, api.decisions.single['today']);
    await _settleBanner(tester);
  });

  testWidgets('neither the athlete nor a decided request asks for the check', (tester) async {
    final athlete = _FakeApi(_athlete, [_request()]);
    await _pump(tester, athlete);
    expect(athlete.checked, isEmpty);
    await tester.pumpWidget(const SizedBox());

    final coach = _FakeApi(_coach, [_request(status: 'approved')]);
    await _pump(tester, coach);
    expect(coach.checked, isEmpty);
  });

  testWidgets('a failed load says so and retries', (tester) async {
    final api = _FakeApi(_athlete, [_request()])..loadError = Exception('offline');
    await _pump(tester, api);

    expect(find.byKey(const Key('plan-change-load-failed')), findsOneWidget);
    api.loadError = null;
    await tester.tap(find.text('Try again'));
    await pumpUntil(tester, () => find.byKey(const Key('plan-change-request')).evaluate().isNotEmpty, describe: 'the card to settle');
    expect(api.loads, 2);
  });

  testWidgets('no requests renders nothing', (tester) async {
    final api = _FakeApi(_athlete, const []);
    await tester.pumpWidget(MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(body: PlanChangeRequestsSection(api: api, planId: 'plan-1')),
    ));
    await pumpUntil(tester, () => api.loads > 0, describe: 'the card to settle');
    await tester.pump();
    expect(find.byKey(const Key('plan-change-request')), findsNothing);
    expect(find.byKey(const Key('plan-change-load-failed')), findsNothing);
  });

  // At 1.5x the retry button left its message about 55 dp, a few letters a
  // line, and the note's label ended in "...".
  group('at 1.5x text on 320 dp', () {
    const de = Locale('de');
    final l10n = l10nFor(de);

    Future<void> pumpLarge(WidgetTester tester, _FakeApi api, Key ready) async {
      useWorstCasePhone(tester);
      await tester.pumpWidget(worstCaseApp(
        locale: de,
        home: MediaQuery(
          data: const MediaQueryData(
              size: kWorstCasePhone, textScaler: TextScaler.linear(1.5)),
          child: Scaffold(
            body: SingleChildScrollView(
              child: PlanChangeRequestsSection(
                api: api,
                partnerId: _athlete,
                now: () => DateTime(2027, 11, 15, 10),
              ),
            ),
          ),
        ),
      ));
      await pumpUntil(tester, () => find.byKey(ready).evaluate().isNotEmpty,
          describe: 'the section to settle');
      expectNoOverflow(tester, 'the section at 1.5x');
    }

    testWidgets('a failed load gives its message the full width', (tester) async {
      await pumpLarge(
          tester,
          _FakeApi(_coach, const [])..loadError = Exception('offline'),
          const Key('plan-change-load-failed'));
      final message = tester.getRect(find.text(l10n.planChangeLoadFailed));
      final retry = tester.getRect(find.text(l10n.planChangeRetry));
      expect(message.width, greaterThan(240));
      expect(retry.top, greaterThanOrEqualTo(message.bottom));
    });

    testWidgets('a check not made gives its message the full width',
        (tester) async {
      await pumpLarge(
          tester,
          _FakeApi(_coach, [_request()])..warningsError = Exception('offline'),
          const Key('plan-change-unchecked'));
      final message = tester.getRect(find.text(l10n.planChangeWarnUnchecked));
      final retry = tester.getRect(find.text(l10n.planChangeRetry));
      expect(message.width, greaterThan(220));
      expect(retry.top, greaterThanOrEqualTo(message.bottom));
    });

    testWidgets('the note names itself in full, on screen and to a screen '
        'reader', (tester) async {
      final semantics = tester.ensureSemantics();
      await pumpLarge(tester, _FakeApi(_coach, [_request()]),
          const Key('plan-change-note-input'));
      final label = find.text(l10n.planChangeNoteLabel);
      expect(tester.renderObject<RenderParagraph>(label).didExceedMaxLines,
          isFalse);
      final field = find.byKey(const Key('plan-change-note-input'));
      await tester.ensureVisible(field);
      await tester.enterText(field, 'Zu viel');
      await tester.pump();
      expect(find.bySemanticsLabel(RegExp(RegExp.escape(l10n.planChangeNoteLabel))),
          findsOneWidget);
      expect(
          tester.getSemantics(label),
          isSemantics(isTextField: true, value: 'Zu viel'));
      semantics.dispose();
    });
  });
}
