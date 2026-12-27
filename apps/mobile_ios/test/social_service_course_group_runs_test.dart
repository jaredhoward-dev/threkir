/// Pins where `SocialService.fetchCourseGroupRuns` reads from: the
/// `park_course_group_runs` RPC and the called-off occurrences, and nothing
/// else. Whether a posted run is shown (the flag, a block either way with its
/// host) is the server's answer; a block row the host wrote is not readable
/// by the reader, so a client-side filter could only ever apply one direction.
@TestOn('vm')
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../lib/social_service.dart';

const _rpcPath = '/rest/v1/rpc/park_course_group_runs';

Map<String, dynamic> _row(String id, String kind) => <String, dynamic>{
      'id': id,
      'title': 'Saturday loop',
      'starts_at': '2026-12-14T18:00:00Z',
      'timezone': 'UTC',
      'recurrence_freq': null,
      'recurrence_byday': null,
      'recurrence_until': null,
      'recurrence_count': null,
      'park_course_id': 'course-a',
      'clubs': {'name': 'Sam', 'slug': 'sam-club', 'kind': kind},
    };

class _FakePostgrest {
  _FakePostgrest(this._server) {
    _server.listen(_handle);
  }

  static Future<_FakePostgrest> start() async =>
      _FakePostgrest(await HttpServer.bind(InternetAddress.loopbackIPv4, 0));

  final HttpServer _server;

  List<Map<String, dynamic>>? rpcRows = const [];
  List<Map<String, dynamic>>? exceptionRows = const [];
  final List<String> paths = [];
  Object? rpcBody;

  int get port => _server.port;

  Future<void> close() => _server.close(force: true);

  Future<void> _handle(HttpRequest req) async {
    final body = await utf8.decoder.bind(req).join();
    final res = req.response..headers.contentType = ContentType.json;
    final path = req.uri.path;
    paths.add(path);
    Object? answer;
    if (path == _rpcPath) {
      rpcBody = jsonDecode(body);
      answer = rpcRows;
    } else if (path == '/rest/v1/event_exceptions') {
      answer = exceptionRows;
    }
    if (answer == null) {
      res.statusCode = HttpStatus.internalServerError;
      res.write(jsonEncode(
        <String, String>{'message': 'fake postgrest failure', 'code': 'XX000'},
      ));
    } else {
      res.write(jsonEncode(answer));
    }
    await res.close();
  }
}

void main() {
  late _FakePostgrest fake;
  late SupabaseClient client;
  late SocialService social;
  final now = DateTime.utc(2026, 12, 12, 12);

  setUp(() async {
    fake = await _FakePostgrest.start();
    client = SupabaseClient('http://127.0.0.1:${fake.port}', 'eyJ.local.test');
    social = SocialService.withClient(client);
  });

  tearDown(() async {
    client.dispose();
    await fake.close();
  });

  test('no courses reads nothing', () async {
    final list = await social.fetchCourseGroupRuns(const [], now: now);
    expect(list.runs, isEmpty);
    expect(list.capped, isFalse);
    expect(fake.paths, isEmpty);
  });

  test('the read is the server read over the courses, cut to its bound',
      () async {
    final ids = [for (var i = 0; i < 130; i++) 'c$i'];
    final list = await social.fetchCourseGroupRuns(ids, now: now);
    expect(list.runs, isEmpty);
    expect(list.capped, isTrue);
    expect(fake.paths, [_rpcPath]);
    expect(fake.rpcBody, {'p_course_ids': ids.take(100).toList()});
  });

  test(
      'the rows the server returns are listed as they come: no flag or block '
      'read of the client\'s own', () async {
    fake
      ..rpcRows = [_row('posted', 'host'), _row('club', 'club')]
      ..exceptionRows = [
        {'event_id': 'club', 'instance_start': '2026-12-14T18:00:00Z'},
      ];
    final (:runs, capped: _) =
        await social.fetchCourseGroupRuns(['course-a'], now: now);
    expect([for (final r in runs) (r.id, r.hostRun)], [('posted', true)]);
    expect(fake.paths, [_rpcPath, '/rest/v1/event_exceptions']);
  });

  test('a read that filled the server bound says so, and keeps every run',
      () async {
    final full = [for (var i = 0; i < 100; i++) _row('e$i', 'club')];
    fake.rpcRows = full;
    final list = await social.fetchCourseGroupRuns(['course-a'], now: now);
    expect(list.runs, hasLength(100));
    expect(list.capped, isTrue);
    fake.rpcRows = full.sublist(1);
    final under = await social.fetchCourseGroupRuns(['course-a'], now: now);
    expect(under.capped, isFalse);
  });

  test('a failed read throws, so the caller can tell it from none', () async {
    fake.rpcRows = null;
    await expectLater(
      social.fetchCourseGroupRuns(['course-a'], now: now),
      throwsA(isA<PostgrestException>()),
    );
  });

  test('a failed called-off read throws rather than list a called-off run',
      () async {
    fake
      ..rpcRows = [_row('club', 'club')]
      ..exceptionRows = null;
    await expectLater(
      social.fetchCourseGroupRuns(['course-a'], now: now),
      throwsA(isA<PostgrestException>()),
    );
  });
}
