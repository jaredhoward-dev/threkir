import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:api_client/src/signed_out_writes.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:test/test.dart';

/// A change to rows is never sent with nobody signed in (decisions § 3535).
/// Runs the real client over an expired sign-in the server will not renew,
/// because the rule rests on what the library sends next.
class _Server extends http.BaseClient {
  final sent = <String>[];

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final path = request.url.path;
    if (path.startsWith('/auth/')) {
      return _json({
        'code': 400,
        'error_code': 'refresh_token_not_found',
        'msg': 'Invalid Refresh Token',
      }, 400, request);
    }
    sent.add('${request.method} $path ${request.headers['Authorization']}');
    return _json(const <Object>[], 200, request);
  }

  static http.StreamedResponse _json(
          Object body, int status, http.BaseRequest request) =>
      http.StreamedResponse(Stream.value(utf8.encode(jsonEncode(body))), status,
          headers: {'content-type': 'application/json'}, request: request);
}

String _token(Duration expiresIn) {
  String part(Map<String, Object> json) =>
      base64Url.encode(utf8.encode(jsonEncode(json))).replaceAll('=', '');
  final exp = DateTime.now().add(expiresIn).millisecondsSinceEpoch ~/ 1000;
  return '${part({'alg': 'HS256'})}.${part({'exp': exp})}.sig';
}

void main() {
  late _Server server;
  late SupabaseClient client;

  setUp(() {
    server = _Server();
    client = SupabaseClient('http://127.0.0.1:24321', 'anon-key',
        httpClient: SignedOutWriteGuard('anon-key', server),
        authOptions: const AuthClientOptions(autoRefreshToken: false));
  });
  tearDown(() => client.dispose());

  Future<String> signIn(Duration expiresIn) async {
    final token = _token(expiresIn);
    await client.auth.setInitialSession(jsonEncode({
      'access_token': token,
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
    return token;
  }

  final refused = throwsA(isA<AuthSessionMissingException>()
      .having((e) => '$e', 'text', contains('Not authenticated')));

  final writes = <String, Future<void> Function()>{
    'update': () => client.from('runs').update({'title': 'x'}).eq('id', '1'),
    'delete': () => client.from('runs').delete().eq('id', '1'),
    'insert': () => client.from('runs').insert({'id': '1'}),
    'upsert': () => client.from('runs').upsert({'id': '1'}),
  };

  for (final MapEntry(key: kind, value: write) in writes.entries) {
    test('$kind: refused when the server ends the sign-in during it', () async {
      await signIn(const Duration(hours: -1));
      await expectLater(write(), refused);
      expect(server.sent, isEmpty);
      expect(client.auth.currentSession, isNull);
    });

    test('$kind: a live sign-in sends it', () async {
      final token = await signIn(const Duration(hours: 1));
      await write();
      expect(server.sent.single, endsWith(' /rest/v1/runs Bearer $token'));
    });
  }

  test('a stored file is not deleted as nobody', () async {
    await expectLater(
        client.storage.from('runs').remove(['a/b.gz']),
        throwsA(predicate((e) => '$e'.contains('Not authenticated'))));
    expect(server.sent, isEmpty);
  });

  test('a signed-out viewer reads, calls and signs files freely', () async {
    await client.from('clubs').select('id');
    await client.rpc<Object?>('public_run_share');
    await client.storage.from('run-photos').createSignedUrlsResult(['a.jpg'], 60);
    expect(server.sent, [
      'GET /rest/v1/clubs Bearer anon-key',
      'POST /rest/v1/rpc/public_run_share Bearer anon-key',
      'POST /storage/v1/object/sign/run-photos Bearer anon-key',
    ]);
  });

  test('an upload reaches the server, which answers for itself', () async {
    try {
      await client.storage
          .from('runs')
          .uploadBinary('a/b.gz', Uint8List.fromList([1]));
    } catch (_) {
      // The fake's answer is not an upload's; only the sending matters.
    }
    expect(server.sent, ['POST /storage/v1/object/runs/a/b.gz Bearer anon-key']);
  });

  test('the app starts the client with it', () {
    final src = File('lib/src/api_client.dart').readAsStringSync();
    expect(src, contains('httpClient: SignedOutWriteGuard(anonKey),'));
  });
}
