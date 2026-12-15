import 'package:run_recorder/run_recorder.dart' show GymRunnerStep;

/// Which set of its own exercise the step at [index] is, for "Set 2 of 4".
///
/// The steps are the whole session in the order it is done, and a superset
/// interleaves its exercises, so an exercise's sets are the steps that share
/// its key. `setIndex` restarts in each block, so an exercise that comes back
/// later in the session counts its own sets again.
({int number, int count}) gymSetPosition(
    List<GymRunnerStep> steps, int index) {
  final key = steps[index].exerciseKey;
  var block = <int>[];
  var previous = -1;
  for (var i = 0; i < steps.length; i++) {
    if (steps[i].exerciseKey != key) continue;
    if (steps[i].setIndex <= previous) {
      if (block.contains(index)) break;
      block = <int>[];
    }
    previous = steps[i].setIndex;
    block.add(i);
  }
  return (number: block.indexOf(index) + 1, count: block.length);
}
