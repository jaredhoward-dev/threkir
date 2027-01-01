import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart' hide Route;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;
import '../lib/l10n/gen/app_localizations.dart';
import '../lib/plan_adjustment_view.dart';
import '../lib/plan_adjustments_store.dart';
import '../lib/plan_auto_adjust.dart';
import '../lib/screens/plan_detail_screen.dart';
import '../lib/social_service.dart';
import '../lib/training_service.dart';
import '../lib/widgets/loading_skeletons.dart';
import '../lib/widgets/missed_workout_prompt_card.dart';
import '../lib/widgets/plan_adjustment_card.dart';
import '../lib/widgets/plan_break_card.dart';
import 'pump_until.dart';

/// The plan that adjusts itself, on the plan screen (issue #1753): a Pro
/// runner's result is applied once and shown with "Keep the original week";
/// a free runner gets one line and no write; `stale` reloads quietly and a
/// coach's plan adjusts like any other. The engine is a hand-built result
/// here.

const _uid = 'owner-uuid';

const _tempoSteps = {
  'steady': {'distance_m': 8000, 'pace_sec_per_km': 300},
};

const _repeatSteps = {
  'warmup': {'distance_m': 1500, 'pace': 'easy'},
  'repeats': {
    'count': 5,
    'distance_m': 700,
    'pace_sec_per_km': 240,
    'recovery_distance_m': 300,
    'recovery_pace': 'jog',
  },
  'cooldown': {'distance_m': 1500, 'pace': 'easy'},
};

/// A Wednesday; the long run of the Sunday before was missed.
final DateTime _today = DateTime(2026, 3, 11);
final DateTime _start = DateTime(2026, 2, 23);

class _Training extends TrainingService {
  _Training({
    this.coachId,
    this.missAnswered = false,
    this.missedDays = false,
    this.lastPause,
    this.tempoSteps = _tempoSteps,
  });
  final Map<String, Object?> tempoSteps;
  final String? coachId;
  final bool missAnswered;

  /// An easy run missed yesterday as well as the long run.
  final bool missedDays;
  final ({DateTime startedAt, DateTime endedAt})? lastPause;
  int fetches = 0;

  @override
  Future<
      ({
        TrainingPlanRow? plan,
        List<PlanWeekRow> weeks,
        List<PlanWorkoutRow> workouts
      })> fetchPlan(String id) async {
    fetches++;
    return (
      plan: TrainingPlanRow(
        id: 'plan-1',
        userId: _uid,
        name: 'Spring Half',
        goalEvent: 'distance_half',
        goalDistanceM: 21097.5,
        startDate: _start,
        endDate: _start.add(const Duration(days: 55)),
        daysPerWeek: 4,
        status: 'active',
        source: 'generated',
        isTemplate: false,
        isPublicTemplate: false,
        assignedByCoachId: coachId,
        lastPauseStartedAt: lastPause?.startedAt,
        lastPauseEndedAt: lastPause?.endedAt,
      ),
      weeks: [
        for (var i = 0; i < 4; i++)
          PlanWeekRow(
              id: 'w$i',
              planId: 'plan-1',
              weekIndex: i,
              phase: 'build',
              targetVolumeM: 30000),
      ],
      workouts: [
        PlanWorkoutRow(
          id: 'done',
          weekId: 'w1',
          scheduledDate: DateTime(2026, 3, 6),
          kind: 'easy',
          targetDistanceM: 5000,
          manuallyCompleted: true,
        ),
        PlanWorkoutRow(
          id: 'later',
          weekId: 'w3',
          scheduledDate: DateTime(2026, 3, 18),
          kind: 'easy',
          targetDistanceM: 5000,
          manuallyCompleted: false,
        ),
        PlanWorkoutRow(
          id: 'missed',
          weekId: 'w1',
          scheduledDate: DateTime(2026, 3, 8),
          kind: 'long',
          targetDistanceM: 16000,
          manuallyCompleted: false,
          missedAckAt: missAnswered ? _today : null,
        ),
        if (missedDays)
          PlanWorkoutRow(
            id: 'missed-easy',
            weekId: 'w2',
            scheduledDate: DateTime(2026, 3, 10),
            kind: 'easy',
            targetDistanceM: 5000,
            manuallyCompleted: false,
          ),
        PlanWorkoutRow(
          id: 'tempo',
          weekId: 'w2',
          scheduledDate: DateTime(2026, 3, 12),
          kind: 'tempo',
          targetDistanceM: 8000,
          structure: tempoSteps,
          manuallyCompleted: false,
        ),
        PlanWorkoutRow(
          id: 'easy',
          weekId: 'w2',
          scheduledDate: DateTime(2026, 3, 14),
          kind: 'easy',
          targetDistanceM: 6000,
          manuallyCompleted: false,
        ),
        PlanWorkoutRow(
          id: 'next',
          weekId: 'w2',
          scheduledDate: DateTime(2026, 3, 15),
          kind: 'long',
          targetDistanceM: 14000,
          manuallyCompleted: false,
        ),
      ],
    );
  }
}

class _Social extends SocialService {
  @override
  Future<List<RecentRunRow>> fetchRecentRuns({int limit = 20}) async => [
        // A run two days ago: the runner is not on a break.
        RecentRunRow(
          id: 'run-1',
          startedAt: DateTime(2026, 3, 9, 7),
          durationS: 1800,
          distanceM: 5000,
          activityType: 'run',
        ),
      ];
}

const _result = AutoAdjustResult(
  trigger: AutoAdjustTrigger.missedLongRun,
  weekIndex: 2,
  occurrenceKey: 'missed_long_run:missed',
  changes: [
    AutoAdjustChange(
      workoutId: 'tempo',
      reason: AutoAdjustReason.dropKeySession,
      before: AutoAdjustWorkoutState(
          scheduledDate: '2026-03-12', kind: 'tempo', targetDistanceM: 8000),
      after: AutoAdjustWorkoutState(
          scheduledDate: '2026-03-12', kind: 'easy', targetDistanceM: 6000),
    ),
    AutoAdjustChange(
      workoutId: 'next',
      reason: AutoAdjustReason.makeUpLong,
      before: AutoAdjustWorkoutState(
          scheduledDate: '2026-03-15', kind: 'long', targetDistanceM: 14000),
      after: AutoAdjustWorkoutState(
          scheduledDate: '2026-03-14', kind: 'long', targetDistanceM: 14000),
    ),
  ],
);

class _Api implements PlanAdjustmentsApi {
  _Api({this.applyErrors = const [], this.revertError, this.replay = false});

  /// The server already holds the occurrence, out of this client's sight:
  /// apply answers with its id and writes nothing.
  final bool replay;

  /// What revert answers; null puts every changed workout back.
  int? restored;

  /// Thrown by the first applies, in order; later applies succeed.
  final List<Object> applyErrors;
  final Object? revertError;
  final rows = <PlanAdjustmentRecord>[];
  final applies = <AutoAdjustResult>[];
  final reverts = <String>[];
  int _applyCalls = 0;

  @override
  Future<List<PlanAdjustmentRecord>> recent(
          String planId, DateTime? since) async =>
      List.of(rows);

  /// Null is a server that does not answer.
  PlanReturnState? back = const PlanReturnState(spent: false, easedIds: {});
  int returnReads = 0;

  @override
  Future<PlanReturnState> returnState(String planId) async {
    returnReads++;
    return back ?? (throw Exception('offline'));
  }

  @override
  Future<String?> apply(String planId, AutoAdjustResult result) async {
    final call = _applyCalls++;
    if (call < applyErrors.length) throw applyErrors[call];
    if (replay) return 'adj-earlier';
    applies.add(result);
    rows.add(PlanAdjustmentRecord(
      id: 'adj-${applies.length}',
      trigger: result.trigger.wire,
      weekIndex: result.weekIndex,
      occurrenceKey: result.occurrenceKey,
      createdAt: _today.add(const Duration(hours: 8)),
      revertedAt: null,
      lines: planAdjustmentLinesFromJson(autoAdjustChangesJson(result)),
    ));
    return 'adj-${applies.length}';
  }

  int get applyCalls => _applyCalls;

  @override
  Future<int> revert(String adjustmentId) async {
    if (revertError != null) throw revertError!;
    reverts.add(adjustmentId);
    final i = rows.indexWhere((r) => r.id == adjustmentId);
    final r = rows[i];
    rows[i] = PlanAdjustmentRecord(
      id: r.id,
      trigger: r.trigger,
      weekIndex: r.weekIndex,
      occurrenceKey: r.occurrenceKey,
      createdAt: r.createdAt,
      revertedAt: _today.add(const Duration(hours: 9)),
      lines: r.lines,
    );
    return restored ?? r.lines.length;
  }
}

/// The runner's active coach links, as `fetchMyCoaches` answers them.
class _Coaches extends ApiClient {
  _Coaches({this.active = const [], this.error});
  final List<String> active;
  final Object? error;
  int asks = 0;

  @override
  String? get userId => _uid;

  @override
  Future<List<CoachAthleteLink>> fetchMyCoaches() async {
    asks++;
    if (error != null) throw error!;
    return [
      for (final id in active)
        CoachAthleteLink(
          id: 'link-$id',
          status: 'active',
          note: null,
          createdAt: DateTime.utc(2026, 1, 1),
          acceptedAt: DateTime.utc(2026, 1, 2),
          userId: id,
          displayName: null,
          avatarUrl: null,
        ),
    ];
  }

  @override
  Future<List<PlanChangeRequestRow>> fetchPlanChangeRequests({
    String? planId,
    String? partnerId,
  }) async =>
      const [];
}

class _Pumped {
  _Pumped(this.l10n, this.training);
  final AppLocalizations l10n;
  final _Training training;
  int proOpens = 0;
  int proAsks = 0;
  AutoAdjustResult? engineResult;
  final inputs = <AutoAdjustInput>[];

  /// The runner starts Pro on the Pro screen the free line opens.
  bool buysPro = false;
}

Future<_Pumped> _pump(
  WidgetTester tester,
  _Api api, {
  required bool pro,
  Object? proError,
  String viewerId = _uid,
  AutoAdjustResult? result = _result,
  bool realEngine = false,
  bool openMakeUp = false,
  PlanReview? openReview,
  bool missAnswered = false,
  bool missedDays = false,
  String? coachId,
  _Coaches? coaches,
  ({DateTime startedAt, DateTime endedAt})? lastPause,
  Map<String, Object?> tempoSteps = _tempoSteps,
}) async {
  tester.view.physicalSize = const Size(420, 4000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final training = _Training(
      coachId: coachId,
      missAnswered: missAnswered,
      missedDays: missedDays,
      lastPause: lastPause,
      tempoSteps: tempoSteps);
  var isPro = pro;
  final l10n = await AppLocalizations.delegate.load(const Locale('en'));
  final pumped = _Pumped(l10n, training);
  await tester.pumpWidget(MaterialApp(
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: PlanDetailScreen(
      training: training,
      planId: 'plan-1',
      social: _Social(),
      viewerIdOverride: viewerId,
      now: () => _today,
      planAdjustmentsApi: api,
      planChangeApi: coaches,
      loadPro: () async {
        pumped.proAsks++;
        if (proError != null) throw proError;
        return isPro;
      },
      openProOverride: () {
        pumped.proOpens++;
        if (pumped.buysPro) isPro = true;
      },
      autoAdjust: (input) {
        pumped.inputs.add(input);
        if (!realEngine) return result;
        final proposed = autoAdjustPlan(input);
        pumped.engineResult ??= proposed;
        return proposed;
      },
      openMakeUp: openMakeUp,
      openReview: openReview,
    ),
  ));
  await pumpUntil(tester, () => !tester.any(find.byType(SectionedDetailSkeleton)),
      describe: 'the plan fetch to replace the full-body loader');
  await tester.pump();
  return pumped;
}

final _card = find.byKey(const Key('planAdjustmentCard'));
final _freeLine = find.byKey(const Key('planAdjustFreeLine'));
final _keep = find.byKey(const Key('planAdjustKeep'));
final _coachTold = find.byKey(const Key('planAdjustCoachTold'));

/// Lets the adjustment sync and the reloads it starts run dry.
Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 12; i++) {
    await tester.pump();
  }
}

Finder _makeUpPreview(AppLocalizations l10n) =>
    find.text(l10n.planDetailReplanMakeUp('14.0 km', '16.0 km'));

void main() {
  setUp(() {
    final reader = planBreakDismissalReader;
    planBreakDismissalReader = () => (loaded: true, value: null);
    addTearDown(() => planBreakDismissalReader = reader);
  });

  testWidgets('the real engine: the screen applies exactly what it returns',
      (tester) async {
    final api = _Api();
    final p = await _pump(tester, api, pro: true, realEngine: true);
    await pumpUntil(tester, () => tester.any(_card),
        describe: 'the adjustment card');
    await _settle(tester);

    final engine = p.engineResult!;
    expect(engine.trigger, AutoAdjustTrigger.missedLongRun);
    expect(engine.weekIndex, 2);
    expect(engine.occurrenceKey, startsWith('missed_long_run:plan-1:w'));
    expect({
      for (final c in engine.changes)
        c.workoutId: (c.before.targetDistanceM, c.after.targetDistanceM)
    }, {
      'next': (14000.0, 16000.0),
      'easy': (6000.0, 4000.0),
    });
    expect(api.applyCalls, 1);
    expect(api.applies.single.occurrenceKey, engine.occurrenceKey);
    expect(autoAdjustChangesJson(api.applies.single),
        autoAdjustChangesJson(engine));
    expect(
        find.text(p.l10n.planAdjustLineChanged(
            'Sun, Mar 15', 'Long run 14.0 km', 'Long run 16.0 km')),
        findsOneWidget);
    expect(
        find.text(p.l10n.planAdjustLineChanged(
            'Sat, Mar 14', 'Easy 6.0 km', 'Easy 4.0 km')),
        findsOneWidget);
  });

  testWidgets('several missed days, with the real engine: the first session '
      'back is easy and the card says why', (tester) async {
    final api = _Api();
    final p = await _pump(tester, api,
        pro: true, realEngine: true, missedDays: true);
    await pumpUntil(tester, () => tester.any(_card),
        describe: 'the adjustment card');
    await _settle(tester);

    expect(api.applies.single.trigger, AutoAdjustTrigger.missedDays);
    expect(find.text(p.l10n.planAdjustWhyMissedDays), findsOneWidget);
    expect(
        find.text(p.l10n.planAdjustLineChanged(
            'Thu, Mar 12', 'Tempo 8.0 km', 'Easy 8.0 km')),
        findsOneWidget);
  });

  testWidgets('the engine does not run before the break answer is known',
      (tester) async {
    planBreakDismissalReader = () => (loaded: false, value: null);
    final api = _Api();
    final p = await _pump(tester, api, pro: true);
    await _settle(tester);

    expect(p.proAsks, 0);
    expect(api.applyCalls, 0);
    expect(_card, findsNothing);
    expect(_freeLine, findsNothing);
  });

  testWidgets('an id for an occurrence the server already held is a success',
      (tester) async {
    final api = _Api(replay: true);
    final p = await _pump(tester, api, pro: true);
    await pumpUntil(tester, () => p.training.fetches == 2,
        describe: 'the reload after the apply answered');
    await _settle(tester);

    expect(api.applyCalls, 1, reason: 'answered once, never sent again');
    expect(p.training.fetches, 2);
    expect(_card, findsNothing);
    expect(_freeLine, findsNothing);
    expect(find.textContaining(p.l10n.planAdjustFailed('').trim()),
        findsNothing);
  });

  testWidgets('Home\'s make-up link only opens the plan once an adjustment '
      'answered the miss', (tester) async {
    final api = _Api();
    final p = await _pump(tester, api, pro: true, openMakeUp: true);
    await pumpUntil(tester, () => tester.any(_card),
        describe: 'the adjustment card');
    await _settle(tester);

    expect(_makeUpPreview(p.l10n), findsNothing);
    expect(find.byType(MissedWorkoutPromptCard), findsNothing);
  });

  testWidgets('Home\'s make-up link still previews it for a free runner',
      (tester) async {
    final api = _Api();
    final p = await _pump(tester, api, pro: false, openMakeUp: true);
    await pumpUntil(tester, () => tester.any(_makeUpPreview(p.l10n)),
        describe: 'the make-up preview');
    await _settle(tester);

    expect(api.applyCalls, 0);
    expect(_freeLine, findsOneWidget);
  });

  testWidgets('a coach-assigned plan: a free runner is told what Pro would '
      'change, and nothing is written', (tester) async {
    final api = _Api();
    await _pump(tester, api, pro: false, coachId: 'coach-1');
    await pumpUntil(tester, () => tester.any(_freeLine),
        describe: 'the free line');
    await _settle(tester);

    expect(api.applyCalls, 0);
    expect(_card, findsNothing);
  });

  testWidgets('a coach-assigned plan: a Pro runner\'s result is applied and '
      'shown like any other', (tester) async {
    final api = _Api();
    await _pump(tester, api, pro: true, coachId: 'coach-1');
    await pumpUntil(tester, () => tester.any(_card),
        describe: 'the adjustment card');
    await _settle(tester);

    expect(api.applyCalls, 1);
    expect(_freeLine, findsNothing);
  });

  testWidgets('a coach-assigned plan with that coach still linked: the card '
      'says the coach is told and can see it', (tester) async {
    final coaches = _Coaches(active: ['coach-1']);
    final pumped = await _pump(tester, _Api(),
        pro: true, coachId: 'coach-1', coaches: coaches);
    await pumpUntil(tester, () => tester.any(_coachTold),
        describe: 'the coach sentence');

    expect(_card, findsOneWidget);
    expect(find.text(pumped.l10n.planAdjustCoachTold), findsOneWidget);
  });

  testWidgets('a plan the runner made: no coach sentence, and no one is asked',
      (tester) async {
    final coaches = _Coaches(active: ['coach-1']);
    await _pump(tester, _Api(), pro: true, coaches: coaches);
    await pumpUntil(tester, () => tester.any(_card),
        describe: 'the adjustment card');
    await _settle(tester);

    expect(_coachTold, findsNothing);
    expect(coaches.asks, 0);
  });

  testWidgets('the link with the assigning coach has ended: no coach sentence',
      (tester) async {
    final coaches = _Coaches(active: ['coach-2']);
    await _pump(tester, _Api(),
        pro: true, coachId: 'coach-1', coaches: coaches);
    await pumpUntil(tester, () => tester.any(_card) && coaches.asks > 0,
        describe: 'the adjustment card and the coach lookup');
    await _settle(tester);

    expect(_coachTold, findsNothing);
  });

  testWidgets('the coach lookup fails: the card stands without the sentence',
      (tester) async {
    final coaches = _Coaches(error: StateError('offline'));
    final api = _Api();
    await _pump(tester, api, pro: true, coachId: 'coach-1', coaches: coaches);
    await pumpUntil(tester, () => tester.any(_card) && coaches.asks > 0,
        describe: 'the adjustment card and the coach lookup');
    await _settle(tester);

    expect(_coachTold, findsNothing);
    expect(_keep, findsOneWidget);
    expect(api.applyCalls, 1);
  });

  testWidgets('the card links its help guide', (tester) async {
    final api = _Api();
    await _pump(tester, api, pro: true);
    await pumpUntil(tester, () => tester.any(_card),
        describe: 'the adjustment card');
    await _settle(tester);

    expect(find.byKey(const Key('planAdjustGuide')), findsOneWidget);
  });

  testWidgets('Pro: the result is applied once and the card says what changed',
      (tester) async {
    final api = _Api();
    final p = await _pump(tester, api, pro: true);
    await pumpUntil(tester, () => tester.any(_card),
        describe: 'the adjustment card');
    await _settle(tester);

    expect(api.applies, hasLength(1));
    expect(api.applyCalls, 1);
    expect(api.applies.single.occurrenceKey, 'missed_long_run:missed');
    expect(p.training.fetches, 2);
    expect(find.text(p.l10n.planAdjustTitle), findsOneWidget);
    expect(find.text(p.l10n.planAdjustWhyMissedLongRun), findsOneWidget);
    expect(
        find.text(p.l10n.planAdjustLineChanged(
            'Thu, Mar 12', 'Tempo 8.0 km', 'Easy 6.0 km')),
        findsOneWidget);
    expect(
        find.text(p.l10n.planAdjustLineMoved(
            'Long run 14.0 km', 'Sun, Mar 15', 'Sat, Mar 14')),
        findsOneWidget);
    expect(_freeLine, findsNothing);
    expect(find.byType(MissedWorkoutPromptCard), findsNothing,
        reason: 'the adjustment answered that miss: one card, not two');
  });

  testWidgets('free: one line, a way to Pro, and nothing written',
      (tester) async {
    final api = _Api();
    final p = await _pump(tester, api, pro: false);
    await pumpUntil(tester, () => tester.any(_freeLine),
        describe: 'the free runner line');
    await _settle(tester);

    expect(api.applyCalls, 0);
    expect(p.training.fetches, 1);
    expect(_card, findsNothing);
    expect(
        find.text(p.l10n.planAdjustFreeLine('Sun, Mar 15 · Long run 14.0 km',
            'Sat, Mar 14 · Long run 14.0 km', 1)),
        findsOneWidget,
        reason: 'the long run leads a make-up; the tempo is the one more');
    expect(
        p.l10n.planAdjustFreeLine('A', 'B', 1),
        'With Pro, your plan would have changed A to B, and 1 more run.');
    expect(p.l10n.planAdjustFreeLine('A', 'B', 0),
        'With Pro, your plan would have changed A to B.');
    expect(p.l10n.planAdjustFreeLine('A', 'B', 3),
        'With Pro, your plan would have changed A to B, and 3 more runs.');
    expect(find.byType(MissedWorkoutPromptCard), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('pro-upsell-link')));
    expect(p.proOpens, 1);
  });

  testWidgets('pro_required for a runner the store calls Pro is no upsell',
      (tester) async {
    final api = _Api(applyErrors: [
      const PostgrestException(message: 'pro_required', code: 'PADJ1'),
    ]);
    final p = await _pump(tester, api, pro: true);
    await pumpUntil(tester, () => api.applyCalls == 1,
        describe: 'the one apply');
    await _settle(tester);

    expect(api.applies, isEmpty);
    expect(api.applyCalls, 1);
    expect(_card, findsNothing);
    expect(_freeLine, findsNothing);
    expect(find.textContaining(p.l10n.planAdjustFailed('').trim()),
        findsNothing);
  });

  testWidgets(
      'the engine is given the handled keys, the answered misses and the steps',
      (tester) async {
    final api = _Api()
      ..rows.add(PlanAdjustmentRecord(
        id: 'adj-old',
        trigger: 'missed_session',
        weekIndex: 0,
        occurrenceKey: 'missed_session:plan-1:w0',
        createdAt: _today.subtract(const Duration(hours: 24 * 30)),
        revertedAt: _today.subtract(const Duration(hours: 24 * 29)),
        lines: const [],
      ));
    final p = await _pump(tester, api, pro: false, missAnswered: true);
    await pumpUntil(tester, () => p.inputs.isNotEmpty,
        describe: 'the engine to be asked');
    await _settle(tester);

    expect(p.inputs.last.handledKeys, {'missed_session:plan-1:w0'});
    expect(p.inputs.last.answeredIds, {'missed'});
    expect(p.inputs.last.structures['tempo'], _tempoSteps);
  });

  testWidgets(
      'the engine is given the pause the plan row kept, with no resume on this screen',
      (tester) async {
    final api = _Api();
    final p = await _pump(tester, api, pro: false, lastPause: (
      startedAt: DateTime(2026, 2, 24, 9),
      endedAt: DateTime(2026, 3, 5, 18),
    ));
    await pumpUntil(tester, () => p.inputs.isNotEmpty,
        describe: 'the engine to be asked');
    await _settle(tester);

    expect(p.inputs.last.pause?.fromIso, '2026-02-24');
    expect(p.inputs.last.pause?.untilIso, '2026-03-05');
  });

  testWidgets(
      'a plan that starts after a layoff gives the engine its first session',
      (tester) async {
    final api = _Api();
    final p = await _pump(tester, api, pro: false, lastPause: (
      startedAt: DateTime(2026, 1, 10, 9),
      endedAt: DateTime(2026, 2, 20, 18),
    ));
    await pumpUntil(tester, () => p.inputs.isNotEmpty,
        describe: 'the engine to be asked');
    await _settle(tester);

    expect(p.inputs.last.pause?.fromIso, '2026-01-10');
    expect(p.inputs.last.pause?.untilIso, '2026-03-06');
  });

  testWidgets(
      'the server, not the runs on the phone, says a layoff is spent and what '
      'was eased', (tester) async {
    final lastPause = (
      startedAt: DateTime(2026, 1, 10, 9),
      endedAt: DateTime(2026, 2, 20, 18),
    );
    final api = _Api()
      ..back = const PlanReturnState(spent: true, easedIds: {'easy'});
    final p = await _pump(tester, api, pro: false, lastPause: lastPause);
    await pumpUntil(tester, () => p.inputs.isNotEmpty,
        describe: 'the engine to be asked');
    await _settle(tester);

    expect(p.inputs.last.pause, isNull);
    expect(p.inputs.last.easedIds, {'easy'});
  });

  testWidgets(
      'a server that cannot say stops the easing, not the other adjustments',
      (tester) async {
    final api = _Api()..back = null;
    final p = await _pump(tester, api, pro: true, lastPause: (
      startedAt: DateTime(2026, 1, 10, 9),
      endedAt: DateTime(2026, 2, 20, 18),
    ));
    await pumpUntil(tester, () => api.returnReads > 0,
        describe: 'the server to be asked');
    await _settle(tester);

    expect(p.inputs.last.easeReturn, isFalse);
    expect(p.inputs.last.pause?.untilIso, '2026-03-06');
    expect(api.applyCalls, greaterThan(0));
  });

  testWidgets('back from a layoff: the card says why, and a tempo too short for '
      'its repeats is an easy run', (tester) async {
    final api = _Api();
    final p = await _pump(tester, api,
        pro: true,
        realEngine: true,
        tempoSteps: _repeatSteps,
        lastPause: (
          startedAt: DateTime(2026, 2, 5, 9),
          endedAt: DateTime(2026, 3, 11, 7),
        ));
    await pumpUntil(tester, () => tester.any(_card),
        describe: 'the adjustment card');
    await _settle(tester);

    expect(api.applies.single.trigger, AutoAdjustTrigger.pauseReturn);
    expect(find.text(p.l10n.planAdjustWhyPauseReturn), findsOneWidget);
    expect(
        find.text(p.l10n.planAdjustLineChanged(
            'Thu, Mar 12', 'Tempo 8.0 km', 'Easy 4.0 km')),
        findsOneWidget);
    expect(
        find.text(p.l10n.planAdjustLineChanged(
            'Sun, Mar 15', 'Long run 14.0 km', 'Long run 7.0 km')),
        findsOneWidget);

    await tester.tap(_keep);
    await pumpUntil(tester, () => !tester.any(_card),
        describe: 'the card to go');
    await _settle(tester);
    expect(api.reverts, ['adj-1']);
    expect(api.applyCalls, 1, reason: 'the week put back is not eased again');
    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets('free, back from a pause: the line names the session as the '
      'repeats that fit make it', (tester) async {
    final api = _Api();
    final p = await _pump(tester, api,
        pro: false,
        realEngine: true,
        tempoSteps: _repeatSteps,
        lastPause: (
          startedAt: DateTime(2026, 2, 28, 9),
          endedAt: DateTime(2026, 3, 11, 7),
        ));
    await pumpUntil(tester, () => tester.any(_freeLine),
        describe: 'the free runner line');
    await _settle(tester);

    expect(
        find.text(p.l10n.planAdjustFreeLine('Thu, Mar 12 · Tempo 8.0 km',
            'Thu, Mar 12 · Tempo 6.0 km', 2)),
        findsOneWidget);
    expect(_card, findsNothing);
    expect(api.applyCalls, 0);
  });

  testWidgets('a plan never resumed gives the engine no pause', (tester) async {
    final api = _Api();
    final p = await _pump(tester, api, pro: false);
    await pumpUntil(tester, () => p.inputs.isNotEmpty,
        describe: 'the engine to be asked');
    await _settle(tester);

    expect(p.inputs.last.pause, isNull);
  });

  testWidgets('a miss the runner already answered: no free line',
      (tester) async {
    final api = _Api();
    final p = await _pump(tester, api,
        pro: false, realEngine: true, missAnswered: true);
    await pumpUntil(tester, () => p.inputs.isNotEmpty,
        describe: 'the engine to be asked');
    await _settle(tester);

    expect(p.engineResult, isNull);
    expect(_freeLine, findsNothing);
    expect(api.applyCalls, 0);
  });

  testWidgets('a re-plan review from Home gives way to the adjustment',
      (tester) async {
    final api = _Api();
    final p = await _pump(tester, api,
        pro: true, openReview: PlanReview.replan);
    await pumpUntil(tester, () => tester.any(_card),
        describe: 'the adjustment card');
    await _settle(tester);

    expect(find.text(p.l10n.planDetailReplanApply), findsNothing);
    expect(find.text(p.l10n.planDetailReplanOnTrack), findsNothing);
    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets('Pro started from the free line: asked again, applied, and '
      'the preview built from the old plan is dropped', (tester) async {
    final api = _Api();
    final p = await _pump(tester, api, pro: false, openMakeUp: true);
    await pumpUntil(tester, () => tester.any(_makeUpPreview(p.l10n)),
        describe: 'the make-up preview');
    expect(_freeLine, findsOneWidget);

    p.buysPro = true;
    await tester.tap(find.byKey(const ValueKey('pro-upsell-link')));
    await pumpUntil(tester, () => tester.any(_card),
        describe: 'the adjustment card');
    await _settle(tester);

    expect(api.applyCalls, 1);
    expect(_freeLine, findsNothing);
    expect(_makeUpPreview(p.l10n), findsNothing);
  });

  testWidgets('Keep the original week says so when nothing could go back',
      (tester) async {
    final api = _Api()..restored = 0;
    final p = await _pump(tester, api, pro: true);
    await pumpUntil(tester, () => tester.any(_card),
        describe: 'the adjustment card');
    await _settle(tester);

    await tester.tap(_keep);
    await pumpUntil(tester, () => !tester.any(_card),
        describe: 'the card to go');
    await _settle(tester);

    expect(find.text(p.l10n.planAdjustKeptNone), findsOneWidget);
    expect(find.text(p.l10n.planAdjustKept), findsNothing);
    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets('Keep the original week says so when only some went back',
      (tester) async {
    final api = _Api()..restored = 1;
    final p = await _pump(tester, api, pro: true);
    await pumpUntil(tester, () => tester.any(_card),
        describe: 'the adjustment card');
    await _settle(tester);

    await tester.tap(_keep);
    await pumpUntil(tester, () => !tester.any(_card),
        describe: 'the card to go');
    await _settle(tester);

    expect(find.text(p.l10n.planAdjustKeptSome(1, 2)), findsOneWidget);
    expect(p.l10n.planAdjustKeptSome(1, 2),
        '1 of 2 runs went back. The others are done, skipped, changed or in the past.');
    expect(find.text(p.l10n.planAdjustKept), findsNothing);
    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets('a server rule refusal is silent', (tester) async {
    final api = _Api(applyErrors: [
      const PostgrestException(message: 'week moved', code: '22023'),
    ]);
    final p = await _pump(tester, api, pro: true);
    await pumpUntil(tester, () => api.applyCalls == 1,
        describe: 'the one apply');
    await _settle(tester);

    expect(_card, findsNothing);
    expect(find.textContaining(p.l10n.planAdjustFailed('').trim()),
        findsNothing);
    expect(p.training.fetches, 1);
  });

  testWidgets('Keep the original week reverts, reloads and drops the card',
      (tester) async {
    final api = _Api();
    final p = await _pump(tester, api, pro: true);
    await pumpUntil(tester, () => tester.any(_card),
        describe: 'the adjustment card');
    await _settle(tester);
    final before = p.training.fetches;
    final changesBefore = p.training.serverChanges.value;

    await tester.tap(_keep);
    await pumpUntil(tester, () => !tester.any(_card),
        describe: 'the card to go once the week is back');
    await _settle(tester);

    expect(api.reverts, ['adj-1']);
    expect(p.training.serverChanges.value, changesBefore + 1,
        reason: 'Today, the home widget and the watches read again');
    expect(p.training.fetches, before + 1);
    expect(api.applyCalls, 1, reason: 'a taken-back adjustment is not re-made');
    expect(find.text(p.l10n.planAdjustKept), findsOneWidget);
    expect(find.byType(MissedWorkoutPromptCard), findsOneWidget);
    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets('an adjustment taken back on an earlier open is not made again',
      (tester) async {
    final api = _Api()
      ..rows.add(PlanAdjustmentRecord(
        id: 'adj-0',
        trigger: _result.trigger.wire,
        weekIndex: _result.weekIndex,
        occurrenceKey: _result.occurrenceKey,
        createdAt: _today.subtract(const Duration(hours: 3)),
        revertedAt: _today.subtract(const Duration(hours: 2)),
        lines: planAdjustmentLinesFromJson(autoAdjustChangesJson(_result)),
      ));
    final p = await _pump(tester, api, pro: true);
    await _settle(tester);

    expect(p.proAsks, 0);
    expect(api.applyCalls, 0);
    expect(_card, findsNothing);
    expect(_freeLine, findsNothing);
    expect(find.byType(MissedWorkoutPromptCard), findsOneWidget);
  });

  testWidgets('a failed revert keeps the card and says so', (tester) async {
    final api = _Api(revertError: Exception('boom'));
    final p = await _pump(tester, api, pro: true);
    await pumpUntil(tester, () => tester.any(_card),
        describe: 'the adjustment card');
    await _settle(tester);

    await tester.tap(_keep);
    await _settle(tester);

    expect(_card, findsOneWidget);
    expect(find.textContaining(p.l10n.planAdjustKeepFailed('').trim()),
        findsOneWidget);
    expect(tester.widget<OutlinedButton>(_keep).onPressed, isNotNull);
    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets('stale: a quiet reload, then the rebuilt result is applied',
      (tester) async {
    final api = _Api(applyErrors: [
      const PostgrestException(message: 'stale', code: 'PADJ3'),
    ]);
    final p = await _pump(tester, api, pro: true);
    await pumpUntil(tester, () => tester.any(_card),
        describe: 'the adjustment card after the reload');
    await _settle(tester);

    expect(api.applyCalls, 2);
    expect(api.applies, hasLength(1));
    expect(p.training.fetches, 3);
    expect(find.textContaining('stale'), findsNothing);
    expect(find.text(p.l10n.planAdjustFailed('')), findsNothing);
  });

  testWidgets('stale twice: it stops, with no card and no banner',
      (tester) async {
    final api = _Api(applyErrors: [
      const PostgrestException(message: 'stale', code: 'PADJ3'),
      const PostgrestException(message: 'stale', code: 'PADJ3'),
      const PostgrestException(message: 'stale', code: 'PADJ3'),
    ]);
    final p = await _pump(tester, api, pro: true);
    await pumpUntil(tester, () => p.training.fetches == 3,
        describe: 'both reloads');
    await _settle(tester);

    expect(api.applyCalls, 2);
    expect(p.training.fetches, 3);
    expect(_card, findsNothing);
    expect(_freeLine, findsNothing);
  });

  testWidgets('another failure is a banner and the plan still stands',
      (tester) async {
    final api = _Api(applyErrors: [
      const PostgrestException(message: 'boom', code: 'XX000'),
    ]);
    final p = await _pump(tester, api, pro: true);
    await pumpUntil(
        tester,
        () => tester.any(find.textContaining(
            p.l10n.planAdjustFailed('').trim())),
        describe: 'the failure banner');
    await _settle(tester);

    expect(api.applyCalls, 1);
    expect(_card, findsNothing);
    expect(find.text('Spring Half'), findsWidgets);
    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets('offline: nothing applied, nothing shown', (tester) async {
    final api = _Api(applyErrors: [Exception('SocketException: failed host lookup')]);
    final p = await _pump(tester, api, pro: true);
    await pumpUntil(tester, () => api.applyCalls == 1,
        describe: 'the one apply');
    await _settle(tester);

    expect(_card, findsNothing);
    expect(_freeLine, findsNothing);
    expect(find.textContaining(p.l10n.planAdjustFailed('').trim()),
        findsNothing);
  });

  testWidgets('a Pro check that fails writes nothing and shows nothing',
      (tester) async {
    final api = _Api();
    final p = await _pump(tester, api, pro: true, proError: Exception('x'));
    await pumpUntil(tester, () => p.proAsks == 1, describe: 'the Pro check');
    await _settle(tester);

    expect(api.applyCalls, 0);
    expect(_card, findsNothing);
    expect(_freeLine, findsNothing);
  });

  testWidgets('not the owner: nothing is read or applied', (tester) async {
    final api = _Api();
    final p = await _pump(tester, api, pro: true, viewerId: 'someone-else');
    await _settle(tester);

    expect(p.proAsks, 0);
    expect(api.applyCalls, 0);
    expect(find.byType(PlanAdjustmentCard), findsNothing);
  });

  testWidgets('no result: no Pro check, no card', (tester) async {
    final api = _Api();
    final p = await _pump(tester, api, pro: true, result: null);
    await _settle(tester);

    expect(p.proAsks, 0);
    expect(api.applyCalls, 0);
    expect(_card, findsNothing);
    expect(_freeLine, findsNothing);
  });

  group('at 1.5x text on a narrow phone', () {
    Future<void> pumpCard(WidgetTester tester,
        {required bool pro, required Locale locale}) async {
      tester.view.physicalSize = const Size(320, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final api = _Api();
      final controller = PlanAdjustmentsController(
        api: api,
        loadPro: () async => pro,
        onChanged: () {},
        onApplyFailed: (_) {},
      );
      addTearDown(controller.dispose);
      await tester.pumpWidget(MaterialApp(
        locale: locale,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: const TextScaler.linear(1.5)),
          child: child!,
        ),
        home: Scaffold(
          body: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: PlanAdjustmentCard(controller: controller, coachTold: true),
          ),
        ),
      ));
      await tester.runAsync(() => controller.sync(
          planId: 'plan-1', now: _today, propose: (_) => _result));
      await tester.pump();
    }

    for (final locale in AppLocalizations.supportedLocales) {
      testWidgets('the applied card does not overflow ($locale)',
          (tester) async {
        await pumpCard(tester, pro: true, locale: locale);
        expect(_card, findsOneWidget);
        expect(_keep, findsOneWidget);
        expect(_coachTold, findsOneWidget);
        expect(tester.takeException(), isNull);
      });

      testWidgets('the free line does not overflow ($locale)', (tester) async {
        await pumpCard(tester, pro: false, locale: locale);
        expect(_freeLine, findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }
  });
}
