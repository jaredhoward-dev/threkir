import 'dart:convert';

import 'package:api_client/api_client.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:test/test.dart';

/// A feed page's kudos and comment counts come from the grouped
/// `run_engagement_counts` read, one row per run, as web's
/// `fetchEngagementSummaries` reads them. They used to be every `run_kudos`
/// and `run_comments` row of the page, downloaded and counted on the phone.
/// The fake plays PostgREST at the http boundary and records each request.
class _FakePostgrest extends http.BaseClient {
  final requests = <http.BaseRequest>[];
  Object counts = const <dynamic>[];
  Object viewerKudos = const <dynamic>[];
  int countsStatus = 200;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    if (request.url.path.contains('/rest/v1/')) requests.add(request);
    Object reply = const <dynamic>[];
    var status = 200;
    if (request.url.path.endsWith('/rpc/run_engagement_counts')) {
      status = countsStatus;
      reply = status == 200 ? counts : {'message': 'boom', 'code': 'XX000'};
    } else if (request.url.path.endsWith('/run_kudos')) {
      reply = viewerKudos;
    }
    return http.StreamedResponse(
      Stream.value(utf8.encode(jsonEncode(reply))),
      status,
      headers: {'content-type': 'application/json'},
      request: request,
    );
  }
}

void main() {
  late _FakePostgrest fake;
  late SupabaseClient client;
  late ApiClient api;

  Future<void> signIn() => client.auth.setInitialSession(
    jsonEncode({
      'access_token': 'fake-token',
      'token_type': 'bearer',
      'user': {
        'id': 'me',
        'aud': 'authenticated',
        'app_metadata': <String, dynamic>{},
        'user_metadata': <String, dynamic>{},
        'created_at': '2026-01-01T00:00:00Z',
      },
    }),
  );

  setUp(() {
    fake = _FakePostgrest();
    client = SupabaseClient(
      'http://127.0.0.1:24321',
      'test-anon-key',
      httpClient: fake,
    );
    api = ApiClient.withClient(client);
  });

  tearDown(() => client.dispose());

  List<String> paths() => [
    for (final r in fake.requests) r.url.path.split('/rest/v1').last,
  ];

  test('counts are the grouped read; the viewer flag is their own kudos',
      () async {
    await signIn();
    fake.counts = [
      {'run_id': 'r1', 'kudos_count': 12, 'comment_count': 3},
      {'run_id': 'r2', 'kudos_count': 0, 'comment_count': 0},
    ];
    fake.viewerKudos = [
      {'run_id': 'r1'},
    ];

    final got = await api.fetchEngagementSummaries(['r1', 'r2', 'r3']);

    expect(paths()..sort(), ['/rpc/run_engagement_counts', '/run_kudos']);
    final rpc = fake.requests.firstWhere((r) => r.url.path.contains('/rpc/'));
    expect(rpc.method, 'POST');
    expect(jsonDecode((rpc as http.Request).body), {
      'p_run_ids': ['r1', 'r2', 'r3'],
    });
    final kudos = fake.requests.firstWhere(
      (r) => r.url.path.endsWith('/run_kudos'),
    );
    expect(kudos.url.queryParameters['user_id'], 'eq.me');
    expect(kudos.url.queryParameters['select'], 'run_id');

    expect(got['r1'], (kudosCount: 12, viewerHasKudos: true, commentCount: 3));
    expect(got['r2'], (kudosCount: 0, viewerHasKudos: false, commentCount: 0));
    expect(
      got['r3'],
      (kudosCount: 0, viewerHasKudos: false, commentCount: 0),
      reason: 'a run the read left out still gets an answer',
    );
  });

  test('signed out reads the counts alone', () async {
    fake.counts = [
      {'run_id': 'r1', 'kudos_count': 2, 'comment_count': 1},
    ];
    final got = await api.fetchEngagementSummaries(['r1']);
    expect(paths(), ['/rpc/run_engagement_counts']);
    expect(got['r1'], (kudosCount: 2, viewerHasKudos: false, commentCount: 1));
  });

  test('no runs asks the server nothing', () async {
    expect(await api.fetchEngagementSummaries(const []), isEmpty);
    expect(fake.requests, isEmpty);
  });

  test('a failed count read throws: zero is an answer, not a fallback',
      () async {
    await signIn();
    fake.countsStatus = 500;
    await expectLater(
      api.fetchEngagementSummaries(['r1']),
      throwsA(anything),
    );
  });
}
