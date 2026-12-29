import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../lib/deleted_items.dart';

Map<String, dynamic> _row(
  String id, {
  String kind = 'food',
  Object? name = 'Porridge',
  String deletedAt = '2027-03-01T09:00:00.123456+00:00',
}) =>
    {
      'item_kind': kind,
      'item_id': id,
      'name': name,
      'item_date': '2027-02-28T07:00:00+00:00',
      'deleted_at': deletedAt,
      'expires_at': '2027-03-29T09:00:00.123456+00:00',
    };

final _item = DeletedItem(
  kind: DeletedItemKind.gymWorkout,
  id: 'w1',
  name: 'Leg day',
  itemDate: null,
  deletedAt: DateTime.utc(2027, 3, 1),
  expiresAt: DateTime.utc(2027, 3, 29),
);

void main() {
  group('parseDeletedItems', () {
    test('reads every kind', () {
      final page = parseDeletedItems([
        for (final k in [
          'food',
          'gym_workout',
          'gym_routine',
          'session_plan',
          'run',
          'saved_meal',
          'recipe',
        ])
          _row(k, kind: k),
      ], limit: 50);
      expect([for (final i in page.items) i.kind], DeletedItemKind.values);
      expect(page.items.first.name, 'Porridge');
      expect(page.items.first.itemDate, DateTime.utc(2027, 2, 28, 7));
      expect(page.next, isNull);
    });

    test('only a run the server marks is gone on Strava', () {
      final page = parseDeletedItems([
        {..._row('a', kind: 'run'), 'gone_on_strava': true},
        _row('b'),
      ], limit: 50);
      expect([for (final i in page.items) i.goneOnStrava], [true, false]);
    });

    test('a blank name is none', () {
      final page = parseDeletedItems([_row('a', name: ' ')], limit: 50);
      expect(page.items.single.name, isNull);
    });

    test('a full page of kinds this build does not know still has a next page',
        () {
      final page = parseDeletedItems([
        _row('a'),
        _row('b', kind: 'route', deletedAt: '2027-02-20T09:00:00.000001+00:00'),
      ], limit: 2);
      expect(page.items.single.id, 'a');
      expect(page.next, DateTime.utc(2027, 2, 20, 9, 0, 0, 0, 1));
    });

    test('an answer that is not a list is an error, not an empty trash', () {
      expect(() => parseDeletedItems(null, limit: 50), throwsFormatException);
    });
  });

  test('days left are said as the 28 days are', () {
    final gone = _item.expiresAt;
    int left(Duration d) => _item.daysLeft(gone.subtract(d));
    expect(left(const Duration(days: 28)), 28);
    expect(left(const Duration(days: 28) - const Duration(seconds: 5)), 28);
    expect(left(const Duration(days: 1)), 1);
    expect(left(const Duration(hours: 23)), 0);
    expect(left(const Duration(hours: -1)), 0);
  });

  group('SupabaseDeletedItemsApi', () {
    late HttpServer server;
    late SupabaseClient client;
    late SupabaseDeletedItemsApi api;
    late List<String> requests;
    late int status;
    late Object? answer;
    late bool stall;

    setUp(() async {
      requests = [];
      status = 200;
      stall = false;
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((req) async {
        final body = await utf8.decoder.bind(req).join();
        requests.add('${req.method} ${req.uri.path} '
            '${req.uri.queryParameters} $body');
        if (stall) return;
        req.response
          ..statusCode = status
          ..headers.contentType = ContentType.json
          ..write(jsonEncode(answer));
        await req.response.close();
      });
      client =
          SupabaseClient('http://127.0.0.1:${server.port}', 'eyJ.local.test');
      api = SupabaseDeletedItemsApi(
        client: client,
        timeout: const Duration(seconds: 5),
      );
    });

    tearDown(() async {
      client.dispose();
      await server.close(force: true);
    });

    test('the first page sends no start, and the next one keeps microseconds',
        () async {
      answer = [_row('a')];
      final page = await api.list(limit: 1);
      await api.list(before: page.next, limit: 1);
      expect(requests, [
        'GET /rest/v1/rpc/list_deleted_items {p_limit: 1} ',
        'GET /rest/v1/rpc/list_deleted_items '
            '{p_before: 2027-03-01T09:00:00.123456Z, p_limit: 1} ',
      ]);
    });

    test('restore names the kind and id, and reads every answer', () async {
      for (final want in RestoreResult.values) {
        answer = want.wire;
        expect(await api.restore(_item), want);
      }
      expect(
        requests.first,
        'POST /rest/v1/rpc/restore_deleted_item {} '
        '{"p_kind":"gym_workout","p_id":"w1"}',
      );
      answer = 'something new';
      await expectLater(api.restore(_item), throwsFormatException);
    });

    test('delete for good says whether it was there', () async {
      answer = true;
      expect(await api.deleteForGood(_item), isTrue);
      answer = false;
      expect(await api.deleteForGood(_item), isFalse);
      expect(
        requests.first,
        'POST /rest/v1/rpc/delete_for_good {} '
        '{"p_kind":"gym_workout","p_id":"w1"}',
      );
    });

    test('a switch that is off is its own answer, and is not offered',
        () async {
      status = 400;
      answer = {
        'code': '0A000',
        'message': 'recently deleted is not switched on',
      };
      await expectLater(api.list(), throwsA(isA<DeletedItemsOff>()));
      await expectLater(api.restore(_item), throwsA(isA<DeletedItemsOff>()));
      await expectLater(
          api.deleteForGood(_item), throwsA(isA<DeletedItemsOff>()));
      expect(await deletedItemsOffered(api), isFalse);
    });

    test('offered only once the list has answered', () async {
      answer = <Object>[];
      expect(await deletedItemsOffered(api), isTrue);
      status = 403;
      answer = {'code': '42501', 'message': 'recently deleted: not signed in'};
      expect(await deletedItemsOffered(api), isFalse);
    });

    test('a server that never answers fails the call', () async {
      stall = true;
      final quick = SupabaseDeletedItemsApi(
        client: client,
        timeout: const Duration(milliseconds: 200),
      );
      await expectLater(
          quick.restore(_item), throwsA(isA<TimeoutException>()));
    });
  });
}
