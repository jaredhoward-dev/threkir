import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../lib/exercise_calories.dart';
import '../lib/meal_plan.dart';
import '../lib/nutrition_targets.dart';

/// The Dart reader of `fixtures/nutrition_day_targets_cases.json`: the Dart
/// twins of the nutrition helpers, fed each case's stated inputs, give the
/// answers `private.nutrition_day_targets` and the web helpers give (decisions
/// § 3109). It checks the formulas, not how the screen gathers its inputs.
Map<String, dynamic>? _appTargets(Map<String, dynamic> p) {
  final day = p['day'] as String;
  final plans = (p['plans'] as List).cast<Map<String, dynamic>>();
  final runs = (p['run_distances_m'] as List).cast<num>();
  final gym = (p['gym_sessions'] as List).cast<Map<String, dynamic>>();
  final governing = activeAssignmentForDate([
    for (final a in plans)
      PlanAssignment(
        id: a['id'] as String,
        planId: a['id'] as String,
        startDate: a['start_date'] as String,
        endDate: a['end_date'] as String?,
        status: a['status'] as String,
        createdAt: a['created_at'] as String,
      ),
  ], day);
  double? d(Object? v) => (v as num?)?.toDouble();
  if (governing != null) {
    final a = plans.firstWhere((x) => x['id'] == governing.id);
    final trained = runs.length + gym.length + (p['hidden_activities'] as int) > 0;
    final t = prescribedTargets(
      PlanTargets(
        targetCalories: d(a['target_calories'])!,
        targetProteinG: d(a['target_protein_g']),
        targetCarbsG: d(a['target_carbs_g']),
        targetFatG: d(a['target_fat_g']),
        trainingCalories: d(a['training_calories']),
        trainingCarbsG: d(a['training_carbs_g']),
      ),
      trained,
    );
    if (t == null) return null;
    return {
      'source': 'nutrition_plan',
      'calories': t.calories,
      'protein_g': t.proteinG,
      'carbs_g': t.carbsG,
      'fat_g': t.fatG,
    };
  }
  final weight = d(p['weight_kg']);
  final t = computeNutritionTargets(BodyMetricsInput(
    weightKg: weight,
    heightCm: d(p['height_cm']),
    ageYears: p['age_years'] as int?,
    sex: p['sex'] as String?,
    activityLevel: (p['activity_level'] as String?) ?? 'moderate',
    goal: (p['goal'] as String?) ?? 'maintain',
    exerciseKcal: exerciseCaloriesForDay(
      runs: [for (final r in runs) RunForCalories(r.toDouble())],
      gymSessions: [
        for (final g in gym)
          GymSessionForCalories(d(g['duration_s']), metadata: {
            'session_plan_id': g['session_plan_id'],
            'session_discipline': g['session_discipline'],
          }),
      ],
      weightKg: weight,
    ).toDouble(),
  ));
  if (t == null) return null;
  return {
    'source': 'body_metrics',
    'calories': t.calories,
    'protein_g': t.proteinG,
    'carbs_g': t.carbsG,
    'fat_g': t.fatG,
  };
}

void main() {
  final fixture = jsonDecode(
          File('../../fixtures/nutrition_day_targets_cases.json').readAsStringSync())
      as Map<String, dynamic>;
  for (final c in (fixture['cases'] as List).cast<Map<String, dynamic>>()) {
    test('nutrition target formulas agree with the database: ${c['name']}', () {
      expect(_appTargets(c['input'] as Map<String, dynamic>), c['expect']);
    });
  }
}
