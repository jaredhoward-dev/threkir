import 'package:flutter_test/flutter_test.dart';

import '../lib/exercise_calories.dart';

void main() {
  test('runCalories: 70 kg over 10 km ~= 1.036*70*10', () {
    expect(runCalories(10000, 70), closeTo(kcalPerKgPerKm * 70 * 10, 1e-9));
  });

  test('runCalories: scales linearly with distance', () {
    expect(runCalories(5000, 70), closeTo(runCalories(10000, 70) / 2, 1e-9));
  });

  test('runCalories: missing or non-physical inputs -> 0', () {
    expect(runCalories(null, 70), 0);
    expect(runCalories(10000, null), 0);
    expect(runCalories(0, 70), 0);
    expect(runCalories(10000, 0), 0);
    expect(runCalories(-100, 70), 0);
    expect(runCalories(10000, -5), 0);
  });

  test('gymCalories: 70 kg for 1 h ~= MET*70*1', () {
    expect(gymCalories(3600, 70), closeTo(gymMet * 70, 1e-9));
  });

  test('gymCalories: half the duration -> half the burn', () {
    expect(gymCalories(1800, 70), closeTo(gymCalories(3600, 70) / 2, 1e-9));
  });

  test('gymCalories: missing or non-physical inputs -> 0', () {
    expect(gymCalories(null, 70), 0);
    expect(gymCalories(3600, null), 0);
    expect(gymCalories(0, 70), 0);
    expect(gymCalories(3600, 0), 0);
  });

  test('exerciseCaloriesForDay: sums runs + gym, rounded once', () {
    final total = exerciseCaloriesForDay(
      runs: const [RunForCalories(10000), RunForCalories(5000)],
      gymSessions: const [GymSessionForCalories(3600)],
      weightKg: 70,
    );
    final expected =
        (kcalPerKgPerKm * 70 * 10 + kcalPerKgPerKm * 70 * 5 + gymMet * 70)
            .round();
    expect(total, expected);
  });

  test('exerciseCaloriesForDay: unknown bodyweight -> 0', () {
    expect(
      exerciseCaloriesForDay(
        runs: const [RunForCalories(10000)],
        gymSessions: const [GymSessionForCalories(3600)],
        weightKg: null,
      ),
      0,
    );
  });

  test('exerciseCaloriesForDay: no activities -> 0', () {
    expect(
      exerciseCaloriesForDay(runs: const [], gymSessions: const [], weightKg: 70),
      0,
    );
  });

  test('exerciseCaloriesForDay: ignores rows missing their metric', () {
    expect(
      exerciseCaloriesForDay(
        runs: const [RunForCalories(null)],
        gymSessions: const [GymSessionForCalories(null)],
        weightKg: 70,
      ),
      0,
    );
  });

  test('sessionDisciplineMet: each family maps to its Compendium MET', () {
    expect(sessionDisciplineMet('Hatha Yoga'), 2.3);
    expect(sessionDisciplineMet('Vinyasa flow'), 2.7);
    expect(sessionDisciplineMet('Power yoga'), 4.0);
    expect(sessionDisciplineMet('Hot yoga'), 3.0);
    expect(sessionDisciplineMet('Reformer Pilates'), 2.8);
    expect(sessionDisciplineMet('Tai chi'), 3.3);
    expect(sessionDisciplineMet('Stretching'), 2.3);
    expect(sessionDisciplineMet('HIIT circuit'), 5.0);
    expect(sessionDisciplineMet('ヨガ'), 2.3);
    expect(sessionDisciplineMet('Étirements'), 2.3);
  });

  test('sessionDisciplineMet: a decomposed or unaccented label matches its keyword', () {
    expect(sessionDisciplineMet('E\u0301tirement'), 2.3);
    expect(sessionDisciplineMet('e\u0301tirement doux'), 2.3);
    expect(sessionDisciplineMet('Etirement'), 2.3);
    expect(sessionDisciplineMet('Entrai\u0302nement de forc\u0327a'), 5.0);
    expect(sessionDisciplineMet('\u30d2\u309a\u30e9\u30c6\u30a3\u30b9'), 2.8);
  });

  test('sessionDisciplineMet: a mixed label takes the first family, the lower one', () {
    expect(sessionDisciplineMet('Strength & Mobility'), 2.3);
  });

  test('sessionDisciplineMet: blank, missing or unknown -> the session default', () {
    expect(sessionDisciplineMet(null), sessionDefaultMet);
    expect(sessionDisciplineMet('   '), sessionDefaultMet);
    expect(sessionDisciplineMet('Barre'), sessionDefaultMet);
  });

  test('gymWorkoutMet: a lifting workout is resistance training', () {
    expect(gymWorkoutMet(null), gymMet);
    expect(gymWorkoutMet(const <String, dynamic>{}), gymMet);
    expect(gymWorkoutMet(const {'routine_id': 'r1'}), gymMet);
    expect(gymWorkoutMet(const {'session_plan_id': ''}), gymMet);
    expect(gymWorkoutMet(const {'session_plan_id': 7}), gymMet);
    expect(gymWorkoutMet(const {'session_discipline': 'Yoga'}), gymMet);
  });

  test('gymWorkoutMet: a session takes its discipline, an old one the default', () {
    expect(
      gymWorkoutMet(const {'session_plan_id': 'p1', 'session_discipline': 'Yoga'}),
      2.3,
    );
    expect(gymWorkoutMet(const {'session_plan_id': 'p1'}), sessionDefaultMet);
    expect(
      gymWorkoutMet(const {'session_plan_id': 'p1', 'session_discipline': 3}),
      sessionDefaultMet,
    );
  });

  test('exerciseCaloriesForDay: a yoga session is charged at its own MET', () {
    final total = exerciseCaloriesForDay(
      runs: const [],
      gymSessions: const [
        GymSessionForCalories(3600,
            metadata: {'session_plan_id': 'p1', 'session_discipline': 'Yoga'}),
        GymSessionForCalories(3600, metadata: {'routine_id': 'r1'}),
      ],
      weightKg: 70,
    );
    expect(total, (2.3 * 70 + gymMet * 70).round());
  });
}
