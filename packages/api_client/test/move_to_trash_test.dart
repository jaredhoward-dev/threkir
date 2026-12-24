import 'dart:convert';

import 'package:api_client/api_client.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:test/test.dart';

class _Fake extends http.BaseClient {
  _Fake(this.status, this.answer);

  final int status;
  final Object? answer;
  final sent = <String>[];

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final body = request is http.Request ? request.body : '';
    sent.add('${request.method} ${request.url.path.split('/').last} $body');
    return http.StreamedResponse(
      Stream.value(utf8.encode(jsonEncode(answer))),
      status,
      headers: {'content-type': 'application/json'},
      request: request,
    );
  }
}

const _off = {'code': '0A000', 'message': 'recently deleted is not switched on'};
const _broken = {'code': '57014', 'message': 'timed out'};

void main() {
  late _Fake fake;
  ApiClient api(int status, Object? answer) {
    fake = _Fake(status, answer);
    final client = SupabaseClient('http://127.0.0.1:24321', 'test-anon-key',
        httpClient: fake);
    addTearDown(client.dispose);
    return ApiClient.withClient(client);
  }

  test('a move names the item and reads both answers', () async {
    expect(await api(200, 'moved').moveToTrash('food', 'f1'), TrashMove.moved);
    expect(fake.sent, ['POST move_to_trash {"p_kind":"food","p_id":"f1"}']);
    expect(
        await api(200, 'not_found').moveToTrash('food', 'f1'), TrashMove.notFound);
  });

  test('only the switch being off is off; any other failure throws', () async {
    expect(await api(400, _off).moveToTrash('food', 'f1'), TrashMove.off);
    await expectLater(api(500, _broken).moveToTrash('food', 'f1'),
        throwsA(isA<PostgrestException>()));
    await expectLater(
        api(200, 'later').moveToTrash('food', 'f1'), throwsFormatException);
  });

  test('delete for good has nothing to do while the switch is off', () async {
    await api(200, false).deleteFromTrash('food', 'f1');
    expect(fake.sent, ['POST delete_for_good {"p_kind":"food","p_id":"f1"}']);
    await api(400, _off).deleteFromTrash('food', 'f1');
    await expectLater(api(500, _broken).deleteFromTrash('food', 'f1'),
        throwsA(isA<PostgrestException>()));
  });

  test('the switch reads on, off, or not known', () async {
    expect(await api(200, const []).recentlyDeletedOn(), isTrue);
    expect(await api(400, _off).recentlyDeletedOn(), isFalse);
    expect(await api(500, _broken).recentlyDeletedOn(), isNull);
  });
}
