import 'package:flutter/foundation.dart' show Key;
import 'package:flutter_test/flutter_test.dart';

import '../lib/exercise_demo_gate.dart';
import '../lib/exercise_demos.dart';
import 'exercise_demo_fixture.dart';

/// Turns the demonstrations gate on, with a bundle whose one how-to carries
/// [names], until the running test ends.
void exerciseDemosOnFor(List<String> names) {
  exerciseDemosGateValue.value = true;
  exerciseDemoBundleValue.value = ExerciseDemoBundle.parse(demoBundle(
    howto: {'squat': howToFile('squat', demo: 'squat', names: names)},
  ));
  addTearDown(() {
    exerciseDemosGateValue.value = false;
    exerciseDemoBundleValue.value = ExerciseDemoBundle.empty;
  });
}

/// The way to a movement's how-to (`ExerciseHowToEntry`).
final Finder exerciseHowToEntry = find.byKey(const Key('exercise-how-to-entry'));
