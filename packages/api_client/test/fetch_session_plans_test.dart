import 'dart:convert';

import 'package:api_client/api_client.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:test/test.dart';

/// `fetchSessionPlans` and `fetchSessionPlan` report a failed read as a
/// failure, never as "no session plans" or "not found". The fake sits at the http boundary; the PostgREST builders
/// and ApiClient above it are real.
class _FakeHttp extends http.BaseClient {
  final List<http.BaseRequest> requests = [];
  int status = 200;
  Object body = const <dynamic>[];

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    requests.add(request);
    return http.StreamedResponse(
      Stream.value(utf8.encode(jsonEncode(body))),
      status,
      headers: {'content-type': 'application/json'},
      request: request,
    );
  }
}

Map<String, dynamic> _plan(String id, {bool? official}) => {
      'id': id,
      'author_id': 'runner-1',
      'title': 'Plan $id',
      'is_public': false,
      'created_at': '2026-01-01T00:00:00Z',
      'updated_at': '2026-01-01T00:00:00Z',
      'is_official': ?official,
    };

void main() {
  late _FakeHttp fake;
  late SupabaseClient client;
  late ApiClient api;

  Future<void> signIn() => client.auth.setInitialSession(jsonEncode({
        'access_token': 'fake-token',
        'token_type': 'bearer',
        'user': {
          'id': 'runner-1',
          'aud': 'authenticated',
          'app_metadata': <String, dynamic>{},
          'user_metadata': <String, dynamic>{},
          'created_at': '2026-01-01T00:00:00Z',
        },
      }));

  Iterable<http.BaseRequest> reads() => fake.requests
      .where((r) => r.url.path.endsWith('/rest/v1/session_plans'));

  setUp(() {
    fake = _FakeHttp();
    client = SupabaseClient(
      'http://127.0.0.1:24321',
      'test-anon-key',
      httpClient: fake,
    );
    api = ApiClient.withClient(client);
  });

  tearDown(() => client.dispose());

  test('a server error throws instead of answering no plans', () async {
    await signIn();
    fake.status = 500;
    fake.body = {'code': 'XX000', 'message': 'internal error'};
    await expectLater(
      api.fetchSessionPlans(),
      throwsA(isA<PostgrestException>()),
    );
  });

  test('a row the client cannot read throws instead of answering no plans',
      () async {
    await signIn();
    fake.body = [
      {'id': 'p1'},
    ];
    await expectLater(api.fetchSessionPlans(), throwsA(anything));
  });

  test('an empty answer is an empty list', () async {
    await signIn();
    expect(await api.fetchSessionPlans(), isEmpty);
    expect(reads(), hasLength(1));
  });

  test('rows come back newest edit first with their official flag', () async {
    await signIn();
    fake.body = [_plan('p1', official: true), _plan('p2')];
    final plans = await api.fetchSessionPlans();
    expect(plans.map((p) => (p.plan.id, p.isOfficial)),
        [('p1', true), ('p2', false)]);
    final q = reads().single.url.queryParameters;
    expect(q['select'], '*,is_official');
    expect(q['order'], 'updated_at.desc.nullslast');
  });

  test('a signed-out caller reads nothing and sends no request', () async {
    fake.status = 500;
    expect(await api.fetchSessionPlans(), isEmpty);
    expect(reads(), isEmpty);
  });

  test('one plan: a server error throws instead of answering not found',
      () async {
    await signIn();
    fake.status = 500;
    fake.body = {'code': 'XX000', 'message': 'internal error'};
    await expectLater(
      api.fetchSessionPlan('p1'),
      throwsA(isA<PostgrestException>()),
    );
  });

  test('one plan: a missing or hidden row is null', () async {
    await signIn();
    expect(await api.fetchSessionPlan('p1'), isNull);
    expect(reads(), hasLength(1));
  });
}
