import 'package:flutter_test/flutter_test.dart';

import '../lib/plan_adjustment_view.dart';
import '../lib/plan_adjustments_store.dart'
    show PlanAdjustmentRefusal, planAdjustmentRefusal;
import 'package:core_models/core_models.dart';
import 'package:supabase_flutter/supabase_flutter.dart'
    show PostgrestException;

import '../lib/plan_auto_adjust.dart';
import '../lib/plan_bulk_ops.dart' show shiftIsoDate;
import '../lib/plan_break.dart';

Map<String, Object?> _state(String date, String kind, Object? metres) => {
      'scheduled_date': date,
      'kind': kind,
      'target_distance_m': metres,
    };

Map<String, Object?> _change(String id, Map<String, Object?> before,
        Map<String, Object?> after,
        {String reason = 'move_key_session'}) =>
    {
      'workout_id': id,
      'reason': reason,
      'before': before,
      'after': after,
      'restore': {'target_pace_s_per_km': 300},
    };

PlanAdjustmentRecord _record(String id, DateTime createdAt,
        {DateTime? revertedAt,
        Object? changes,
        String? occurrenceKey,
        String trigger = 'missed_session'}) =>
    PlanAdjustmentRecord(
      id: id,
      trigger: trigger,
      weekIndex: 3,
      occurrenceKey: occurrenceKey ?? 'key-$id',
      createdAt: createdAt,
      revertedAt: revertedAt,
      lines: planAdjustmentLinesFromJson(changes ??
          [
            _change('a', _state('2026-03-12', 'tempo', 8000),
                _state('2026-03-13', 'tempo', 8000)),
          ]),
    );

const _pref = {
  'plan_id': 'plan-1',
  'from': '2026-03-01',
  'until': '2026-03-12',
  'answer': 'kept',
};

AutoAdjustPause? _pause(Object? pref,
        {bool loaded = true, bool showing = false}) =>
    answeredBreakPause(
        planId: 'plan-1',
        dismissalLoaded: loaded,
        offerShowing: showing,
        dismissedPref: pref);

/// A plan that began before any pause here.
const _underWay = PlanStart(
    startIso: '2026-01-05',
    todayIso: '2026-03-20',
    trainingDaysIso: []);

/// A plan of three sessions a week from [startIso], whose first day is a
/// rest day, read on its first day unless [todayIso] says otherwise.
PlanStart _startedOver(String startIso,
    {String? todayIso,
    List<String>? trainingDaysIso}) {
  String day(int n) => shiftIsoDate(startIso, n);
  return PlanStart(
      startIso: startIso,
      todayIso: todayIso ?? startIso,
      trainingDaysIso: trainingDaysIso ?? [day(5), day(1), day(3), day(8)]);
}

List<String>? _back(PlanStart plan,
    {AutoAdjustPause? resumed, AutoAdjustPause? kept}) {
  final pause = planPauseForEngine(
      dismissalLoaded: true,
      offerShowing: false,
      resumed: resumed,
      answeredBreak: kept,
      plan: plan);
  return pause == null ? null : [pause.fromIso, pause.untilIso];
}

const _days28 = AutoAdjustPause(fromIso: '2026-02-01', untilIso: '2026-03-01');
const _days27 = AutoAdjustPause(fromIso: '2026-02-02', untilIso: '2026-03-01');

AutoAdjustPause? _enginePause(Object? pref, AutoAdjustPause? resumed) =>
    planPauseForEngine(
        dismissalLoaded: true,
        offerShowing: false,
        resumed: resumed,
        answeredBreak: _pause(pref),
        plan: _underWay);

void main() {
  final now = DateTime.utc(2026, 3, 20, 9);

  test('a stored change becomes a before and after line', () {
    final line = planAdjustmentLinesFromJson([
      _change('w1', _state('2026-03-19', 'tempo', 8000),
          _state('2026-03-21', 'tempo', 8000)),
    ]).single;
    expect(line.workoutId, 'w1');
    expect(line.before.scheduledDate, '2026-03-19');
    expect(line.before.kind, 'tempo');
    expect(line.before.targetDistanceM, 8000);
    expect(line.after.scheduledDate, '2026-03-21');
    expect(line.after.kind, 'tempo');
    expect(line.after.targetDistanceM, 8000);
  });

  test('lines come earliest original day first', () {
    final lines = planAdjustmentLinesFromJson([
      _change('w2', _state('2026-03-22', 'long', 16000),
          _state('2026-03-22', 'long', 14000)),
      _change('w1', _state('2026-03-19', 'tempo', 8000),
          _state('2026-03-21', 'tempo', 8000)),
    ]);
    expect([for (final l in lines) l.workoutId], ['w1', 'w2']);
  });

  test('a change that changed nothing is not a line', () {
    expect(
        planAdjustmentLinesFromJson([
          _change('w1', _state('2026-03-19', 'easy', 5000),
              _state('2026-03-19', 'easy', 5000)),
        ]),
        isEmpty);
  });

  test('a malformed change is left out, the rest kept', () {
    final before = _state('2026-03-19', 'easy', 5000);
    final after = _state('2026-03-19', 'easy', 4000);
    final lines = planAdjustmentLinesFromJson([
      null,
      'x',
      {'workout_id': 7, 'before': before, 'after': after},
      {'workout_id': 'w2', 'before': before},
      _change('w3', _state('19 March', 'easy', 5000), after),
      _change('w4', _state('2026-03-19', '', 5000), after),
      _change('w5', before, _state('2026-03-19', 'easy', -1)),
      _change('w6', before, _state('2026-03-19', 'easy', '4000')),
      _change('w7', _state('2026-03-19T00:00:00+00:00', 'easy', 5000), after),
      _change('w1', before, after),
    ]);
    expect([for (final l in lines) l.workoutId], ['w1']);
    expect(planAdjustmentLinesFromJson(const <String, Object?>{}), isEmpty);
    expect(planAdjustmentLinesFromJson(null), isEmpty);
  });

  test('a workout with no distance keeps null', () {
    final line = planAdjustmentLinesFromJson([
      _change('w1', _state('2026-03-19', 'tempo', 8000),
          _state('2026-03-19', 'rest', null)),
    ]).single;
    expect(line.after.targetDistanceM, isNull);
    expect(line.after.kind, 'rest');
  });

  test('an engine result gives the same lines as its stored form', () {
    const result = AutoAdjustResult(
      trigger: AutoAdjustTrigger.missedLongRun,
      weekIndex: 3,
      occurrenceKey: 'k',
      changes: [
        AutoAdjustChange(
          workoutId: 'w2',
          reason: AutoAdjustReason.makeUpLong,
          before: AutoAdjustWorkoutState(
              scheduledDate: '2026-03-22', kind: 'easy', targetDistanceM: 6000),
          after: AutoAdjustWorkoutState(
              scheduledDate: '2026-03-22', kind: 'long', targetDistanceM: 6000),
        ),
        AutoAdjustChange(
          workoutId: 'w1',
          reason: AutoAdjustReason.dropKeySession,
          before: AutoAdjustWorkoutState(
              scheduledDate: '2026-03-20', kind: 'easy', targetDistanceM: 5000),
          after: AutoAdjustWorkoutState(
              scheduledDate: '2026-03-20', kind: 'easy', targetDistanceM: 5000),
        ),
      ],
    );
    final fromResult = planAdjustmentLinesFromResult(result).single;
    final fromJson =
        planAdjustmentLinesFromJson(autoAdjustChangesJson(result)).single;
    expect(fromResult.workoutId, 'w2');
    expect(fromResult.kind, PlanAdjustmentLineKind.changed);
    expect(fromResult.reason, 'make_up_long');
    expect(fromJson.workoutId, fromResult.workoutId);
    expect(fromJson.kind, fromResult.kind);
    expect(fromJson.reason, fromResult.reason);
    expect(fromJson.before.kind, 'easy');
    expect(fromJson.after.kind, 'long');
    expect(fromJson.after.targetDistanceM, 6000);
  });

  test('only the four known triggers parse', () {
    expect([for (final t in AutoAdjustTrigger.values) t.wire],
        ['missed_session', 'missed_long_run', 'missed_days', 'pause_return']);
    for (final t in AutoAdjustTrigger.values) {
      expect(parseAutoAdjustTrigger(t.wire), t);
    }
    expect(parseAutoAdjustTrigger('weather'), isNull);
  });

  test('the newest adjustment of the last 14 days is shown', () {
    final latest = latestPlanAdjustment([
      _record('old', DateTime.utc(2026, 3, 15, 9)),
      _record('new', DateTime.utc(2026, 3, 18, 9), trigger: 'missed_days'),
    ], now);
    expect(latest?.id, 'new');
    expect(latest?.trigger, 'missed_days');
    expect(latest?.lines, hasLength(1));
    expect(latest?.changeCount, 1);
  });

  test('after Keep the original week no older adjustment takes the card', () {
    expect(
        latestPlanAdjustment([
          _record('old', DateTime.utc(2026, 3, 15, 9)),
          _record('reverted', DateTime.utc(2026, 3, 19, 9), revertedAt: now),
        ], now),
        isNull);
  });

  test('an adjustment 14 days old or older is not shown', () {
    final at = DateTime.utc(2026, 3, 20, 9);
    expect(
        latestPlanAdjustment([_record('a1', DateTime.utc(2026, 3, 6, 9))], at),
        isNull);
    expect(
        latestPlanAdjustment(
            [_record('a1', DateTime.utc(2026, 3, 6, 9, 0, 1))], at)?.id,
        'a1');
  });

  test('a reverted adjustment and no rows show nothing', () {
    expect(
        latestPlanAdjustment(
            [_record('a1', DateTime.utc(2026, 3, 19, 9), revertedAt: now)], now),
        isNull);
    expect(latestPlanAdjustment(const [], now), isNull);
  });

  test(
      'a newest adjustment this build cannot read hides the card, not an '
      'older one', () {
    expect(
        latestPlanAdjustment([
          _record('old', DateTime.utc(2026, 3, 17, 9)),
          _record('new', DateTime.utc(2026, 3, 19, 9), trigger: 'weather'),
        ], now),
        isNull);
    expect(
        latestPlanAdjustment(
            [_record('a1', DateTime.utc(2026, 3, 19, 9), changes: const [])], now),
        isNull);
  });

  test('the stored change count is kept beside the readable lines', () {
    final row = PlanAdjustmentRow(
      id: 'a1',
      planId: 'p',
      userId: 'u',
      trigger: 'missed_session',
      weekIndex: 3,
      occurrenceKey: 'k',
      changes: [
        _change('w1', _state('2026-03-19', 'tempo', 8000),
            _state('2026-03-21', 'tempo', 8000)),
        'unreadable',
        _change('w2', _state('2026-03-19', 'easy', 5000),
            _state('2026-03-19', 'easy', 5000)),
      ],
      createdAt: DateTime.utc(2026, 3, 19, 9),
    );
    final latest =
        latestPlanAdjustment([PlanAdjustmentRecord.fromRow(row)], now);
    expect(latest?.lines, hasLength(1));
    expect(latest?.changeCount, 3);
  });

  test('an adjustment covers the missed prompt for 7 days', () {
    expect(kPlanAdjustmentCoversMissDays, 7);
    PlanAdjustmentRecord? shown(int day) => latestPlanAdjustment(
        [_record('a1', DateTime.utc(2026, 3, day, 9))], now);
    final fresh = shown(14);
    final edge = shown(13);
    final older = shown(12);
    expect(planAdjustmentCoversRecentMiss(fresh, now), isTrue);
    expect(edge, isNotNull);
    expect(planAdjustmentCoversRecentMiss(edge, now), isFalse);
    expect(older, isNotNull);
    expect(planAdjustmentCoversRecentMiss(older, now), isFalse);
    expect(planAdjustmentCoversRecentMiss(null, now), isFalse);
  });

  test('an occurrence already adjusted is handled, reverted or not', () {
    final keys = handledOccurrenceKeys([
      _record('a1', DateTime.utc(2026, 3, 19, 9),
          occurrenceKey: 'k1', revertedAt: now),
      _record('a2', DateTime.utc(2026, 3, 19, 9), occurrenceKey: 'k2'),
    ]);
    expect(keys.contains('k1'), isTrue);
    expect(keys.contains('k2'), isTrue);
    expect(keys.contains('k3'), isFalse);
  });

  test('each server refusal maps to its own state', () {
    expect(
        planAdjustmentRefusal(
            const PostgrestException(message: 'pro_required', code: 'PADJ1')),
        PlanAdjustmentRefusal.proRequired);
    expect(
        planAdjustmentRefusal(
            const PostgrestException(message: 'stale', code: 'PADJ3')),
        PlanAdjustmentRefusal.stale);
    for (final code in ['22023', '42501']) {
      expect(planAdjustmentRuleRefusal(code), isTrue, reason: code);
      expect(
          planAdjustmentRefusal(PostgrestException(message: '', code: code)),
          isNull,
          reason: code);
    }
  });

  test('a network failure and anything unknown is a plain failure', () {
    const timeout = PostgrestException(message: '', code: '57014');
    expect(planAdjustmentRefusal(Exception('Failed to fetch')), isNull);
    expect(planAdjustmentRefusal(timeout), isNull);
    expect(planAdjustmentRuleRefusal(timeout.code), isFalse);
    expect(planAdjustmentRuleRefusal(null), isFalse);
    expect(planAdjustmentRefusal('PADJ1'), isNull);
  });

  test('a rule or ownership refusal is told from other failures', () {
    expect(planAdjustmentRuleRefusal('22023'), isTrue);
    expect(planAdjustmentRuleRefusal('42501'), isTrue);
    expect(planAdjustmentRuleRefusal('57014'), isFalse);
    expect(planAdjustmentRuleRefusal('PADJ1'), isFalse);
    expect(planAdjustmentRuleRefusal(null), isFalse);
  });

  test('the message alone never decides: a Pro refusal is read from the code',
      () {
    const messageOnly = PostgrestException(message: 'pro_required');
    expect(planAdjustmentRefusal(messageOnly), isNull);
    expect(planAdjustmentRuleRefusal(messageOnly.code), isFalse);
  });

  test(
      "the engine's own key for a reverted adjustment still counts as "
      'handled', () {
    final key = autoAdjustKey('plan-1', AutoAdjustTrigger.missedLongRun, 2);
    expect(key, 'missed_long_run:plan-1:w2');
    final keys = handledOccurrenceKeys([
      _record('a1', DateTime.utc(2026, 3, 19, 9),
          occurrenceKey: key, revertedAt: now),
    ]);
    expect(keys.contains(key), isTrue);
    expect(
        keys.contains(
            autoAdjustKey('plan-1', AutoAdjustTrigger.missedLongRun, 3)),
        isFalse);
    expect(
        keys.contains(
            autoAdjustKey('plan-1', AutoAdjustTrigger.missedSession, 2)),
        isFalse);
  });

  test('a break the runner kept the plan through is the pause', () {
    final pause = _pause(_pref);
    expect(pause?.fromIso, '2026-03-01');
    expect(pause?.untilIso, '2026-03-12');
  });

  test('no pause is passed while the break offer shows or loads', () {
    expect(_pause(_pref, showing: true), isNull);
    expect(_pause(_pref, loaded: false), isNull);
  });

  test('a resume outranks an older answered break', () {
    final pause = _enginePause(
        _pref,
        storedPlanPause(
            startedAt: DateTime(2026, 3, 14, 9),
            endedAt: DateTime(2026, 3, 20, 9)));
    expect(pause?.fromIso, '2026-03-14');
    expect(pause?.untilIso, '2026-03-20');
  });

  test('a break kept after the resume outranks it, and the resume wins a tie',
      () {
    final older = _enginePause(
        _pref,
        storedPlanPause(
            startedAt: DateTime(2026, 2, 1, 9),
            endedAt: DateTime(2026, 2, 20, 9)));
    expect(older?.fromIso, '2026-03-01');
    expect(older?.untilIso, '2026-03-12');
    final sameDay = _enginePause(
        _pref,
        storedPlanPause(
            startedAt: DateTime(2026, 3, 5, 9),
            endedAt: DateTime(2026, 3, 12, 9)));
    expect(sameDay?.fromIso, '2026-03-05');
    expect(sameDay?.untilIso, '2026-03-12');
  });

  test('a resume that reads wrong leaves the kept break as the pause', () {
    final pause = _enginePause(
        _pref,
        storedPlanPause(
            startedAt: DateTime(2026, 3, 20, 9),
            endedAt: DateTime(2026, 3, 14, 9)));
    expect(pause?.fromIso, '2026-03-01');
    expect(pause?.untilIso, '2026-03-12');
  });

  test("another plan's break is not this plan's pause", () {
    expect(_pause({..._pref, 'plan_id': 'plan-2'}), isNull);
  });

  test('a pause that reads wrong is no pause', () {
    for (final pref in <Object?>[
      null,
      'x',
      const <Object?>[],
      {..._pref, 'from': 'March'},
      {..._pref, 'until': 12},
      {..._pref, 'from': '2026-03-13'},
    ]) {
      expect(_pause(pref), isNull, reason: '$pref');
    }
  });

  test('an accepted break change, or a pref from before the mark, is no pause',
      () {
    const accepted = {
      'plan_id': 'plan-1',
      'from': '2026-03-01',
      'until': '2026-03-12',
    };
    expect(breakAnswerWasDismissal(accepted), isFalse);
    expect(breakAnswerWasDismissal({...accepted, 'answer': 'changed'}), isFalse);
    expect(breakAnswerWasDismissal(_pref), isTrue);
    for (final bad in <Object?>[
      null,
      'kept',
      const ['kept'],
    ]) {
      expect(breakAnswerWasDismissal(bad), isFalse, reason: '$bad');
    }
    expect(_pause(accepted), isNull);
  });

  test('a resume is still the pause when the last break was accepted', () {
    const accepted = {
      'plan_id': 'plan-1',
      'from': '2026-03-01',
      'until': '2026-03-12',
    };
    final pause = _enginePause(
        accepted,
        storedPlanPause(
            startedAt: DateTime(2026, 3, 14, 9),
            endedAt: DateTime(2026, 3, 20, 9)));
    expect(pause?.fromIso, '2026-03-14');
    expect(pause?.untilIso, '2026-03-20');
  });

  test('every adjustment row gives the engine its key once, reverted or not',
      () {
    expect(
        handledOccurrenceKeys([
          _record('k1', DateTime.utc(2026, 3, 1)),
          _record('k2', DateTime.utc(2026, 3, 2), revertedAt: DateTime.utc(2026, 3, 3)),
          _record('k1', DateTime.utc(2026, 3, 4)),
        ]),
        {'key-k1', 'key-k2'});
    expect(handledOccurrenceKeys(const []), isEmpty);
  });

  test('a long run an adjustment made longer is stretched, reverted or not', () {
    Object change(String id, String kind, double from, double to) =>
        _change(id, _state('2026-03-22', kind, from), _state('2026-03-22', kind, to));
    final at = DateTime.utc(2026, 3, 19);
    expect(
        stretchedLongIds([
          _record('a', at, changes: [change('long-a', 'long', 15000, 17000), change('easy-a', 'easy', 6000, 4000)]),
          _record('b', at, changes: [change('long-b', 'long', 15000, 17000)], revertedAt: at),
          _record('c', at, changes: [change('long-c', 'long', 18000, 16000)]),
        ]),
        {'long-a', 'long-b'});
    expect(stretchedLongIds(const []), isEmpty);
  });

  test('only workouts whose miss was answered are passed as answered', () {
    PlanWorkoutRow workout(String id, DateTime? ack) => PlanWorkoutRow(
        id: id,
        weekId: 'w',
        scheduledDate: DateTime.utc(2026, 3, 17),
        kind: 'easy',
        manuallyCompleted: false,
        missedAckAt: ack);
    expect(
        answeredMissIds([
          workout('w1', DateTime.utc(2026, 3, 18, 10)),
          workout('w2', null),
          workout('w3', DateTime.utc(2026, 3, 19, 10)),
        ]),
        {'w1', 'w3'});
  });

  test('a revert says whether all, some or none of the workouts went back', () {
    expect(planAdjustmentRevertOutcome(restored: 2, changed: 2),
        PlanAdjustmentRevertOutcome.all);
    expect(planAdjustmentRevertOutcome(restored: 3, changed: 2),
        PlanAdjustmentRevertOutcome.all);
    expect(planAdjustmentRevertOutcome(restored: 1, changed: 2),
        PlanAdjustmentRevertOutcome.some);
    expect(planAdjustmentRevertOutcome(restored: 0, changed: 2),
        PlanAdjustmentRevertOutcome.none);
    expect(planAdjustmentRevertOutcome(restored: 0, changed: 0),
        PlanAdjustmentRevertOutcome.none);
  });

  test(
      'the free line leads with the long run for a make-up, else the earliest '
      'change', () {
    final lines = planAdjustmentLinesFromJson([
      _change('w1', _state('2026-03-23', 'easy', 6000),
          _state('2026-03-23', 'easy', 4200)),
      _change('w2', _state('2026-03-28', 'long', 12000),
          _state('2026-03-28', 'long', 13800)),
    ]);
    final makeUp = headlinePlanAdjustmentChange('missed_long_run', lines);
    expect(makeUp?.line.workoutId, 'w2');
    expect(makeUp?.others, 1);
    final other = headlinePlanAdjustmentChange('missed_days', lines);
    expect(other?.line.workoutId, 'w1');
    expect(other?.others, 1);
    final single = headlinePlanAdjustmentChange('missed_session', [lines.first]);
    expect(single?.line.workoutId, 'w1');
    expect(single?.others, 0);
    expect(headlinePlanAdjustmentChange('missed_session', const []), isNull);
  });

  test('stored distances written as 2 dp numerics read as numbers', () {
    final line = planAdjustmentLinesFromJson([
      _change('w1', _state('2026-03-19', 'easy', 6000.00),
          _state('2026-03-19', 'easy', 4200.50)),
    ]).single;
    expect(line.before.targetDistanceM, 6000);
    expect(line.after.targetDistanceM, 4200.5);
  });

  group('phone only', () {
    test('a line says whether the workout moved, changed or both', () {
      final lines = planAdjustmentLinesFromJson([
        _change('c', _state('2026-03-14', 'long', 16000),
            _state('2026-03-15', 'long', 14000)),
        _change('b', _state('2026-03-13', 'tempo', 8000),
            _state('2026-03-13', 'easy', 6000),
            reason: 'drop_key_session'),
        _change('a', _state('2026-03-12', 'easy', 5000),
            _state('2026-03-11', 'easy', 5000)),
      ]);
      expect([for (final l in lines) l.workoutId], ['a', 'b', 'c']);
      expect([
        for (final l in lines) l.kind
      ], [
        PlanAdjustmentLineKind.moved,
        PlanAdjustmentLineKind.changed,
        PlanAdjustmentLineKind.movedAndChanged,
      ]);
      expect(lines[1].reason, 'drop_key_session');
    });

    test('the engine waits for the offer to be answered or ruled out', () {
      expect(
          autoAdjustClearOfBreakOffer(dismissalLoaded: true, offerShowing: false),
          isTrue);
      expect(
          autoAdjustClearOfBreakOffer(dismissalLoaded: true, offerShowing: true),
          isFalse);
      expect(
          autoAdjustClearOfBreakOffer(
              dismissalLoaded: false, offerShowing: false),
          isFalse);
    });

    test('the screen reads adjustments from the start of the day 14 days back',
        () {
      expect(planAdjustmentShownSince(DateTime(2026, 3, 20, 9)),
          DateTime(2026, 3, 6));
      expect(planAdjustmentShownSince(DateTime(2026, 3, 5, 23, 59)),
          DateTime(2026, 2, 19));
    });
  });

  test('the plan row gives the pause it was last resumed from, on any device',
      () {
    final pause = storedPlanPause(
        startedAt: DateTime(2026, 3, 1, 9),
        endedAt: DateTime(2026, 3, 12, 18, 30));
    expect(pause?.fromIso, '2026-03-01');
    expect(pause?.untilIso, '2026-03-12');
    expect(_enginePause(null, pause), same(pause));
    final sameDay = storedPlanPause(
        startedAt: DateTime(2026, 3, 1, 9), endedAt: DateTime(2026, 3, 1, 17));
    expect(sameDay?.fromIso, '2026-03-01');
    expect(sameDay?.untilIso, '2026-03-01');
  });

  test("the stored pause is read in the runner's own days", () {
    final pause = storedPlanPause(
        startedAt: DateTime(2026, 3, 1, 0, 30).toUtc(),
        endedAt: DateTime(2026, 3, 12, 23, 30).toUtc());
    expect(pause?.fromIso, '2026-03-01');
    expect(pause?.untilIso, '2026-03-12');
  });

  test(
      'a plan never resumed, or one whose dates do not read, has no stored '
      'pause', () {
    final at = DateTime(2026, 3, 12, 9);
    expect(storedPlanPause(startedAt: null, endedAt: null), isNull);
    expect(storedPlanPause(startedAt: at, endedAt: null), isNull);
    expect(storedPlanPause(startedAt: null, endedAt: at), isNull);
    expect(
        storedPlanPause(startedAt: at, endedAt: DateTime(2026, 3, 1, 9)),
        isNull);
  });

  test('the engine gets the later of the resume and the kept break', () {
    const resumed =
        AutoAdjustPause(fromIso: '2026-03-14', untilIso: '2026-03-20');
    const kept =
        AutoAdjustPause(fromIso: '2026-03-01', untilIso: '2026-03-10');
    AutoAdjustPause? pick(AutoAdjustPause? r, AutoAdjustPause? k,
            {bool loaded = true, bool showing = false}) =>
        planPauseForEngine(
            dismissalLoaded: loaded,
            offerShowing: showing,
            resumed: r,
            answeredBreak: k,
            plan: _underWay);
    expect(pick(resumed, kept), same(resumed));
    expect(pick(kept, resumed), same(resumed),
        reason: 'a break kept after the resume is the later pause');
    const tie = AutoAdjustPause(fromIso: '2026-03-16', untilIso: '2026-03-20');
    expect(pick(resumed, tie), same(resumed));
    expect(pick(resumed, null), same(resumed));
    expect(pick(null, kept), same(kept));
    expect(pick(null, null), isNull);
    expect(pick(resumed, kept, showing: true), isNull);
    expect(pick(resumed, kept, loaded: false), isNull);
  });

  test(
      'a plan started over after 28 days away is back on its first session', () {
    for (final start in ['2026-03-01', '2026-03-09', '2026-04-20']) {
      final back = ['2026-02-01', shiftIsoDate(start, 1)];
      expect(_back(_startedOver(start), resumed: _days28), back);
    }
  });

  test(
      'a kept break counts for a plan under way, and through the plan row once '
      'it is started over', () {
    for (final kept in [_days27, _days28]) {
      expect(_back(_startedOver('2026-03-01'), kept: kept), isNull);
    }
    expect(_back(_startedOver('2026-02-28'), kept: _days27),
        ['2026-02-02', '2026-03-01']);
    expect(_back(_startedOver('2026-02-28'), kept: _days28),
        ['2026-02-01', '2026-03-01']);
  });

  test('a resume the plan row still holds is kept as it is under 28 days', () {
    expect(_back(_startedOver('2026-03-01'), resumed: _days27),
        ['2026-02-02', '2026-03-01']);
    expect(_back(_startedOver('2026-02-28'), resumed: _days28),
        ['2026-02-01', '2026-03-01']);
  });

  test(
      'the return after a start weeks away waits for the week before its '
      'first session', () {
    List<String>? read(String today) =>
        _back(_startedOver('2026-03-30', todayIso: today), resumed: _days28);
    const back = ['2026-02-01', '2026-03-31'];
    expect(read('2026-03-23'), isNull);
    expect(read('2026-03-24'), back);
    expect(read('2026-04-02'), back);
  });

  test(
      'the server is asked about a pause while its week back is ahead or under '
      'way', () {
    expect(pauseInReach(null, '2026-03-01'), isFalse);
    expect(pauseInReach(_days28, '2026-02-20'), isTrue);
    expect(pauseInReach(_days28, '2026-03-07'), isTrue);
    expect(pauseInReach(_days28, '2026-03-08'), isFalse);
  });

  test('a spent layoff does not cancel a break kept since', () async {
    const kept = AutoAdjustPause(fromIso: '2026-06-01', untilIso: '2026-06-10');
    AutoAdjustPause? choose(AutoAdjustPause? resumed) => planPauseForEngine(
          dismissalLoaded: true,
          offerShowing: false,
          resumed: resumed,
          answeredBreak: kept,
          plan: const PlanStart(
            startIso: '2026-03-01',
            todayIso: '2026-06-10',
            trainingDaysIso: ['2026-03-01'],
          ),
        );
    final back = await returnForEngine(
      pause: choose(_days28),
      pauseIfSpent: choose(null),
      todayIso: '2026-06-10',
      ask: () async => const PlanReturnState(spent: true, easedIds: {'w1'}),
      onError: (e) => fail('$e'),
    );
    expect(back.pause?.untilIso, '2026-06-10');
    expect(back.easeReturn, isTrue);
    expect(back.easedIds, {'w1'});
  });

  test('a server that does not answer stops the easing and nothing else',
      () async {
    final errors = <Object>[];
    Future<EngineReturn> on(String today) => returnForEngine(
          pause: _days28,
          pauseIfSpent: null,
          todayIso: today,
          ask: () async => throw Exception('not deployed'),
          onError: errors.add,
        );
    final back = await on('2026-03-01');
    expect(back.pause, same(_days28));
    expect(back.easeReturn, isFalse);
    expect(errors, hasLength(1));
    expect((await on('2026-03-08')).easeReturn, isTrue);
    expect(errors, hasLength(1), reason: 'out of reach is not asked about');
  });

  test(
      'a resume and a kept break of one layoff give a plan started over one '
      'return', () {
    expect(
        _back(_startedOver('2026-03-09'),
            resumed: _days28,
            kept: const AutoAdjustPause(
                fromIso: '2026-01-30', untilIso: '2026-03-03')),
        ['2026-02-01', '2026-03-10']);
  });

  test('a plan started over with no session left has nothing to ease', () {
    expect(
        _back(_startedOver('2026-03-09', trainingDaysIso: ['2026-03-02']),
            resumed: _days28),
        isNull);
  });
}
