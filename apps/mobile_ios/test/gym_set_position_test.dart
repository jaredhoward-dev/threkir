import 'package:flutter_test/flutter_test.dart';
import 'package:run_recorder/run_recorder.dart' show GymRunnerStep;

import '../lib/gym_set_position.dart';

GymRunnerStep _s(String key, int set) => GymRunnerStep(
    exerciseName: key, exerciseKey: key, setIndex: set, setType: 'working');

void main() {
  test('a set is counted within its exercise, not the session', () {
    final steps = [
      for (var i = 0; i < 4; i++) _s('squat', i),
      for (var i = 0; i < 3; i++) _s('bench', i),
    ];
    expect(gymSetPosition(steps, 0), (number: 1, count: 4));
    expect(gymSetPosition(steps, 3), (number: 4, count: 4));
    expect(gymSetPosition(steps, 5), (number: 2, count: 3));
  });

  test('a superset counts each exercise on its own', () {
    final steps = [_s('a', 0), _s('b', 0), _s('a', 1), _s('b', 1), _s('a', 2)];
    expect(gymSetPosition(steps, 2), (number: 2, count: 3));
    expect(gymSetPosition(steps, 3), (number: 2, count: 2));
  });

  test('an exercise that comes back later starts again', () {
    final steps = [_s('a', 0), _s('a', 1), _s('b', 0), _s('a', 0)];
    expect(gymSetPosition(steps, 1), (number: 2, count: 2));
    expect(gymSetPosition(steps, 3), (number: 1, count: 1));
  });
}
