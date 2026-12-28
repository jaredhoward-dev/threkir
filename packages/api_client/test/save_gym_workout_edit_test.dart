import 'dart:convert';

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart' show GymWorkoutCopy;
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:test/test.dart';

class _Fake extends http.BaseClient {
  _Fake(this.answer);

  final Map<String, dynamic> answer;
  final calls = <String>[];
  late Map<String, dynamic> sent;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    calls.add('${request.method} ${request.url.path}');
    sent = jsonDecode((request as http.Request).body) as Map<String, dynamic>;
    return http.StreamedResponse(
      Stream.value(utf8.encode(jsonEncode(answer))),
      200,
      headers: {'content-type': 'application/json'},
      request: request,
    );
  }
}

/// A database from before save ids: it has no function that takes them.
class _Older extends http.BaseClient {
  final sent = <Map<String, dynamic>>[];

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final body =
        jsonDecode((request as http.Request).body) as Map<String, dynamic>;
    sent.add(body);
    final known = !body.containsKey('p_save_id') && !body.containsKey('p_sent');
    return http.StreamedResponse(
      Stream.value(utf8.encode(jsonEncode(known
          ? _stored
          : {'code': 'PGRST202', 'message': 'no such function'}))),
      known ? 200 : 404,
      headers: {'content-type': 'application/json'},
      request: request,
    );
  }
}

const _version = '2026-05-01T10:00:00.123456+00:00';
const _seen = GymWorkoutCopy(
  row: {'title': 'Legs'},
  sets: [
    {'id': 's1', 'workout_id': 'w', 'exercise_name': 'Squat', 'reps': 5},
  ],
  version: _version,
);
const _stored = {
  'status': 'saved',
  'workout': {'id': 'w', 'title': 'Leg day', 'last_modified_at': _version},
  'sets': [
    {'id': 's2', 'exercise_name': 'Squat', 'reps': 6},
  ],
};

void main() {
  ApiClient clientOf(http.BaseClient fake) {
    final client = SupabaseClient('http://127.0.0.1:24321', 'test-anon-key',
        httpClient: fake);
    addTearDown(client.dispose);
    return ApiClient.withClient(client);
  }

  test('one call carries the version read, the sets it had and the new ones',
      () async {
    final fake = _Fake(_stored);
    final answer = await clientOf(fake).saveGymWorkoutEdit(
      'w',
      seen: _seen,
      patch: {'title': 'Leg day'},
      sets: [
        {'exercise_name': 'Squat', 'reps': 6, 'note': 'not a column'},
      ],
    );
    expect(fake.calls, ['POST /rest/v1/rpc/save_gym_workout_edit']);
    expect(fake.sent['p_expected_last_modified_at'], _version);
    expect(fake.sent['p_patch'], {'title': 'Leg day'});
    expect((fake.sent['p_expected_sets'] as List).single, {
      'exercise_name': 'Squat',
      'reps': 5,
      'weight_kg': null,
      'rpe': null,
      'set_type': null,
      'duration_s': null,
      'exercise_id': null,
    });
    expect((fake.sent['p_sets'] as List).single, isNot(contains('note')));
    expect(answer.status, GymWorkoutSaveStatus.saved);
    expect(answer.copy!.version, _version);
    expect(answer.copy!.sets.single['reps'], 6);
  });

  test('an edit that leaves the sets alone names none', () async {
    final fake = _Fake(_stored);
    await clientOf(fake)
        .saveGymWorkoutEdit('w', seen: _seen, patch: {'is_public': true});
    expect(fake.sent['p_sets'], isNull);
    expect(fake.sent['p_expected_sets'], isNull);
  });

  test('a save names itself and asks after the ones with no answer', () async {
    final fake = _Fake({
      ..._stored,
      'landed': ['a'],
    });
    final answer = await clientOf(fake).saveGymWorkoutEdit('w',
        seen: _seen, patch: {'title': 'x'}, saveId: 'c', unanswered: ['a', 'b']);
    expect(fake.sent['p_save_id'], 'c');
    expect(fake.sent['p_sent'], ['a', 'b']);
    expect(answer.landed, {'a'});
  });

  test('a call with no ids is the one every database has', () async {
    final fake = _Fake(_stored);
    final answer = await clientOf(fake).saveGymWorkoutEdit('w', seen: null);
    expect(fake.sent, isNot(contains('p_save_id')));
    expect(fake.sent, isNot(contains('p_sent')));
    expect(answer.landed, isNull);
  });

  test('an older database is read without ids, and a save is left to its caller',
      () async {
    final older = _Older();
    final read = await clientOf(older)
        .saveGymWorkoutEdit('w', seen: null, unanswered: ['a']);
    expect(read.landed, isNull);
    expect(read.copy, isNotNull);
    expect(older.sent, hasLength(2));
    await expectLater(
      clientOf(older).saveGymWorkoutEdit('w',
          seen: _seen, patch: {'title': 'x'}, saveId: 'c', unanswered: ['a']),
      throwsA(isA<PostgrestException>()
          .having((e) => e.code, 'code', 'PGRST202')),
    );
    expect(older.sent, hasLength(3));
  });

  test('gone carries no copy, and an unknown answer throws', () async {
    final gone = await clientOf(_Fake(const {'status': 'gone'}))
        .saveGymWorkoutEdit('w', seen: null);
    expect(gone.status, GymWorkoutSaveStatus.gone);
    expect(gone.copy, isNull);
    await expectLater(
      clientOf(_Fake(const {'status': 'later'}))
          .saveGymWorkoutEdit('w', seen: null),
      throwsFormatException,
    );
  });
}
