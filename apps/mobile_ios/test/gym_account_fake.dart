import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart';

typedef GymEditAnswer = GymWorkoutSaveAnswer;

/// What `save_gym_workout_edit` answers for a workout stored as [row] and
/// [sets] (null row: not there): saved only over the version and sets named. It
/// says nothing of earlier saves, as a database from before § 3533.
GymEditAnswer answerGymEdit(
  Map<String, dynamic>? row,
  List<Map<String, dynamic>> sets, {
  required GymWorkoutCopy? seen,
  required Map<String, dynamic> patch,
  required List<Map<String, dynamic>>? newSets,
}) {
  if (row == null) {
    return (status: GymWorkoutSaveStatus.gone, copy: null, landed: null);
  }
  GymWorkoutCopy copyOf(
          Map<String, dynamic> row, List<Map<String, dynamic>> sets) =>
      GymWorkoutCopy(
        row: {...row},
        sets: [for (final s in sets) {...s}],
        version: row['last_modified_at'] as String,
      );
  final stored = DateTime.parse(row['last_modified_at'] as String);
  final named = seen?.version;
  if (named == null ||
      !DateTime.parse(named).isAtSameMomentAs(stored) ||
      (newSets != null && !sameGymSets(seen!.sets, sets))) {
    return (
      status: GymWorkoutSaveStatus.changed,
      copy: copyOf(row, sets),
      landed: null,
    );
  }
  return (
    status: GymWorkoutSaveStatus.saved,
    copy: copyOf({
      ...row,
      ...patch,
      'last_modified_at':
          stored.add(const Duration(milliseconds: 1)).toIso8601String(),
    }, newSets ?? sets),
    landed: null,
  );
}
