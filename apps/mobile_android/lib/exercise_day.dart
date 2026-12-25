import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart' show isPlausibleRunDuration;
import 'package:flutter/foundation.dart';

import 'diary_day.dart';
import 'exercise_calories.dart';

/// Split the `activities` view rows falling inside `[start, end)` local time
/// into the inputs the exercise-calorie and hydration add-ons consume.
///
/// Mobile-only glue, and deliberately not a parity pair: web resolves the same
/// day by pushing the window down to PostgREST as `fetchRuns` /
/// `fetchGymWorkouts` bounds and reducing the two results in `dayExercise`
/// (`nutrition/day_exercise.ts`), which answers unread when either failed. This bucketing exists only because mobile reads
/// the day from one merged view (`fetchActivitiesBetween`) and splits it by
/// kind client-side, so there is no TS twin for it to drift from.
///
/// Match on [ActivityRow.kindRun] / [ActivityRow.kindLift], never on a bare
/// string: the view's gym branch emits `lift`, so a filter written against
/// `'gym'` silently matched nothing and every strength session contributed
/// zero calories and zero hydration minutes.
///
/// Lives here rather than in either consuming screen: `nutrition_screen` and
/// `nutrition_targets_screen` both need it, and a pure reduction parked in one
/// of them makes a widget file a library for the other (decisions § 695).
({List<RunForCalories> runs, List<GymSessionForCalories> gym, double seconds})
    exerciseInputsForDay(
  List<ActivityRow> activities,
  DateTime start,
  DateTime end,
) {
  var seconds = 0.0;
  final runs = <RunForCalories>[];
  final gym = <GymSessionForCalories>[];
  for (final a in activities) {
    if (a.kind != ActivityRow.kindRun && a.kind != ActivityRow.kindLift) {
      continue;
    }
    final at = a.startedAt.toLocal();
    if (at.isBefore(start) || !at.isBefore(end)) continue;
    final durationS = (a.summary['duration_s'] as num?)?.toDouble();
    if (durationS != null && isPlausibleRunDuration(durationS)) {
      seconds += durationS;
    }
    if (a.kind == ActivityRow.kindRun) {
      runs.add(RunForCalories((a.summary['distance_m'] as num?)?.toDouble()));
    } else {
      // The view's lift summary projects `session_plan_id` and
      // `session_discipline` under their metadata names, so it reads as the
      // bag `gymWorkoutMet` expects (migration 20280220130500).
      gym.add(GymSessionForCalories(durationS, metadata: a.summary));
    }
  }
  return (runs: runs, gym: gym, seconds: seconds);
}

/// What a day's runs and gym sessions add to its goals: whole active minutes
/// for water, burned kcal for calories (decisions § 134).
typedef DayExercise = ({int minutes, int kcal});

/// The [DayExercise] of [window], or null when it could not be read. Null is
/// not zero: a goal built without it leaves the workouts out, so the caller
/// has to say so. The phone's own run and gym stores cannot stand in, since
/// neither knows of a workout logged elsewhere and not pulled yet.
Future<DayExercise?> readDayExercise(
  ApiClient api,
  DiaryWindow window,
  double? weightKg,
) async {
  try {
    final activities =
        await api.fetchActivitiesBetween(from: window.start, to: window.end);
    final day = exerciseInputsForDay(activities, window.start, window.end);
    return (
      minutes: (day.seconds / 60).round(),
      kcal: exerciseCaloriesForDay(
        runs: day.runs,
        gymSessions: day.gym,
        weightKg: weightKg,
      ),
    );
  } catch (e) {
    debugPrint('exercise_day: workouts read failed: $e');
    return null;
  }
}
