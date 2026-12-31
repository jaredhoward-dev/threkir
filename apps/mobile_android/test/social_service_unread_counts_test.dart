/// A club's events and posts still answer when only a count or the viewer's
/// own answer cannot be read, and say which one is unread instead of a 0
/// (decisions § 3625). Driven against a loopback PostgREST stand-in, as
/// `social_service_event_cancellations_known_test.dart` is.
@TestOn('vm')
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../lib/backend_timeout.dart';
import '../lib/social_service.dart';

void main() {
  final now = DateTime.now().toUtc();
  final start = DateTime.utc(now.year, now.month, now.day + 2, 12);
  late HttpServer server;
  late SupabaseClient client;
  var eventsStatus = 200;
  var countStatus = 200;
  var going = 0;
  var rsvpStatus = 200;
  String? answer;
  var postsStatus = 200;
  var repliesStatus = 200;
  var profilesStatus = 200;
  var exceptionsStatus = 200;
  var replies = <Map<String, Object?>>[];
  var stalled = <String>{};
  late Completer<void> release;

  setUp(() async {
    stalled = {};
    release = Completer<void>();
    eventsStatus = 200;
    countStatus = 200;
    going = 0;
    rsvpStatus = 200;
    answer = null;
    postsStatus = 200;
    repliesStatus = 200;
    profilesStatus = 200;
    exceptionsStatus = 200;
    replies = [];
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
    final post = <String, Object?>{
      'id': 'p1',
      'club_id': 'club-1',
      'author_id': 'a1',
      'body': 'Long run on Saturday?',
      'created_at': '2026-01-01T00:00:00Z',
    };
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((req) async {
      await req.drain<void>();
      final res = req.response..headers.contentType = ContentType.json;
      final q = req.uri.queryParameters;
      void fail() {
        res.statusCode = 500;
        res.write(jsonEncode({'message': 'down', 'code': '500'}));
      }

      final read = switch (req.uri.path) {
        '/rest/v1/event_attendees' when q.containsKey('user_id') => 'answer',
        '/rest/v1/event_attendees' => 'count',
        '/rest/v1/user_profiles' => 'authors',
        '/rest/v1/event_exceptions' => 'cancellations',
        '/rest/v1/club_posts'
            when (q['parent_post_id'] ?? '').startsWith('in.') =>
          'replies',
        _ => '',
      };
      if (stalled.contains(read)) await release.future;
      switch (req.uri.path) {
        case '/rest/v1/events':
          eventsStatus == 200 ? res.write(jsonEncode([event])) : fail();
        case '/rest/v1/event_exceptions':
          exceptionsStatus == 200 ? res.write('[]') : fail();
        case '/rest/v1/event_attendees' when q.containsKey('user_id'):
          if (rsvpStatus != 200) {
            fail();
          } else {
            res.write(jsonEncode([
              if (answer != null) {'status': answer},
            ]));
          }
        case '/rest/v1/event_attendees':
          if (countStatus != 200) {
            fail();
          } else {
            res.headers.set(
                'content-range', going == 0 ? '*/0' : '0-${going - 1}/$going');
            if (req.method != 'HEAD') {
              res.write(jsonEncode([
                for (var i = 0; i < going; i++) {'event_id': 'e1'},
              ]));
            }
          }
        case '/rest/v1/club_posts'
            when (q['parent_post_id'] ?? '').startsWith('in.'):
          repliesStatus == 200 ? res.write(jsonEncode(replies)) : fail();
        case '/rest/v1/club_posts':
          postsStatus == 200 ? res.write(jsonEncode([post])) : fail();
        case '/rest/v1/user_profiles':
          profilesStatus == 200
              ? res.write(jsonEncode([
                  {'id': 'a1', 'display_name': 'Sam', 'avatar_url': null},
                ]))
              : fail();
        default:
          res.statusCode = 404;
          res.write('{}');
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
    release.complete();
    client.dispose();
    await server.close(force: true);
  });

  Future<List<EventView>> list() =>
      SocialService.withClient(client).fetchUpcomingEvents('club-1');
  Future<EventView?> read() =>
      SocialService.withClient(client).fetchEventById('e1');
  SocialService quick() => SocialService.withClient(client,
      sideReadTimeout: const Duration(milliseconds: 200));
  Future<List<ClubPostView>> posts() =>
      SocialService.withClient(client).fetchClubPosts('club-1');

  group('a club\'s upcoming events', () {
    test('a read count and answer are known', () async {
      going = 3;
      answer = 'going';
      final e = (await list()).single;
      expect(e.goingCount, 3);
      expect(e.viewerRsvp, 'going');
      expect(e.viewerRsvpKnown, isTrue);
    });

    test('nobody going is a known 0, and no answer is a known none', () async {
      final e = (await list()).single;
      expect(e.attendeeCountKnown, isTrue);
      expect(e.goingCount, 0);
      expect(e.viewerRsvp, isNull);
      expect(e.viewerRsvpKnown, isTrue);
    });

    test('a failed going count still lists the event, with no count',
        () async {
      countStatus = 500;
      answer = 'going';
      final e = (await list()).single;
      expect(e.row.id, 'e1');
      expect(e.attendeeCountKnown, isFalse);
      expect(e.goingCount, isNull);
      expect(e.viewerRsvp, 'going');
      expect(e.viewerRsvpKnown, isTrue);
    });

    test('a failed answer read still lists the event, with the answer unread',
        () async {
      going = 2;
      rsvpStatus = 500;
      final e = (await list()).single;
      expect(e.goingCount, 2);
      expect(e.viewerRsvp, isNull);
      expect(e.viewerRsvpKnown, isFalse);
    });

    test('a failed read of the events themselves still throws', () async {
      eventsStatus = 500;
      await expectLater(list(), throwsA(isA<PostgrestException>()));
    });

    test('a going count that never answers still lists the event', () async {
      stalled = {'count'};
      answer = 'going';
      final e = (await quick().fetchUpcomingEvents('club-1')
              .timeout(const Duration(seconds: 5)))
          .single;
      expect(e.goingCount, isNull);
      expect(e.viewerRsvp, 'going');
      expect(e.viewerRsvpKnown, isTrue);
    });

    test('an answer that never comes still lists the event', () async {
      stalled = {'answer'};
      going = 2;
      final e = (await quick().fetchUpcomingEvents('club-1')
              .timeout(const Duration(seconds: 5)))
          .single;
      expect(e.goingCount, 2);
      expect(e.viewerRsvpKnown, isFalse);
    });

    test('read cancellations are known', () async {
      expect((await list()).single.cancellationsKnown, isTrue);
    });

    test('failed cancellations still list the event, marked unchecked',
        () async {
      exceptionsStatus = 500;
      going = 2;
      final e = (await list()).single;
      expect(e.cancellationsKnown, isFalse);
      expect(e.confirmedNextStart, isNull);
      expect(e.goingCount, 2);
    });

    test('cancellations that never answer still list the event', () async {
      stalled = {'cancellations'};
      going = 2;
      final e = (await quick().fetchUpcomingEvents('club-1')
              .timeout(const Duration(seconds: 5)))
          .single;
      expect(e.cancellationsKnown, isFalse);
      expect(e.goingCount, 2);
    });

    test('cancellations and counts that all stall still list the event',
        () async {
      stalled = {'cancellations', 'count', 'answer'};
      final e = (await quick()
              .fetchUpcomingEvents('club-1')
              .timeout(const Duration(seconds: 5)))
          .single;
      expect(e.cancellationsKnown, isFalse);
      expect(e.goingCount, isNull);
      expect(e.viewerRsvpKnown, isFalse);
    });

    test('the counts wait for what the cancellations left, never under a '
        'quarter of the limit', () {
      const limit = Duration(seconds: 8);
      expect(sideReadWaitLeft(limit, Duration.zero), limit);
      expect(sideReadWaitLeft(limit, const Duration(seconds: 3)),
          const Duration(seconds: 5));
      expect(sideReadWaitLeft(limit, const Duration(seconds: 7)),
          const Duration(seconds: 2));
      expect(sideReadWaitLeft(limit, limit), const Duration(seconds: 2));
      expect(sideReadWaitLeft(limit, const Duration(seconds: 30)),
          const Duration(seconds: 2));
    });

    test('two stalled side reads in a row end inside the page\'s limit', () {
      const limit = kBackendSideReadTimeout;
      for (final spent in [Duration.zero, limit ~/ 2, limit, limit * 2]) {
        final first = spent > limit ? limit : spent;
        expect(first + sideReadWaitLeft(limit, first),
            lessThan(kBackendLoadTimeout),
            reason: 'after $spent');
      }
    });

    test('the wait for a count is shorter than the page\'s own', () {
      expect(kBackendSideReadTimeout, lessThan(kBackendLoadTimeout));
      expect(SocialService.withClient(client).sideReadTimeout,
          kBackendSideReadTimeout);
    });
  });

  group('one event, for a page that sends an answer', () {
    test('reads the count and the answer', () async {
      going = 1;
      answer = 'maybe';
      final e = await read();
      expect(e?.goingCount, 1);
      expect(e?.viewerRsvp, 'maybe');
      expect(e?.viewerRsvpKnown, isTrue);
    });

    test('a failed answer read still reads the event, with the answer unread',
        () async {
      going = 2;
      rsvpStatus = 500;
      final e = await read();
      expect(e?.goingCount, 2);
      expect(e?.viewerRsvp, isNull);
      expect(e?.viewerRsvpKnown, isFalse);
    });

    test('a failed going count still reads the event, with no count',
        () async {
      countStatus = 500;
      answer = 'going';
      final e = await read();
      expect(e?.goingCount, isNull);
      expect(e?.viewerRsvp, 'going');
    });

    test('an answer that never comes still reads the event', () async {
      stalled = {'answer'};
      final e = await quick()
          .fetchEventById('e1')
          .timeout(const Duration(seconds: 5));
      expect(e?.viewerRsvpKnown, isFalse);
    });

    test('a failed read of the event itself still throws', () async {
      eventsStatus = 500;
      await expectLater(read(), throwsA(isA<PostgrestException>()));
    });

    test('cancellations that never answer still read the event, marked '
        'unchecked', () async {
      stalled = {'cancellations'};
      going = 2;
      answer = 'going';
      final e = await quick()
          .fetchEventById('e1')
          .timeout(const Duration(seconds: 5));
      expect(e?.cancellationsKnown, isFalse);
      expect(e?.goingCount, 2);
      expect(e?.viewerRsvp, 'going');
    });

    test('a reread that fails keeps a count and an answer already known',
        () async {
      going = 4;
      answer = 'going';
      final known = (await read())!;
      countStatus = 500;
      rsvpStatus = 500;
      final e =
          await SocialService.withClient(client).rereadEventAnswers(known);
      expect(e.goingCount, 4);
      expect(e.viewerRsvp, 'going');
      expect(e.viewerRsvpKnown, isTrue);
    });

    test('a reread that learns only the count keeps the answer unread, and '
        'one that learns only the answer keeps the known count', () async {
      going = 4;
      rsvpStatus = 500;
      final half = (await read())!;
      expect(half.goingCount, 4);
      expect(half.viewerRsvpKnown, isFalse);
      countStatus = 500;
      rsvpStatus = 200;
      answer = 'maybe';
      final e = await SocialService.withClient(client).rereadEventAnswers(half);
      expect(e.goingCount, 4);
      expect(e.viewerRsvp, 'maybe');
      expect(e.viewerRsvpKnown, isTrue);
    });

    test('the reread brings an answer and a count that failed before',
        () async {
      countStatus = 500;
      rsvpStatus = 500;
      final unread = (await read())!;
      expect(unread.attendeeCountKnown, isFalse);
      expect(unread.viewerRsvpKnown, isFalse);
      countStatus = 200;
      rsvpStatus = 200;
      going = 4;
      answer = 'going';
      final e =
          await SocialService.withClient(client).rereadEventAnswers(unread);
      expect(e.goingCount, 4);
      expect(e.viewerRsvp, 'going');
      expect(e.viewerRsvpKnown, isTrue);
    });

    test('a reread that fails again leaves both unread', () async {
      countStatus = 500;
      rsvpStatus = 500;
      final unread = (await read())!;
      final e =
          await SocialService.withClient(client).rereadEventAnswers(unread);
      expect(e.goingCount, isNull);
      expect(e.viewerRsvpKnown, isFalse);
    });
  });

  group('a club\'s posts', () {
    test('replies are counted per post', () async {
      replies = [
        {'parent_post_id': 'p1'},
        {'parent_post_id': 'p1'},
      ];
      final p = (await posts()).single;
      expect(p.replyCount, 2);
      expect(p.authorName, 'Sam');
    });

    test('no replies is a known 0', () async {
      expect((await posts()).single.replyCount, 0);
    });

    test('a failed reply count still lists the post, with no count', () async {
      repliesStatus = 500;
      final p = (await posts()).single;
      expect(p.row.id, 'p1');
      expect(p.authorName, 'Sam');
      expect(p.replyCount, isNull);
    });

    test('a reply count that never answers still lists the post', () async {
      stalled = {'replies'};
      final p = (await quick().fetchClubPosts('club-1')
              .timeout(const Duration(seconds: 5)))
          .single;
      expect(p.authorName, 'Sam');
      expect(p.replyCount, isNull);
    });

    test('a failed read of the authors still lists the post, with no name',
        () async {
      profilesStatus = 500;
      replies = [
        {'parent_post_id': 'p1'},
      ];
      final p = (await posts()).single;
      expect(p.row.id, 'p1');
      expect(p.row.authorId, 'a1');
      expect(p.authorName, isNull);
      expect(p.authorAvatarUrl, isNull);
      expect(p.replyCount, 1);
    });

    test('authors that never answer still list the post', () async {
      stalled = {'authors'};
      final p = (await quick().fetchClubPosts('club-1')
              .timeout(const Duration(seconds: 5)))
          .single;
      expect(p.row.id, 'p1');
      expect(p.authorName, isNull);
      expect(p.replyCount, 0);
    });

    test('replies whose authors cannot be read are still listed', () async {
      profilesStatus = 500;
      final rs = await SocialService.withClient(client).fetchPostReplies('p1');
      expect(rs.single.authorName, isNull);
    });

    test('a failed read of the posts themselves still throws', () async {
      postsStatus = 500;
      await expectLater(posts(), throwsA(isA<PostgrestException>()));
    });
  });
}
