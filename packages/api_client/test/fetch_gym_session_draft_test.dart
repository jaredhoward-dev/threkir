import 'dart:convert';

import 'package:api_client/api_client.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:test/test.dart';

const _uid = '00000000-0000-4000-8000-000000000001';

String _jwt() {
  String part(Map<String, Object?> json) =>
      base64Url.encode(utf8.encode(jsonEncode(json))).replaceAll('=', '');
  final exp = DateTime.now().add(const Duration(hours: 1));
  return '${part({'alg': 'HS256', 'typ': 'JWT'})}.'
      '${part({'sub': _uid, 'exp': exp.millisecondsSinceEpoch ~/ 1000})}.sig';
}

class _Fake extends http.BaseClient {
  _Fake(this.rows, {this.status = 200});

  final List<Map<String, dynamic>> rows;
  final int status;
  final urls = <Uri>[];

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    urls.add(request.url);
    return http.StreamedResponse(
      Stream.value(utf8.encode(jsonEncode(status == 200
          ? rows
          : {'code': '57014', 'message': 'statement timeout'}))),
      status,
      headers: {'content-type': 'application/json'},
      request: request,
    );
  }
}

Future<ApiClient> _client(_Fake fake, {bool signedIn = true}) async {
  final client = SupabaseClient(
    'http://127.0.0.1:24321',
    'test-anon-key',
    httpClient: fake,
    authOptions: const AuthClientOptions(autoRefreshToken: false),
  );
  addTearDown(client.dispose);
  if (signedIn) {
    await client.auth.recoverSession(jsonEncode({
      'access_token': _jwt(),
      'token_type': 'bearer',
      'expires_in': 3600,
      'refresh_token': 'r',
      'user': {
        'id': _uid,
        'aud': 'authenticated',
        'app_metadata': <String, Object?>{},
        'user_metadata': <String, Object?>{},
        'created_at': '2026-01-01T00:00:00Z',
      },
    }));
  }
  return ApiClient.withClient(client);
}

void main() {
  test('one request asks for the newest open session of this routine', () async {
    final fake = _Fake([
      {
        'id': 'w1',
        'metadata': {'routine_id': 'r-1', 'gym_session_draft': <String, Object?>{}},
        'gym_sets': [
          {'set_index': 0, 'exercise_name': 'Bench'},
        ],
      },
    ]);
    final found = await (await _client(fake)).fetchGymSessionDraft('r-1');
    expect(found!.workout['id'], 'w1');
    expect(found.workout.containsKey('gym_sets'), isFalse);
    expect(found.sets.single['exercise_name'], 'Bench');

    final url = fake.urls.single;
    expect(url.path, '/rest/v1/gym_workouts');
    expect(url.queryParameters['select'], '*,gym_sets(*)');
    expect(url.queryParameters['user_id'], 'eq.$_uid');
    expect(url.queryParameters['metadata->>routine_id'], 'eq.r-1');
    expect(url.queryParameters['metadata->gym_session_draft'], 'not.is.null');
    expect(url.queryParameters['order'], startsWith('started_at.desc'));
    expect(url.queryParameters['gym_sets.order'], startsWith('set_index.asc'));
    expect(url.queryParameters['limit'], '1');
  });

  test('none open answers null, and so does nobody signed in', () async {
    expect(await (await _client(_Fake([]))).fetchGymSessionDraft('r-1'), isNull);
    final fake = _Fake([]);
    final signedOut = await _client(fake, signedIn: false);
    expect(await signedOut.fetchGymSessionDraft('r-1'), isNull);
    expect(fake.urls, isEmpty);
  });

  test('a failed read throws rather than reading as none open', () async {
    final api = await _client(_Fake([], status: 500));
    await expectLater(
        api.fetchGymSessionDraft('r-1'), throwsA(isA<PostgrestException>()));
  });
}
