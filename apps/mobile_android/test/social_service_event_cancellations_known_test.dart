/// An event read that could not check for cancellations still answers the
/// event, marked as unchecked, so a page can show the run without acting on
/// it as being on (decisions § 3173). Driven against a loopback PostgREST
/// stand-in, as `social_service_going_occurrences_test.dart` is.
@TestOn('vm')
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../lib/social_service.dart';

void main() {
  final now = DateTime.now().toUtc();
  final start = DateTime.utc(now.year, now.month, now.day + 2, 12);
  late HttpServer server;
  late SupabaseClient client;
  var exceptions = <Map<String, Object?>>[];
  var exceptionsStatus = 200;

  setUp(() async {
    exceptions = [];
    exceptionsStatus = 200;
    final event = <String, Object?>{
      'id': 'e1',
      'club_id': 'club-1',
      'title': 'Tuesday 5k',
      'starts_at': start.toIso8601String(),
      'timezone': 'UTC',
      'duration_min': 60,
      'meet_label': 'Car park',
      'author_id': 'host',
      'created_at': '2026-01-01T00:00:00Z',
      'updated_at': '2026-01-01T00:00:00Z',
      'category': 'run',
      'race_start_mode': 'host_go',
      'race_auto_approve': false,
      'is_public': true,
      'park_course_id': null,
      'park_course': null,
    };
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((req) async {
      await req.drain<void>();
      final res = req.response..headers.contentType = ContentType.json;
      if (req.uri.path == '/rest/v1/event_exceptions') {
        res.statusCode = exceptionsStatus;
        res.write(exceptionsStatus == 200
            ? jsonEncode(exceptions)
            : jsonEncode({'message': 'down', 'code': '500'}));
      } else {
        final row = req.uri.path == '/rest/v1/events'
            ? event
            : <String, Object?>{'event_id': 'e1', 'status': 'going'};
        final single =
            (req.headers.value('accept') ?? '').contains('vnd.pgrst.object');
        res.headers.set('content-range', '0-0/1');
        if (req.method != 'HEAD') {
          res.write(jsonEncode(single ? row : [row]));
        }
      }
      await res.close();
    });
    client =
        SupabaseClient('http://127.0.0.1:${server.port}', 'eyJ.local.test');
  });

  tearDown(() async {
    client.dispose();
    await server.close(force: true);
  });

  Future<EventView?> read() =>
      SocialService.withClient(client).fetchEventById('e1');
  Future<List<EventView>> list() =>
      SocialService.withClient(client).fetchUpcomingEvents('club-1');

  test('a next occurrence checked against the cancellations is confirmed',
      () async {
    final e = await read();
    expect(e?.hasLiveOccurrence, isTrue);
    expect(e?.cancellationsKnown, isTrue);
    expect(e?.confirmedNextStart, e?.nextInstanceStart);
  });

  test('a called-off one-off has no live occurrence', () async {
    exceptions = [
      {'event_id': 'e1', 'instance_start': start.toIso8601String()},
    ];
    final e = await read();
    expect(e?.hasLiveOccurrence, isFalse);
    expect(e?.cancellationsKnown, isTrue);
    expect(e?.confirmedNextStart, isNull);
  });

  test('a failed cancellation read still answers the event, unconfirmed, and '
      'the club list still shows it', () async {
    exceptionsStatus = 500;
    final e = await read();
    expect(e?.hasLiveOccurrence, isTrue);
    expect(e?.cancellationsKnown, isFalse);
    expect(e?.confirmedNextStart, isNull);
    expect([for (final x in await list()) x.row.id], ['e1']);
  });
}
