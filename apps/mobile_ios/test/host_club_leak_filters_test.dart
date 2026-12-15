/// A posted group run lives in a hidden host club (`clubs.kind = 'host'`,
/// decisions § 2982). The readers that list, pick or count CLUBS must leave
/// those out on the server, or the runner meets their own run as a club in
/// the Clubs tab, in every club picker and in people suggestions. This pins
/// the filter each reader sends, against a loopback PostgREST stand-in that
/// records the query (the shape `social_service_search_fallback_test.dart`
/// uses).
@TestOn('vm')
library;

import 'dart:convert';
import 'dart:io';

import 'package:api_client/api_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../lib/social_service.dart';

class _Recorder {
  _Recorder(this._server) {
    _server.listen((req) async {
      await req.drain<void>();
      requests.add(req.uri);
      req.response
        ..headers.contentType = ContentType.json
        ..write('[]');
      await req.response.close();
    });
  }

  static Future<_Recorder> start() async =>
      _Recorder(await HttpServer.bind(InternetAddress.loopbackIPv4, 0));

  final HttpServer _server;
  final requests = <Uri>[];

  int get port => _server.port;

  Future<void> close() => _server.close(force: true);

  Uri on(String path) => requests.firstWhere((u) => u.path == path);
}

void main() {
  late _Recorder server;
  late SupabaseClient client;

  setUp(() async {
    server = await _Recorder.start();
    client =
        SupabaseClient('http://127.0.0.1:${server.port}', 'eyJ.local.test');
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
    await server.close();
  });

  test('the Clubs tab browse reads clubs of kind club only', () async {
    await SocialService.withClient(client).browseClubs();
    final q = server.on('/rest/v1/clubs').queryParameters;
    expect(q['kind'], 'eq.club');
    expect(q['select'], contains('kind'));
  });

  test('my clubs, which feeds the Clubs tab and every club picker, reads kind club only',
      () async {
    await SocialService.withClient(client).fetchMyClubs();
    final q = server.on('/rest/v1/club_members').queryParameters;
    expect(q['clubs.kind'], 'eq.club');
  });

  test('people suggestions count shared clubs, never a host club', () async {
    await ApiClient.withClient(client).fetchSuggestedPeople();
    final q = server.on('/rest/v1/club_members').queryParameters;
    expect(q['clubs.kind'], 'eq.club');
    expect(q['select'], contains('clubs!inner(kind)'));
  });
}
