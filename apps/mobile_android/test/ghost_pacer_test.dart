import 'package:core_models/core_models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_recorder/run_recorder.dart' show WorkoutStep, WorkoutStepKind;

import '../lib/widgets/ghost_pacer.dart';

// Zürich-area coordinates with a known metre-per-degree scaling so
// the assertions can use easy round numbers.
const lat = 47.37;
const _metrePerDegLng = 111320 * 0.6773;
const _metrePerDegLat = 111320.0;

Waypoint _wp(double metresEast, [double metresNorth = 0]) => Waypoint(
      lat: lat + metresNorth / _metrePerDegLat,
      lng: 8.54 + metresEast / _metrePerDegLng,
    );

double _east(Waypoint w) => (w.lng - 8.54) * _metrePerDegLng;
double _north(Waypoint w) => (w.lat - lat) * _metrePerDegLat;

void main() {
  // 1 km due east.
  final straight = RouteLine.of([_wp(0), _wp(1000)])!;
  // A 400 m square, closed.
  final square = RouteLine.of([
    _wp(0),
    _wp(100),
    _wp(100, 100),
    _wp(0, 100),
    _wp(0),
  ])!;

  group('ghostPacerPosition', () {
    test('no dot before any time has passed, or with no pace', () {
      expect(
        ghostPacerPosition(
          line: straight,
          fromM: 0,
          elapsed: Duration.zero,
          targetPaceSecPerKm: 300,
        ),
        isNull,
      );
      expect(
        ghostPacerPosition(
          line: straight,
          fromM: 0,
          elapsed: const Duration(seconds: 30),
          targetPaceSecPerKm: 0,
        ),
        isNull,
      );
      expect(
        ghostPacerPosition(
          line: straight,
          fromM: double.nan,
          elapsed: const Duration(seconds: 30),
          targetPaceSecPerKm: 300,
        ),
        isNull,
      );
    });

    test('from the start of the line it moves at the target pace', () {
      // 5:00/km for 60 s is 200 m.
      final ghost = ghostPacerPosition(
        line: straight,
        fromM: 0,
        elapsed: const Duration(seconds: 60),
        targetPaceSecPerKm: 300,
      )!;
      expect(_east(ghost), closeTo(200, 1));
      expect(ghost.elevationMetres, isNull);
      expect(ghost.bpm, isNull);
    });

    test('it sets off from where the step began, not from the start of the '
        'route (issue #1636 § 9)', () {
      // A rep that starts 600 m along: 60 s at 5:00/km puts the dot at 800 m.
      // Measured from the route's first point it was drawn at 200 m.
      final ghost = ghostPacerPosition(
        line: straight,
        fromM: 600,
        elapsed: const Duration(seconds: 60),
        targetPaceSecPerKm: 300,
      )!;
      expect(_east(ghost), closeTo(800, 1));
    });

    test('a runner going the other way along the line gets a dot going '
        'their way', () {
      final ghost = ghostPacerPosition(
        line: straight,
        fromM: 600,
        sense: -1,
        elapsed: const Duration(seconds: 60),
        targetPaceSecPerKm: 300,
      )!;
      expect(_east(ghost), closeTo(400, 1));
    });

    test('off the end of an open line there is no dot, in either direction',
        () {
      expect(
        ghostPacerPosition(
          line: straight,
          fromM: 900,
          elapsed: const Duration(seconds: 60),
          targetPaceSecPerKm: 300,
        ),
        isNull,
      );
      expect(
        ghostPacerPosition(
          line: straight,
          fromM: 100,
          sense: -1,
          elapsed: const Duration(seconds: 60),
          targetPaceSecPerKm: 300,
        ),
        isNull,
      );
    });

    test('a closed line is run round again', () {
      // From 350 m, 100 m on is 50 m into the next lap.
      final ghost = ghostPacerPosition(
        line: square,
        fromM: 350,
        elapsed: const Duration(seconds: 30),
        targetPaceSecPerKm: 300,
      )!;
      expect(_east(ghost), closeTo(50, 1));
      expect(_north(ghost), closeTo(0, 1));
      // And backwards past the start, 50 m back from 20 m is 370 m.
      final back = ghostPacerPosition(
        line: square,
        fromM: 20,
        sense: -1,
        elapsed: const Duration(seconds: 15),
        targetPaceSecPerKm: 300,
      )!;
      expect(_east(back), closeTo(0, 1));
      expect(_north(back), closeTo(30, 1));
    });

    test('it follows the line round a corner', () {
      // From 50 m along the first side, 100 m on is 50 m up the second.
      final ghost = ghostPacerPosition(
        line: square,
        fromM: 50,
        elapsed: const Duration(seconds: 30),
        targetPaceSecPerKm: 300,
      )!;
      expect(_east(ghost), closeTo(100, 1));
      expect(_north(ghost), closeTo(50, 1));
    });
  });

  group('GhostAnchor', () {
    test('takes the place the step began and holds it for the step', () {
      final anchor = GhostAnchor();
      anchor.note(
          step: 0, alongM: 120, reverse: false, stepElapsed: Duration.zero);
      anchor.note(
          step: 0,
          alongM: 300,
          reverse: false,
          stepElapsed: const Duration(seconds: 60));
      expect(anchor.fromM, 120);
      expect(anchor.sense, 1);
      anchor.note(
          step: 1, alongM: 480, reverse: true, stepElapsed: Duration.zero);
      expect(anchor.fromM, 480);
      expect(anchor.sense, -1);
    });

    test('a step begun before the route is joined sets off from where the '
        'runner joins, at the moment they do', () {
      final anchor = GhostAnchor();
      anchor.note(
          step: 0, alongM: null, reverse: false, stepElapsed: Duration.zero);
      expect(anchor.fromM, isNull);
      anchor.note(
          step: 0,
          alongM: 40,
          reverse: false,
          stepElapsed: const Duration(seconds: 90));
      expect(anchor.fromM, 40);
      expect(anchor.stepElapsed, const Duration(seconds: 90));
    });

    test('reset forgets the step', () {
      final anchor = GhostAnchor()
        ..note(step: 2, alongM: 10, reverse: true, stepElapsed: Duration.zero)
        ..reset();
      expect(anchor.fromM, isNull);
      expect(anchor.sense, 1);
    });
  });

  group('workoutGhostPosition', () {
    const rep = WorkoutStep(
      kind: WorkoutStepKind.rep,
      targetDistanceMetres: 1000,
      targetPaceSecPerKm: 360,
      label: 'Rep 1/5',
    );

    test('a paced step moves the dot at the step\'s target pace from the '
        'step\'s anchor', () {
      final anchor = GhostAnchor()
        ..note(
            step: 3, alongM: 200, reverse: false, stepElapsed: Duration.zero);
      final ghost = workoutGhostPosition(
        line: straight,
        step: rep,
        anchor: anchor,
        stepElapsed: const Duration(seconds: 180),
      )!;
      expect(_east(ghost), closeTo(700, 1));
    });

    test('a step joined part way through counts only the time since', () {
      final anchor = GhostAnchor()
        ..note(
            step: 3,
            alongM: 200,
            reverse: false,
            stepElapsed: const Duration(seconds: 120));
      final ghost = workoutGhostPosition(
        line: straight,
        step: rep,
        anchor: anchor,
        stepElapsed: const Duration(seconds: 180),
      )!;
      expect(_east(ghost), closeTo(200 + 1000 / 6, 1));
    });

    test('no dot while the runner has not been on the route this step', () {
      expect(
        workoutGhostPosition(
          line: straight,
          step: rep,
          anchor: GhostAnchor(),
          stepElapsed: const Duration(seconds: 180),
        ),
        isNull,
      );
    });

    test('a walk-run step has no pace target, so there is no dot', () {
      // Every step of a walk-run session is unpaced, and the easy pace it
      // carries is only the plan's distance estimate: a dot moving at it
      // would pace a walk at a run.
      final anchor = GhostAnchor()
        ..note(step: 0, alongM: 0, reverse: false, stepElapsed: Duration.zero);
      for (final kind in [
        WorkoutStepKind.walk,
        WorkoutStepKind.rep,
        WorkoutStepKind.warmup,
        WorkoutStepKind.cooldown,
      ]) {
        final step = WorkoutStep(
          kind: kind,
          targetDistanceMetres: 0,
          targetDurationSec: 90,
          targetPaceSecPerKm: 732,
          label: 'Walk 1/7',
          paced: false,
        );
        expect(
          workoutGhostPosition(
            line: straight,
            step: step,
            anchor: anchor,
            stepElapsed: const Duration(seconds: 45),
          ),
          isNull,
          reason: '$kind',
        );
      }
    });

    test('a step whose pace could not be read has no dot (§ 3452)', () {
      Waypoint? dot({required bool unread}) => workoutGhostPosition(
            line: straight,
            step: WorkoutStep(
              kind: WorkoutStepKind.steady,
              targetDistanceMetres: 5000,
              targetPaceSecPerKm: 360,
              label: 'Steady',
              paceUnread: unread,
            ),
            anchor: GhostAnchor()
              ..note(
                  step: 0, alongM: 0, reverse: false,
                  stepElapsed: Duration.zero),
            stepElapsed: const Duration(seconds: 45),
          );
      expect(dot(unread: false), isNotNull);
      expect(dot(unread: true), isNull);
    });
  });
}
