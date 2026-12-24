import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'exercise_demos.dart';

/// The exercise demonstrations gate and the bundled demonstrations behind it
/// (docs/features/exercise_demos.md § The gate).
///
/// The gate is the `exercise_demos` row in `private.feature_flags`, read
/// through `ApiClient.exerciseDemosEnabled`. Off until the first read
/// succeeds, and off again on any failed read. The bundle is read from the
/// app's assets only once the gate is on.
final ValueNotifier<bool> exerciseDemosGateValue = ValueNotifier<bool>(false);

final ValueNotifier<ExerciseDemoBundle> exerciseDemoBundleValue =
    ValueNotifier<ExerciseDemoBundle>(ExerciseDemoBundle.empty);

const String exerciseDemosAsset = 'assets/exercise_demos/exercise_demos.json';

/// The demonstration for a movement's free-text [name], or null while the
/// gate is off, the bundle is unread, or no entry carries that name.
ExerciseDemo? exerciseDemoFor(String name) => exerciseDemosGateValue.value
    ? exerciseDemoBundleValue.value.match(name)
    : null;

/// Re-reads the gate, then the bundle when the gate is on and the bundle has
/// not been read. [read] is `ApiClient.exerciseDemosEnabled`, which already
/// reads a failure as off; a throw is read the same way.
Future<void> refreshExerciseDemos(
  Future<bool> Function() read, {
  AssetBundle? assets,
}) async {
  try {
    exerciseDemosGateValue.value = await read();
  } catch (e) {
    debugPrint('exercise demos gate read failed: $e');
    exerciseDemosGateValue.value = false;
  }
  if (!exerciseDemosGateValue.value || !exerciseDemoBundleValue.value.isEmpty) {
    return;
  }
  try {
    final source = await (assets ?? rootBundle).loadString(exerciseDemosAsset);
    exerciseDemoBundleValue.value = ExerciseDemoBundle.parse(source);
  } catch (e) {
    debugPrint('exercise demos bundle read failed: $e');
  }
}
