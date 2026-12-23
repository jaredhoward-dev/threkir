// Mirrors apps/web/src/lib/training/plan_advice.test.ts — keep in lockstep.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../lib/plan_advice.dart';
import '../lib/training.dart';

void main() {
  test('weekAdviceKind: race, taper and graduation weeks read their phase', () {
    expect(weekAdviceKind('race', ['race']), WeekAdviceKind.race);
    expect(weekAdviceKind('taper', ['long']), WeekAdviceKind.taper);
    expect(weekAdviceKind('graduation', ['walk_run']), WeekAdviceKind.graduation);
  });

  test('weekAdviceKind: a walk-run week asks the runner to take the walk breaks',
      () {
    expect(weekAdviceKind('build', ['walk_run', 'rest']),
        WeekAdviceKind.walkBreaks);
  });

  test('weekAdviceKind: a week holding two long runs is a back-to-back weekend',
      () {
    expect(weekAdviceKind('build', ['long', 'easy', 'long']),
        WeekAdviceKind.backToBack);
    expect(weekAdviceKind('peak', ['long', 'long']), WeekAdviceKind.backToBack);
  });

  test(
      'weekAdviceKind: a stored step_back key reads as a step-back week, below the phase lines',
      () {
    expect(weekAdviceKind('build', ['long', 'easy'], advice: 'step_back'),
        WeekAdviceKind.stepBack);
    expect(weekAdviceKind('base', ['easy'], advice: 'step_back'),
        WeekAdviceKind.stepBack);
    expect(weekAdviceKind('taper', ['long'], advice: 'step_back'),
        WeekAdviceKind.taper);
    expect(weekAdviceKind('build', ['easy'], advice: 'unknown'), isNull);
  });

  test('weekAdviceKind: an ordinary build week has no advice', () {
    expect(weekAdviceKind('build', ['long', 'easy']), isNull);
    expect(weekAdviceKind('base', ['easy']), isNull);
    expect(weekAdviceKind('peak', const <String>[]), isNull);
  });

  test('workoutAdviceKind: a long run set by time with no pace is time on feet',
      () {
    expect(
        workoutAdviceKind(
            kind: 'long', targetDistanceM: 20000, targetDurationSeconds: 10800),
        WorkoutAdviceKind.timeOnFeet);
    expect(
        workoutAdviceKind(
            kind: 'long',
            targetDistanceM: 20000,
            targetDurationSeconds: 10800,
            targetPaceSecPerKm: 360),
        WorkoutAdviceKind.long);
    expect(workoutAdviceKind(kind: 'long', targetDistanceM: 20000),
        WorkoutAdviceKind.long);
  });

  test('workoutAdviceKind: a race past the marathon is an ultra race', () {
    expect(workoutAdviceKind(kind: 'race', targetDistanceM: 50000),
        WorkoutAdviceKind.ultraRace);
    expect(workoutAdviceKind(kind: 'race', targetDistanceM: 42195),
        WorkoutAdviceKind.race);
    expect(workoutAdviceKind(kind: 'race'), WorkoutAdviceKind.race);
  });

  test(
      'workoutAdviceKind: the other kinds keep their own advice, recovery reads as easy',
      () {
    expect(workoutAdviceKind(kind: 'recovery'), WorkoutAdviceKind.easy);
    expect(workoutAdviceKind(kind: 'easy'), WorkoutAdviceKind.easy);
    expect(workoutAdviceKind(kind: 'tempo'), WorkoutAdviceKind.tempo);
    expect(workoutAdviceKind(kind: 'interval'), WorkoutAdviceKind.interval);
    expect(workoutAdviceKind(kind: 'marathon_pace'),
        WorkoutAdviceKind.marathonPace);
    expect(workoutAdviceKind(kind: 'walk_run'), WorkoutAdviceKind.walkRun);
    expect(workoutAdviceKind(kind: 'rest'), WorkoutAdviceKind.rest);
  });

  test(
      'generatePlan: an ultra plan reads back-to-back weekends and time-on-feet long runs from its rows',
      () {
    final plan = generatePlan(GeneratePlanInput(
      goalEvent: GoalEvent.custom,
      goalDistanceM: 100000,
      startDate: DateTime(2026, 11, 1),
      daysPerWeek: 5,
      recent5kSec: 1500,
    ));
    final kinds = [
      for (final w in plan.weeks)
        weekAdviceKind(planPhaseDbValue(w.phase),
            [for (final x in w.workouts) workoutKindDbValue(x.kind)]),
    ];
    expect(kinds, contains(WeekAdviceKind.backToBack));
    expect(kinds.last, WeekAdviceKind.race);
    WorkoutAdviceKind adviceOf(GeneratedWorkout x) => workoutAdviceKind(
          kind: workoutKindDbValue(x.kind),
          targetDistanceM: x.targetDistanceM,
          targetDurationSeconds: x.targetDurationSeconds,
          targetPaceSecPerKm: x.targetPaceSecPerKm,
        );
    final all = plan.weeks.expand((w) => w.workouts);
    expect(adviceOf(all.firstWhere((x) => x.kind == WorkoutKind.long)),
        WorkoutAdviceKind.timeOnFeet);
    expect(adviceOf(all.firstWhere((x) => x.kind == WorkoutKind.race)),
        WorkoutAdviceKind.ultraRace);
  });

  test(
      'generatePlan: stores step_back on exactly the base, build and peak weeks the cadence steps back',
      () {
    for (final masters in [false, true]) {
      for (final goal in [
        (GoalEvent.distanceFull, null),
        (GoalEvent.custom, 100000.0),
      ]) {
        final plan = generatePlan(GeneratePlanInput(
          goalEvent: goal.$1,
          goalDistanceM: goal.$2,
          startDate: DateTime(2026, 11, 2),
          daysPerWeek: 5,
          recent5kSec: 1500,
          extraRecovery: masters,
        ));
        for (final w in plan.weeks) {
          final expected = (w.phase == PlanPhase.base ||
                  w.phase == PlanPhase.build ||
                  w.phase == PlanPhase.peak) &&
              isStepBackWeek(w.weekIndex, masters);
          expect(w.advice, expected ? 'step_back' : null,
              reason: 'week ${w.weekIndex}');
          if (expected) {
            expect(
                weekAdviceKind(planPhaseDbValue(w.phase),
                    [for (final x in w.workouts) workoutKindDbValue(x.kind)],
                    advice: w.advice),
                WeekAdviceKind.stepBack);
          }
        }
        expect(plan.weeks.any((w) => w.advice == 'step_back'), isTrue);
      }
    }
  });

  test('startsBackToBack: only a long run holding the stored key', () {
    expect(startsBackToBack(kind: 'long', advice: 'back_to_back'), isTrue);
    expect(startsBackToBack(kind: 'easy', advice: 'back_to_back'), isFalse);
    expect(startsBackToBack(kind: 'long', advice: null), isFalse);
    expect(startsBackToBack(kind: 'long'), isFalse);
    expect(startsBackToBack(kind: 'long', advice: 'unknown'), isFalse);
  });

  test(
      'generatePlan: marks exactly the first of two consecutive long runs, and no other plan',
      () {
    final fixture = jsonDecode(
        File('../../fixtures/plan_back_to_back_cases.json')
            .readAsStringSync()) as Map<String, dynamic>;
    for (final c in (fixture['cases'] as List).cast<Map<String, dynamic>>()) {
      final input = c['input'] as Map<String, dynamic>;
      final days = generatePlan(GeneratePlanInput(
        goalEvent: goalEventFromDb(input['goal_event'] as String),
        goalDistanceM: (input['goal_distance_m'] as num?)?.toDouble(),
        startDate: DateTime.parse(fixture['start_date'] as String),
        daysPerWeek: input['days_per_week'] as int,
        recent5kSec: input['recent_5k_sec'] as int?,
        age: input['age'] as int?,
        beginnerWalkRun: input['beginner_walk_run'] as bool? ?? false,
      )).weeks.expand((w) => w.workouts).toList();
      final marked = [
        for (var i = 0; i < days.length; i++)
          if (days[i].advice != null) i,
      ];
      expect(marked, c['first_days'], reason: c['name'] as String);
      for (final i in marked) {
        expect(
            startsBackToBack(
                kind: workoutKindDbValue(days[i].kind),
                advice: days[i].advice),
            isTrue);
        expect(days[i + 1].kind, WorkoutKind.long);
      }
    }
  });
}
