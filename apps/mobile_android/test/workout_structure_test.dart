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

  test('structureAfterTargetEdit gives every shared case its answer', () {
    final edits = _cases('target_edits');
    expect(edits.length, greaterThanOrEqualTo(15));
    TargetEdit side(Map<String, dynamic> x) => (
          kind: x['kind'] as String,
          distanceM: (x['distance_m'] as num?)?.toDouble(),
          paceSecPerKm: (x['pace_sec_per_km'] as num?)?.toInt(),
        );
    for (final c in edits) {
      expect(
        structureAfterTargetEdit(c['structure'],
                from: side(c['from'] as Map<String, dynamic>),
                to: side(c['to'] as Map<String, dynamic>))
            ?.toJson(),
        c['expect'],
        reason: c['name'] as String,
      );
      expect(
        targetEditCutsExtra(c['structure'],
            from: side(c['from'] as Map<String, dynamic>),
            to: side(c['to'] as Map<String, dynamic>)),
        c['cuts'] ?? false,
        reason: c['name'] as String,
      );
    }
    expect(['tempo', 'walk_run', 'race', 'easy', 'rest'].map(kindTakesSteps),
        [true, true, true, false, false]);
  });

  test('shorterSession gives every shared case its answer', () {
    final cases = _cases('shorter_sessions');
    expect(cases.length, greaterThanOrEqualTo(25));
    for (final c in cases) {
      final got = shorterSession(
        c['structure'],
        (c['full_m'] as num?)?.toDouble(),
        (c['room_m'] as num).toDouble(),
      );
      expect(
        got == null
            ? null
            : {
                'distance_m': got.distanceM,
                'structure': got.structure?.toJson(),
              },
        c['expect'],
        reason: c['name'] as String,
      );
    }
  });

  test('shorterSession never lengthens a generated session or changes its pace',
      () {
    final plan = generatePlan(GeneratePlanInput(
      goalEvent: GoalEvent.distanceHalf,
      recent5kSec: 1500,
      startDate: DateTime(2026, 6, 7),
      daysPerWeek: 5,
    ));
    num metres(Map<String, dynamic>? part, [String key = 'distance_m']) =>
        (part?[key] as num?) ?? 0;
    final sessions = [
      for (final week in plan.weeks)
        for (final wo in week.workouts)
          if (const {
            WorkoutKind.tempo,
            WorkoutKind.interval,
            WorkoutKind.marathonPace,
          }.contains(wo.kind))
            wo,
    ];
    expect(sessions.map((wo) => wo.kind).toSet(), hasLength(3));
    var shortened = 0;
    for (final wo in sessions) {
      final full = wo.targetDistanceM ?? 0;
      final steps = wo.structure!;
      for (var room = 100.0; room <= full + 1000; room += 100) {
        final got = shorterSession(steps.toJson(), full, room);
        if (got == null) continue;
        expect(got.distanceM, lessThanOrEqualTo(room < full ? room : full));
        if (got.distanceM == full) continue;
        shortened++;
        final s = got.structure!;
        expect(workoutStructureError(s.toJson()), isNull);
        expect([s.warmup, s.cooldown], [steps.warmup, steps.cooldown]);
        final reps = metres(s.repeats, 'count') *
            (metres(s.repeats) + metres(s.repeats, 'recovery_distance_m'));
        expect(
            metres(s.warmup) + metres(s.cooldown) + reps + metres(s.steady),
            got.distanceM);
        expect((s.repeats ?? s.steady)!['pace_sec_per_km'],
            wo.targetPaceSecPerKm);
      }
    }
    expect(shortened, greaterThan(20));
  });

  test('resizedEasyRun gives every shared case its answer', () {
    final cases = _cases('easy_runs');
    expect(cases.length, greaterThanOrEqualTo(35));
    for (final c in cases) {
      final got = resizedEasyRun(
        c['structure'],
        fullM: (c['full_m'] as num?)?.toDouble(),
        newM: (c['new_m'] as num).toDouble(),
        paceSecPerKm: c['pace_sec_per_km'] as int?,
      );
      expect(got?.toJson(), c['expect'], reason: c['name'] as String);
      final again = resizedEasyRun(
        c['expect'],
        fullM: (c['new_m'] as num).toDouble(),
        newM: (c['new_m'] as num).toDouble(),
        paceSecPerKm: c['pace_sec_per_km'] as int?,
      );
      expect(again?.toJson(), c['expect'],
          reason: '${c['name']}: a second resize changes nothing');
    }
  });

  test(
      'a resized run adds up to its new distance and is never a harder share than a fifth or its own',
      () {
    num metres(Map<String, dynamic>? part, [String key = 'distance_m']) =>
        (part?[key] as num?) ?? 0;
    num extra(WorkoutStructure s) =>
        metres(s.repeats, 'count') *
            (metres(s.repeats) + metres(s.repeats, 'recovery_distance_m')) +
        metres(s.steady);
    double total(WorkoutStructure s) =>
        ((metres(s.warmup) + extra(s) + metres(s.cooldown)) * 100).round() /
        100;
    var kept = 0;
    for (final warmup in [3000, 6300.5, 16093.44]) {
      for (final count in [0, 2, 6, 10]) {
        for (final finish in [0, 1609.34, 5000]) {
          for (final cooldown in [0, 500, 4000]) {
            final run = WorkoutStructure(
              warmup: {'distance_m': warmup, 'pace': 'easy'},
              repeats: count == 0
                  ? null
                  : {
                      'count': count,
                      'distance_m': 100,
                      'recovery_distance_m': 100,
                      'recovery_pace': 'jog',
                    },
              steady: finish == 0
                  ? null
                  : {'distance_m': finish, 'pace_sec_per_km': 290},
              cooldown: cooldown == 0
                  ? null
                  : {'distance_m': cooldown, 'pace': 'easy'},
            );
            final was = total(run);
            for (var scale = 30; scale <= 130; scale += 5) {
              final to = (was * scale).round() / 100;
              final got = resizedEasyRun(run.toJson(),
                  fullM: was, newM: to, paceSecPerKm: 330);
              if (got == null) continue;
              kept++;
              expect(workoutStructureError(got.toJson()), isNull);
              expect(total(got), to);
              expect(extra(got), lessThanOrEqualTo(extra(run)));
              final share = extra(run) / was;
              expect(extra(got) / to,
                  lessThanOrEqualTo((share > 0.2 ? share : 0.2) + 1e-9));
            }
          }
        }
      }
    }
    expect(kept, greaterThan(1000));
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
    const tempo = {
      'warmup': {'distance_m': 1500, 'pace': 'easy'},
      'steady': {'distance_m': 5000, 'pace_sec_per_km': 270},
    };
    expect(readWorkoutStructure(tempo), isA<WorkoutStructure>());
    expect(readWorkoutStructure(tempo)!.toJson(), tempo);
  });
}
