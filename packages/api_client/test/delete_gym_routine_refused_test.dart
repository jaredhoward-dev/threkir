import 'dart:convert';

import 'package:api_client/api_client.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:test/test.dart';

/// Row security answers a delete it refuses with 200 and no rows, the same as
/// a delete of a row that is already gone. Only a second read tells them
/// apart, and only one of them is a failure.
class _Fake extends http.BaseClient {
  _Fake({required this.removes, required this.stillThere});

  final bool removes;
  final bool stillThere;
  final methods = <String>[];

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    var body = const <Map<String, String>>[];
    if (request.url.path.endsWith('/rest/v1/gym_routines')) {
      methods.add(request.method);
      final found = request.method == 'DELETE' ? removes : stillThere;
      if (found) body = const [{'id': 'r1'}];
    }
    return http.StreamedResponse(
      Stream.value(utf8.encode(jsonEncode(body))),
      200,
      headers: {'content-type': 'application/json'},
      request: request,
    );
  }
}

void main() {
  Future<List<String>> delete({
    required bool removes,
    required bool stillThere,
  }) async {
    final fake = _Fake(removes: removes, stillThere: stillThere);
    final client = SupabaseClient('http://127.0.0.1:24321', 'test-anon-key',
        httpClient: fake);
    addTearDown(client.dispose);
    await ApiClient.withClient(client).deleteGymRoutine('r1');
    return fake.methods;
  }

  test('a removed row is a delete', () async {
    expect(await delete(removes: true, stillThere: false), ['DELETE']);
  });

  test('a routine already gone is what was asked for', () async {
    expect(await delete(removes: false, stillThere: false), ['DELETE', 'GET']);
  });

  test('a routine the server kept is a refusal', () async {
    await expectLater(delete(removes: false, stillThere: true),
        throwsA(isA<GymRoutineDeleteRefused>()));
  });
}
