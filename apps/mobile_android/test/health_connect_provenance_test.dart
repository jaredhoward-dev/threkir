import 'package:core_models/core_models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:health/health.dart';

import '../lib/health_connect_importer.dart';
import '../lib/imported_run_id.dart';

String? _provenance(
  RecordingMethod method, {
  HealthWorkoutActivityType type = HealthWorkoutActivityType.RUNNING,
  bool treadmillTypeReliable = true,
}) =>
    HealthConnectImporter.importProvenanceFor(
      recordingMethod: method,
      workoutType: type,
      treadmillTypeReliable: treadmillTypeReliable,
    );

/// Hands the importer canned workouts and no heart rate, so `fetchWorkouts`
/// runs its own mapping without a platform channel.
class _StubHealth extends Health {
  _StubHealth(this.workouts);

  final List<HealthDataPoint> workouts;

  @override
  Future<List<HealthDataPoint>> getHealthDataFromTypes({
    required List<HealthDataType> types,
    Map<HealthDataType, HealthDataUnit>? preferredUnits,
    required DateTime startTime,
    required DateTime endTime,
    List<RecordingMethod> recordingMethodsToFilter = const [],
  }) async =>
      types.contains(HealthDataType.WORKOUT) ? workouts : const [];
}

HealthDataPoint _workout(
  String uuid,
  RecordingMethod method, {
  HealthWorkoutActivityType type = HealthWorkoutActivityType.RUNNING,
}) =>
    HealthDataPoint(
      uuid: uuid,
      value: WorkoutHealthValue(workoutActivityType: type, totalDistance: 5000),
      type: HealthDataType.WORKOUT,
      unit: HealthDataUnit.NO_UNIT,
      dateFrom: DateTime.utc(2026, 4, 15, 7),
      dateTo: DateTime.utc(2026, 4, 15, 7, 30),
      sourcePlatform: HealthPlatformType.googleHealthConnect,
      sourceDeviceId: 'device',
      sourceId: 'com.example.source',
      sourceName: 'Source',
      recordingMethod: method,
    );

Future<Map<String, Object?>> _importedProvenance() async {
  final result = await HealthConnectImporter.fetchWorkouts(
    from: DateTime.utc(2026, 4, 1),
    to: DateTime.utc(2026, 5, 1),
  );
  expect(result.failures, isEmpty);
  return {
    for (final run in result.runs)
      run.externalId!: run.metadata![MetadataKeys.importProvenance],
  };
}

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

    test('on iOS the treadmill name is not trusted', () {
      // The iOS plugin reports an outdoor run as RUNNING or RUNNING_TREADMILL
      // at random per launch, so the name must not mark it trainer there.
      const treadmill = HealthWorkoutActivityType.RUNNING_TREADMILL;
      expect(
        _provenance(RecordingMethod.automatic,
            type: treadmill, treadmillTypeReliable: false),
        'recorded',
      );
      expect(
        _provenance(RecordingMethod.manual,
            type: treadmill, treadmillTypeReliable: false),
        'manual',
      );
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

  test('a workout read twice has one id, and another in another account (#361)',
      () async {
    HealthConnectImporter.debugHealth =
        _StubHealth([_workout('w', RecordingMethod.active)]);
    addTearDown(() => HealthConnectImporter.debugHealth = Health());
    Future<Run> read(String? user) async =>
        (await HealthConnectImporter.fetchWorkouts(userId: user)).runs.single;
    for (final user in ['alice', 'ben', null]) {
      final run = await read(user);
      expect(run.id, importedRunId(user, 'healthconnect:w'));
      expect((await read(user)).id, run.id);
      expect(run.metadata![MetadataKeys.exportedRunId], 'healthconnect:w');
    }
    expect({for (final u in ['alice', 'ben', null]) (await read(u)).id},
        hasLength(3));
  });

  group('HealthConnectImporter.fetchWorkouts writes import_provenance', () {
    setUp(() {
      HealthConnectImporter.debugHealth = _StubHealth([
        _workout('typed', RecordingMethod.manual),
        _workout('watch', RecordingMethod.active),
        _workout('unknown', RecordingMethod.unknown),
        _workout('belt', RecordingMethod.active,
            type: HealthWorkoutActivityType.RUNNING_TREADMILL),
      ]);
    });
    tearDown(() {
      HealthConnectImporter.debugHealth = Health();
      HealthConnectImporter.debugTreadmillTypeReliable = null;
    });

    test('each run carries the provenance its data point reported', () async {
      // The test host is not iOS, so the treadmill name is trusted.
      expect(await _importedProvenance(), {
        'healthconnect:typed': 'manual',
        'healthconnect:watch': 'recorded',
        'healthconnect:unknown': null,
        'healthconnect:belt': 'trainer',
      });
    });

    test('an unknown method leaves the key out of the metadata', () async {
      final result = await HealthConnectImporter.fetchWorkouts(
        from: DateTime.utc(2026, 4, 1),
        to: DateTime.utc(2026, 5, 1),
      );
      final unknown = result.runs
          .singleWhere((r) => r.externalId == 'healthconnect:unknown');
      expect(unknown.metadata!.containsKey(MetadataKeys.importProvenance),
          isFalse);
    });

    test('where the treadmill name is unreliable a treadmill run is recorded',
        () async {
      HealthConnectImporter.debugTreadmillTypeReliable = false;
      final provenance = await _importedProvenance();
      expect(provenance['healthconnect:belt'], 'recorded');
      expect(provenance['healthconnect:typed'], 'manual');
    });
  });
}
