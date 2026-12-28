/// An event is "not there" only when the server said so to this viewer
/// (decisions § 3527). Runs the real client over an expired sign-in, because
/// the rule rests on what the library sends when it cannot refresh one.
@TestOn('vm')
library;

import 'dart:convert';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';

import '../lib/social_service.dart';

enum _Refresh { unreachable, refused }

class _Server extends http.BaseClient {
  _Refresh refresh = _Refresh.unreachable;
  List<Object> rows = const [];
  final reads = <String?>[];

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    if (request.url.path.startsWith('/auth/')) {
      if (refresh == _Refresh.unreachable) {
        throw http.ClientException('no route to host');
      }
      return _json({
        'code': 400,
        'error_code': 'refresh_token_not_found',
        'msg': 'Invalid Refresh Token',
      }, 400, request);
    }
    reads.add(request.headers['Authorization']);
    return _json(rows, 200, request);
  }

  static http.StreamedResponse _json(
          Object body, int status, http.BaseRequest request) =>
      http.StreamedResponse(Stream.value(utf8.encode(jsonEncode(body))), status,
          headers: {'content-type': 'application/json'}, request: request);
}

String _token(Duration expiresIn) {
  String part(Map<String, Object> json) =>
      base64Url.encode(utf8.encode(jsonEncode(json))).replaceAll('=', '');
  final exp =
      DateTime.now().add(expiresIn).millisecondsSinceEpoch ~/ 1000;
  return '${part({'alg': 'HS256'})}.${part({'exp': exp})}.sig';
}

void main() {
  late _Server server;
  late SupabaseClient client;
  late SocialService social;

  setUp(() {
    server = _Server();
    client = SupabaseClient('http://127.0.0.1:24321', 'anon-key',
        httpClient: server,
        authOptions: const AuthClientOptions(autoRefreshToken: false));
    social = SocialService.withClient(client);
  });
  tearDown(() => client.dispose());

  Future<void> signIn(Duration expiresIn) =>
      client.auth.setInitialSession(jsonEncode({
        'access_token': _token(expiresIn),
        'token_type': 'bearer',
        'refresh_token': 'stored-refresh',
        'user': {
          'id': 'viewer-1',
          'aud': 'authenticated',
          'app_metadata': <String, dynamic>{},
          'user_metadata': <String, dynamic>{},
          'created_at': '2026-01-01T00:00:00Z',
        },
      }));

  test('a sign-in that could not be refreshed throws, and nothing is sent',
      () async {
    await signIn(const Duration(hours: -1));
    Object? answer;
    // The library tries for some seconds and the read is retried over it.
    fakeAsync((async) {
      social.canReadEvent('e1').then<void>((there) => answer = there,
          onError: (Object e) => answer = e);
      async.elapse(const Duration(minutes: 10));
    });
    expect(answer, isA<AuthRetryableFetchException>());
    expect(server.reads, isEmpty);
    expect(client.auth.currentUser?.id, 'viewer-1');
  });

  test('no row for a viewer signed out during the read is not "gone"',
      () async {
    server.refresh = _Refresh.refused;
    await signIn(const Duration(hours: -1));
    await expectLater(social.canReadEvent('e1'), throwsStateError);
    expect(server.reads, ['Bearer anon-key'], reason: 'it was read as nobody');
  });

  test('a public event is still there for a viewer signed out during the read',
      () async {
    server
      ..refresh = _Refresh.refused
      ..rows = const [
        {'id': 'e1'}
      ];
    await signIn(const Duration(hours: -1));
    expect(await social.canReadEvent('e1'), isTrue);
  });

  test('no row is an answer for a live sign-in and for nobody', () async {
    expect(await social.canReadEvent('e1'), isFalse);
    await signIn(const Duration(hours: 1));
    expect(await social.canReadEvent('e1'), isFalse);
  });
}
