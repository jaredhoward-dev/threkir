import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../lib/connected_apps.dart';

void main() {
  late HttpServer server;
  late SupabaseClient client;
  late List<String> requests;
  late bool stall;

  setUp(() async {
    requests = [];
    stall = false;
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((req) async {
      requests.add('${req.method} ${req.uri}');
      if (stall) return;
      req.response.headers.contentType = ContentType.json;
      req.response.write(jsonEncode([
        {'client': {'id': 'c1', 'name': 'Claude'}},
      ]));
      await req.response.close();
    });
    client = SupabaseClient('http://127.0.0.1:${server.port}', 'eyJ.local.test');
    await client.auth.recoverSession(jsonEncode({
      'access_token': 'eyJ.local.test',
      'token_type': 'bearer',
      'expires_in': 3600,
      'expires_at':
          DateTime.now().add(const Duration(hours: 1)).millisecondsSinceEpoch ~/
              1000,
      'refresh_token': 'local-refresh',
      'user': {
        'id': 'viewer-1',
        'aud': 'authenticated',
        'app_metadata': <String, dynamic>{},
        'user_metadata': <String, dynamic>{},
        'created_at': '2026-01-01T00:00:00Z',
      },
    }));
  });

  tearDown(() async {
    client.dispose();
    await server.close(force: true);
  });

  test('lists and removes through the grants endpoint', () async {
    final api = SupabaseConnectedAppsApi(client: client);
    expect((await api.list()).single.name, 'Claude');
    await api.revoke('c1');
    expect(requests, [
      'GET /auth/v1/user/oauth/grants',
      'DELETE /auth/v1/user/oauth/grants?client_id=c1',
    ]);
  });

  test('a server that never answers fails the call instead of hanging it',
      () async {
    stall = true;
    final api = SupabaseConnectedAppsApi(
        client: client, timeout: const Duration(milliseconds: 200));
    await expectLater(api.list().timeout(const Duration(seconds: 5)),
        throwsA(isA<TimeoutException>().having(
            (e) => e.duration, 'duration', const Duration(milliseconds: 200))));
    await expectLater(api.revoke('c1').timeout(const Duration(seconds: 5)),
        throwsA(isA<TimeoutException>().having(
            (e) => e.duration, 'duration', const Duration(milliseconds: 200))));
  });
}
