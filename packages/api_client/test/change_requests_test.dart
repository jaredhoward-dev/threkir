import 'dart:convert';

import 'package:api_client/api_client.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:test/test.dart';

class _FakeHttp extends http.BaseClient {
  _FakeHttp(this.body, {this.status = 200});

  final Object? body;
  final int status;
  final List<http.Request> requests = [];

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    requests.add(request as http.Request);
    return http.StreamedResponse(
      Stream.value(utf8.encode(jsonEncode(body))),
      status,
      headers: {'content-type': 'application/json'},
      request: request,
    );
  }
}

ApiClient _api(_FakeHttp fake) {
  final client = SupabaseClient('http://127.0.0.1:24321', 'test-anon-key',
      httpClient: fake);
  addTearDown(client.dispose);
  return ApiClient.withClient(client);
}

final _edit = <String, dynamic>{
  'id': 'r1',
  'app_name': 'Claude',
  'item_kind': 'gym_workout',
  'item_id': 'w1',
  'item_name': 'Leg day',
  'item_date': '2027-01-05T08:00:00+00:00',
  'action': 'edit',
  'before': {'title': 'Leg day'},
  'after': {'title': 'Legs'},
  'status': 'waiting',
  'created_at': '2027-01-06T08:00:00+00:00',
  'expires_at': '2027-01-07T08:00:00+00:00',
};

void main() {
  test('lists a request with what it would change', () async {
    final fake = _FakeHttp([_edit]);
    final r = (await _api(fake).fetchChangeRequests()).single;
    expect(fake.requests.single.url.path,
        '/rest/v1/rpc/list_change_requests');
    expect(r.id, 'r1');
    expect(r.appName, 'Claude');
    expect(r.itemKind, 'gym_workout');
    expect(r.itemId, 'w1');
    expect(r.itemName, 'Leg day');
    expect(r.itemDate, DateTime.utc(2027, 1, 5, 8));
    expect(r.before, {'title': 'Leg day'});
    expect(r.after, {'title': 'Legs'});
    expect(r.isWaiting, isTrue);
    expect(r.isDelete, isFalse);
    expect(r.expiresAt, DateTime.utc(2027, 1, 7, 8));
    expect(r.answeredIn, isNull);
  });

  test('where it was answered is kept as the server names it', () {
    final rows = parseChangeRequests([
      {..._edit, 'status': 'applied', 'answered_in': 'chat'},
      {..._edit, 'id': 'r2', 'status': 'applied', 'answered_in': 'app'},
      {..._edit, 'id': 'r3', 'status': 'applied', 'answered_in': 7},
    ]);
    expect(rows.map((r) => r.answeredIn), ['chat', 'app', null]);
    expect(rows.first.asApplied().answeredIn, 'app');
  });

  test('keeps what this build does not know, and a row with gaps', () {
    final rows = parseChangeRequests([
      {
        ..._edit,
        'item_kind': 'spaceship',
        'action': 'merge',
        'status': 'paused',
        'before': {'warp': 1},
      },
      {'id': 'r2'},
      {'app_name': 'no id to answer'},
      'not a row',
    ]);
    expect(rows.map((r) => r.id), ['r1', 'r2']);
    expect(rows.first.itemKind, 'spaceship');
    expect(rows.first.action, 'merge');
    expect(rows.first.before, {'warp': 1});
    expect(rows.first.isWaiting || rows.first.isApplied, isFalse);
    expect(rows.last.appName, isNull);
    expect(rows.last.after, isNull);
    expect(() => parseChangeRequests({'a': 1}), throwsFormatException);
  });

  test('approve and refuse send the id and the answer', () async {
    for (final answer in ChangeAnswer.values) {
      final fake = _FakeHttp(answer.wire);
      final approve = answer != ChangeAnswer.refused;
      expect(await _api(fake).answerChangeRequest('r1', approve: approve),
          answer);
      expect(fake.requests.single.url.path,
          '/rest/v1/rpc/answer_change_request');
      expect(jsonDecode(fake.requests.single.body),
          {'p_id': 'r1', 'p_approve': approve});
    }
  });

  test('undo sends the id', () async {
    for (final answer in ChangeUndo.values) {
      final fake = _FakeHttp(answer.wire);
      expect(await _api(fake).undoChangeRequest('r1'), answer);
      expect(
          fake.requests.single.url.path, '/rest/v1/rpc/undo_change_request');
      expect(jsonDecode(fake.requests.single.body), {'p_id': 'r1'});
    }
  });

  test('an unknown answer is never read as one of the known ones', () async {
    final api = _api(_FakeHttp('maybe'));
    await expectLater(
        api.answerChangeRequest('r1', approve: true), throwsFormatException);
    await expectLater(api.undoChangeRequest('r1'), throwsFormatException);
  });

  test('switched off is told apart from any other failure', () async {
    Map<String, String> error(String code) => {'code': code, 'message': 'no'};
    final off = _api(_FakeHttp(error('0A000'), status: 400));
    await expectLater(
        off.fetchChangeRequests(), throwsA(isA<ChangeRequestsOff>()));
    await expectLater(off.answerChangeRequest('r1', approve: true),
        throwsA(isA<ChangeRequestsOff>()));
    await expectLater(
        off.undoChangeRequest('r1'), throwsA(isA<ChangeRequestsOff>()));
    final denied = _api(_FakeHttp(error('42501'), status: 403));
    await expectLater(
        denied.fetchChangeRequests(), throwsA(isA<PostgrestException>()));
  });
}
