/// A race whose `ensure_race_session` failed is unread, not "not open yet"
/// (decisions § 3452). Driven against a loopback PostgREST stand-in, as
/// `social_service_event_cancellations_known_test.dart` is.
@TestOn('vm')
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../lib/social_service.dart';

void main() {
  final at = DateTime.utc(2026, 12, 28, 9);
  late HttpServer server;
  late SupabaseClient client;
  late SocialService social;
  String? ensureCode;
  var created = false;
  var asks = 0;

  setUp(() async {
    ensureCode = null;
    created = false;
    asks = 0;
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((req) async {
      await req.drain<void>();
      final res = req.response..headers.contentType = ContentType.json;
      if (req.uri.path == '/rest/v1/rpc/ensure_race_session') {
        asks++;
        if (ensureCode != null) {
          res.statusCode = HttpStatus.badRequest;
          res.write(jsonEncode({'code': ensureCode, 'message': 'refused'}));
        } else {
          created = true;
          res.write('true');
        }
      } else {
        res.write(jsonEncode([
          if (created)
            {
              'event_id': 'e1',
              'instance_start': at.toIso8601String(),
              'status': 'armed',
              'start_mode': 'scheduled_go',
              'is_auto_approve': false,
              'created_at': at.toIso8601String(),
              'updated_at': at.toIso8601String(),
            },
        ]));
      }
      await res.close();
    });
    client =
        SupabaseClient('http://127.0.0.1:${server.port}', 'eyJ.local.test');
    social = SocialService.withClient(client);
  });

  tearDown(() async {
    client.dispose();
    await server.close(force: true);
  });

  test('a session that could not be asked for fails the read that finds none',
      () async {
    ensureCode = '57014';
    expect(await social.ensureRaceSession('e1', at), isFalse);
    await expectLater(social.fetchRaceSession('e1', at),
        throwsA(isA<PostgrestException>()));
  });

  test('the next read asks again and finds the race', () async {
    ensureCode = '57014';
    await social.ensureRaceSession('e1', at);
    ensureCode = null;
    expect((await social.fetchRaceSession('e1', at))?.status, 'armed');
    expect(asks, 2);
  });

  test('a refusal is an answer: no race, and it is not asked for again',
      () async {
    for (final code in ['23514', '42501']) {
      ensureCode = code;
      asks = 0;
      expect(await social.ensureRaceSession('e1', at), isFalse);
      expect(await social.fetchRaceSession('e1', at), isNull);
      expect(asks, 1, reason: code);
    }
  });

  test('a race nobody asked for reads as none', () async {
    expect(await social.fetchRaceSession('e1', at), isNull);
    expect(asks, 0);
  });
}
