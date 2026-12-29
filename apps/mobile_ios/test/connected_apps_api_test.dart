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
  late (int, Object?) rpcReply;
  late List<Object?> grants;

  setUp(() async {
    requests = [];
    stall = false;
    grants = [
      {'client': {'id': 'c1', 'name': 'Claude'}},
    ];
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((req) async {
      if (req.uri.path.contains('/rpc/')) {
        final body = await utf8.decoder.bind(req).join();
        requests.add('${req.method} ${req.uri.path} $body'.trim());
        if (stall) return;
        req.response.statusCode = rpcReply.$1;
        req.response.headers.contentType = ContentType.json;
        req.response.write(jsonEncode(rpcReply.$2));
        await req.response.close();
        return;
      }
      requests.add('${req.method} ${req.uri}');
      if (stall) return;
      req.response.headers.contentType = ContentType.json;
      req.response.write(jsonEncode(grants));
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

  test('lists the newest approval first, as web does', () async {
    grants = [
      {'client': {'id': 'undated', 'name': 'A'}},
      {'client': {'id': 'old', 'name': 'B'}, 'granted_at': '2026-01-01T00:00:00Z'},
      {'client': {'id': 'new', 'name': 'C'}, 'granted_at': '2026-12-01T00:00:00Z'},
    ];
    final got = await SupabaseConnectedAppsApi(client: client).list();
    expect([for (final g in got) g.clientId], ['new', 'old', 'undated']);
  });

  Map<String, Object?> refusal(String code) =>
      {'code': code, 'message': 'x', 'details': null, 'hint': null};

  test('reads the levels and sends a change by client id', () async {
    final api = SupabaseConnectedAppsApi(client: client);
    rpcReply = (200, [
      {'client_id': 'c1', 'level': 'add', 'page_version': 2, 'page_is_current': false},
    ]);
    final got = await api.levels();
    expect(got['c1']!.level, ConnectorLevel.add);
    expect(got['c1']!.olderPage, isTrue);
    expect(got['c1']!.canEdit, isFalse);

    rpcReply = (200, 'read');
    expect(await api.setLevel('c1', ConnectorLevel.edit), ConnectorLevel.read,
        reason: 'the server decides');
    expect(requests, [
      'GET /rest/v1/rpc/list_connector_levels',
      'POST /rest/v1/rpc/set_connector_level {"p_client_id":"c1","p_level":"edit"}',
    ]);
  });

  test('switched off, and a server without the functions, are unavailable', () async {
    final api = SupabaseConnectedAppsApi(client: client);
    for (final (status, code) in [(400, '0A000'), (404, 'PGRST202')]) {
      rpcReply = (status, refusal(code));
      await expectLater(api.levels(), throwsA(isA<ConnectorLevelsUnavailable>()));
      await expectLater(api.setLevel('c1', ConnectorLevel.add),
          throwsA(isA<ConnectorLevelsUnavailable>()));
    }
  });

  test('reads and sets who may read run titles and notes by client id', () async {
    final api = SupabaseConnectedAppsApi(client: client);
    rpcReply = (200, [
      {'client_id': 'c1', 'run_notes_allowed': true},
      {'client_id': 'c2', 'run_notes_allowed': false},
    ]);
    expect(await api.runNotes(), {'c1': true, 'c2': false});
    rpcReply = (204, null);
    await api.setRunNotes('c1', false);
    expect(requests, [
      'GET /rest/v1/rpc/list_connector_run_notes',
      'POST /rest/v1/rpc/set_connector_run_notes {"p_client_id":"c1","p_allowed":false}',
    ]);
  });

  test('run notes switched off, and a server without the functions, are off', () async {
    final api = SupabaseConnectedAppsApi(client: client);
    for (final (status, code) in [(400, '0A000'), (404, 'PGRST202')]) {
      rpcReply = (status, refusal(code));
      await expectLater(api.runNotes(), throwsA(isA<ConnectorRunNotesOff>()));
      await expectLater(api.setRunNotes('c1', true), throwsA(isA<ConnectorRunNotesOff>()));
    }
  });

  test('any other run notes failure is not read as off', () async {
    final api = SupabaseConnectedAppsApi(client: client);
    for (final (status, code) in [(500, 'XX000'), (403, '42501')]) {
      rpcReply = (status, refusal(code));
      await expectLater(api.runNotes(), throwsA(isA<PostgrestException>()));
      await expectLater(api.setRunNotes('c1', true), throwsA(isA<PostgrestException>()));
    }
  });

  test('an app to connect again, and any other refusal, are told apart', () async {
    final api = SupabaseConnectedAppsApi(client: client);
    rpcReply = (400, refusal('55000'));
    await expectLater(api.setLevel('c1', ConnectorLevel.edit),
        throwsA(isA<ConnectorReconnectRequired>()));
    rpcReply = (403, refusal('42501'));
    await expectLater(api.levels(), throwsA(isA<PostgrestException>()));
  });

  test('a server that never answers fails the call instead of hanging it',
      () async {
    stall = true;
    final api = SupabaseConnectedAppsApi(
        client: client, timeout: const Duration(milliseconds: 200));
    await expectLater(api.list().timeout(const Duration(seconds: 5)),
        throwsA(isA<TimeoutException>().having(
            (e) => e.duration, 'duration', const Duration(milliseconds: 200))));
    await expectLater(api.levels().timeout(const Duration(seconds: 5)),
        throwsA(isA<TimeoutException>().having(
            (e) => e.duration, 'duration', const Duration(milliseconds: 200))));
    await expectLater(api.revoke('c1').timeout(const Duration(seconds: 5)),
        throwsA(isA<TimeoutException>().having(
            (e) => e.duration, 'duration', const Duration(milliseconds: 200))));
  });
}
