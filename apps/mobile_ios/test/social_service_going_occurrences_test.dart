/// The idle Run page offers a group run's course on what
/// `fetchGoingOccurrences` answers (issue #1627, decisions § 3145), so a
/// failed cancellation read must fail the answer; Home's Today card
/// (`fetchNextRsvpedEvent`) shows the run instead. Driven against a loopback
/// PostgREST stand-in, as `social_service_viewer_going_to_test.dart` is.
@TestOn('vm')
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../lib/social_service.dart';

void main() {
  final soon = DateTime.now().toUtc().add(const Duration(minutes: 30));
  final later = DateTime.now().toUtc().add(const Duration(minutes: 90));
  late HttpServer server;
  late SupabaseClient client;
  var rsvps = <Map<String, Object?>>[];
  var exceptions = <Map<String, Object?>>[];
  var exceptionsStatus = 200;
  var exceptionReads = 0;
  Uri? rsvpRead;

  Map<String, Object?> rsvp(String id, DateTime at, {bool malformed = false}) =>
      {
        'event_id': id,
        'instance_start': at.toIso8601String(),
        'status': 'going',
        'events': malformed
            ? {'id': id}
            : {
                'id': id,
                'club_id': 'club-1',
                'title': 'Run $id',
                'starts_at': at.toIso8601String(),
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
              },
      };

  setUp(() async {
    rsvps = [rsvp('e1', soon), rsvp('e2', later)];
    exceptions = [];
    exceptionsStatus = 200;
    exceptionReads = 0;
    rsvpRead = null;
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
        rsvpRead = req.uri;
        res.write(jsonEncode(rsvps));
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

  Future<List<EventView>> going() =>
      SocialService.withClient(client).fetchGoingOccurrences(
        window: const Duration(hours: 2),
        startedWithin: const Duration(hours: 2),
      );
  Future<EventView?> card() =>
      SocialService.withClient(client).fetchNextRsvpedEvent();

  test('the occurrences the viewer is going to, soonest first, asked for '
      'from before now', () async {
    final before = DateTime.now().toUtc();
    final found = await going();
    expect([for (final e in found) e.row.id], ['e1', 'e2']);
    expect(found.first.nextInstanceStart.toUtc(), soon);
    expect(found.first.viewerRsvp, 'going');
    expect(found.first.goingCount, isNull);
    expect(found.first.cancellationsKnown, isTrue);
    expect(exceptionReads, 1);

    final bounds = rsvpRead!.queryParametersAll['instance_start']!;
    final from = DateTime.parse(
        bounds.firstWhere((b) => b.startsWith('gte.')).substring(4));
    expect(
        from.isBefore(before.subtract(const Duration(hours: 1, minutes: 59))),
        isTrue,
        reason: 'an occurrence that has already started is still read');
  });

  test('a called-off occurrence is left out', () async {
    exceptions = [
      {'event_id': 'e1', 'instance_start': soon.toIso8601String()},
    ];
    expect([for (final e in await going()) e.row.id], ['e2']);
    expect((await card())?.row.id, 'e2');
  });

  test('a failed cancellation read fails the Run page answer, and the card '
      'still shows the run, marked as unchecked', () async {
    final checked = await card();
    expect(checked?.cancellationsKnown, isTrue);
    expect(checked?.confirmedNextStart?.toUtc(), soon);
    exceptionReads = 0;

    exceptionsStatus = 500;
    await expectLater(going(), throwsA(anything));
    final shown = await card();
    expect(shown?.row.id, 'e1');
    expect(shown?.cancellationsKnown, isFalse);
    expect(shown?.confirmedNextStart, isNull);
    expect(exceptionReads, 2);
  });

  test('a malformed later row does not cost the card the run it shows',
      () async {
    rsvps = [rsvp('e1', soon), rsvp('bad', later, malformed: true)];
    expect((await card())?.row.id, 'e1');
    await expectLater(going(), throwsA(anything));
  });

  test('going to nothing reads no cancellations', () async {
    rsvps = [];
    expect(await going(), isEmpty);
    expect(await card(), isNull);
    expect(exceptionReads, 0);
  });
}
