import 'dart:convert';

import 'package:api_client/api_client.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:test/test.dart';

class _Fake extends http.BaseClient {
  _Fake(this.answer);

  final Object answer;
  late String path;
  late Map<String, dynamic> sent;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    path = request.url.path;
    sent = jsonDecode((request as http.Request).body) as Map<String, dynamic>;
    return http.StreamedResponse(
      Stream.value(utf8.encode(jsonEncode(answer))),
      200,
      headers: {'content-type': 'application/json'},
      request: request,
    );
  }
}

void main() {
  ApiClient clientOf(_Fake fake) {
    final client = SupabaseClient('http://127.0.0.1:24321', 'test-anon-key',
        httpClient: fake);
    addTearDown(client.dispose);
    return ApiClient.withClient(client);
  }

  for (final (answer, kept) in [('kept', true), ('not_found', false)]) {
    test('sets handed to a deleted workout: $answer', () async {
      final fake = _Fake(answer);
      expect(
        await clientOf(fake).addSetsToTrashedGymWorkout('w', [
          {'id': 's', 'workout_id': 'w', 'exercise_name': 'Squat', 'reps': 5},
        ]),
        kept,
      );
      expect(fake.path, endsWith('/rpc/add_sets_to_trashed_gym_workout'));
      expect(fake.sent['p_id'], 'w');
      final set = (fake.sent['p_sets'] as List).single as Map;
      expect(set, containsPair('reps', 5));
      expect(set.keys, isNot(contains('workout_id')));
    });
  }

  test('a backup row goes through the restore a delete does not hold up',
      () async {
    final fake = _Fake(true);
    await clientOf(fake).upsertGymWorkoutRowRaw({'id': 'w', 'title': 'Legs'});
    expect(fake.path, endsWith('/rpc/restore_gym_workout_row'));
    expect(fake.sent, {
      'p_row': {'id': 'w', 'title': 'Legs'},
    });
    await expectLater(
      clientOf(_Fake(false)).upsertGymWorkoutRowRaw({'id': 'w'}),
      throwsStateError,
    );
  });
}
