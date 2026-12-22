import 'dart:async';
import 'dart:convert';

import 'package:api_client/api_client.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:test/test.dart';

/// A queued delete has only the run's id, and must still remove every file the
/// run has: the row's cascade never reaches Storage.
class _FakeHttp extends http.BaseClient {
  final requests = <http.Request>[];

  /// What the row delete says it removed, and what a read then still finds.
  bool removes = true;
  bool stillThere = false;
  void Function(http.Request request)? onRequest;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    requests.add(request as http.Request);
    onRequest?.call(request);
    final photos = request.url.path.endsWith('/run_photos');
    final row = request.url.path.endsWith('/runs') &&
        !request.url.path.contains('/storage/') &&
        (request.method == 'DELETE' ? removes : stillThere);
    return http.StreamedResponse(
      Stream.value(utf8.encode(jsonEncode([
        if (photos) {'storage_path': 'u/p.jpg', 'thumb_512_path': 'u/p_512.jpg'},
        if (row) {'id': 'r'},
      ]))),
      200,
      headers: {'content-type': 'application/json'},
      request: request,
    );
  }
}

void main() {
  late _FakeHttp fake;
  late SupabaseClient client;
  late ApiClient api;

  setUp(() async {
    fake = _FakeHttp();
    client = SupabaseClient('http://127.0.0.1:24321', 'test-anon-key',
        httpClient: fake);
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
  tearDown(() => client.dispose());

  List<String> removed(String bucket) => [
        for (final r in fake.requests)
          if (r.method == 'DELETE' && r.url.path.endsWith('/object/$bucket'))
            ...(jsonDecode(r.body)['prefixes'] as List).cast<String>(),
      ];
  bool rowDeleted() => fake.requests
      .any((r) => r.method == 'DELETE' && r.url.path == '/rest/v1/runs');

  test('removes every file of the run, then its row, from the id', () async {
    await api.deleteRunById('r');
    expect(removed('runs'), {
      'u/r.json.gz',
      'u/r.hr.json.gz',
      'u/r.smoothed.json.gz',
      'u/r.matched.json.gz',
    });
    expect(removed('run-photos'), ['u/p.jpg', 'u/p_512.jpg']);
    expect(fake.requests.last.url.path, '/rest/v1/runs');
    expect(fake.requests.last.url.queryParameters['id'], 'eq.r');
  });

  for (var steps = 0; steps < 4; steps++) {
    test('a run kept after $steps steps: nothing more is sent', () async {
      var asked = 0;
      await expectLater(
        api.deleteRunById('r', stillWanted: () => asked++ < steps),
        throwsA(isA<RunDeleteWithdrawnException>()),
      );
      expect(rowDeleted(), isFalse);
      expect(removed('runs').isEmpty, steps == 0);
      expect(removed('run-photos').isEmpty, steps < 3);
    });
  }

  test('nothing removed and nothing there: done', () async {
    fake.removes = false;
    await api.deleteRunById('r');
  });

  test('nothing removed and the run still there: refused', () async {
    fake
      ..removes = false
      ..stillThere = true;
    await expectLater(
        api.deleteRunById('r'), throwsA(isA<RunDeleteRefusedException>()));
  });

  test('a sign-out before a step: nothing more is sent', () async {
    fake.onRequest = (r) {
      if (r.url.path.endsWith('/run_photos')) unawaited(client.auth.signOut(scope: SignOutScope.local));
    };
    await expectLater(
        api.deleteRunById('r'), throwsA(isA<RunDeleteRefusedException>()));
    expect(rowDeleted(), isFalse);
    expect(removed('run-photos'), isEmpty);
  });

  test('a sign-out while the row delete is out: not taken for done', () async {
    fake
      ..removes = false
      ..onRequest = (r) {
        if (r.method == 'DELETE' && r.url.path == '/rest/v1/runs') {
          unawaited(client.auth.signOut(scope: SignOutScope.local));
        }
      };
    await expectLater(
        api.deleteRunById('r'), throwsA(isA<RunDeleteRefusedException>()));
  });
}
