import 'package:flutter_test/flutter_test.dart';
import 'package:health/health.dart';

import '../lib/health_connect_importer.dart';

String? _provenance(
  RecordingMethod method, {
  HealthWorkoutActivityType type = HealthWorkoutActivityType.RUNNING,
}) =>
    HealthConnectImporter.importProvenanceFor(
      recordingMethod: method,
      workoutType: type,
    );

/// Health Connect `recordingMethod` and HealthKit `HKMetadataKeyWasUserEntered`
/// become `metadata.import_provenance` (issue #1455, decisions § 2623). Boards
/// count a run only with no value or `recorded`.
void main() {
  group('HealthConnectImporter.importProvenanceFor', () {
    test('a hand-entered workout is manual', () {
      expect(_provenance(RecordingMethod.manual), 'manual');
    });

    test('an actively or automatically recorded workout is recorded', () {
      expect(_provenance(RecordingMethod.active), 'recorded');
      // HealthKit reports every workout not marked user-entered as automatic.
      expect(_provenance(RecordingMethod.automatic), 'recorded');
    });

    test('an unknown method writes no key, so the run counts as before', () {
      expect(_provenance(RecordingMethod.unknown), isNull);
    });

    test('a treadmill session is trainer, unless it was typed in', () {
      const treadmill = HealthWorkoutActivityType.RUNNING_TREADMILL;
      expect(_provenance(RecordingMethod.active, type: treadmill), 'trainer');
      expect(_provenance(RecordingMethod.unknown, type: treadmill), 'trainer');
      expect(_provenance(RecordingMethod.manual, type: treadmill), 'manual');
    });

    test('every value is one the board rule knows', () {
      const known = {'recorded', 'manual', 'trainer', 'flagged', null};
      for (final method in RecordingMethod.values) {
        for (final type in [
          HealthWorkoutActivityType.RUNNING,
          HealthWorkoutActivityType.RUNNING_TREADMILL,
          HealthWorkoutActivityType.WALKING,
          HealthWorkoutActivityType.HIKING,
          HealthWorkoutActivityType.BIKING,
        ]) {
          expect(known, contains(_provenance(method, type: type)),
              reason: '$method / $type');
        }
      }
    });
  });
}
