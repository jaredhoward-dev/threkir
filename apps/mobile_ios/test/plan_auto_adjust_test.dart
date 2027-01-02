import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import '../lib/plan_auto_adjust.dart';
import '../lib/plan_bulk_ops.dart' show shiftIsoDate;
import '../lib/plan_replan.dart';
import '../lib/workout_structure.dart';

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
  List<AutoAdjustResult> applied = const [],
  bool handled = true,
  List<String> answered = const [],
  List<String> doneToday = const [],
  List<String> untimed = const [],
  List<String> removed = const [],
  List<String> revertedKeys = const [],
  Map<String, Object?> structures = const {},
  Map<String, double> secondLongs = const {},
  Map<String, String> moved = const {},
}) {
  final weeks = <ReplanWeek>[];
  for (var i = 0; i < 6; i++) {
    final workouts = <ReplanWorkout>[];
    for (var d = 0; d < _dayKinds.length; d++) {
      final id = 'w${i}d$d';
      if (removed.contains(id)) continue;
      final scheduledDate = shiftIsoDate(_start, i * 7 + d);
      final second = secondLongs[id];
      final kind = i == 5 && d == 6 && !noRace
          ? 'race'
          : second != null
              ? 'long'
              : _dayKinds[d];
      final easy = easyMetres != null && kind == 'easy' ? easyMetres : _dayMetres[d];
      final double? distance = kind == 'race'
          ? 21097
          : kind == 'long'
              ? second ?? (i < longs.length ? longs[i] : 10000)
              : easy;
      final targetDistanceM = untimed.contains(id) ? null : distance;
      var now = AutoAdjustWorkoutState(scheduledDate: scheduledDate, kind: kind, targetDistanceM: targetDistanceM);
      var lengthened = false;
      for (final r in applied) {
        for (final c in r.changes) {
          if (c.workoutId != id) continue;
          expect(c.before.scheduledDate, now.scheduledDate);
          expect(c.before.kind, now.kind);
          expect(c.before.targetDistanceM, now.targetDistanceM);
          now = c.after;
          lengthened = lengthened || _raisesLong(c);
        }
      }
      final date = moved[id] ?? now.scheduledDate;
      final isPast = date.compareTo(today) < 0;
      final isSkipped = skipped.contains(id);
      workouts.add(ReplanWorkout(
        id: id,
        scheduledDate: date,
        kind: now.kind,
        targetDistanceM: now.targetDistanceM,
        completed: (isPast && now.kind != 'rest' && !isSkipped && !missed.contains(id)) || doneToday.contains(id),
        skipped: isSkipped,
        isPast: isPast,
        lengthened: lengthened,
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
  return AutoAdjustInput(
    planId: 'plan-1',
    weeks: weeks,
    todayIso: today,
    pause: pause,
    handledKeys: {
      if (handled)
        for (final r in applied) r.occurrenceKey,
      ...revertedKeys,
    },
    answeredIds: answered.toSet(),
    structures: structures,
  );
}

bool _raisesLong(AutoAdjustChange c) =>
    c.after.kind == 'long' && (c.after.targetDistanceM ?? 0) > (c.before.targetDistanceM ?? 0);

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
    if (_raisesLong(c)) {
      expect(wo.lengthened, isFalse);
      expect(c.after.targetDistanceM! <= (c.before.targetDistanceM! * 1.15).round(), isTrue);
    }
    before += c.before.targetDistanceM ?? 0;
    after += c.after.targetDistanceM ?? 0;
  }
  expect((after * 100).round() <= (before * 100).round(), isTrue);
  final taken = [
    for (final c in result.changes)
      if (c.structureFrom != null) c.structureFrom!,
  ];
  expect(taken.toSet().length, taken.length);
  for (final c in result.changes) {
    if (c.structureFrom == null) continue;
    final week = input.weeks.firstWhere((w) => w.workouts.any((wo) => wo.id == c.workoutId));
    final source = week.workouts.firstWhere((wo) => wo.id == c.structureFrom);
    expect(source.id, isNot(c.workoutId));
    expect(source.scheduledDate.compareTo(input.todayIso) < 0, isTrue);
    expect(source.completed || source.skipped, isFalse);
    expect(source.kind, c.after.kind);
    expect(c.after.kind, isNot(c.before.kind));
    expect(c.after.kind, anyOf('tempo', 'interval', 'marathon_pace'));
  }
  for (final c in result.changes) {
    final nothingToGive = c.before.kind == 'rest' || (c.before.targetDistanceM ?? 0) == 0;
    if (nothingToGive && c.after.kind != c.before.kind) expect(c.after.kind, anyOf('rest', 'easy'));
    expect(_metres(c.after.targetDistanceM), matches(RegExp(r'^(null|\d+(\.\d{1,2})?)$')));
  }
  int weekOf(String id) => input.weeks.firstWhere((w) => w.workouts.any((wo) => wo.id == id)).weekIndex;
  final moved = result.changes.where((c) => c.after.scheduledDate != c.before.scheduledDate).toList();
  final freed = {for (final c in moved) '${weekOf(c.workoutId)} ${c.before.scheduledDate}'};
  for (final c in moved) {
    expect(freed.contains('${weekOf(c.workoutId)} ${c.after.scheduledDate}'), isTrue);
  }
  expect(
    moved.map((c) => c.after.scheduledDate).toList()..sort(),
    moved.map((c) => c.before.scheduledDate).toList()..sort(),
  );
}

String _metres(double? m) {
  if (m == null) return 'null';
  return m == m.roundToDouble() ? m.toStringAsFixed(0) : m.toString();
}

int _weekCents(AutoAdjustInput input, int weekIndex) {
  final week = input.weeks.firstWhere((w) => w.weekIndex == weekIndex);
  return week.workouts.fold(0, (sum, wo) => sum + ((wo.targetDistanceM ?? 0) * 100).round());
}

double _miles(double mi) => (mi * 1609.344 * 100).round() / 100;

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

  test('autoAdjustPlan: the day that takes a missed session names it, so the server copies its paces', () {
    final result = autoAdjustPlan(_plan(today: '2031-03-12', missed: ['w1d1']))!;
    expect(
      [
        for (final c in result.changes) [c.workoutId, c.structureFrom],
      ],
      [
        ['w1d2', 'w1d1'],
      ],
    );
    expect(autoAdjustChangesJson(result), [
      {
        'workout_id': 'w1d2',
        'reason': 'move_key_session',
        'before': {'scheduled_date': '2031-03-12', 'kind': 'easy', 'target_distance_m': 6000},
        'after': {'scheduled_date': '2031-03-12', 'kind': 'tempo', 'target_distance_m': 6000},
        'structure_from': 'w1d1',
      },
    ]);
    final shortDay = autoAdjustPlan(_plan(today: '2031-03-12', missed: ['w1d1'], easyMetres: 9000))!;
    expect(
      [
        for (final c in shortDay.changes) [c.workoutId, c.after.targetDistanceM, c.structureFrom],
      ],
      [
        ['w1d2', 8000, 'w1d1'],
      ],
    );
  });

  test('autoAdjustPlan: a session with steps takes the first day enough of it fits on', () {
    Map<String, Object?> intervals({int rep = 700, int warmup = 1500}) => {
          'warmup': {'distance_m': warmup, 'pace': 'easy'},
          'repeats': {
            'count': 5,
            'distance_m': rep,
            'pace_sec_per_km': 240,
            'recovery_distance_m': 300,
            'recovery_pace': 'jog',
          },
          'cooldown': {'distance_m': 1500, 'pace': 'easy'},
        };
    final input = _plan(today: '2031-03-12', missed: ['w1d1'], structures: {'w1d1': intervals()});
    final result = autoAdjustPlan(input)!;
    _expectServerRules(input, result);
    expect(_summary(result), ['w1d2 move_key_session 2031-03-12 easy 6000 -> 2031-03-12 tempo 6000']);

    final later = _plan(today: '2031-03-12', missed: ['w1d1'], structures: {'w1d1': intervals(rep: 900)});
    final moved = autoAdjustPlan(later)!;
    _expectServerRules(later, moved);
    expect(_summary(moved), ['w1d3 move_key_session 2031-03-13 easy 7000 -> 2031-03-13 tempo 6600']);

    final none = {'w1d1': intervals(rep: 900, warmup: 2500)};
    expect(autoAdjustPlan(_plan(today: '2031-03-12', missed: ['w1d1'], structures: none)), isNull);
    expect(autoAdjustPlan(_plan(today: '2031-03-12', missed: ['w1d1'], untimed: ['w1d1'])), isNull);
  });

  test('autoAdjustPlan: a swap, an easy run, a make-up and an eased week name no session', () {
    final results = [
      autoAdjustPlan(_plan(today: '2031-03-18', missed: ['w1d5', 'w1d6', 'w2d0'])),
      autoAdjustPlan(_plan(
        today: '2031-03-11',
        missed: ['w0d5', 'w0d6', 'w1d0'],
        skipped: ['w1d2', 'w1d3', 'w1d5'],
      )),
      autoAdjustPlan(_plan(today: '2031-03-17', missed: ['w1d6'], longs: [16000, 18000, 15000, 22000, 12000])),
      autoAdjustPlan(_plan(
        today: '2031-03-17',
        pause: const AutoAdjustPause(fromIso: '2031-03-07', untilIso: '2031-03-17'),
      )),
    ];
    expect(
      [for (final r in results) r?.changes.first.reason.wire],
      ['move_key_session', 'drop_key_session', 'make_up_long', 'ramp_after_pause'],
    );
    for (final r in results) {
      expect(r!.changes.every((c) => c.structureFrom == null), isTrue);
      expect(autoAdjustChangesJson(r).every((c) => !c.containsKey('structure_from')), isTrue);
    }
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

  const keySteps = <String, Object?>{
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
  const shortPause = AutoAdjustPause(fromIso: '2031-03-07', untilIso: '2031-03-17');
  const layoffPause = AutoAdjustPause(fromIso: '2031-02-10', untilIso: '2031-03-17');

  AutoAdjustInput edited(AutoAdjustInput base, String id, {String? kind, double? metres, Object? steps}) {
    return AutoAdjustInput(
      planId: base.planId,
      todayIso: base.todayIso,
      pause: base.pause,
      structures: {id: steps},
      weeks: [
        for (final w in base.weeks)
          ReplanWeek(
            weekIndex: w.weekIndex,
            phase: w.phase,
            plannedMetres: w.plannedMetres,
            actualMetres: w.actualMetres,
            isComplete: w.isComplete,
            workouts: [
              for (final wo in w.workouts)
                ReplanWorkout(
                  id: wo.id,
                  scheduledDate: wo.scheduledDate,
                  kind: wo.id == id ? kind ?? wo.kind : wo.kind,
                  targetDistanceM: wo.id == id ? metres ?? wo.targetDistanceM : wo.targetDistanceM,
                  completed: wo.completed,
                  skipped: wo.skipped,
                  isPast: wo.isPast,
                ),
            ],
          ),
      ],
    );
  }

  List<Object?> easedTempo(AutoAdjustPause pause, Object? steps, {double metres = 8000}) {
    final input = edited(_plan(today: '2031-03-17', pause: pause), 'w2d1', metres: metres, steps: steps);
    final result = autoAdjustPlan(input)!;
    _expectServerRules(input, result);
    final i = result.changes.indexWhere((c) => c.workoutId == 'w2d1');
    final after = result.changes[i].after;
    final sent = autoAdjustChangesJson(result)[i]['after']! as Map<String, Object?>;
    return [after.kind, after.targetDistanceM, sent['target_distance_m']];
  }

  test('autoAdjustPlan: an eased key session loses repeats or steady distance, never below half of them', () {
    expect(easedTempo(shortPause, keySteps), ['tempo', 6000, 6800]);
    expect(easedTempo(layoffPause, keySteps), ['easy', 4000, 4000]);
    const steady = <String, Object?>{
      'warmup': {'distance_m': 1000, 'pace': 'easy'},
      'steady': {'distance_m': 6000, 'pace_sec_per_km': 290},
      'cooldown': {'distance_m': 1000, 'pace': 'easy'},
    };
    expect(easedTempo(shortPause, steady), ['tempo', 6800, 6800]);
    expect(easedTempo(layoffPause, steady), ['easy', 4000, 4000]);
    expect(
      easedTempo(layoffPause, const <String, Object?>{
        'steady': {'distance_m': 8000, 'pace_sec_per_km': 290},
      }),
      ['tempo', 4000, 4000],
    );
  });

  test('autoAdjustPlan: an eased key session that cannot be measured by distance is run easy', () {
    final timed = {
      ...keySteps,
      'warmup': {'duration_s': 600, 'pace': 'easy'},
    };
    expect(easedTempo(shortPause, timed), ['easy', 6800, 6800]);
    expect(easedTempo(shortPause, const <String, Object?>{'reps': 5}), ['easy', 6800, 6800]);
  });

  test('autoAdjustPlan: the server is sent the eased distance, which the session is cut to once', () {
    const mile = {'distance_m': 1609.34, 'pace': 'easy'};
    const steps = <String, Object?>{
      'warmup': mile,
      'repeats': {'count': 3, 'distance_m': 1609.34, 'pace_sec_per_km': 240},
      'cooldown': mile,
    };
    expect(easedTempo(shortPause, steps, metres: 8046.72), ['tempo', 6437.37, 6800]);
    expect(shorterSession(steps, 8046.72, 6437.37), isNull);
  });

  test('autoAdjustPlan: an eased easy or long run with steps of its own keeps its kind', () {
    const strides = <String, Object?>{
      'repeats': {'count': 6, 'distance_m': 100},
    };
    final input = _plan(today: '2031-03-17', pause: layoffPause, structures: {'w2d0': strides, 'w2d6': strides});
    final after = {for (final c in autoAdjustPlan(input)!.changes) c.workoutId: c.after};
    expect([after['w2d0']?.kind, after['w2d0']?.targetDistanceM], ['easy', 3000]);
    expect([after['w2d6']?.kind, after['w2d6']?.targetDistanceM], ['long', 10000]);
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

  test('autoAdjustPlan: a race put in a training week is not eased, moved onto or run hard beside', () {
    final back = edited(_plan(today: '2031-03-17', pause: layoffPause), 'w2d3', kind: 'race');
    final result = autoAdjustPlan(back)!;
    _expectServerRules(back, result);
    expect([for (final c in result.changes) c.workoutId], ['w2d0', 'w2d1', 'w2d2', 'w2d5', 'w2d6']);

    final missed = _plan(today: '2031-03-12', missed: ['w1d1']);
    expect(autoAdjustPlan(missed)?.trigger, AutoAdjustTrigger.missedSession);
    expect(autoAdjustPlan(edited(missed, 'w1d3', kind: 'race')), isNull);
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

  test('autoAdjustPlan: a make-up over mile distances keeps two decimals and the same total', () {
    final input = _plan(
      today: '2031-03-17',
      missed: ['w1d6'],
      longs: [16000, 19312.13, 14484.1, 22000, 12000],
      easyMetres: 4988.97,
    );
    final result = autoAdjustPlan(input)!;
    _expectServerRules(input, result);
    expect(_summary(result), [
      'w2d6 make_up_long 2031-03-23 long 14484.1 -> 2031-03-23 long 16657',
      'w2d0 make_up_long 2031-03-17 easy 4988.97 -> 2031-03-17 easy 3000',
      'w2d2 make_up_long 2031-03-19 easy 4988.97 -> 2031-03-19 easy 4805.04',
    ]);
  });

  test('autoAdjustPlan: no mile distance makes a result that adds a hundredth of a metre', () {
    var made = 0;
    for (var long = 6.0; long <= 18; long += 0.5) {
      for (var easy = 2.0; easy <= 8; easy += 0.25) {
        final longs = [16000.0, _miles(long + 3), _miles(long), 22000.0, 12000.0];
        final input = _plan(today: '2031-03-17', missed: ['w1d6'], longs: longs, easyMetres: _miles(easy));
        final result = autoAdjustPlan(input);
        if (result == null) continue;
        made++;
        _expectServerRules(input, result);
        final applied = _plan(
          today: '2031-03-17',
          missed: ['w1d6'],
          longs: longs,
          easyMetres: _miles(easy),
          applied: [result],
        );
        expect(_weekCents(applied, 2), _weekCents(input, 2));
      }
    }
    expect(made, 625);
  });

  test('autoAdjustPlan: missed days own the week, on a second open and after the runner is back', () {
    const missed = ['w1d0', 'w1d1', 'w1d2'];
    final input = _plan(today: '2031-03-13', missed: missed);
    final first = autoAdjustPlan(input)!;
    _expectServerRules(input, first);
    expect(first.occurrenceKey, 'missed_days:plan-1:w1');
    expect(_summary(first), ['w1d6 reduce_after_gap 2031-03-16 long 18000 -> 2031-03-16 long 16000']);

    expect(autoAdjustPlan(_plan(today: '2031-03-13', missed: missed, applied: [first])), isNull);
    expect(autoAdjustPlan(_plan(today: '2031-03-13', missed: missed, applied: [first], handled: false)), isNull);
    final back = _plan(today: '2031-03-14', missed: missed, applied: [first]);
    expect(autoAdjustPlan(back), isNull);
    expect(_weekCents(back, 1) <= _weekCents(input, 1), isTrue);

    final nothingToEase = _plan(today: '2031-03-13', missed: missed, longs: [18000, 18000, 20000, 22000, 12000]);
    expect(autoAdjustPlan(nothingToEase), isNull);
  });

  test('autoAdjustPlan: a long run missed inside missed days is never made up afterwards', () {
    const missed = ['w1d5', 'w1d6', 'w2d0'];
    const longs = <double>[16000, 18000, 15000, 22000, 12000];
    final input = _plan(today: '2031-03-18', missed: missed, longs: longs);
    final first = autoAdjustPlan(input)!;
    _expectServerRules(input, first);
    expect(_summary(first), [
      'w2d1 move_key_session 2031-03-18 tempo 8000 -> 2031-03-19 tempo 8000',
      'w2d2 move_key_session 2031-03-19 easy 6000 -> 2031-03-18 easy 6000',
    ]);
    expect(autoAdjustPlan(_plan(today: '2031-03-18', missed: missed, longs: longs, applied: [first])), isNull);
    for (final today in ['2031-03-19', '2031-03-20', '2031-03-23']) {
      final later = _plan(today: today, missed: missed, longs: longs, applied: [first]);
      expect(autoAdjustPlan(later), isNull);
      expect(_weekCents(later, 2), _weekCents(input, 2));
    }
  });

  test('autoAdjustPlan: a missed long run is made up once, keyed on the week it was missed in', () {
    const missed = ['w1d6'];
    const longs = <double>[16000, 18000, 15000, 15000, 12000];
    final input = _plan(today: '2031-03-17', missed: missed, longs: longs);
    final first = autoAdjustPlan(input)!;
    expect(first.occurrenceKey, 'missed_long_run:plan-1:w1');
    expect(first.weekIndex, 2);

    expect(autoAdjustPlan(_plan(today: '2031-03-23', missed: missed, longs: longs, applied: [first])), isNull);
    final unkeyed = autoAdjustPlan(
      _plan(today: '2031-03-23', missed: missed, longs: longs, applied: [first], handled: false),
    );
    expect(unkeyed?.occurrenceKey ?? first.occurrenceKey, first.occurrenceKey);
    for (final today in ['2031-03-24', '2031-03-30', '2031-03-31']) {
      final later = _plan(today: today, missed: missed, longs: longs, applied: [first], handled: false);
      expect(autoAdjustPlan(later), isNull);
      expect(_weekCents(later, 3), _weekCents(input, 3));
    }
  });

  test('autoAdjustPlan: a handled key lets the next rule through', () {
    const longs = <double>[16000, 18000, 15000, 22000, 12000];
    final start = _plan(today: '2031-03-17', missed: ['w1d6'], longs: longs);
    final madeUp = autoAdjustPlan(start)!;
    final input = _plan(today: '2031-03-19', missed: ['w1d6', 'w2d1'], longs: longs, applied: [madeUp]);
    final second = autoAdjustPlan(input)!;
    _expectServerRules(input, second);
    expect(second.occurrenceKey, 'missed_session:plan-1:w2');
    expect(_summary(second), ['w2d2 move_key_session 2031-03-19 easy 6000 -> 2031-03-19 tempo 6000']);
    final both = _plan(today: '2031-03-19', missed: ['w1d6', 'w2d1'], longs: longs, applied: [madeUp, second]);
    expect(autoAdjustPlan(both), isNull);
    expect(_weekCents(both, 2), _weekCents(start, 2));

    const pause = AutoAdjustPause(fromIso: '2031-03-07', untilIso: '2031-03-17');
    final eased = autoAdjustPlan(_plan(today: '2031-03-17', pause: pause))!;
    expect(autoAdjustPlan(_plan(today: '2031-03-17', pause: pause, applied: [eased])), isNull);
    final afterPause = _plan(today: '2031-03-19', pause: pause, missed: ['w2d1'], applied: [eased]);
    expect(_summary(autoAdjustPlan(afterPause)), [
      'w2d2 move_key_session 2031-03-19 easy 5100 -> 2031-03-19 tempo 5100',
    ]);
  });

  test('autoAdjustPlan: a miss the runner already answered starts nothing', () {
    expect(autoAdjustPlan(_plan(today: '2031-03-12', missed: ['w1d1'], answered: ['w1d1'])), isNull);
    const longs = <double>[16000, 18000, 15000, 22000, 12000];
    expect(autoAdjustPlan(_plan(today: '2031-03-17', missed: ['w1d6'], longs: longs)), isNotNull);
    expect(
      autoAdjustPlan(_plan(today: '2031-03-17', missed: ['w1d6'], longs: longs, answered: ['w1d6'])),
      isNull,
    );
    const days = ['w0d5', 'w0d6', 'w1d0'];
    expect(autoAdjustPlan(_plan(today: '2031-03-11', missed: days, answered: days)), isNull);
  });

  test('autoAdjustPlan: back from a pause on the last day of a week, the seven days back are eased', () {
    final input = _plan(
      today: '2031-03-16',
      pause: const AutoAdjustPause(fromIso: '2031-03-06', untilIso: '2031-03-16'),
    );
    final result = autoAdjustPlan(input)!;
    _expectServerRules(input, result);
    expect(result.occurrenceKey, 'pause_return:plan-1:w1');
    expect(_summary(result), [
      'w1d6 ramp_after_pause 2031-03-16 long 18000 -> 2031-03-16 long 15300',
      'w2d0 ramp_after_pause 2031-03-17 easy 6000 -> 2031-03-17 easy 5100',
      'w2d1 ramp_after_pause 2031-03-18 tempo 8000 -> 2031-03-18 tempo 6800',
      'w2d2 ramp_after_pause 2031-03-19 easy 6000 -> 2031-03-19 easy 5100',
      'w2d3 ramp_after_pause 2031-03-20 easy 7000 -> 2031-03-20 easy 5900',
      'w2d5 ramp_after_pause 2031-03-22 easy 5000 -> 2031-03-22 easy 4200',
    ]);
  });

  test('autoAdjustPlan: a day with no distance never takes a missed session', () {
    final input = _plan(today: '2031-03-12', missed: ['w1d1'], untimed: ['w1d2']);
    final result = autoAdjustPlan(input)!;
    _expectServerRules(input, result);
    expect(_summary(result), ['w1d3 move_key_session 2031-03-13 easy 7000 -> 2031-03-13 tempo 7000']);
    expect(
      autoAdjustPlan(_plan(today: '2031-03-12', missed: ['w1d1'], untimed: ['w1d2', 'w1d3', 'w1d5'])),
      isNull,
    );
    expect(autoAdjustPlan(_plan(today: '2031-03-12', missed: ['w1d1'], easyMetres: 0)), isNull);

    final timedTempo = _plan(
      today: '2031-03-11',
      missed: ['w0d5', 'w0d6', 'w1d0'],
      skipped: ['w1d2', 'w1d3', 'w1d5'],
      untimed: ['w1d1'],
    );
    final eased = autoAdjustPlan(timedTempo)!;
    _expectServerRules(timedTempo, eased);
    expect(_summary(eased), ['w1d1 drop_key_session 2031-03-11 tempo null -> 2031-03-11 easy null']);
  });

  test('autoAdjustPlan: in a week with empty days a session only moves onto a day its partner leaves', () {
    final input = _plan(today: '2031-03-11', missed: ['w0d5', 'w0d6', 'w1d0'], removed: ['w1d2', 'w1d4']);
    final result = autoAdjustPlan(input)!;
    _expectServerRules(input, result);
    expect(_summary(result), [
      'w1d1 move_key_session 2031-03-11 tempo 8000 -> 2031-03-13 tempo 8000',
      'w1d3 move_key_session 2031-03-13 easy 7000 -> 2031-03-11 easy 7000',
    ]);
    final alone = _plan(
      today: '2031-03-11',
      missed: ['w0d5', 'w0d6', 'w1d0'],
      removed: ['w1d2', 'w1d3', 'w1d4', 'w1d5'],
    );
    expect(_summary(autoAdjustPlan(alone)), [
      'w1d1 drop_key_session 2031-03-11 tempo 8000 -> 2031-03-11 easy 8000',
    ]);
  });

  test('autoAdjustPlan: a week put back, in part or whole, is not adjusted again and is not a new miss', () {
    const missed = ['w1d6'];
    const longs = <double>[16000, 18000, 15000, 22000, 12000];
    final start = _plan(today: '2031-03-17', missed: missed, longs: longs);
    final madeUp = autoAdjustPlan(start)!;
    final stillApplied = AutoAdjustResult(
      trigger: madeUp.trigger,
      weekIndex: madeUp.weekIndex,
      occurrenceKey: madeUp.occurrenceKey,
      changes: madeUp.changes.where((c) => c.workoutId == 'w2d0').toList(),
    );
    expect(stillApplied.changes.length, 1);
    for (final today in ['2031-03-18', '2031-03-19', '2031-03-24']) {
      final later = _plan(today: today, missed: missed, longs: longs, applied: [stillApplied]);
      expect(autoAdjustPlan(later), isNull);
      expect(_weekCents(later, 2) <= _weekCents(start, 2), isTrue);
    }

    const days = ['w1d5', 'w1d6', 'w2d0'];
    final swapped = autoAdjustPlan(_plan(today: '2031-03-18', missed: days))!;
    final putBack = _plan(today: '2031-03-18', missed: days, revertedKeys: [swapped.occurrenceKey]);
    expect(autoAdjustPlan(putBack), isNull);
    expect(
      autoAdjustPlan(_plan(today: '2031-03-19', missed: days, revertedKeys: [swapped.occurrenceKey])),
      isNull,
    );
  });

  test('autoAdjustPlan: a plan started over after a layoff has its first week halved once', () {
    const pause = AutoAdjustPause(fromIso: '2031-01-20', untilIso: '2031-03-03');
    final input = _plan(today: '2031-03-03', pause: pause);
    final result = autoAdjustPlan(input)!;
    _expectServerRules(input, result);
    expect(result.weekIndex, 0);
    expect(result.occurrenceKey, 'pause_return:plan-1:w0');
    expect(_summary(result), [
      'w0d0 ramp_after_pause 2031-03-03 easy 6000 -> 2031-03-03 easy 3000',
      'w0d1 ramp_after_pause 2031-03-04 tempo 8000 -> 2031-03-04 tempo 4000',
      'w0d2 ramp_after_pause 2031-03-05 easy 6000 -> 2031-03-05 easy 3000',
      'w0d3 ramp_after_pause 2031-03-06 easy 7000 -> 2031-03-06 easy 3500',
      'w0d5 ramp_after_pause 2031-03-08 easy 5000 -> 2031-03-08 easy 3000',
      'w0d6 ramp_after_pause 2031-03-09 long 16000 -> 2031-03-09 long 8000',
    ]);
    expect(autoAdjustPlan(_plan(today: '2031-03-04', pause: pause, applied: [result])), isNull);
    expect(autoAdjustPlan(_plan(today: '2031-03-04', pause: pause, revertedKeys: [result.occurrenceKey])), isNull);
  });

  test('autoAdjustPlan: a workout already eased for the pause is not eased again', () {
    const pause = AutoAdjustPause(fromIso: '2031-01-20', untilIso: '2031-03-03');
    AutoAdjustResult? eased(Set<String> ids) {
      final input = _plan(today: '2031-03-03', pause: pause);
      return autoAdjustPlan(AutoAdjustInput(
        planId: input.planId,
        weeks: input.weeks,
        todayIso: input.todayIso,
        pause: input.pause,
        easedIds: ids,
      ));
    }

    expect([for (final c in eased({'w0d1', 'w0d6'})!.changes) c.workoutId], ['w0d0', 'w0d2', 'w0d3', 'w0d5']);
    expect(eased({'w0d0', 'w0d1', 'w0d2', 'w0d3', 'w0d5', 'w0d6'}), isNull);
  });

  test('autoAdjustPlan: a return that must not be eased leaves the other rules their turn', () {
    const pause = AutoAdjustPause(fromIso: '2031-01-20', untilIso: '2031-03-03');
    final input = _plan(today: '2031-03-03', pause: pause);
    AutoAdjustResult? run({bool ease = true, Set<String> handled = const {}}) =>
        autoAdjustPlan(AutoAdjustInput(
          planId: input.planId,
          weeks: input.weeks,
          todayIso: input.todayIso,
          pause: input.pause,
          easeReturn: ease,
          handledKeys: handled,
        ));
    final eased = run()!;
    expect(eased.trigger, AutoAdjustTrigger.pauseReturn);
    expect(run(ease: false)?.occurrenceKey, run(handled: {eased.occurrenceKey})?.occurrenceKey);
    expect(run(ease: false)?.trigger, isNot(AutoAdjustTrigger.pauseReturn));
  });

  const makeUpLongs = <double>[16000, 20000, 15000, 17000, 12000];

  test('autoAdjustPlan: a missed long run is dropped the day a later one is run', () {
    AutoAdjustResult? sunday({List<String> doneToday = const [], List<String> skipped = const []}) =>
        autoAdjustPlan(_plan(
          today: '2031-03-23',
          missed: ['w1d6'],
          longs: makeUpLongs,
          doneToday: doneToday,
          skipped: skipped,
        ));
    expect(sunday(doneToday: ['w2d6']), isNull);
    expect(sunday(skipped: ['w2d6'])?.trigger, AutoAdjustTrigger.missedLongRun);
  });

  test('autoAdjustPlan: a long run missed before missed days or a pause is not made up after them', () {
    AutoAdjustResult? sunday(List<String> missed) =>
        autoAdjustPlan(_plan(today: '2031-03-23', skipped: ['w2d6'], longs: makeUpLongs, missed: missed));
    expect(sunday(['w1d6'])?.trigger, AutoAdjustTrigger.missedLongRun);
    expect(sunday(['w1d6', 'w2d1', 'w2d2', 'w2d3']), isNull);

    AutoAdjustResult? saturday(String? pausedFrom) {
      final input = _plan(
        today: '2031-03-22',
        missed: ['w1d6'],
        longs: makeUpLongs,
        pause: pausedFrom == null ? null : AutoAdjustPause(fromIso: pausedFrom, untilIso: '2031-03-21'),
      );
      return autoAdjustPlan(AutoAdjustInput(
        planId: input.planId,
        weeks: input.weeks,
        todayIso: input.todayIso,
        pause: input.pause,
        easeReturn: false,
      ));
    }

    expect(saturday(null)?.trigger, AutoAdjustTrigger.missedLongRun);
    expect(saturday('2031-03-19')?.trigger, AutoAdjustTrigger.missedLongRun);
    expect(saturday('2031-03-18'), isNull);
    expect(saturday('2031-03-14'), isNull);
  });

  test('autoAdjustPlan: a key session is not moved once today was the first session back', () {
    for (final doneToday in [<String>[], ['w2d0']]) {
      final result = autoAdjustPlan(_plan(
        today: '2031-03-17',
        missed: ['w1d3', 'w1d5', 'w1d6'],
        doneToday: doneToday,
      ));
      expect(_summary(result), ['w2d6 reduce_after_gap 2031-03-23 long 20000 -> 2031-03-23 long 16000']);
    }
  });

  test('autoAdjustPlan: no mix of missed days in a fortnight breaks a rule', () {
    const sessions = ['w1d1', 'w1d2', 'w1d3', 'w1d5', 'w1d6', 'w2d0', 'w2d1', 'w2d2', 'w2d3'];
    String dayOf(String id) => shiftIsoDate(_start, int.parse(id[1]) * 7 + int.parse(id[3]));
    final counts = <String, int>{};
    for (var n = 9; n <= 19; n++) {
      final today = shiftIsoDate(_start, n);
      final past = [for (final id in sessions) if (dayOf(id).compareTo(today) < 0) id];
      for (var mask = 0; mask < 1 << past.length; mask++) {
        final missed = [
          for (var i = 0; i < past.length; i++)
            if (mask & (1 << i) != 0) past[i],
        ];
        final input = _plan(today: today, missed: missed, longs: makeUpLongs);
        final result = autoAdjustPlan(input);
        counts.update(result?.trigger.wire ?? 'none', (c) => c + 1, ifAbsent: () => 1);
        if (result == null) continue;
        _expectServerRules(input, result);
        final after = _plan(today: today, missed: missed, longs: makeUpLongs, applied: [result]);
        final hard = {
          for (final w in after.weeks)
            for (final wo in w.workouts)
              if (wo.kind != 'easy' && wo.kind != 'rest' && (wo.completed || !wo.isPast)) wo.scheduledDate,
        };
        for (final d in hard) {
          expect(hard.contains(shiftIsoDate(d, 1)), isFalse, reason: '$today $missed: $d');
        }
        final second = autoAdjustPlan(after);
        expect(second?.occurrenceKey, isNot(result.occurrenceKey));
        if (result.trigger == AutoAdjustTrigger.missedDays) expect(second, isNull);
      }
    }
    expect(counts, {'none': 1165, 'missed_session': 107, 'missed_days': 14, 'missed_long_run': 256});
  });

  const movedDates = {'w1d6': '2031-03-12', 'w1d2': '2031-03-16'};

  test('autoAdjustPlan: a long run already made longer for one miss is not made longer for another', () {
    AutoAdjustInput on(String today, {List<AutoAdjustResult> applied = const [], bool handled = true}) => _plan(
          today: today,
          missed: ['w0d6', 'w1d6'],
          longs: [20000, 18000, 16000, 16000, 12000],
          secondLongs: {'w1d5': 15000, 'w2d5': 12000},
          applied: applied,
          handled: handled,
          moved: applied.isEmpty ? const {} : movedDates,
        );
    final first = autoAdjustPlan(on('2031-03-10'))!;
    expect(_summary(first).first, 'w1d5 make_up_long 2031-03-15 long 15000 -> 2031-03-15 long 17250');
    expect(autoAdjustPlan(on('2031-03-13', applied: [first])), isNull);
    expect(autoAdjustPlan(on('2031-03-13', applied: [first], handled: false)), isNull);
  });

  test('autoAdjustPlan: two missed long runs make the next one longer once, for the longer of them', () {
    final input = _plan(
      today: '2031-03-13',
      missed: ['w0d6', 'w1d6'],
      longs: [17000, 16000, 16000, 16000, 12000],
      secondLongs: {'w1d5': 15000, 'w2d5': 12000},
      moved: movedDates,
    );
    final result = autoAdjustPlan(input)!;
    _expectServerRules(input, result);
    expect(result.occurrenceKey, 'missed_long_run:plan-1:w0');
    expect(_summary(result), [
      'w1d5 make_up_long 2031-03-15 long 15000 -> 2031-03-15 long 17000',
      'w1d2 make_up_long 2031-03-16 easy 6000 -> 2031-03-16 easy 4000',
    ]);
  });

  test('autoAdjustPlan: no mix of moved and missed long runs stretches one twice', () {
    const longIds = ['w0d6', 'w1d5', 'w1d6', 'w2d5'];
    final start = _plan(
      today: _start,
      longs: [20000, 18000, 16000, 16000, 12000],
      secondLongs: {'w1d5': 15000, 'w2d5': 14000},
    );
    final rows = [for (final w in start.weeks) ...w.workouts];
    final counts = <String, int>{};
    for (var moves = 0; moves < 98; moves++) {
      final a = moves % 7;
      final b = moves ~/ 7 % 7;
      final freeFirst = moves >= 49;
      for (var mask = 1; mask < 16; mask++) {
        final missed = {
          for (var i = 0; i < longIds.length; i++)
            if (mask & (1 << i) != 0) longIds[i],
        };
        final now = {
          for (final wo in rows)
            wo.id: AutoAdjustWorkoutState(
                scheduledDate: wo.scheduledDate, kind: wo.kind, targetDistanceM: wo.targetDistanceM),
        };
        final handledKeys = <String>{};
        final lengthened = <String>{};
        final answered = <String>{};
        void expectOnce(String id, String today) {
          final original = rows.firstWhere((wo) => wo.id == id).targetDistanceM!;
          expect(now[id]!.targetDistanceM! <= (original * 1.15).round(), isTrue,
              reason: '$freeFirst $a $b $missed $today $id');
        }

        for (var n = 7; n <= 21; n++) {
          final today = shiftIsoDate(_start, n);
          bool past(String id) => now[id]!.scheduledDate.compareTo(today) < 0;
          void moveTo(String id, int day) {
            final date = shiftIsoDate(_start, int.parse(id[1]) * 7 + day);
            if (past(id) || date.compareTo(today) < 0) return;
            final from = now[id]!;
            final thereId = now.keys.firstWhere((k) => now[k]!.scheduledDate == date);
            final there = now[thereId]!;
            now[thereId] = AutoAdjustWorkoutState(
                scheduledDate: from.scheduledDate, kind: there.kind, targetDistanceM: there.targetDistanceM);
            now[id] = AutoAdjustWorkoutState(
                scheduledDate: date, kind: from.kind, targetDistanceM: from.targetDistanceM);
          }

          if (n == 8 || n == 15) moveTo('w${n ~/ 7}d6', a);
          if (n == 9 || n == 16) moveTo('w${n ~/ 7}d5', b);
          List<ReplanWeek> weeksNow() => [
              for (final w in start.weeks)
                ReplanWeek(
                  weekIndex: w.weekIndex,
                  phase: w.phase,
                  plannedMetres: w.plannedMetres,
                  actualMetres: 0,
                  isComplete: w.isComplete,
                  workouts: [
                    for (final wo in w.workouts)
                      ReplanWorkout(
                        id: wo.id,
                        scheduledDate: now[wo.id]!.scheduledDate,
                        kind: now[wo.id]!.kind,
                        targetDistanceM: now[wo.id]!.targetDistanceM,
                        completed: past(wo.id) && now[wo.id]!.kind != 'rest' && !missed.contains(wo.id),
                        skipped: answered.contains(wo.id),
                        isPast: past(wo.id),
                        lengthened: lengthened.contains(wo.id),
                      ),
                  ],
                ),
              ];
          if (freeFirst) {
            for (final c in replanRemaining(weeks: weeksNow(), today: today).changes) {
              if (c.reason != ReplanReason.makeUpLong) continue;
              expect(lengthened.contains(c.workoutId), isFalse);
              if (answered.isNotEmpty) break;
              final was = now[c.workoutId]!;
              lengthened.add(c.workoutId);
              now[c.workoutId] = AutoAdjustWorkoutState(
                  scheduledDate: was.scheduledDate, kind: was.kind, targetDistanceM: c.toMetres);
              expectOnce(c.workoutId, today);
              counts.update('free', (n) => n + 1, ifAbsent: () => 1);
              answered.addAll(c.makesUp);
            }
          }
          final input = AutoAdjustInput(
            planId: start.planId,
            todayIso: today,
            handledKeys: {...handledKeys},
            answeredIds: {...answered},
            weeks: weeksNow(),
          );
          final result = autoAdjustPlan(input);
          if (result == null) continue;
          _expectServerRules(input, result);
          counts.update(result.trigger.wire, (c) => c + 1, ifAbsent: () => 1);
          for (final c in result.changes) {
            now[c.workoutId] = c.after;
            if (_raisesLong(c)) lengthened.add(c.workoutId);
            if (c.after.kind == 'long') expectOnce(c.workoutId, today);
          }
          handledKeys.add(result.occurrenceKey);
        }
      }
    }
    expect(counts, {'free': 642, 'missed_long_run': 956});
  });

  test('autoAdjustPlan: a long run the free make-up made longer is not made longer again after a move', () {
    List<ReplanWeek> weeks(String today, double next, String otherDay,
        {bool answered = false, bool lengthened = false}) {
      ReplanWorkout wo(String id, String date, String kind, double metres,
              {bool skipped = false, bool lengthened = false}) =>
          ReplanWorkout(
            id: id,
            scheduledDate: date,
            kind: kind,
            targetDistanceM: metres,
            completed: false,
            skipped: skipped,
            isPast: date.compareTo(today) < 0,
            lengthened: lengthened,
          );
      ReplanWeek week(int i, List<ReplanWorkout> workouts) => ReplanWeek(
            weekIndex: i,
            phase: 'build',
            plannedMetres: 60000,
            actualMetres: 0,
            isComplete: i == 0,
            workouts: workouts,
          );
      return [
        week(0, [wo('first', '2026-06-06', 'long', 30000, skipped: answered)]),
        week(1, [
          wo('other', otherDay, 'long', 30000),
          wo('easy', '2026-06-13', 'easy', 12000),
          wo('next', '2026-06-12', 'long', next, lengthened: lengthened),
        ]),
        week(2, [wo('last', '2026-06-20', 'easy', 12000)]),
      ];
    }

    final free = replanRemaining(weeks: weeks('2026-06-08', 20000, '2026-06-14'), today: '2026-06-08').changes.single;
    expect((free.workoutId, free.toMetres), ('next', 23000));
    expect(free.makesUp, ['first']);
    for (final lengthened in [false, true]) {
      final later = weeks('2026-06-11', free.toMetres, '2026-06-10', answered: true, lengthened: lengthened);
      expect(replanRemaining(weeks: later, today: '2026-06-11').changes.map((c) => c.toMetres),
          lengthened ? isEmpty : [26450]);
      final auto =
          autoAdjustPlan(AutoAdjustInput(planId: 'p', weeks: later, todayIso: '2026-06-11', answeredIds: {'first'}));
      expect(auto?.changes.first.after.targetDistanceM, lengthened ? isNull : 26450);
    }
  });
}
