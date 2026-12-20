import 'dart:convert';
import 'dart:io';

import 'package:core_models/core_models.dart' show PlanWorkoutRow;
import 'package:flutter_test/flutter_test.dart';

import '../lib/plan_workout_steps.dart';
import '../lib/starter_plans.dart';
import '../lib/training.dart';
import '../lib/workout_structure.dart';

/// The Dart reader of `fixtures/workout_structure_cases.json`, which web's
/// `workout_structure.test.ts` and the database's
/// `workout_structure_error_test.sql` answer too.
final Map<String, dynamic> _fixture = jsonDecode(
  File('../../fixtures/workout_structure_cases.json').readAsStringSync(),
) as Map<String, dynamic>;

List<Map<String, dynamic>> _cases(String key) =>
    (_fixture[key] as List).cast<Map<String, dynamic>>();

PlanWorkoutRow _row({
  Object? structure,
  String kind = 'interval',
  double? distanceM,
  int? durationS,
  int? pace,
}) =>
    PlanWorkoutRow(
      id: 'w',
      weekId: 'wk',
      scheduledDate: DateTime(2026, 10, 14),
      kind: kind,
      targetDistanceM: distanceM,
      targetDurationSeconds: durationS,
      targetPaceSecPerKm: pace,
      structure: structure,
      manuallyCompleted: false,
    );

void main() {
  test('every shape in use is accepted, by the write rule and the read rule',
      () {
    for (final c in _cases('valid')) {
      expect(workoutStructureError(c['structure']), isNull, reason: c['name']);
      expect(workoutStructureError(c['structure'], stored: true), isNull,
          reason: c['name']);
    }
  });

  test('every broken shape is refused with its reason', () {
    for (final c in _cases('invalid')) {
      expect(workoutStructureError(c['structure']), c['error'],
          reason: c['name']);
      final stored =
          c.containsKey('stored_error') ? c['stored_error'] : c['error'];
      expect(workoutStructureError(c['structure'], stored: true), stored,
          reason: c['name']);
      expect(readWorkoutStructure(c['structure']) == null, stored != null,
          reason: c['name']);
    }
  });

  test('every starter plan passes', () {
    var seen = 0;
    for (final starter in starterPlans) {
      final plan = instantiateStarter(starter.id, DateTime(2026, 6, 7))!;
      for (final week in plan.weeks) {
        for (final wo in week.workouts) {
          if (wo.structure != null) seen++;
          expect(workoutStructureError(wo.structure?.toJson()), isNull);
        }
      }
    }
    expect(seen, greaterThan(30));
  });

  test('unknownPaceWord names only a word no client can pace', () {
    expect(['easy', 'jog', 'walk', 'zippy', null, 360].map(unknownPaceWord),
        [null, null, null, 'zippy', null, null]);
  });

  const tempo = {
    'warmup': {'distance_m': 1500, 'pace': 'easy'},
    'steady': {'distance_m': 5000, 'pace_sec_per_km': 270},
    'cooldown': {'distance_m': 1500, 'pace': 'easy'},
  };
  const reps = {
    'repeats': {
      'count': 6,
      'duration_s': 180,
      'recovery_duration_s': 120,
      'recovery_pace': 'jog',
    },
  };
  Map<String, dynamic>? after(Object? s, (String, double?) from,
          (String, double?) to) =>
      structureAfterTargetEdit(
        s,
        from: (kind: from.$1, distanceM: from.$2),
        to: (kind: to.$1, distanceM: to.$2),
      )?.toJson();

  test('an edit that leaves kind and distance alone keeps the steps', () {
    const at = ('interval', 9000.0);
    expect(after(reps, at, at), reps);
    expect(after(reps, at, ('interval', null)), reps);
  });

  test('a new distance moves the steady part, and clears steps it cannot fit',
      () {
    const from = ('tempo', 8000.0);
    expect(after(tempo, from, ('tempo', 10000)), {
      ...tempo,
      'steady': {'distance_m': 7000, 'pace_sec_per_km': 270},
    });
    expect(after(tempo, from, ('tempo', 3000)), isNull);
    expect(after(reps, ('interval', 9000), ('interval', 10000)), isNull);
    expect(
        after({
          ...tempo,
          'warmup': {'duration_s': 600, 'pace': 'easy'},
        }, from, ('tempo', 10000)),
        isNull);
  });

  test('a new kind clears the steps, and broken steps are never kept', () {
    const from = ('tempo', 8000.0);
    for (final kind in ['easy', 'interval', 'race', 'rest']) {
      expect(after(tempo, from, (kind, 8000)), isNull);
    }
    expect(after([1], from, from), isNull);
    expect(['tempo', 'walk_run', 'race', 'easy', 'rest'].map(kindTakesSteps),
        [true, true, true, false, false]);
  });

  group('expandPlanWorkoutSteps', () {
    test('no stored shape throws, and a broken one runs the plain target', () {
      for (final c in [..._cases('valid'), ..._cases('invalid')]) {
        final steps = expandPlanWorkoutSteps(
            _row(structure: c['structure'], distanceM: 8000, pace: 300));
        expect(steps, isNotEmpty, reason: c['name']);
        if (readWorkoutStructure(c['structure']) == null) {
          expect(steps.single.targetDistanceMetres, 8000, reason: c['name']);
        }
      }
    });

    test('a duration alone is one timed step, graded only with a pace', () {
      final bare =
          expandPlanWorkoutSteps(_row(kind: 'easy', durationS: 1800)).single;
      expect(bare.targetDurationSec, 1800);
      expect(bare.open, isFalse);
      expect(bare.gradesPace, isFalse);
      expect(
          expandPlanWorkoutSteps(_row(kind: 'easy', durationS: 1800, pace: 345))
              .single
              .gradesPace,
          isTrue);
    });

    test('nothing but a note is one open step, and a rest day is none', () {
      expect(expandPlanWorkoutSteps(_row(kind: 'easy')).single.open, isTrue);
      expect(expandPlanWorkoutSteps(_row(kind: 'rest')), isEmpty);
    });

    test("a race's goal time is not how long to run", () {
      expect(
          expandPlanWorkoutSteps(_row(kind: 'race', durationS: 3000))
              .single
              .open,
          isTrue);
    });

    test('a step with an unknown pace word is not graded on the default', () {
      final steps = expandPlanWorkoutSteps(_row(structure: {
        'warmup': {'distance_m': 1500, 'pace': 'zippy'},
        'steady': {'distance_m': 5000, 'pace_sec_per_km': 300},
      }));
      expect(steps.first.unknownPace, 'zippy');
      expect(steps.first.gradesPace, isFalse);
      expect(steps.last.gradesPace, isTrue);
    });
  });

  test('WorkoutStructure still writes the parts it was read from', () {
    expect(readWorkoutStructure(tempo), isA<WorkoutStructure>());
    expect(readWorkoutStructure(tempo)!.toJson(), tempo);
  });
}
