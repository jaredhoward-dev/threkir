import 'dart:convert';

import 'package:api_client/api_client.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:test/test.dart';

/// A yes erases the phone's only copy of the account's runs, so it takes
/// Auth's own `user_not_found` and nothing else (decisions § 3186).
const _user = '11111111-1111-4111-8111-111111111111';

String _part(Object json) =>
    base64Url.encode(utf8.encode(jsonEncode(json))).replaceAll('=', '');

class _FakeHttp extends http.BaseClient {
  int status = 403;
  String body = '';
  bool offline = false;
  final List<http.BaseRequest> requests = [];

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    requests.add(request);
    if (offline) throw http.ClientException('offline', request.url);
    return http.StreamedResponse(Stream.value(utf8.encode(body)), status,
        headers: {'content-type': 'application/json'}, request: request);
  }
}

void main() {
  late _FakeHttp fake;
  late SupabaseClient client;
  late ApiClient api;
  late String token;

  setUp(() async {
    fake = _FakeHttp();
    client = SupabaseClient(
      'http://127.0.0.1:24321',
      'test-anon-key',
      httpClient: fake,
      authOptions: const AuthClientOptions(
        authFlowType: AuthFlowType.implicit,
        autoRefreshToken: false,
      ),
    );
    api = ApiClient.withClient(client);
    final exp = DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600;
    token = '${_part({'alg': 'HS256', 'typ': 'JWT'})}'
        '.${_part({'sub': _user, 'exp': exp})}.${_part('sig')}';
    await client.auth.recoverSession(jsonEncode({
      'access_token': token,
      'refresh_token': 'refresh',
      'token_type': 'bearer',
      'expires_in': 3600,
      'expires_at': exp,
      'user': {
        'id': _user,
        'aud': 'authenticated',
        'created_at': '2026-01-01T00:00:00Z',
        'app_metadata': <String, dynamic>{},
        'user_metadata': <String, dynamic>{},
      },
    }));
    expect(api.userId, _user);
    fake.requests.clear();
  });

  tearDown(() => client.dispose());

  void refuse(String code, {int status = 403}) => fake
    ..status = status
    ..body = jsonEncode({'code': status, 'error_code': code, 'msg': code});

  test('true when Auth accepts the token and has no such user', () async {
    refuse('user_not_found');
    expect(await api.accountIsGone(_user), isTrue);
    final asked = fake.requests.single;
    expect(asked.method, 'GET');
    expect(asked.url.path, '/auth/v1/user');
    expect(asked.headers['Authorization'], 'Bearer $token');
  });

  for (final code in ['bad_jwt', 'session_not_found', 'user_banned']) {
    test('false on $code', () async {
      refuse(code);
      expect(await api.accountIsGone(_user), isFalse);
    });
  }

  test('false on a user_not_found that is not a 403', () async {
    refuse('user_not_found', status: 404);
    expect(await api.accountIsGone(_user), isFalse);
  });

  test('false while the account exists', () async {
    fake
      ..status = 200
      ..body = jsonEncode({
        'id': _user,
        'aud': 'authenticated',
        'created_at': '2026-01-01T00:00:00Z',
        'app_metadata': <String, dynamic>{},
        'user_metadata': <String, dynamic>{},
      });
    expect(await api.accountIsGone(_user), isFalse);
  });

  test('false, and not asked, for an account that is not signed in here',
      () async {
    refuse('user_not_found');
    expect(await api.accountIsGone('someone-else'), isFalse);
    expect(fake.requests, isEmpty);
  });

  test('throws when Auth is down or unreachable', () async {
    refuse('user_not_found', status: 503);
    await expectLater(api.accountIsGone(_user), throwsA(anything));
    fake.offline = true;
    await expectLater(api.accountIsGone(_user), throwsA(anything));
  });

  test('throws on a 403 page that is not from Auth', () async {
    fake.body = '<html>Blocked</html>';
    await expectLater(api.accountIsGone(_user), throwsA(anything));
  });
}
