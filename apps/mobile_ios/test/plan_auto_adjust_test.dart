import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import '../lib/plan_auto_adjust.dart';
import '../lib/plan_bulk_ops.dart' show shiftIsoDate;
import '../lib/plan_replan.dart';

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

const _start = '2031-03-03';
const _dayKinds = ['easy', 'tempo', 'easy', 'easy', 'rest', 'easy', 'long'];
const _dayMetres = <double?>[6000, 8000, 6000, 7000, null, 5000, null];

/// Four build weeks, a taper week and a race week from 2031-03-03; workout
/// ids are `w<week>d<day>`. Every past session is done unless `missed`.
/// `noRace` gives six build weeks that end on a long run instead of a race.
AutoAdjustInput _plan({
  required String today,
  List<String> missed = const [],
  List<String> skipped = const [],
  List<double> longs = const [16000, 18000, 20000, 22000, 12000],
  double? easyMetres,
  bool noRace = false,
  AutoAdjustPause? pause,
}) {
  final weeks = <ReplanWeek>[];
  for (var i = 0; i < 6; i++) {
    final workouts = <ReplanWorkout>[];
    for (var d = 0; d < _dayKinds.length; d++) {
      final id = 'w${i}d$d';
      final scheduledDate = shiftIsoDate(_start, i * 7 + d);
      final kind = i == 5 && d == 6 && !noRace ? 'race' : _dayKinds[d];
      final easy = easyMetres != null && kind == 'easy' ? easyMetres : _dayMetres[d];
      final double? targetDistanceM = kind == 'race'
          ? 21097
          : kind == 'long'
              ? (i < longs.length ? longs[i] : 10000)
              : easy;
      final isPast = scheduledDate.compareTo(today) < 0;
      final isSkipped = skipped.contains(id);
      workouts.add(ReplanWorkout(
        id: id,
        scheduledDate: scheduledDate,
        kind: kind,
        targetDistanceM: targetDistanceM,
        completed: isPast && kind != 'rest' && !isSkipped && !missed.contains(id),
        skipped: isSkipped,
        isPast: isPast,
      ));
    }
    weeks.add(ReplanWeek(
      weekIndex: i,
      phase: noRace
          ? 'build'
          : i == 4
              ? 'taper'
              : i == 5
                  ? 'race'
                  : 'build',
      plannedMetres: workouts.fold(0, (sum, wo) => sum + (wo.targetDistanceM ?? 0)),
      actualMetres: 0,
      isComplete: workouts.every((wo) => wo.isPast),
      workouts: workouts,
    ));
  }
  return AutoAdjustInput(planId: 'plan-1', weeks: weeks, todayIso: today, pause: pause);
}

/// The rules `apply_plan_adjustment` refuses a result on.
void _expectServerRules(AutoAdjustInput input, AutoAdjustResult result) {
  final days = [
    for (final w in input.weeks)
      for (final wo in w.workouts) wo.scheduledDate,
  ]..sort();
  final lastDay = days.last;
  expect(result.changes.length, inInclusiveRange(1, 20));
  expect(result.changes.map((c) => c.workoutId).toSet().length, result.changes.length);
  var before = 0.0;
  var after = 0.0;
  for (final c in result.changes) {
    final week = input.weeks.firstWhere((w) => w.workouts.any((wo) => wo.id == c.workoutId));
    final wo = week.workouts.firstWhere((x) => x.id == c.workoutId);
    expect(c.before.scheduledDate, wo.scheduledDate);
    expect(c.before.kind, wo.kind);
    expect(c.before.targetDistanceM, wo.targetDistanceM);
    expect(wo.isPast || wo.completed || wo.skipped, isFalse);
    expect(c.before.scheduledDate.compareTo(input.todayIso) >= 0, isTrue);
    expect(c.after.scheduledDate.compareTo(input.todayIso) >= 0, isTrue);
    expect(week.phase, isNot(anyOf('taper', 'race')));
    expect(c.before.kind, isNot('race'));
    expect(c.after.kind, isNot('race'));
    expect(c.before.scheduledDate, isNot(lastDay));
    expect(c.after.scheduledDate, isNot(lastDay));
    expect(week.workouts.any((x) => x.scheduledDate == c.after.scheduledDate), isTrue);
    before += c.before.targetDistanceM ?? 0;
    after += c.after.targetDistanceM ?? 0;
  }
  expect(after <= before, isTrue);
  final moved = result.changes.where((c) => c.after.scheduledDate != c.before.scheduledDate).toList();
  expect(
    moved.map((c) => c.after.scheduledDate).toList()..sort(),
    moved.map((c) => c.before.scheduledDate).toList()..sort(),
  );
}

String _metres(double? m) => m == null ? 'null' : m.toStringAsFixed(0);

List<String> _summary(AutoAdjustResult? result) {
  return [
    for (final c in result?.changes ?? const <AutoAdjustChange>[])
      '${c.workoutId} ${c.reason.wire} ${c.before.scheduledDate} ${c.before.kind} ${_metres(c.before.targetDistanceM)}'
          ' -> ${c.after.scheduledDate} ${c.after.kind} ${_metres(c.after.targetDistanceM)}',
  ];
}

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

  test('autoAdjustKey: the trigger, the plan and the week', () {
    expect(AutoAdjustTrigger.values.map((t) => autoAdjustKey('plan-1', t, 2)), [
      'missed_session:plan-1:w2',
      'missed_long_run:plan-1:w2',
      'missed_days:plan-1:w2',
      'pause_return:plan-1:w2',
    ]);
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

  test('autoAdjustPlan: a plan run as written is left alone', () {
    expect(autoAdjustPlan(_plan(today: '2031-03-12')), isNull);
  });

  test('autoAdjustPlan: a missed tempo takes a later easy day, at no more than that day held', () {
    final input = _plan(today: '2031-03-12', missed: ['w1d1']);
    final result = autoAdjustPlan(input)!;
    _expectServerRules(input, result);
    expect(result.trigger, AutoAdjustTrigger.missedSession);
    expect(result.weekIndex, 1);
    expect(_summary(result), ['w1d2 move_key_session 2031-03-12 easy 6000 -> 2031-03-12 tempo 6000']);
  });

  test('autoAdjustPlan: a missed session never lands on a skipped day', () {
    final input = _plan(today: '2031-03-12', missed: ['w1d1'], skipped: ['w1d2']);
    final result = autoAdjustPlan(input)!;
    _expectServerRules(input, result);
    expect(_summary(result), ['w1d3 move_key_session 2031-03-13 easy 7000 -> 2031-03-13 tempo 7000']);
  });

  test('autoAdjustPlan: a missed session is let go when the only easy day left is beside the long run', () {
    expect(
      autoAdjustPlan(_plan(today: '2031-03-12', missed: ['w1d1'], skipped: ['w1d2', 'w1d3'])),
      isNull,
    );
  });

  test('autoAdjustPlan: a missed long run is made up from the easy running of the same week', () {
    final input = _plan(today: '2031-03-17', missed: ['w1d6'], longs: [16000, 18000, 15000, 22000, 12000]);
    final result = autoAdjustPlan(input)!;
    _expectServerRules(input, result);
    expect(result.trigger, AutoAdjustTrigger.missedLongRun);
    expect(result.weekIndex, 2);
    expect(_summary(result), [
      'w2d6 make_up_long 2031-03-23 long 15000 -> 2031-03-23 long 17250',
      'w2d0 make_up_long 2031-03-17 easy 6000 -> 2031-03-17 easy 3750',
    ]);
  });

  test('autoAdjustPlan: a long run make-up that would add distance is not offered', () {
    final input = _plan(
      today: '2031-03-17',
      missed: ['w1d6'],
      longs: [16000, 18000, 15000, 22000, 12000],
      easyMetres: 3000,
    );
    expect(autoAdjustPlan(input), isNull);
  });

  test('autoAdjustPlan: after missed days the first session back swaps with an easy day', () {
    final input = _plan(today: '2031-03-11', missed: ['w0d5', 'w0d6', 'w1d0']);
    final result = autoAdjustPlan(input)!;
    _expectServerRules(input, result);
    expect(result.trigger, AutoAdjustTrigger.missedDays);
    expect(result.weekIndex, 1);
    expect(_summary(result), [
      'w1d1 move_key_session 2031-03-11 tempo 8000 -> 2031-03-12 tempo 8000',
      'w1d2 move_key_session 2031-03-12 easy 6000 -> 2031-03-11 easy 6000',
    ]);
  });

  test('autoAdjustPlan: after missed days the long run goes no further than the last one done', () {
    final input = _plan(today: '2031-03-18', missed: ['w1d5', 'w1d6', 'w2d0']);
    final result = autoAdjustPlan(input)!;
    _expectServerRules(input, result);
    expect(result.trigger, AutoAdjustTrigger.missedDays);
    expect(_summary(result), [
      'w2d1 move_key_session 2031-03-18 tempo 8000 -> 2031-03-19 tempo 8000',
      'w2d2 move_key_session 2031-03-19 easy 6000 -> 2031-03-18 easy 6000',
      'w2d6 reduce_after_gap 2031-03-23 long 20000 -> 2031-03-23 long 16000',
    ]);
  });

  test('autoAdjustPlan: after missed days a key session with no easy day to swap with is run easy', () {
    final input = _plan(
      today: '2031-03-11',
      missed: ['w0d5', 'w0d6', 'w1d0'],
      skipped: ['w1d2', 'w1d3', 'w1d5'],
    );
    final result = autoAdjustPlan(input)!;
    _expectServerRules(input, result);
    expect(_summary(result), ['w1d1 drop_key_session 2031-03-11 tempo 8000 -> 2031-03-11 easy 8000']);
  });

  test('autoAdjustPlan: a week or more without a session is left to the break offer', () {
    const missed = ['w1d0', 'w1d1', 'w1d2', 'w1d3', 'w1d5', 'w1d6', 'w2d0'];
    expect(autoAdjustPlan(_plan(today: '2031-03-18', missed: missed)), isNull);
  });

  test('autoAdjustPlan: back from a pause of a week or more, the week back is eased', () {
    final input = _plan(
      today: '2031-03-17',
      missed: ['w0d5', 'w0d6', 'w1d0', 'w1d1', 'w1d2', 'w1d3', 'w1d5', 'w1d6'],
      pause: const AutoAdjustPause(fromIso: '2031-03-07', untilIso: '2031-03-17'),
    );
    final result = autoAdjustPlan(input)!;
    _expectServerRules(input, result);
    expect(result.trigger, AutoAdjustTrigger.pauseReturn);
    expect(result.weekIndex, 2);
    expect(_summary(result), [
      'w2d0 ramp_after_pause 2031-03-17 easy 6000 -> 2031-03-17 easy 5100',
      'w2d1 ramp_after_pause 2031-03-18 tempo 8000 -> 2031-03-18 tempo 6800',
      'w2d2 ramp_after_pause 2031-03-19 easy 6000 -> 2031-03-19 easy 5100',
      'w2d3 ramp_after_pause 2031-03-20 easy 7000 -> 2031-03-20 easy 5900',
      'w2d5 ramp_after_pause 2031-03-22 easy 5000 -> 2031-03-22 easy 4200',
      'w2d6 ramp_after_pause 2031-03-23 long 20000 -> 2031-03-23 long 17000',
    ]);
  });

  test('autoAdjustPlan: a layoff halves the week back, and a pause under a week is not a pause', () {
    const missed = ['w0d0', 'w0d1', 'w0d2', 'w0d3', 'w0d5', 'w0d6', 'w1d0', 'w1d1', 'w1d2', 'w1d3', 'w1d5', 'w1d6'];
    final layoff = _plan(
      today: '2031-03-17',
      missed: missed,
      pause: const AutoAdjustPause(fromIso: '2031-02-10', untilIso: '2031-03-17'),
    );
    final result = autoAdjustPlan(layoff)!;
    _expectServerRules(layoff, result);
    expect(_summary(result), [
      'w2d0 ramp_after_pause 2031-03-17 easy 6000 -> 2031-03-17 easy 3000',
      'w2d1 ramp_after_pause 2031-03-18 tempo 8000 -> 2031-03-18 tempo 4000',
      'w2d2 ramp_after_pause 2031-03-19 easy 6000 -> 2031-03-19 easy 3000',
      'w2d3 ramp_after_pause 2031-03-20 easy 7000 -> 2031-03-20 easy 3500',
      'w2d5 ramp_after_pause 2031-03-22 easy 5000 -> 2031-03-22 easy 3000',
      'w2d6 ramp_after_pause 2031-03-23 long 20000 -> 2031-03-23 long 10000',
    ]);
    final short = _plan(
      today: '2031-03-12',
      pause: const AutoAdjustPause(fromIso: '2031-03-08', untilIso: '2031-03-12'),
    );
    expect(autoAdjustPlan(short), isNull);
  });

  test('autoAdjustPlan: a taper week is never changed', () {
    expect(autoAdjustPlan(_plan(today: '2031-04-02', missed: ['w4d1'])), isNull);
    expect(autoAdjustPlan(_plan(today: '2031-04-03', missed: ['w4d0', 'w4d1', 'w4d2'])), isNull);
    final back = _plan(
      today: '2031-04-01',
      missed: ['w3d0', 'w3d1', 'w3d2', 'w3d3', 'w3d5', 'w3d6', 'w4d0'],
      pause: const AutoAdjustPause(fromIso: '2031-03-24', untilIso: '2031-04-01'),
    );
    expect(autoAdjustPlan(back), isNull);
  });

  test('autoAdjustPlan: the workout on the last day of the plan is never changed', () {
    final input = _plan(
      today: '2031-04-07',
      noRace: true,
      missed: ['w3d5', 'w3d6', 'w4d0', 'w4d1', 'w4d2', 'w4d3', 'w4d5', 'w4d6'],
      pause: const AutoAdjustPause(fromIso: '2031-03-28', untilIso: '2031-04-07'),
    );
    final result = autoAdjustPlan(input)!;
    _expectServerRules(input, result);
    expect(result.weekIndex, 5);
    expect(_summary(result), [
      'w5d0 ramp_after_pause 2031-04-07 easy 6000 -> 2031-04-07 easy 5100',
      'w5d1 ramp_after_pause 2031-04-08 tempo 8000 -> 2031-04-08 tempo 6800',
      'w5d2 ramp_after_pause 2031-04-09 easy 6000 -> 2031-04-09 easy 5100',
      'w5d3 ramp_after_pause 2031-04-10 easy 7000 -> 2031-04-10 easy 5900',
      'w5d5 ramp_after_pause 2031-04-12 easy 5000 -> 2031-04-12 easy 4200',
    ]);
  });

  test('autoAdjustPlan: the same miss gives the same key on a second open and on a later day', () {
    final first = autoAdjustPlan(_plan(today: '2031-03-12', missed: ['w1d1']))!;
    final again = autoAdjustPlan(_plan(today: '2031-03-12', missed: ['w1d1']))!;
    final nextDay = autoAdjustPlan(_plan(today: '2031-03-13', missed: ['w1d1']))!;
    expect(again.occurrenceKey, first.occurrenceKey);
    expect(again.trigger, first.trigger);
    expect(again.weekIndex, first.weekIndex);
    expect(_summary(again), _summary(first));
    expect(first.occurrenceKey, 'missed_session:plan-1:w1');
    expect(nextDay.occurrenceKey, first.occurrenceKey);
    expect(_summary(nextDay), ['w1d3 move_key_session 2031-03-13 easy 7000 -> 2031-03-13 tempo 7000']);
  });
}
