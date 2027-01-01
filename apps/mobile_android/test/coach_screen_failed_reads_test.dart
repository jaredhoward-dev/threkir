// The Coach's reads that fail: each says so with Retry, and none is drawn as
// an empty conversation, no history, 0 used or the free tier (decisions
// § 3427).
import 'dart:async';

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../lib/l10n/gen/app_localizations.dart';
import '../lib/l10n/gen/app_localizations_en.dart';
import '../lib/screens/coach_screen.dart';
import '../lib/training_service.dart';
import '../lib/widgets/chat_composer.dart';
import '../lib/widgets/error_state.dart';
import 'pump_until.dart';
import 'realtime_drain.dart';
import 'supabase_test_init.dart';
import 'worst_case_layout.dart';

final _en = AppLocalizationsEn();

enum _Read { thread, archives, usage, tier, runs }

class _Api extends ApiClient {
  _Api(this.down, {this.used = 0, this.pro = false});
  final Set<_Read> down;
  final int used;
  final bool pro;
  final threadsRead = <String?>[];

  Future<T> _answer<T>(_Read read, T value) async =>
      down.contains(read) ? throw Exception('down') : value;

  @override
  String? get userId => 'u1';

  @override
  Future<Map<String, dynamic>?> fetchAiDisclosure() async => const {
        'ai_disclosure_version': 6,
        'coach_consent_at': '2026-01-01T00:00:00Z',
      };

  @override
  Future<List<CoachMessageRow>> fetchCoachMessages({String? planId}) {
    threadsRead.add(planId);
    return _answer(_Read.thread, [
      CoachMessageRow(
        id: 'm1',
        userId: 'u1',
        role: 'user',
        content: 'How should I pace Sunday?',
        createdAt: DateTime.utc(2026, 6, 1, 8),
      ),
      CoachMessageRow(
        id: 'm2',
        userId: 'u1',
        role: 'assistant',
        content: 'Hold back until halfway.',
        createdAt: DateTime.utc(2026, 6, 1, 8, 1),
      ),
    ]);
  }

  @override
  Future<List<DateTime>> listCoachArchives({String? planId}) =>
      _answer(_Read.archives, [DateTime.utc(2026, 1, 5)]);

  @override
  Future<int> getCoachUsage() => _answer(_Read.usage, used);

  @override
  Future<bool> isPro() => _answer(_Read.tier, pro);

  @override
  Future<int> countRunsForUser(String userId, {int limit = 100}) =>
      _answer(_Read.runs, 5);

  @override
  Future<Map<String, dynamic>?> fetchUserSettingsPrefs(String userId) async =>
      const <String, dynamic>{};
}

class _Training extends TrainingService {
  _Training({this.failing = false, this.plans = const [], this.hold});
  bool failing;
  final List<TrainingPlanRow> plans;
  final Completer<void>? hold;

  @override
  Future<List<TrainingPlanRow>> fetchMyPlans() async {
    await hold?.future;
    if (failing) throw Exception('down');
    return plans;
  }

  @override
  Future<
      ({
        TrainingPlanRow? plan,
        List<PlanWeekRow> weeks,
        List<PlanWorkoutRow> workouts,
      })> fetchPlan(String id) async =>
      (plan: null, weeks: const <PlanWeekRow>[], workouts: const <PlanWorkoutRow>[]);
}

TrainingPlanRow _plan(String id) => TrainingPlanRow(
      id: id,
      userId: 'u1',
      name: 'Richmond build',
      goalEvent: 'marathon',
      goalDistanceM: 42195,
      startDate: DateTime.now().subtract(const Duration(days: 7)),
      endDate: DateTime.now().add(const Duration(days: 60)),
      daysPerWeek: 4,
      status: 'active',
      source: 'generated',
      isTemplate: false,
      isPublicTemplate: false,
    );

Widget _screen(
  _Api api, {
  _Training? training,
  String? planId,
  Future<CoachHttpReply> Function(String body)? postTurn,
}) =>
    CoachScreen(
      api: api,
      training: training ?? _Training(),
      initialPlanId: planId,
      loadAiPlanAvailable: () async => false,
      postTurn: postTurn,
    );

final _runsChip = find.byKey(const Key('coach-runs-picker'));
final _allowanceError = find.byKey(const Key('coach-allowance-error'));
final _banner = find.byKey(const Key('coach-limit-banner'));

Future<void> _pump(WidgetTester tester, _Api api) async {
  await tester.pumpWidget(MaterialApp(
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: _screen(api),
  ));
  await pumpUntil(tester, () => _runsChip.evaluate().isNotEmpty,
      describe: 'the Coach to finish loading');
}

ChatComposer _composer(WidgetTester tester) =>
    tester.widget<ChatComposer>(find.byType(ChatComposer));

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    await initializeTestSupabase();
  });

  testWidgets('a conversation that could not be read says so, and Retry '
      'reads it', (tester) async {
    final api = _Api({_Read.thread});
    await _pump(tester, api);
    expect(find.text(_en.messagesThreadLoadError), findsOneWidget);
    expect(find.text(_en.coachEmptyPromptNoPlan), findsNothing);
    expect(find.byType(ActionChip), findsOneWidget,
        reason: 'the runs window, and no conversation starters');

    api.down.clear();
    await tester.tap(find.text(_en.errorStateRetry));
    await pumpUntil(
        tester,
        () => find.text('How should I pace Sunday?').evaluate().isNotEmpty,
        describe: 'the conversation after Retry');
    expect(find.text(_en.messagesThreadLoadError), findsNothing);
    await drainRealtimeTimers(tester);
  });

  testWidgets('nothing is sent while the conversation is unread, and what was '
      'typed is kept until it is', (tester) async {
    final api = _Api({_Read.thread});
    final posted = <String>[];
    await tester.pumpWidget(MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: _screen(api, postTurn: (body) async {
        posted.add(body);
        return CoachHttpReply(
          statusCode: 503,
          contentType: 'application/json',
          body: Stream.value(const [123, 125]),
        );
      }),
    ));
    await pumpUntil(
        tester,
        () => find.text(_en.messagesThreadLoadError).evaluate().isNotEmpty,
        describe: 'the read that failed');
    await tester.enterText(find.byType(TextField), 'Should I rest?');
    await tester.pump();
    expect(_composer(tester).busy, isTrue);
    expect(_composer(tester).enabled, isTrue, reason: 'typing is not held');
    _composer(tester).onSend();
    await tester.pump();
    expect(posted, isEmpty);
    expect(_composer(tester).controller.text, 'Should I rest?');
    expect(find.text(_en.messagesThreadLoadError), findsOneWidget);

    api.down.clear();
    await tester.tap(find.text(_en.errorStateRetry));
    await pumpUntil(
        tester,
        () => find.text('How should I pace Sunday?').evaluate().isNotEmpty,
        describe: 'the conversation after Retry');
    expect(_composer(tester).busy, isFalse);
    expect(_composer(tester).controller.text, 'Should I rest?');
    _composer(tester).onSend();
    await tester.pump();
    expect(posted.single, contains('How should I pace Sunday?'));
    await tester.pump(const Duration(seconds: 10));
    await tester.pump(const Duration(seconds: 1));
    await drainRealtimeTimers(tester);
  });

  testWidgets('a history that could not be read says so in the drawer, and '
      'Retry lists it', (tester) async {
    final api = _Api({_Read.archives});
    await _pump(tester, api);
    tester.state<ScaffoldState>(find.byType(Scaffold).first).openDrawer();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text(_en.coachHistoryLoadFailed), findsOneWidget);
    expect(find.text(_en.coachArchiveTapToView), findsNothing);

    api.down.clear();
    await tester.tap(find.text(_en.errorStateRetry));
    await tester.pump();
    await tester.pump();
    expect(find.text(_en.coachHistoryLoadFailed), findsNothing);
    expect(find.text(_en.coachArchiveTapToView), findsOneWidget);
    await drainRealtimeTimers(tester);
  });

  testWidgets('a count that could not be read quotes no number, and Retry '
      'reads it', (tester) async {
    final api = _Api({_Read.usage}, used: 1);
    await _pump(tester, api);
    expect(find.text(_en.coachUsageLoadFailed), findsOneWidget);
    expect(_banner, findsNothing);
    expect(_composer(tester).enabled, isTrue);

    api.down.clear();
    await tester.tap(find.text(_en.errorStateRetry));
    await tester.pump();
    await tester.pump();
    expect(_allowanceError, findsNothing);
    expect(find.text(_en.coachMessagesLeft(1)), findsOneWidget);
    await drainRealtimeTimers(tester);
  });

  testWidgets('a tier that could not be read is neither free nor Pro, and '
      'Retry reads it', (tester) async {
    // Over the free cap and under the Pro one.
    final api = _Api({_Read.tier}, used: 5, pro: true);
    await _pump(tester, api);
    expect(find.text(_en.coachTierLoadFailed), findsOneWidget);
    expect(_banner, findsNothing);
    expect(find.text(_en.coachLimitReachedFree), findsNothing);
    expect(_composer(tester).enabled, isTrue);

    api.down.clear();
    await tester.tap(find.text(_en.errorStateRetry));
    await tester.pump();
    await tester.pump();
    expect(_allowanceError, findsNothing);
    expect(_banner, findsNothing);
    expect(_composer(tester).enabled, isTrue);
    await drainRealtimeTimers(tester);
  });

  testWidgets('a failed tier read grants nothing: a free runner over the cap '
      'is held to it once the tier is read', (tester) async {
    final api = _Api({_Read.tier}, used: 2);
    await _pump(tester, api);
    expect(find.text(_en.coachTierLoadFailed), findsOneWidget);
    api.down.clear();
    await tester.tap(find.text(_en.errorStateRetry));
    await tester.pump();
    await tester.pump();
    expect(find.text(_en.coachLimitReachedFree), findsOneWidget);
    expect(_composer(tester).enabled, isFalse);
    await drainRealtimeTimers(tester);
  });

  testWidgets('a run count that could not be read is not "no runs"',
      (tester) async {
    await _pump(tester, _Api({_Read.runs}));
    expect(find.text(_en.coachContextNoRuns), findsNothing);
    await drainRealtimeTimers(tester);
  });

  Future<void> pumpPlans(
      WidgetTester tester, _Api api, _Training training, Finder until,
      {String? planId}) async {
    await tester.pumpWidget(MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: _screen(api, training: training, planId: planId),
    ));
    await pumpUntil(tester, () => until.evaluate().isNotEmpty,
        describe: 'the Coach with its plans answered');
  }

  testWidgets('plans that could not be read open no conversation, and Retry '
      "opens the plan's (decisions § 3442)", (tester) async {
    final api = _Api({});
    final training = _Training(failing: true, plans: [_plan('p1')]);
    await pumpPlans(tester, api, training, find.text(_en.plansLoadError));
    expect(api.threadsRead, isEmpty);
    expect(find.text(_en.coachContextNoPlan), findsNothing);
    expect(find.byType(ChatComposer), findsNothing,
        reason: 'nothing can be sent into a conversation nobody picked');
    expect(tester.state<ScaffoldState>(find.byType(Scaffold).first).hasDrawer,
        isFalse);

    training.failing = false;
    await tester.tap(find.text(_en.errorStateRetry));
    await pumpUntil(tester, () => _runsChip.evaluate().isNotEmpty,
        describe: "the plan's conversation");
    expect(api.threadsRead, ['p1']);
    expect(find.textContaining('Richmond build'), findsOneWidget);
    await drainRealtimeTimers(tester);
  });

  testWidgets('the plan the Coach was opened on survives a failed read',
      (tester) async {
    final api = _Api({});
    final training =
        _Training(failing: true, plans: [_plan('p1'), _plan('p2')]);
    await pumpPlans(tester, api, training, find.text(_en.plansLoadError),
        planId: 'p2');
    training.failing = false;
    await tester.tap(find.text(_en.errorStateRetry));
    await pumpUntil(tester, () => _runsChip.evaluate().isNotEmpty,
        describe: "the plan's conversation");
    expect(api.threadsRead, ['p2']);
    await drainRealtimeTimers(tester);
  });

  testWidgets('nothing is sent while the plans are still being read, and what '
      'was typed is kept', (tester) async {
    final api = _Api({});
    final hold = Completer<void>();
    final training = _Training(plans: [_plan('p1')], hold: hold);
    await pumpPlans(tester, api, training, find.byType(ChatComposer));
    await tester.enterText(find.byType(TextField), 'Should I rest?');
    await tester.pump();
    expect(_composer(tester).busy, isTrue);
    _composer(tester).onSend();
    await tester.pump();
    expect(find.text('Should I rest?'), findsOneWidget);
    expect(_composer(tester).controller.text, 'Should I rest?');

    hold.complete();
    await pumpUntil(tester, () => _runsChip.evaluate().isNotEmpty,
        describe: "the plan's conversation");
    expect(_composer(tester).busy, isFalse);
    expect(_composer(tester).controller.text, 'Should I rest?');
    expect(api.threadsRead, ['p1']);
    await drainRealtimeTimers(tester);
  });

  worstCaseTestWidgets('the Coach with its plans unread',
      (tester, locale) async {
    await tester.pumpWidget(worstCaseApp(
      locale: locale,
      home: _screen(_Api({}), training: _Training(failing: true)),
    ));
    await pumpUntil(tester, () => find.byType(ErrorState).evaluate().isNotEmpty,
        describe: 'the plans error');
    expectNoOverflow(tester, 'the Coach with its plans unread');
    await drainRealtimeTimers(tester);
  });

  worstCaseTestWidgets('the Coach with every read failed',
      (tester, locale) async {
    await tester.pumpWidget(worstCaseApp(
      locale: locale,
      home: _screen(_Api(_Read.values.toSet())),
    ));
    await pumpUntil(tester, () => _runsChip.evaluate().isNotEmpty,
        describe: 'the Coach to finish loading');
    expect(_allowanceError, findsOneWidget);
    expect(tester.getRect(find.byType(TextField)).bottom,
        lessThanOrEqualTo(kWorstCasePhone.height - 48));
    expectNoOverflow(tester, 'the Coach with every read failed');
    await drainRealtimeTimers(tester);
  });
}
