import 'dart:convert';

import 'package:api_client/api_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';

/// A yes erases the phone's only copy of the account's runs, so it takes the
/// server's own `gone: true` and nothing else (decisions § 3421).
class _FakeHttp extends http.BaseClient {
  int status = 200;
  Object? body;
  bool offline = false;
  String type = 'application/json';
  final List<http.Request> requests = [];

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    requests.add(request as http.Request);
    if (offline) throw http.ClientException('offline', request.url);
    return http.StreamedResponse(
        Stream.value(utf8.encode(body is String ? body! as String : jsonEncode(body))),
        status,
        headers: {'content-type': type},
        request: request);
  }
}

void main() {
  late _FakeHttp fake;
  late SupabaseClient client;
  late ApiClient api;

  setUp(() {
    fake = _FakeHttp();
    client = SupabaseClient('http://127.0.0.1:24321', 'test-anon-key',
        httpClient: fake,
        authOptions: const AuthClientOptions(
            authFlowType: AuthFlowType.implicit, autoRefreshToken: false));
    api = ApiClient.withClient(client);
  });
  tearDown(() => client.dispose());

  Future<bool> ask() => api.accountIsGoneByTicket('u-1', 't-1');

  test('asks the status function, never the one that deletes', () async {
    fake.body = {'gone': true};
    expect(await ask(), isTrue);
    expect(fake.requests.single.url.path, '/functions/v1/deletion-status');
    expect(jsonDecode(fake.requests.single.body),
        {'user_id': 'u-1', 'ticket': 't-1'});
  });

  test('false only when the server says the account is there', () async {
    fake.body = {'gone': false};
    expect(await ask(), isFalse);
  });

  for (final (status, body) in [
    (400, {'error': 'invalid_request'}),
    (401, {'error': 'unauthorized'}),
    (403, {'error': 'invalid_ticket'}),
    (403, {'gone': true}),
    (404, {'code': 'NOT_FOUND'}),
    (429, {'error': 'rate_limit_exceeded'}),
    (500, {'error': 'internal'}),
    (503, {'error': 'unavailable'}),
    (200, {'gone': 'true'}),
    (200, {'ok': true}),
    (200, <String, Object>{}),
  ]) {
    test('$status $body is no answer', () async {
      fake
        ..status = status
        ..body = body;
      await expectLater(ask(), throwsA(anything));
    });
  }

  test('a captive portal page and no connection are no answer', () async {
    fake
      ..type = 'text/html'
      ..body = '<html>gone: true</html>';
    await expectLater(ask(), throwsA(anything));
    fake.offline = true;
    await expectLater(ask(), throwsA(anything));
  });

  test('a ticket is asked for by name, and an answer without one throws',
      () async {
    fake.body = {'ticket': 'abc'};
    expect(await api.deletionTicket(), 'abc');
    expect(jsonDecode(fake.requests.single.body), {'issue': true});
    fake.body = {'ok': true};
    await expectLater(api.deletionTicket(), throwsA(anything));
  });
}
