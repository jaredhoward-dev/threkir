import 'package:flutter_test/flutter_test.dart';

import '../lib/plan_adjustment_view.dart';
import '../lib/plan_auto_adjust.dart';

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
        {DateTime? revertedAt, Object? changes}) =>
    PlanAdjustmentRecord(
      id: id,
      trigger: 'missed_session',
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

    test('reads a timestamp date as its day', () {
      final lines = planAdjustmentLinesFromJson([
        _change('a', _state('2026-03-12T00:00:00+00:00', 'easy', 5000),
            _state('2026-03-13', 'easy', 5000)),
      ]);
      expect(lines.single.before.scheduledDate, '2026-03-12');
    });

    test('leaves out an unreadable entry and one that changed nothing', () {
      final lines = planAdjustmentLinesFromJson([
        'nonsense',
        {'workout_id': 'x', 'before': 3, 'after': null},
        _change('same', _state('2026-03-12', 'easy', 5000),
            _state('2026-03-12', 'easy', 5000)),
        _change('bad-distance', _state('2026-03-12', 'easy', 'far'),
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

    test('the newest one not taken back, within 14 days', () {
      final latest = latestPlanAdjustment([
        _record('old', DateTime(2026, 3, 10)),
        _record('reverted', DateTime(2026, 3, 19),
            revertedAt: DateTime(2026, 3, 19, 12)),
        _record('newest', DateTime(2026, 3, 18)),
      ], now);
      expect(latest?.id, 'newest');
    });

    test('none past 14 days, reverted, or with nothing to show', () {
      expect(
          latestPlanAdjustment([
            _record('stale', DateTime(2026, 3, 5)),
            _record('reverted', DateTime(2026, 3, 19),
                revertedAt: DateTime(2026, 3, 19, 12)),
            _record('empty', DateTime(2026, 3, 19), changes: const []),
          ], now),
          isNull);
      expect(
          latestPlanAdjustment([_record('edge', DateTime(2026, 3, 6, 9))], now)
              ?.id,
          'edge');
    });
  });

  test('planAdjustmentCoversMiss: made on or after the missed day', () {
    final r = _record('a', DateTime(2026, 3, 12));
    expect(planAdjustmentCoversMiss(r, '2026-03-12', '2026-03-11'), isTrue);
    expect(planAdjustmentCoversMiss(r, '2026-03-12', '2026-03-12'), isTrue);
    expect(planAdjustmentCoversMiss(r, '2026-03-12', '2026-03-13'), isFalse);
    expect(planAdjustmentCoversMiss(null, '2026-03-12', '2026-03-11'), isFalse);
  });
}
