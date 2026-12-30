import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import '../lib/plan_auto_adjust.dart';

const _result = AutoAdjustResult(
  trigger: AutoAdjustTrigger.missedSession,
  weekIndex: 3,
  occurrenceKey: 'missed_session:w-tempo:2031-03-04',
  changes: [
    AutoAdjustChange(
      workoutId: 'w-tempo',
      reason: AutoAdjustReason.moveKeySession,
      before: AutoAdjustWorkoutState(scheduledDate: '2031-03-04', kind: 'tempo', targetDistanceM: 8000),
      after: AutoAdjustWorkoutState(scheduledDate: '2031-03-06', kind: 'tempo', targetDistanceM: 8000),
    ),
    AutoAdjustChange(
      workoutId: 'w-rest',
      reason: AutoAdjustReason.moveKeySession,
      before: AutoAdjustWorkoutState(scheduledDate: '2031-03-06', kind: 'rest', targetDistanceM: null),
      after: AutoAdjustWorkoutState(scheduledDate: '2031-03-04', kind: 'rest', targetDistanceM: null),
    ),
  ],
);

void main() {
  test('autoAdjustChangesJson: writes the keys apply_plan_adjustment reads', () {
    expect(autoAdjustChangesJson(_result), [
      {
        'workout_id': 'w-tempo',
        'reason': 'move_key_session',
        'before': {'scheduled_date': '2031-03-04', 'kind': 'tempo', 'target_distance_m': 8000},
        'after': {'scheduled_date': '2031-03-06', 'kind': 'tempo', 'target_distance_m': 8000},
      },
      {
        'workout_id': 'w-rest',
        'reason': 'move_key_session',
        'before': {'scheduled_date': '2031-03-06', 'kind': 'rest', 'target_distance_m': null},
        'after': {'scheduled_date': '2031-03-04', 'kind': 'rest', 'target_distance_m': null},
      },
    ]);
  });

  test('autoAdjustChangesJson: a rest day keeps target_distance_m as an explicit null', () {
    final rest = autoAdjustChangesJson(_result)[1];
    expect((rest['before'] as Map).containsKey('target_distance_m'), isTrue);
    expect(
      jsonEncode(rest['after']),
      '{"scheduled_date":"2031-03-04","kind":"rest","target_distance_m":null}',
    );
  });

  test('autoAdjustChangesJson: no changes is an empty list', () {
    const empty = AutoAdjustResult(
      trigger: AutoAdjustTrigger.missedSession,
      weekIndex: 3,
      occurrenceKey: 'k',
      changes: [],
    );
    expect(autoAdjustChangesJson(empty), isEmpty);
  });

  test('autoAdjustPlan: proposes nothing for a plan with no weeks', () {
    expect(
      autoAdjustPlan(const AutoAdjustInput(planId: 'p', weeks: [], todayIso: '2031-03-05')),
      isNull,
    );
  });

  test('wire values are the snake_case the server stores', () {
    expect(AutoAdjustTrigger.values.map((t) => t.wire), [
      'missed_session',
      'missed_long_run',
      'missed_days',
      'pause_return',
    ]);
    expect(AutoAdjustReason.values.map((r) => r.wire), [
      'make_up_long',
      'move_key_session',
      'drop_key_session',
      'reduce_after_gap',
      'ramp_after_pause',
    ]);
  });
}
