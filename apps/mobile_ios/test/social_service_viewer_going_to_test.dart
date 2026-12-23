/// Whether the viewer is going to an occurrence that has already started
/// (issue #1627, decisions § 3136) decides Run this course, so a failed
/// cancellation read must fail the answer, not read as "not called off".
/// Driven against a loopback PostgREST stand-in, the shape
/// `host_club_leak_filters_test.dart` uses.
@TestOn('vm')
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../lib/social_service.dart';

void main() {
  final instance = DateTime.utc(2026, 12, 15, 23, 30);
  late HttpServer server;
  late SupabaseClient client;
  String? status;
  var exceptionsStatus = 200;
  var exceptions = <Map<String, Object?>>[];
  var exceptionReads = 0;

  setUp(() async {
    status = 'going';
    exceptionsStatus = 200;
    exceptions = [];
    exceptionReads = 0;
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((req) async {
      await req.drain<void>();
      final res = req.response..headers.contentType = ContentType.json;
      if (req.uri.path == '/rest/v1/event_exceptions') {
        exceptionReads++;
        res.statusCode = exceptionsStatus;
        res.write(exceptionsStatus == 200
            ? jsonEncode(exceptions)
            : jsonEncode({'message': 'down', 'code': '500'}));
      } else {
        final rows = [
          if (status != null) {'status': status},
        ];
        final single =
            (req.headers.value('accept') ?? '').contains('vnd.pgrst.object');
        if (single && rows.isEmpty) {
          res.statusCode = 406;
          res.write(jsonEncode({'code': 'PGRST116', 'message': 'no rows'}));
        } else {
          res.write(jsonEncode(single ? rows.first : rows));
        }
      }
      await res.close();
    });
    client =
        SupabaseClient('http://127.0.0.1:${server.port}', 'eyJ.local.test');
    await client.auth.recoverSession(jsonEncode({
      'access_token': 'eyJ.local.test',
      'token_type': 'bearer',
      'expires_in': 3600,
      'expires_at':
          DateTime.now().add(const Duration(hours: 1)).millisecondsSinceEpoch ~/
              1000,
      'refresh_token': 'local-refresh',
      'user': {
        'id': 'viewer-1',
        'aud': 'authenticated',
        'app_metadata': <String, dynamic>{},
        'user_metadata': <String, dynamic>{},
        'created_at': '2026-01-01T00:00:00Z',
      },
    }));
  });

  tearDown(() async {
    client.dispose();
    await server.close(force: true);
  });

  Future<bool> going() =>
      SocialService.withClient(client).fetchViewerGoingTo('e1', instance);

  test('going to an occurrence that was not called off', () async {
    expect(await going(), isTrue);
    expect(exceptionReads, 1);
  });

  test('not going', () async {
    status = 'maybe';
    expect(await going(), isFalse);
    status = null;
    expect(await going(), isFalse);
  });

  test('going to an occurrence that was called off', () async {
    exceptions = [
      {'instance_start': '2026-12-15T23:30:00+00:00'},
    ];
    expect(await going(), isFalse);
  });

  test('a failed cancellation read fails the answer instead of reading as '
      'not called off', () async {
    exceptionsStatus = 500;
    await expectLater(going(), throwsA(anything));
    expect(exceptionReads, 1);
  });

  test("the screens' own cancellation read tells a failure from none "
      'cancelled', () async {
    final social = SocialService.withClient(client);
    expect(await social.fetchCancelledInstances('e1'), isEmpty);
    exceptionsStatus = 500;
    expect(await social.fetchCancelledInstances('e1'), isNull);
  });

  test('isOccurrenceCalledOff answers for one occurrence and throws when the '
      'read fails', () async {
    final social = SocialService.withClient(client);
    expect(await social.isOccurrenceCalledOff('e1', instance), isFalse);
    exceptions = [
      {'instance_start': '2026-12-15T23:30:00+00:00'},
    ];
    expect(await social.isOccurrenceCalledOff('e1', instance), isTrue);
    expect(
      await social.isOccurrenceCalledOff(
          'e1', instance.add(const Duration(days: 7))),
      isFalse,
    );
    exceptionsStatus = 500;
    await expectLater(
        social.isOccurrenceCalledOff('e1', instance), throwsA(anything));
  });
}
