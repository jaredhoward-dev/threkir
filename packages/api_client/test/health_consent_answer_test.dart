import 'dart:async';
import 'dart:convert';

import 'package:api_client/api_client.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:test/test.dart';

/// `ApiClient.onHealthDataConsentAnswer` (decisions § 3164) reports what the
/// server said about health-data consent, and never an answer that a
/// withdrawal, a grant or an account change overtook.
class _FakeBackend extends http.BaseClient {
  String? stamp = '2026-01-01T00:00:00+00:00';
  bool offline = false;
  bool hasProfile = true;
  Completer<void>? holdProfile;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    if (offline) throw http.ClientException('Failed host lookup');
    final path = request.url.path;
    if (path.endsWith('/rpc/get_my_profile')) {
      final body = [
        if (hasProfile)
          {
            'id': 'user-1',
            'created_at': '2026-01-01T00:00:00+00:00',
            'health_data_consent_at': stamp,
          },
      ];
      await holdProfile?.future;
      return _json(body, request);
    }
    if (path.endsWith('/rpc/grant_health_data_consent')) {
      return _json(stamp = '2026-02-01T00:00:00+00:00', request);
    }
    if (path.endsWith('/rpc/withdraw_health_data_consent')) {
      stamp = null;
      return _json(null, request);
    }
    return _json(const <dynamic>[], request);
  }

  static http.StreamedResponse _json(Object? body, http.BaseRequest request) =>
      http.StreamedResponse(
        Stream.value(utf8.encode(jsonEncode(body))),
        200,
        headers: {'content-type': 'application/json'},
        request: request,
      );
}

Future<void> _signIn(SupabaseClient client, String id) =>
    client.auth.setInitialSession(jsonEncode({
      'access_token': 'fake-token',
      'token_type': 'bearer',
      'user': {
        'id': id,
        'aud': 'authenticated',
        'app_metadata': <String, dynamic>{},
        'user_metadata': <String, dynamic>{},
        'created_at': '2026-01-01T00:00:00Z',
      },
    }));

void main() {
  late _FakeBackend fake;
  late SupabaseClient client;
  late ApiClient api;
  late List<(String, bool?)> answers;

  setUp(() async {
    fake = _FakeBackend();
    client = SupabaseClient('http://127.0.0.1:24321', 'test-anon-key',
        httpClient: fake);
    await _signIn(client, 'user-1');
    api = ApiClient.withClient(client);
    answers = [];
    ApiClient.onHealthDataConsentAnswer = (id, c) => answers.add((id, c));
  });

  tearDown(() async {
    ApiClient.onHealthDataConsentAnswer = null;
    await client.dispose();
  });

  test('any profile read reports the answer it carried', () async {
    await api.fetchMyProfile();
    fake.stamp = null;
    await api.fetchMyProfile();
    fake.hasProfile = false;
    await api.fetchMyProfile();
    expect(answers, [('user-1', true), ('user-1', false), ('user-1', false)]);
  });

  test('a failed read reports nothing and still throws', () async {
    fake.offline = true;
    await expectLater(api.fetchHealthDataConsented(), throwsA(anything));
    expect(answers, isEmpty);
  });

  test('a grant reports yes', () async {
    fake.stamp = null;
    await api.grantHealthDataConsent();
    expect(answers.last, ('user-1', true));
  });

  test('a withdrawal forgets the answer, even one that fails', () async {
    await api.fetchMyProfile();
    fake.offline = true;
    await expectLater(api.withdrawHealthDataConsent(), throwsA(anything));
    expect(answers.last, ('user-1', null));
  });

  test('a read a withdrawal overtook is not reported or remembered', () async {
    final hold = fake.holdProfile = Completer<void>();
    final read = api.fetchHealthDataConsented();
    await pumpEventQueue();
    await api.withdrawHealthDataConsent();
    hold.complete();
    await read;
    expect(answers.map((a) => a.$2), everyElement(isNull));
    expect(await api.fetchHealthDataConsented(), isFalse,
        reason: 'the overtaken yes must not sit in the 30 s memo');
  });

  test('a read a sign-out or an account switch overtook is not reported',
      () async {
    final hold = fake.holdProfile = Completer<void>();
    final read = api.fetchMyProfile();
    await pumpEventQueue();
    await _signIn(client, 'user-2');
    hold.complete();
    await read;
    expect(answers, isEmpty);
  });

  test('a no from any profile read ends the answer this session held',
      () async {
    expect(await api.fetchHealthDataConsented(), isTrue);
    fake.stamp = null;
    await api.fetchMyProfile();
    fake.offline = true;
    await expectLater(api.fetchHealthDataConsented(), throwsA(anything));
  });

  test('a listener that throws never fails the read', () async {
    ApiClient.onHealthDataConsentAnswer = (_, __) => throw StateError('x');
    expect(await api.fetchHealthDataConsented(), isTrue);
  });
}
