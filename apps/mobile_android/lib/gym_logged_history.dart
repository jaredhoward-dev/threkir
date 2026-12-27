import 'local_gym_store.dart';
import 'progression_prefill.dart' show DatedLoggedSet;

/// Every logged set in hand that a suggested weight can be worked out from: the
/// store's workouts, then the older ones once [LocalGymStore.ensureOlderSets]
/// has read them (decisions § 3372). [DatedLoggedSet.setType] matters: without
/// it a ramp-up reads as a working set that missed, and the load never moves.
List<DatedLoggedSet> gymLoggedHistory(LocalGymStore store) => [
      for (final w in store.workouts)
        for (final s in w.sets)
          DatedLoggedSet(
            workoutId: w.id,
            startedAt: w.row['started_at'] as String? ?? '',
            exerciseName: (s['exercise_name'] as String?) ?? '',
            reps: s['reps'] as num?,
            weightKg: s['weight_kg'] as num?,
            rpe: s['rpe'] as num?,
            setType: s['set_type'] as String?,
          ),
      for (final s in store.olderSets)
        DatedLoggedSet(
          workoutId: s.workoutId,
          startedAt: s.startedAt,
          exerciseName: s.exerciseName,
          reps: s.reps,
          weightKg: s.weightKg,
          rpe: s.rpe,
          setType: s.setType,
        ),
    ];
