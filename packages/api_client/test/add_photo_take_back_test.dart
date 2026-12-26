import 'dart:convert';
import 'dart:typed_data';

import 'package:api_client/api_client.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:test/test.dart';

/// A photo's row is made first, then its file, then the row names it. One that
/// stops part way leaves neither (decisions § 3403).
class _FakeServer extends http.BaseClient {
  final rows = <String, String>{};
  final files = <String>{};
  bool uploadFails = false;
  bool linkFails = false;
  bool deleteFails = false;
  bool runGone = false;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final path = request.url.path;
    if (path.contains('/storage/')) {
      if (request.method == 'DELETE') {
        final body = jsonDecode((request as http.Request).body) as Map;
        files.removeAll(body['prefixes'] as List);
        return _json(const <Object>[], 200, request);
      }
      if (uploadFails) return _json(const {'message': 'down'}, 500, request);
      files.add(path.split('/').skip(5).join('/'));
      if (runGone) rows.clear();
      return _json({'Key': path, 'Id': '1'}, 200, request);
    }
    switch (request.method) {
      case 'POST':
        rows['p'] = '';
        return _json({
          'id': 'p',
          'run_id': 'r',
          'route_id': 'r',
          'club_id': 'r',
          'owner_id': 'u',
          'storage_path': '',
          'position_idx': 0,
          'created_at': '2026-01-01T00:00:00Z',
        }, 201, request);
      case 'PATCH':
        if (linkFails) return _json(const {'message': 'down'}, 500, request);
        final body = jsonDecode((request as http.Request).body) as Map;
        if (!rows.containsKey('p')) {
          return _json(const <Object>[], 200, request);
        }
        rows['p'] = body['storage_path'] as String;
        return _json(const [
          {'id': 'p'},
        ], 200, request);
      case 'DELETE':
        if (deleteFails) return _json(const {'message': 'down'}, 500, request);
        rows.remove('p');
        return _json(const <Object>[], 200, request);
    }
    return _json(const <Object>[], 200, request);
  }

  static http.StreamedResponse _json(
          Object? body, int status, http.BaseRequest request) =>
      http.StreamedResponse(Stream.value(utf8.encode(jsonEncode(body))), status,
          headers: {'content-type': 'application/json'}, request: request);
}

void main() {
  late _FakeServer fake;
  late ApiClient api;

  setUp(() async {
    fake = _FakeServer();
    final client = SupabaseClient('http://127.0.0.1:24321', 'test-anon-key',
        httpClient: fake);
    addTearDown(client.dispose);
    await client.auth.setInitialSession(jsonEncode({
      'access_token': 'fake-token',
      'token_type': 'bearer',
      'user': {
        'id': 'u',
        'aud': 'authenticated',
        'app_metadata': <String, dynamic>{},
        'user_metadata': <String, dynamic>{},
        'created_at': '2026-01-01T00:00:00Z',
      },
    }));
    api = ApiClient.withClient(client);
  });

  final bytes = Uint8List.fromList([1]);
  final adds = <String, Future<Object?> Function()>{
    'run': () => api.addRunPhoto(
        runId: 'r', bytes: bytes, contentType: 'image/jpeg', extension: 'jpg'),
    'route': () => api.addRoutePhoto(
        routeId: 'r', bytes: bytes, contentType: 'image/jpeg', extension: 'jpg'),
    'club': () => api.addClubPhoto(
        clubId: 'r', bytes: bytes, contentType: 'image/jpeg', extension: 'jpg'),
  };

  for (final MapEntry(key: kind, value: add) in adds.entries) {
    test('$kind photo: the row names its file', () async {
      await add();
      expect(fake.rows, {'p': 'u/p.jpg'});
      expect(fake.files, {'u/p.jpg'});
    });

    test('$kind photo: a failed upload or link leaves no row and no file',
        () async {
      for (final fail in [
        () => fake.uploadFails = true,
        () => fake
          ..uploadFails = false
          ..linkFails = true,
      ]) {
        fail();
        await expectLater(add(), throwsA(anything));
        expect(fake.rows, isEmpty);
        expect(fake.files, isEmpty);
      }
    });

    test('$kind photo: its row went with the $kind meanwhile, so the file goes',
        () async {
      fake.runGone = true;
      await expectLater(add(), throwsA(anything));
      expect(fake.files, isEmpty);
    });

    test('$kind photo: a row that cannot be removed keeps its file', () async {
      fake
        ..linkFails = true
        ..deleteFails = true;
      await expectLater(add(), throwsA(anything));
      expect(fake.rows, contains('p'));
      expect(fake.files, {'u/p.jpg'});
    });
  }
}
