import 'package:flutter_test/flutter_test.dart';

import '../lib/plan_adjustment_view.dart';
import 'package:core_models/core_models.dart';

import '../lib/plan_auto_adjust.dart';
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
        String trigger = 'missed_session'}) =>
    PlanAdjustmentRecord(
      id: id,
      trigger: trigger,
      weekIndex: 2,
      occurrenceKey: 'key-$id',
      createdAt: createdAt,
      revertedAt: revertedAt,
      lines: planAdjustmentLinesFromJson(changes ??
          [
            _change('a', _state('2026-03-12', 'tempo', 8000),
                _state('2026-03-13', 'tempo', 8000)),
          ]),
    );

void main() {
  group('planAdjustmentLinesFromJson', () {
    test('classifies a move, a change and both, ordered by the old date', () {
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
      expect(lines[2].after.targetDistanceM, 14000);
    });

    test('leaves out an unreadable entry and one that changed nothing', () {
      final lines = planAdjustmentLinesFromJson([
        'nonsense',
        {'workout_id': 'x', 'before': 3, 'after': null},
        _change('same', _state('2026-03-12', 'easy', 5000),
            _state('2026-03-12', 'easy', 5000)),
        _change('bad-distance', _state('2026-03-12', 'easy', 'far'),
            _state('2026-03-13', 'easy', 5000)),
        _change('timestamp', _state('2026-03-12T00:00:00+00:00', 'easy', 5000),
            _state('2026-03-13', 'easy', 5000)),
        _change('no-kind', _state('2026-03-12', '', 5000),
            _state('2026-03-13', 'easy', 5000)),
        _change('negative', _state('2026-03-12', 'easy', -1),
            _state('2026-03-13', 'easy', 5000)),
        _change('ok', _state('2026-03-12', 'easy', null),
            _state('2026-03-13', 'easy', null)),
      ]);
      expect([for (final l in lines) l.workoutId], ['ok']);
      expect(planAdjustmentLinesFromJson({'not': 'a list'}), isEmpty);
      expect(planAdjustmentLinesFromJson(null), isEmpty);
    });
  });

  test('planAdjustmentLinesFromResult matches the stored form', () {
    const result = AutoAdjustResult(
      trigger: AutoAdjustTrigger.missedLongRun,
      weekIndex: 1,
      occurrenceKey: 'k',
      changes: [
        AutoAdjustChange(
          workoutId: 'a',
          reason: AutoAdjustReason.makeUpLong,
          before: AutoAdjustWorkoutState(
              scheduledDate: '2026-03-14', kind: 'easy', targetDistanceM: 5000),
          after: AutoAdjustWorkoutState(
              scheduledDate: '2026-03-14', kind: 'long', targetDistanceM: 5000),
        ),
      ],
    );
    final fromResult = planAdjustmentLinesFromResult(result).single;
    final fromJson =
        planAdjustmentLinesFromJson(autoAdjustChangesJson(result)).single;
    expect(fromResult.kind, PlanAdjustmentLineKind.changed);
    expect(fromResult.reason, 'make_up_long');
    expect(fromJson.kind, fromResult.kind);
    expect(fromJson.reason, fromResult.reason);
    expect(fromJson.after.kind, 'long');
  });

  group('latestPlanAdjustment', () {
    final now = DateTime(2026, 3, 20, 9);

    test('the newest one, within 14 days and not taken back', () {
      final latest = latestPlanAdjustment([
        _record('old', DateTime(2026, 3, 10)),
        _record('older-reverted', DateTime(2026, 3, 12),
            revertedAt: DateTime(2026, 3, 12, 12)),
        _record('newest', DateTime(2026, 3, 18)),
      ], now);
      expect(latest?.id, 'newest');
    });

    test('a newest one taken back shows nothing, never an older one', () {
      expect(
          latestPlanAdjustment([
            _record('old', DateTime(2026, 3, 10)),
            _record('older', DateTime(2026, 3, 18)),
            _record('reverted', DateTime(2026, 3, 19),
                revertedAt: DateTime(2026, 3, 19, 12)),
          ], now),
          isNull);
    });

    test('the stored change count is kept beside the readable lines', () {
      final row = PlanAdjustmentRow(
        id: 'a',
        planId: 'p',
        userId: 'u',
        trigger: 'missed_session',
        weekIndex: 1,
        occurrenceKey: 'k',
        changes: [
          _change('a', _state('2026-03-12', 'tempo', 8000),
              _state('2026-03-13', 'tempo', 8000)),
          'unreadable',
          _change('same', _state('2026-03-12', 'easy', 5000),
              _state('2026-03-12', 'easy', 5000)),
        ],
        createdAt: DateTime(2026, 3, 18),
      );
      final record = PlanAdjustmentRecord.fromRow(row);
      expect(record.lines, hasLength(1));
      expect(record.changeCount, 3);
      expect(_record('x', DateTime(2026, 3, 18)).changeCount, 1);
    });

    test('the headline change: the long run for a make-up, else the earliest',
        () {
      final lines = planAdjustmentLinesFromJson([
        _change('easy', _state('2026-03-14', 'easy', 6000),
            _state('2026-03-14', 'easy', 4000)),
        _change('long', _state('2026-03-15', 'long', 14000),
            _state('2026-03-15', 'long', 16000)),
      ]);
      final makeUp = headlinePlanAdjustmentChange('missed_long_run', lines);
      expect(makeUp?.line.workoutId, 'long');
      expect(makeUp?.others, 1);
      final other = headlinePlanAdjustmentChange('missed_days', lines);
      expect(other?.line.workoutId, 'easy');
      expect(other?.others, 1);
      expect(
          headlinePlanAdjustmentChange('missed_session', [lines.first])
              ?.others,
          0);
      expect(headlinePlanAdjustmentChange('missed_session', const []), isNull);
    });

    test('14 days is elapsed time, as on web', () {
      final at = DateTime.utc(2026, 3, 20, 9);
      expect(
          latestPlanAdjustment(
                  [_record('in', DateTime.utc(2026, 3, 6, 9, 1))], at)
              ?.id,
          'in');
      expect(
          latestPlanAdjustment([_record('out', DateTime.utc(2026, 3, 6, 9))], at),
          isNull);
    });

    test('none when all are reverted', () {
      expect(
          latestPlanAdjustment([
            _record('reverted', DateTime(2026, 3, 19),
                revertedAt: DateTime(2026, 3, 19, 12)),
          ], now),
          isNull);
    });

    test('a newest one with nothing to show hides the older one too', () {
      expect(
          latestPlanAdjustment([
            _record('older', DateTime(2026, 3, 17)),
            _record('empty', DateTime(2026, 3, 19), changes: const []),
          ], now),
          isNull);
      expect(
          latestPlanAdjustment([
            _record('older', DateTime(2026, 3, 17)),
            _record('unknown', DateTime(2026, 3, 19), trigger: 'new_trigger'),
          ], now),
          isNull);
    });
  });

  test('parseAutoAdjustTrigger knows every stored trigger and no other', () {
    for (final t in AutoAdjustTrigger.values) {
      expect(parseAutoAdjustTrigger(t.wire), t);
    }
    expect(parseAutoAdjustTrigger('new_trigger'), isNull);
  });

  test('planAdjustmentCoversRecentMiss: younger than the prompt look-back', () {
    final now = DateTime(2026, 3, 20, 9);
    expect(kPlanAdjustmentCoversMissDays, 7);
    expect(
        planAdjustmentCoversRecentMiss(
            _record('a', DateTime(2026, 3, 13, 9, 1)), now),
        isTrue);
    expect(
        planAdjustmentCoversRecentMiss(_record('a', DateTime(2026, 3, 13, 9)), now),
        isFalse);
    expect(planAdjustmentCoversRecentMiss(null, now), isFalse);
  });

  group('the break offer and the engine', () {
    const window = (fromIso: '2026-03-01', untilIso: '2026-03-10');

    test('an answered break is the pause', () {
      final pause = answeredBreakPause(
          dismissalLoaded: true,
          offerShowing: false,
          answerWasDismissal: true,
          window: window);
      expect(pause?.fromIso, '2026-03-01');
      expect(pause?.untilIso, '2026-03-10');
    });

    test('no pause while the offer shows, is unknown, or there was none', () {
      expect(
          answeredBreakPause(
              dismissalLoaded: true,
              offerShowing: true,
              answerWasDismissal: true,
              window: window),
          isNull);
      expect(
          answeredBreakPause(
              dismissalLoaded: false,
              offerShowing: false,
              answerWasDismissal: true,
              window: window),
          isNull);
      expect(
          answeredBreakPause(
              dismissalLoaded: true,
              offerShowing: false,
              answerWasDismissal: true,
              window: null),
          isNull);
    });

    test('no pause after a break change the runner accepted', () {
      expect(
          answeredBreakPause(
              dismissalLoaded: true,
              offerShowing: false,
              answerWasDismissal: false,
              window: window),
          isNull);
    });

    test('the plan row gives the pause it was last resumed from', () {
      final pause = storedPlanPause(
          startedAt: DateTime(2026, 3, 1, 9),
          endedAt: DateTime(2026, 3, 12, 18, 30));
      expect(pause?.fromIso, '2026-03-01');
      expect(pause?.untilIso, '2026-03-12');
      final sameDay = storedPlanPause(
          startedAt: DateTime(2026, 3, 1, 9), endedAt: DateTime(2026, 3, 1, 17));
      expect(sameDay?.fromIso, '2026-03-01');
      expect(sameDay?.untilIso, '2026-03-01');
    });

    test('the stored pause is read in local days', () {
      final pause = storedPlanPause(
          startedAt: DateTime(2026, 3, 1, 0, 30).toUtc(),
          endedAt: DateTime(2026, 3, 12, 23, 30).toUtc());
      expect(pause?.fromIso, '2026-03-01');
      expect(pause?.untilIso, '2026-03-12');
    });

    test('a plan never resumed, or dates that run backwards, is no pause', () {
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
              answeredBreak: k);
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

    test('breakAnswerWasDismissal reads the kept marker', () {
      const base = {'plan_id': 'p', 'from': '2026-03-01', 'until': '2026-03-10'};
      expect(breakAnswerWasDismissal({...base, 'answer': 'kept'}), isTrue);
      expect(breakAnswerWasDismissal({...base, 'answer': 'other'}), isFalse);
      expect(breakAnswerWasDismissal(base), isFalse,
          reason: 'no answer (an accepted change, or an old value) is read '
              'as accepted');
      expect(breakAnswerWasDismissal(null), isFalse);
      expect(breakAnswerWasDismissal('x'), isFalse);
    });

    test('the engine inputs: handled keys and answered misses', () {
      expect(
          handledOccurrenceKeys([
            _record('a', DateTime(2026, 3, 1)),
            _record('b', DateTime(2026, 3, 2),
                revertedAt: DateTime(2026, 3, 3)),
          ]),
          {'key-a', 'key-b'});
      expect(
          answeredMissIds([
            PlanWorkoutRow(
                id: 'asked',
                weekId: 'w',
                scheduledDate: DateTime(2026, 3, 8),
                kind: 'long',
                manuallyCompleted: false,
                missedAckAt: DateTime(2026, 3, 9)),
            PlanWorkoutRow(
                id: 'open',
                weekId: 'w',
                scheduledDate: DateTime(2026, 3, 9),
                kind: 'tempo',
                manuallyCompleted: false),
          ]),
          {'asked'});
    });

    test('the revert count: all, some, none', () {
      expect(planAdjustmentRevertOutcome(restored: 2, changed: 2),
          PlanAdjustmentRevertOutcome.all);
      expect(planAdjustmentRevertOutcome(restored: 3, changed: 2),
          PlanAdjustmentRevertOutcome.all);
      expect(planAdjustmentRevertOutcome(restored: 1, changed: 2),
          PlanAdjustmentRevertOutcome.some);
      expect(planAdjustmentRevertOutcome(restored: 0, changed: 2),
          PlanAdjustmentRevertOutcome.none);
    });

    test('a stored distance with two decimals is a number', () {
      final line = planAdjustmentLinesFromJson([
        _change('a', _state('2026-03-12', 'long', 16000.00),
            _state('2026-03-12', 'long', 14000.50)),
      ]).single;
      expect(line.before.targetDistanceM, 16000);
      expect(line.after.targetDistanceM, 14000.5);
    });

    test('a rule or ownership refusal is told from other failures', () {
      expect(planAdjustmentRuleRefusal('22023'), isTrue);
      expect(planAdjustmentRuleRefusal('42501'), isTrue);
      expect(planAdjustmentRuleRefusal('XX000'), isFalse);
      expect(planAdjustmentRuleRefusal(null), isFalse);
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
  });
}
