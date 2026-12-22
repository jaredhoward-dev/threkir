import 'package:flutter_test/flutter_test.dart';
import 'package:run_recorder/run_recorder.dart' show GymRunnerStep;
import '../lib/gym_session_draft.dart';

void main() {
  group('hasGymSessionDraft (decisions.md § 662)', () {
    test('a JSON object under the key is an in-flight draft', () {
      expect(
        hasGymSessionDraft({
          'gym_session_draft': {'saved_at': '2026-08-14T10:05:00Z', 'results': []},
        }),
        isTrue,
      );
      expect(hasGymSessionDraft({'gym_session_draft': <String, Object?>{}}), isTrue);
    });

    test('anything that is not a JSON object is not a draft', () {
      // The other two rails ask `jsonb_typeof(...) = 'object'` / `isJsonObject`;
      // an array or a scalar has to read as a session performed here too.
      for (final marker in <Object?>[<dynamic>[], <dynamic>['a'], 'draft', 7, true, null]) {
        expect(hasGymSessionDraft({'gym_session_draft': marker}), isFalse,
            reason: 'marker $marker');
      }
    });

    test('a missing key, or a bag that is not an object, is not a draft', () {
      expect(hasGymSessionDraft(const <String, Object?>{}), isFalse);
      expect(hasGymSessionDraft({'routine_id': 'r1'}), isFalse);
      expect(hasGymSessionDraft(null), isFalse);
      expect(hasGymSessionDraft(<dynamic>['gym_session_draft']), isFalse);
      expect(hasGymSessionDraft('gym_session_draft'), isFalse);
    });
  });

  group('gymDraftSteps (decisions.md § 3161)', () {
    test('a draft hands back the steps it was saved with', () {
      const step = GymRunnerStep(
        exerciseName: 'Squat',
        exerciseKey: 'squat',
        setIndex: 1,
        setType: 'warmup',
        targetRepsMin: 5,
        targetRepsMax: 8,
        targetWeightKg: 62.5,
        targetRpe: 7.5,
        restS: 90,
        targetDurationS: 30,
        targetDistanceM: 400,
        supersetGroup: 2,
      );
      final json = gymDraftStepsJson([step]);
      final back = gymDraftSteps({
        'gym_session_draft': {'results': [], 'steps': json},
      });
      expect(gymDraftStepsJson(back!), json);
      expect(back.single.targetWeightKg, 62.5);
      expect(back.single.supersetGroup, 2);
    });

    test('steps are taken whole or not at all', () {
      const ok = {'exercise_name': 'Squat', 'exercise_key': 'squat', 'set_index': 0};
      List<GymRunnerStep>? steps(Object? steps, [List results = const []]) =>
          gymDraftSteps({
            'gym_session_draft': {'results': results, 'steps': steps},
          });
      expect(steps([ok]), hasLength(1));
      expect(steps(null), isNull, reason: 'saved by an older app');
      expect(steps(<dynamic>[]), isNull);
      expect(steps([ok, {'exercise_name': 'Row'}]), isNull,
          reason: 'one unusable step');
      expect(steps([ok], [{}, {}]), isNull, reason: 'more results than steps');
      expect(gymDraftSteps({'routine_id': 'r1'}), isNull);
    });
  });

  // The cases of web's gym_session_draft.test.ts, in order.
  group('gymDraftFitsSteps', () {
    Map<String, Object?> done({num? reps, num? distance}) => {
          'status': 'completed',
          'reps': reps,
          'weight_kg': null,
          'duration_s': null,
          'distance_m': distance,
        };
    Map<String, Object?> draft(List<Object?> results) => {
          'gym_session_draft': {'results': results},
        };
    final meta = draft([done(reps: 5), {'status': 'skipped'}, done(reps: 8)]);
    const sets = [
      {'exercise_name': 'Squat'},
      {'exercise_name': ' Row '},
    ];
    bool fits(List<Map<String, dynamic>> logged, List<String> keys,
            {bool changed = true, Object? metadata}) =>
        gymDraftFitsSteps(metadata ?? meta,
            loggedSets: logged, stepKeys: keys, changedSinceStart: changed);

    test('fits only while its logged sets still line up with the steps', () {
      expect(fits(sets, ['squat', 'squat', 'row', 'curl']), isTrue);
      expect(fits(sets, ['squat', 'squat', 'squat', 'row']), isFalse,
          reason: 'a set was added');
      expect(fits(sets, ['row', 'squat', 'squat']), isFalse, reason: 'reordered');
      expect(fits(sets, ['squat', 'squat']), isFalse,
          reason: 'the logged step was removed');
      expect(
          fits([...sets, {'exercise_name': 'Curl'}],
              ['squat', 'squat', 'row', 'curl']),
          isTrue,
          reason: 'a set left by a rewind is past the snapshot');
      expect(fits([], ['squat', 'squat', 'row']), isFalse,
          reason: 'no rows to check, and it changed');
      expect(fits([], ['squat', 'squat', 'row'], changed: false), isTrue,
          reason: 'no rows to check, unchanged');
      final distance = draft([done(distance: 400)]);
      expect(fits([], ['carry'], metadata: distance), isFalse,
          reason: 'a distance set has no row');
      expect(fits([], ['carry'], changed: false, metadata: distance), isTrue);
      expect(fits(sets, ['curl'], metadata: {'routine_id': 'r1'}), isTrue,
          reason: 'not a draft');
    });

    test('a routine is unchanged only when last saved before the session', () {
      expect(gymRoutineChangedSince('2026-12-01T10:00:00Z', '2026-12-01T10:00:00.500Z'), isFalse);
      expect(gymRoutineChangedSince('2026-12-01T10:00:01+00:00', '2026-12-01T10:00:00Z'), isTrue);
      expect(gymRoutineChangedSince(null, '2026-12-01T10:00:00Z'), isTrue);
      expect(gymRoutineChangedSince('2026-12-01T10:00:00Z', null), isTrue);
    });
  });
}
