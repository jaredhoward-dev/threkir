/// Drives the real `SocialService.uploadClubLogo` / `removeClubLogo` against a
/// loopback Storage + PostgREST stand-in, so the wire order the club-logo
/// Storage policies depend on is pinned rather than faked away: the policies
/// grant INSERT + DELETE on `avatars/clubs/{club_id}/logo.{ext}` and no
/// upsert, so every stored logo has to go before the new one is written, and
/// a failed row update must take the just-written object back out.
@TestOn('vm')
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../lib/social_service.dart';

/// Records every request in arrival order and fails the `clubs` update on
/// demand.
class _FakeBackend {
  _FakeBackend(this._server) {
    _server.listen(_handle);
  }

  static Future<_FakeBackend> start() async =>
      _FakeBackend(await HttpServer.bind(InternetAddress.loopbackIPv4, 0));

  final HttpServer _server;
  final List<String> calls = [];
  final List<Map<String, dynamic>> clubPatches = [];
  final List<List<String>> removed = [];
  final List<String> uploadUpsertHeaders = [];
  bool failClubUpdate = false;

  int get port => _server.port;

  Future<void> close() => _server.close(force: true);

  Future<void> _handle(HttpRequest req) async {
    final body = await utf8.decoder.bind(req).join();
    final res = req.response..headers.contentType = ContentType.json;
    final path = req.uri.path;
    calls.add('${req.method} $path');

    if (req.method == 'DELETE' && path == '/storage/v1/object/avatars') {
      final prefixes = ((jsonDecode(body) as Map)['prefixes'] as List)
          .cast<String>();
      removed.add(prefixes);
      res.write('[]');
    } else if (req.method == 'POST' &&
        path.startsWith('/storage/v1/object/avatars/')) {
      uploadUpsertHeaders.add(req.headers.value('x-upsert') ?? '');
      res.write(jsonEncode({
        'Key': path.substring('/storage/v1/object/'.length),
      }));
    } else if (req.method == 'PATCH' && path == '/rest/v1/clubs') {
      calls[calls.length - 1] += '?${req.uri.query}';
      clubPatches.add((jsonDecode(body) as Map).cast<String, dynamic>());
      if (failClubUpdate) {
        res.statusCode = HttpStatus.internalServerError;
        res.write(jsonEncode(
          {'message': 'fake postgrest failure', 'code': 'XX000'},
        ));
      } else {
        res.statusCode = HttpStatus.noContent;
      }
    } else {
      res.statusCode = HttpStatus.notFound;
      res.write('{}');
    }
    await res.close();
  }
}

void main() {
  late _FakeBackend fake;
  late SupabaseClient client;
  late SocialService social;
  late int notifications;

  const club = 'club-1';
  const allLogoPaths = [
    'clubs/club-1/logo.jpg',
    'clubs/club-1/logo.png',
    'clubs/club-1/logo.webp',
  ];
  final bytes = Uint8List.fromList(List<int>.filled(64, 7));

  setUp(() async {
    fake = await _FakeBackend.start();
    client = SupabaseClient('http://127.0.0.1:${fake.port}', 'eyJ.local.test');
    social = SocialService.withClient(client);
    notifications = 0;
    social.addListener(() => notifications++);
  });

  tearDown(() async {
    client.dispose();
    await fake.close();
  });

  group('uploadClubLogo', () {
    test('removes every stored logo, inserts, then points the row at it',
        () async {
      final url = await social.uploadClubLogo(
        club,
        bytes: bytes,
        contentType: 'image/png',
      );

      expect(fake.calls, [
        'DELETE /storage/v1/object/avatars',
        'POST /storage/v1/object/avatars/clubs/club-1/logo.png',
        'PATCH /rest/v1/clubs?id=eq.club-1',
      ]);
      expect(fake.removed.single, allLogoPaths);
      expect(fake.uploadUpsertHeaders.single, 'false',
          reason: 'the policies grant INSERT, not the upsert path');

      final base = 'http://127.0.0.1:${fake.port}'
          '/storage/v1/object/public/avatars/clubs/club-1/logo.png';
      expect(url, matches(RegExp('^${RegExp.escape(base)}\\?v=\\d+\$')));
      expect(fake.clubPatches.single, {'avatar_url': url});
      expect(notifications, 1,
          reason: 'the clubs list reloads on the service notification');
    });

    test('a failed row update removes the uploaded object and rethrows',
        () async {
      fake.failClubUpdate = true;

      await expectLater(
        social.uploadClubLogo(club, bytes: bytes, contentType: 'image/jpeg'),
        throwsA(isA<PostgrestException>()),
      );

      expect(fake.calls, [
        'DELETE /storage/v1/object/avatars',
        'POST /storage/v1/object/avatars/clubs/club-1/logo.jpg',
        'PATCH /rest/v1/clubs?id=eq.club-1',
        'DELETE /storage/v1/object/avatars',
      ]);
      expect(fake.removed.last, ['clubs/club-1/logo.jpg']);
      expect(notifications, 0);
    });

    test('refuses an unsupported type or an oversize image before any call',
        () async {
      await expectLater(
        social.uploadClubLogo(club, bytes: bytes, contentType: 'image/gif'),
        throwsA(isA<Exception>()),
      );
      await expectLater(
        social.uploadClubLogo(
          club,
          bytes: Uint8List(kClubLogoMaxBytes + 1),
          contentType: 'image/jpeg',
        ),
        throwsA(isA<Exception>()),
      );
      expect(fake.calls, isEmpty);
    });
  });

  test('removeClubLogo drops every stored logo and clears the row', () async {
    await social.removeClubLogo(club);

    expect(fake.calls, [
      'DELETE /storage/v1/object/avatars',
      'PATCH /rest/v1/clubs?id=eq.club-1',
    ]);
    expect(fake.removed.single, allLogoPaths);
    expect(fake.clubPatches.single, {'avatar_url': null});
    expect(notifications, 1);
  });
}
