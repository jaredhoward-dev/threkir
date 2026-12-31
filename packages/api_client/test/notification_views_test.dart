import 'dart:async';
import 'dart:convert';

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:test/test.dart';

/// The inbox read is two round trips deep: the notifications, then every
/// lookup that fills them in at once. A lookup that fails costs its own
/// detail and nothing else.
///
/// The fake answers by table. Everything after the notifications read is held
/// until [release] completes, so a lookup that waited on another one's answer
/// would never be asked.
class _FakePostgrest extends http.BaseClient {
  final Map<String, List<Map<String, dynamic>>> rows = {};
  final Set<String> refused = {};
  final List<String> asked = [];
  final release = Completer<void>();

  Set<String> _awaited = {};
  Completer<void>? _allAsked;

  Future<void> whenAsked(Set<String> tables) {
    _awaited = tables;
    _allAsked = Completer<void>();
    _check();
    return _allAsked!.future;
  }

  void _check() {
    final done = _allAsked;
    if (done == null || done.isCompleted) return;
    if (_awaited.every(asked.contains)) done.complete();
  }

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final table = request.url.pathSegments.last;
    asked.add(table);
    _check();
    if (table != 'notifications') await release.future;
    final ok = !refused.contains(table);
    return http.StreamedResponse(
      Stream.value(utf8.encode(jsonEncode(
        ok ? rows[table] ?? const [] : {'message': 'refused'},
      ))),
      ok ? 200 : 400,
      headers: {'content-type': 'application/json'},
      request: request,
    );
  }
}

const _at = '2026-06-01T12:00:00+00:00';

const _lookups = {
  'user_profiles',
  'runs',
  'public_runs',
  'run_comments',
  'events',
  'park_courses',
  'clubs',
};

Map<String, dynamic> _notification(
  String id,
  String kind, {
  String? actorId,
  String? runId,
  String? commentId,
  String? eventId,
  String? clubId,
  String? parkCourseId,
}) =>
    {
      'id': id,
      'user_id': 'user-1',
      'kind': kind,
      'created_at': _at,
      'actor_id': actorId,
      'run_id': runId,
      'comment_id': commentId,
      'event_id': eventId,
      'club_id': clubId,
      'park_course_id': parkCourseId,
    };

void main() {
  late _FakePostgrest fake;
  late SupabaseClient client;
  late ApiClient api;

  setUp(() async {
    fake = _FakePostgrest();
    client = SupabaseClient(
      'http://127.0.0.1:24321',
      'test-anon-key',
      httpClient: fake,
    );
    await client.auth.setInitialSession(
      jsonEncode({
        'access_token': 'fake-token',
        'token_type': 'bearer',
        'user': {
          'id': 'user-1',
          'aud': 'authenticated',
          'app_metadata': <String, dynamic>{},
          'user_metadata': <String, dynamic>{},
          'created_at': '2026-01-01T00:00:00Z',
        },
      }),
    );
    api = ApiClient.withClient(client);

    fake.rows.addAll({
      'notifications': [
        _notification('n-kudos', 'kudos',
            actorId: 'u-ana', runId: 'r1', commentId: 'c1'),
        _notification('n-rsvp', 'event_rsvp', actorId: 'u-ana', eventId: 'e1'),
        _notification('n-post', 'club_post', actorId: 'u-ana', clubId: 'club-2'),
        _notification('n-month', 'park_course_month_closed',
            parkCourseId: 'pc1'),
      ],
      'user_profiles': [
        {'id': 'u-ana', 'display_name': 'Ana', 'avatar_url': null},
      ],
      'runs': [
        {'id': 'r1', 'distance_m': 5000},
      ],
      'run_comments': [
        {'id': 'c1', 'body': 'Strong finish'},
      ],
      'events': [
        {
          'id': 'e1',
          'title': 'Saturday long run',
          'clubs': {'slug': 'river-runners', 'name': 'River Runners', 'kind': 'club'},
        },
      ],
      'park_courses': [
        {
          'id': 'pc1',
          'global_segments': {'name': 'Lake loop'},
        },
      ],
      'clubs': [
        {'id': 'club-2', 'slug': 'hill-club', 'name': 'Hill Club', 'kind': 'club'},
      ],
    });
  });

  tearDown(() => client.dispose());

  NotificationView byId(List<NotificationView> views, String id) =>
      views.singleWhere((v) => v.row.id == id);

  test('every lookup is asked before any of them answers', () async {
    final read = api.fetchNotificationViews();
    await fake.whenAsked(_lookups).timeout(const Duration(seconds: 5));
    expect(fake.asked.first, 'notifications');
    expect(fake.asked, hasLength(_lookups.length + 1));
    fake.release.complete();

    final views = await read;
    expect(views, hasLength(4));
    final kudos = byId(views, 'n-kudos');
    expect(kudos.actor?.displayName, 'Ana');
    expect(kudos.runDistanceM, 5000);
    expect(kudos.commentExcerpt, 'Strong finish');
    final rsvp = byId(views, 'n-rsvp');
    expect(rsvp.eventTitle, 'Saturday long run');
    expect(rsvp.eventClubSlug, 'river-runners');
    expect(rsvp.eventClubKind, 'club');
    final post = byId(views, 'n-post');
    expect(post.clubName, 'Hill Club');
    expect(post.clubSlug, 'hill-club');
    expect(byId(views, 'n-month').parkCourseName, 'Lake loop');
    expect(fake.asked, hasLength(_lookups.length + 1));
  });

  test('an event whose club the reader cannot see keeps its title', () async {
    fake.rows['events'] = [
      {'id': 'e1', 'title': 'Saturday long run', 'clubs': null},
    ];
    fake.release.complete();
    final rsvp = byId(await api.fetchNotificationViews(), 'n-rsvp');
    expect(rsvp.eventTitle, 'Saturday long run');
    expect(rsvp.eventClubSlug, isNull);
    expect(rsvp.eventClubKind, isNull);
  });

  for (final table in _lookups) {
    test('a refused $table lookup leaves every notification in the list',
        () async {
      fake.refused.add(table);
      fake.release.complete();
      final views = await api.fetchNotificationViews();
      expect([for (final v in views) v.row.id],
          ['n-kudos', 'n-rsvp', 'n-post', 'n-month']);
      final kudos = byId(views, 'n-kudos');
      expect(kudos.actor?.displayName, table == 'user_profiles' ? isNull : 'Ana');
      expect(kudos.commentExcerpt,
          table == 'run_comments' ? isNull : 'Strong finish');
      expect(byId(views, 'n-rsvp').eventTitle,
          table == 'events' ? isNull : 'Saturday long run');
      expect(byId(views, 'n-post').clubName,
          table == 'clubs' ? isNull : 'Hill Club');
      expect(byId(views, 'n-month').parkCourseName,
          table == 'park_courses' ? isNull : 'Lake loop');
    });
  }

  test('a refused notifications read still throws', () {
    fake.refused.add('notifications');
    fake.release.complete();
    expect(api.fetchNotificationViews(), throwsA(isA<PostgrestException>()));
  });
}
