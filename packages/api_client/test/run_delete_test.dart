import 'dart:async';
import 'dart:convert';

import 'package:api_client/api_client.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:test/test.dart';

/// A queued delete has only the run's id. The server deletes the row and lists
/// its files in one step, so this phone removes no file of a run that is there.
class _FakeHttp extends http.BaseClient {
  final requests = <http.Request>[];

  /// The row's stamp, null when the account does not hold it, and the stamps
  /// it moves on to, one before each delete that reaches it.
  String? stamp = 's1';
  final moves = <String>[];

  /// Whether the run's fundraiser took money, which the database refuses with.
  bool donatedTo = false;
  void Function(http.Request request)? onRequest;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    requests.add(request as http.Request);
    onRequest?.call(request);
    final path = request.url.path;
    if (donatedTo && path.endsWith('/rpc/delete_run_for_good')) {
      final refusal = {'code': '55006', 'message': 'no', 'details': null};
      return http.StreamedResponse(
          Stream.value(utf8.encode(jsonEncode(refusal))), 400,
          headers: {'content-type': 'application/json'}, request: request);
    }
    final Object answer;
    if (path.endsWith('/rpc/delete_run_for_good')) {
      if (moves.isNotEmpty) stamp = moves.removeAt(0);
      final expected =
          (jsonDecode(request.body) as Map)['p_expected_updated_at'];
      answer = stamp == null
          ? 'not_found'
          : expected != stamp
              ? 'changed'
              : 'deleted';
      if (answer == 'deleted') stamp = null;
    } else {
      answer = [
        if (path == '/rest/v1/runs' && stamp != null)
          {'id': 'r', 'user_id': 'u', 'updated_at': stamp},
      ];
    }
    return http.StreamedResponse(
      Stream.value(utf8.encode(jsonEncode(answer))),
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

  List<String> removed() => [
        for (final r in fake.requests)
          if (r.method == 'DELETE' && r.url.path.contains('/object/'))
            ...(jsonDecode(r.body)['prefixes'] as List).cast<String>(),
      ];
  List<Object?> versionsSent() => [
        for (final r in fake.requests)
          if (r.url.path.endsWith('/rpc/delete_run_for_good'))
            (jsonDecode(r.body) as Map)['p_expected_updated_at'],
      ];

  test('deletes the version it read and removes no file itself', () async {
    await api.deleteRunById('r');
    expect(versionsSent(), ['s1']);
    expect(fake.stamp, isNull);
    expect(removed(), isEmpty);
  });

  for (var steps = 0; steps < 2; steps++) {
    test('a run kept after $steps steps: nothing is deleted', () async {
      var asked = 0;
      await expectLater(
        api.deleteRunById('r', stillWanted: () => asked++ < steps),
        throwsA(isA<RunDeleteWithdrawnException>()),
      );
      expect(versionsSent(), isEmpty);
      expect(removed(), isEmpty);
    });
  }

  test('a run the database refuses is kept, with its code', () async {
    fake.donatedTo = true;
    await expectLater(
        api.deleteRunById('r'),
        throwsA(isA<PostgrestException>()
            .having((e) => e.code, 'code', '55006')));
    expect(fake.stamp, 's1');
    expect(removed(), isEmpty);
  });

  test('a run the account never got: only its files go', () async {
    fake.stamp = null;
    await api.deleteRunById('r');
    expect(removed(), {
      'u/r.json.gz',
      'u/r.hr.json.gz',
      'u/r.smoothed.json.gz',
      'u/r.matched.json.gz',
    });
  });

  test('a run uploaded after it was not found keeps its row and its files',
      () async {
    fake.stamp = null;
    fake.moves.addAll(['back', 'back']);
    var kept = false;
    fake.onRequest = (r) {
      if (r.url.path.endsWith('/rpc/delete_run_for_good')) kept = true;
    };
    await expectLater(api.deleteRunById('r', stillWanted: () => !kept),
        throwsA(isA<RunDeleteWithdrawnException>()));
    expect(fake.stamp, 'back');
    expect(removed(), isEmpty);
  });

  test('a version a job moved on is read again', () async {
    fake.moves.addAll(['s2', 's2']);
    await api.deleteRunById('r');
    expect(versionsSent(), ['s1', 's2']);
  });

  test('a run kept and uploaded while its delete was on the way stays, map '
      'and all', () async {
    fake.moves.add('uploaded again');
    var kept = false;
    fake.onRequest = (r) {
      if (r.url.path.endsWith('/rpc/delete_run_for_good')) kept = true;
    };
    await expectLater(api.deleteRunById('r', stillWanted: () => !kept),
        throwsA(isA<RunDeleteWithdrawnException>()));
    expect(fake.stamp, 'uploaded again');
    expect(removed(), isEmpty);
  });

  test('a run that keeps changing is refused after three tries', () async {
    fake.moves.addAll(['a', 'b', 'c', 'd']);
    await expectLater(
        api.deleteRunById('r'), throwsA(isA<RunDeleteRefusedException>()));
    expect(versionsSent(), hasLength(3));
  });

  test('a sign-out before the delete: nothing is sent', () async {
    fake.onRequest = (r) {
      if (r.url.path == '/rest/v1/runs') {
        unawaited(client.auth.signOut(scope: SignOutScope.local));
      }
    };
    await expectLater(
        api.deleteRunById('r'), throwsA(isA<RunDeleteRefusedException>()));
    expect(versionsSent(), isEmpty);
  });

  test('a sign-out while the delete is out: not taken for done', () async {
    fake
      ..stamp = null
      ..onRequest = (r) {
        if (r.url.path.endsWith('/rpc/delete_run_for_good')) {
          unawaited(client.auth.signOut(scope: SignOutScope.local));
        }
      };
    await expectLater(
        api.deleteRunById('r'), throwsA(isA<RunDeleteRefusedException>()));
    expect(removed(), isEmpty);
  });
}
