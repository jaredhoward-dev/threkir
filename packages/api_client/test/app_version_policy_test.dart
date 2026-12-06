import 'dart:convert';

import 'package:api_client/api_client.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:test/test.dart';

/// `fetchAppVersionPolicy` names its RPC and parameter by hand, so a renamed
/// function or a misspelled `p_platform` would reach the server as a 404 the
/// launch check swallows as "no policy" (decisions § 2874). The fake sits at
/// the http boundary; the PostgREST builders and ApiClient above it are real.
class _FakeHttp extends http.BaseClient {
  final List<http.BaseRequest> requests = [];
  Object body = const <dynamic>[];
  int status = 200;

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

void main() {
  late _FakeHttp fake;
  late SupabaseClient client;
  late ApiClient api;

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

  test('reads the policy RPC as a GET with the platform, signed out', () async {
    await api.fetchAppVersionPolicy('android');

    final req = fake.requests.single;
    expect(req.method, 'GET');
    expect(req.url.path, '/rest/v1/rpc/app_version_policy');
    expect(req.url.queryParameters, {'p_platform': 'android'});
  });

  test('maps the row to its two versions', () async {
    fake.body = [
      {'minimum_version': '1.30.0', 'recommended_version': '1.37.0'},
    ];

    expect(
      await api.fetchAppVersionPolicy('android'),
      const AppVersionPolicy(minimum: '1.30.0', recommended: '1.37.0'),
    );
  });

  test('a null or blank version reads as none', () async {
    fake.body = [
      {'minimum_version': null, 'recommended_version': '  '},
    ];

    expect(
      await api.fetchAppVersionPolicy('ios'),
      const AppVersionPolicy(),
    );
  });

  test('no row is no policy', () async {
    fake.body = const <dynamic>[];

    expect(await api.fetchAppVersionPolicy('ios'), isNull);
  });

  test('a server error throws for the caller to treat as no policy', () async {
    fake.status = 500;
    fake.body = {'message': 'boom'};

    expect(
      api.fetchAppVersionPolicy('android'),
      throwsA(isA<PostgrestException>()),
    );
  });
}
