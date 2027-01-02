import 'dart:io';

import 'package:api_client/api_client.dart';
import 'package:flutter_test/flutter_test.dart';

import '../lib/diary_day.dart';
import '../lib/exercise_calories.dart';
import '../lib/exercise_day.dart';
import '../lib/local_gym_store.dart';
import '../lib/offline_sync_store.dart' show SyncState;

/// The day reduction behind the nutrition exercise add-on. Moved here with the
/// helper when it left `screens/nutrition_screen.dart` (decisions § 695) —
/// these cases never needed a screen mounted, which is why they were pulled
/// out of the widget path in the first place.
StoredGymWorkout _workout(int seconds,
        {SyncState state = SyncState.synced, String? title}) =>
    StoredGymWorkout(
      row: {
        'id': 'g1',
        'title': title,
        'started_at': DateTime(2026, 8, 12, 18).toUtc().toIso8601String(),
        'duration_s': seconds,
      },
      sets: const [],
      syncState: state,
    );

void main() {
  test('a gym workout changes its day when the account has the change', () {
    final gym = LocalGymStore();
    final days = AccountWorkoutDays(runs: null, gym: gym);
    void hold(StoredGymWorkout? workout) =>
        workout == null ? gym.rowsById.clear() : gym.rowsById['g1'] = workout;

    hold(_workout(1800, state: SyncState.pendingCreate));
    expect(days.takeChanged(), isEmpty);
    hold(_workout(1800));
    expect(days.takeChanged(), {'2026-08-12'});
    for (final state in [SyncState.pendingUpdate, SyncState.pendingDelete]) {
      hold(_workout(3600, state: state));
      expect(days.takeChanged(), isEmpty, reason: '$state');
    }
    hold(_workout(1800, title: 'Named'));
    expect(days.takeChanged(), isEmpty);
    hold(_workout(3600));
    expect(days.takeChanged(), {'2026-08-12'});
    hold(null);
    expect(days.takeChanged(), {'2026-08-12'});
  });

  group('exerciseInputsForDay', () {
    ActivityRow row(String kind, DateTime at, Map<String, dynamic> summary) =>
        ActivityRow(id: kind, kind: kind, startedAt: at, summary: summary);

    final start = DateTime(2026, 7, 24);
    final end = DateTime(2026, 7, 25);

    test('a gym workout counts toward the day, under its real kind', () {
      final day = exerciseInputsForDay([
        row(ActivityRow.kindLift, DateTime(2026, 7, 24, 18),
            {'duration_s': 3600}),
      ], start, end);

      expect(day.gym.length, 1);
      expect(day.gym.single.durationS, 3600);
      expect(day.seconds, 3600);
      expect(day.runs, isEmpty);
    });

    test('a follow-along session carries its discipline to the MET', () {
      final day = exerciseInputsForDay([
        row(ActivityRow.kindLift, DateTime(2026, 7, 24, 18), {
          'duration_s': 3600,
          'session_plan_id': 'p1',
          'session_discipline': 'Hatha yoga',
        }),
      ], start, end);

      expect(gymWorkoutMet(day.gym.single.metadata), sessionDisciplineMet('yoga'));
      expect(gymWorkoutMet(day.gym.single.metadata), lessThan(gymMet));
    });

    test("'gym' is not a kind the view emits and must not be matched", () {
      final day = exerciseInputsForDay(
        [row('gym', DateTime(2026, 7, 24, 18), {'duration_s': 3600})],
        start,
        end,
      );
      expect(day.gym, isEmpty);
      expect(day.seconds, 0);
    });

    test('runs carry distance, meals are ignored entirely', () {
      final day = exerciseInputsForDay([
        row(ActivityRow.kindRun, DateTime(2026, 7, 24, 7),
            {'duration_s': 1800, 'distance_m': 5000}),
        row(ActivityRow.kindMeal, DateTime(2026, 7, 24, 12), {'duration_s': 60}),
      ], start, end);

      expect(day.runs.single.distanceM, 5000);
      expect(day.gym, isEmpty);
      expect(day.seconds, 1800, reason: 'the meal must not add to the total');
    });

    test('the window is half-open — yesterday and tomorrow are excluded', () {
      final day = exerciseInputsForDay([
        row(ActivityRow.kindRun, DateTime(2026, 7, 23, 23, 59),
            {'duration_s': 600}),
        row(ActivityRow.kindLift, end, {'duration_s': 600}),
        row(ActivityRow.kindRun, DateTime(2026, 7, 24, 23, 59),
            {'duration_s': 600}),
      ], start, end);

      expect(day.seconds, 600);
      expect(day.runs.length, 1);
      expect(day.gym, isEmpty);
    });

    // Issue #1300 § 5: a 12,333-hour row still counts as a run that day, but
    // adds no active minutes to the hydration goal.
    test('a duration past the ten-day bound adds no active seconds', () {
      final day = exerciseInputsForDay([
        row(ActivityRow.kindRun, DateTime(2026, 7, 24, 7),
            {'duration_s': 44400094, 'distance_m': 2000}),
        row(ActivityRow.kindRun, DateTime(2026, 7, 24, 18),
            {'duration_s': 1800, 'distance_m': 5000}),
      ], start, end);
      expect(day.runs.length, 2);
      expect(day.seconds, 1800);
    });

    test('a missing duration contributes zero rather than throwing', () {
      final day = exerciseInputsForDay([
        row(ActivityRow.kindLift, DateTime(2026, 7, 24, 18), const {}),
      ], start, end);

      expect(day.gym.single.durationS, isNull);
      expect(day.seconds, 0);
    });

    test('the kind constants are the literals the activities view emits', () {
      // Ties the Dart names to the SQL so a renamed UNION branch fails here
      // instead of silently matching nothing at a call site.
      final sql = File(
        '../backend/supabase/migrations/'
        '20270413_001_activities_view_project_is_dnf.sql',
      ).readAsStringSync();
      for (final kind in [
        ActivityRow.kindRun,
        ActivityRow.kindLift,
        ActivityRow.kindMeal,
      ]) {
        expect(sql, contains("'$kind'::text as kind"), reason: kind);
      }
    });
  });

  group('readDayExercise', () {
    final window = diaryWindow('2026-07-24')!;

    test('a failed read is null, not a day without workouts', () async {
      expect(await readDayExercise(_TimelineApi(null), window, 70), isNull);
      expect(await readDayExercise(_TimelineApi(const []), window, 70),
          (minutes: 0, kcal: 0));
    });

    test("the day's workouts become minutes and burned kcal", () async {
      final api = _TimelineApi([
        ActivityRow(
          id: 'r1',
          kind: ActivityRow.kindRun,
          startedAt: DateTime(2026, 7, 24, 7),
          summary: const {'distance_m': 10000, 'duration_s': 3000},
        ),
      ]);
      expect(await readDayExercise(api, window, 70), (minutes: 50, kcal: 725));
    });
  });
}

/// Answers the day's timeline read with [rows], or fails it when null.
class _TimelineApi extends ApiClient {
  _TimelineApi(this.rows);

  final List<ActivityRow>? rows;

  @override
  Future<List<ActivityRow>> fetchActivitiesBetween({
    required DateTime from,
    required DateTime to,
  }) async =>
      rows ?? (throw StateError('timeline read failed'));
}
