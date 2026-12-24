import 'dart:convert';

import 'package:api_client/api_client.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:test/test.dart';

class _Fake extends http.BaseClient {
  _Fake(this.answer);

  final Map<String, dynamic> answer;
  final calls = <String>[];
  Map<String, dynamic>? sent;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    calls.add('${request.method} ${request.url.path}');
    sent = jsonDecode((request as http.Request).body) as Map<String, dynamic>;
    return http.StreamedResponse(
      Stream.value(utf8.encode(jsonEncode([answer]))),
      200,
      headers: {'content-type': 'application/json'},
      request: request,
    );
  }
}

void main() {
  Future<({GymRoutineSaveStatus status, String? lastModifiedAt})> save(
    _Fake fake,
  ) {
    final client = SupabaseClient('http://127.0.0.1:24321', 'test-anon-key',
        httpClient: fake);
    addTearDown(client.dispose);
    return ApiClient.withClient(client).saveGymRoutine(
      id: 'r1',
      expectedLastModifiedAt: '2026-05-01T10:00:00.123456+00:00',
      title: 'Push day',
      notes: null,
      exercises: const [
        {'id': 'e1', 'exercise_name': 'Bench', 'sets': <Object>[]},
      ],
    );
  }

  test('one call carries the version, the children and nothing else', () async {
    final fake = _Fake(
        {'status': 'saved', 'last_modified_at': '2026-05-02T10:00:00+00:00'});
    final answer = await save(fake);
    expect(answer.status, GymRoutineSaveStatus.saved);
    expect(answer.lastModifiedAt, '2026-05-02T10:00:00+00:00');
    expect(fake.calls, ['POST /rest/v1/rpc/save_gym_routine']);
    expect(fake.sent, {
      'p_id': 'r1',
      'p_expected_last_modified_at': '2026-05-01T10:00:00.123456+00:00',
      'payload': {
        'title': 'Push day',
        'notes': null,
        'exercises': [
          {'id': 'e1', 'exercise_name': 'Bench', 'sets': <Object>[]},
        ],
      },
    });
  });

  test('a refusal says which it is, with the version stored now', () async {
    final changed = await save(_Fake(
        {'status': 'changed', 'last_modified_at': '2026-05-03T10:00:00+00:00'}));
    expect(changed.status, GymRoutineSaveStatus.changed);
    expect(changed.lastModifiedAt, '2026-05-03T10:00:00+00:00');
    final gone = await save(_Fake({'status': 'gone', 'last_modified_at': null}));
    expect(gone.status, GymRoutineSaveStatus.gone);
    expect(gone.lastModifiedAt, isNull);
  });

  test('an answer this version does not know is a failure, not a save', () {
    expect(save(_Fake({'status': 'queued', 'last_modified_at': null})),
        throwsFormatException);
  });
}
