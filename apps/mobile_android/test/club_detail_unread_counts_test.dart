/// The club page shows its events and posts when only a count or the viewer's
/// own answer could not be read, with no number in that count's place, and
/// offers Report club to signed-in readers who do not run the club
/// (decisions § 3625).
library;

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../lib/l10n/gen/app_localizations.dart';
import '../lib/screens/club_detail_screen.dart';
import '../lib/social_service.dart';
import '../lib/training_service.dart';
import '../lib/widgets/error_state.dart';
import 'realtime_drain.dart';
import 'supabase_test_init.dart';

const _viewer = 'abcd1234-0000-4000-8000-000000000001';

EventView _event({
  int going = 3,
  bool countKnown = true,
  String? rsvp,
  bool rsvpKnown = true,
  bool cancellationsKnown = true,
}) =>
    EventView(
      row: EventRow(
        raceStartMode: 'host_go',
        id: 'event-1',
        clubId: 'club-1',
        title: 'Long run',
        startsAt: DateTime.utc(2030, 3, 28, 10, 35),
        authorId: 'owner',
        category: 'run',
        isPublic: true,
      ),
      byday: null,
      attendeeCount: going,
      attendeeCountKnown: countKnown,
      viewerRsvp: rsvp,
      viewerRsvpKnown: rsvpKnown,
      nextInstanceStart: DateTime.utc(2030, 3, 28, 10, 35),
      cancellationsKnown: cancellationsKnown,
    );

ClubPostView _post(int? replyCount, {String? author = 'Sam'}) => ClubPostView(
      row: ClubPostRow(
        id: 'post-1',
        clubId: 'club-1',
        authorId: 'someone',
        body: 'Meet at the boathouse at nine.',
        createdAt: DateTime.utc(2026, 5, 1),
      ),
      authorName: author,
      replyCount: replyCount,
    );

class _Social extends SocialService {
  _Social({
    this.role = 'member',
    this.signedIn = true,
    this.events = const [],
    this.posts = const [],
    this.eventsFail = false,
  });

  bool repliesFail = false;
  int replyReads = 0;
  int postsCreated = 0;

  @override
  Future<void> createPost({
    required String clubId,
    required String body,
    String? parentPostId,
    String? eventId,
    DateTime? eventInstanceStart,
  }) async {
    postsCreated++;
  }

  @override
  Future<List<ClubPostView>> fetchPostReplies(String parentId,
      {int limit = 200}) async {
    replyReads++;
    if (repliesFail) throw Exception('offline');
    return [
      ClubPostView(
        row: ClubPostRow(
          id: 'reply-1',
          clubId: 'club-1',
          authorId: 'someone',
          parentPostId: parentId,
          body: 'See you there.',
          createdAt: DateTime.utc(2026, 5, 2),
        ),
        authorName: 'Ana',
        replyCount: 0,
      ),
    ];
  }

  final String? role;
  final bool signedIn;
  final List<EventView> events;
  final List<ClubPostView> posts;
  final bool eventsFail;

  @override
  String? get currentUserId => signedIn ? _viewer : null;
  @override
  Future<ClubView?> fetchClubBySlug(String slug) async => ClubView(
        row: ClubRow(
          kind: 'club',
          shadowHidden: false,
          id: 'club-1',
          ownerId: 'owner',
          name: 'Track Club',
          slug: 'track-club',
          isPublic: true,
          joinPolicy: 'open',
          memberCount: 5,
          isVerified: false,
          requiresActivityWaiver: false,
        ),
        memberCount: 5,
        viewerRole: role,
        viewerStatus: role == null ? null : 'active',
        joinPolicy: 'open',
      );
  @override
  Future<List<EventView>> fetchUpcomingEvents(String clubId) async {
    if (eventsFail) throw Exception('offline');
    eventReads++;
    return eventsOnReread != null && eventReads > 1 ? eventsOnReread! : events;
  }

  int eventReads = 0;

  /// What every read after the first brings; null repeats [events].
  List<EventView>? eventsOnReread;

  @override
  Future<List<ClubPostView>> fetchClubPosts(String clubId,
          {int limit = 20}) async =>
      posts;
  @override
  Future<List<ClubMemberView>> fetchPendingRequests(String clubId) async =>
      const [];
  @override
  Future<KeysetPage<ClubMemberView>> fetchClubMembers(
    String clubId, {
    int limit = SocialService.rosterPageSize,
    List<Object?>? after,
  }) async =>
      const KeysetPage([], null);
  @override
  Future<List<ClubVerificationRequestRow>> fetchClubVerificationRequests(
          String clubId) async =>
      const [];
  @override
  RealtimeChannel subscribeToClub(String clubId, void Function() onChange) =>
      Supabase.instance.client.channel('test-$clubId');
}

class _Api extends ApiClient {
  @override
  String? get userId => _viewer;
  @override
  Future<UserProfileRow?> fetchMyProfile() async => UserProfileRow(
        profilePrivate: false,
        shadowHidden: false,
        id: _viewer,
        displayName: 'Viewer',
      );
  @override
  Future<List<GymRoutineRow>> fetchClubGymRoutineTemplates(String c) async =>
      const [];
  @override
  Future<List<SessionPlanRow>> fetchClubSessionTemplates(String c) async =>
      const [];
}

class _Training extends TrainingService {
  @override
  Future<List<TrainingPlanRow>> fetchClubTemplates(String clubId) async =>
      const [];
}

Future<void> _open(WidgetTester tester, _Social social) async {
  await tester.pumpWidget(
    MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: ClubDetailScreen(
        social: social,
        training: _Training(),
        apiClient: _Api(),
        slug: 'track-club',
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));
}

Future<void> _openEvents(WidgetTester tester, _Social social) async {
  await _open(tester, social);
  await tester.tap(find.text('Events'));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
  await tester.pump(const Duration(milliseconds: 300));
}

Future<void> _openMenu(WidgetTester tester) async {
  await tester.tap(find.byTooltip('More'));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
}

const _unread = Key('club-going-unread');

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    await initializeTestSupabase();
  });

  group('going counts', () {
    realtimeWidgetTest('a read count is shown and nothing is flagged',
        (tester) async {
      await _open(tester, _Social(events: [_event(going: 3)]));
      expect(find.text('3 going'), findsOneWidget,
          reason: 'the next event card');
      await tester.tap(find.text('Events'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('3 going'), findsWidgets);
      expect(find.byKey(_unread), findsNothing);
    });

    realtimeWidgetTest('nobody going is still 0 going', (tester) async {
      await _openEvents(tester, _Social(events: [_event(going: 0)]));
      expect(find.text('0 going'), findsWidgets);
      expect(find.byKey(_unread), findsNothing);
    });

    realtimeWidgetTest(
        'a count that could not be read shows the event with no number, '
        'and says so with Retry', (tester) async {
      final social = _Social(events: [_event(going: 0, countKnown: false)]);
      await _open(tester, social);
      expect(find.text('Long run'), findsOneWidget,
          reason: 'the next event card still shows');
      expect(find.textContaining('going'), findsNothing);
      await tester.tap(find.text('Events'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Long run'), findsWidgets);
      expect(find.text('0 going'), findsNothing);
      expect(find.byKey(_unread), findsOneWidget);
      expect(find.text("Couldn't check who's going."), findsOneWidget);
      expect(
        find.descendant(of: find.byKey(_unread), matching: find.text('Retry')),
        findsOneWidget,
      );
    });

    realtimeWidgetTest(
        'an answer that could not be read keeps the count and says so with '
        'Retry', (tester) async {
      await _openEvents(
          tester, _Social(events: [_event(going: 4, rsvpKnown: false)]));
      expect(find.text('4 going'), findsWidgets);
      expect(find.byKey(_unread), findsOneWidget);
      expect(
        find.descendant(of: find.byKey(_unread), matching: find.text('Retry')),
        findsOneWidget,
      );
    });

    realtimeWidgetTest('a read answer of going shows the Going pill',
        (tester) async {
      await _openEvents(
          tester, _Social(events: [_event(going: 4, rsvp: 'going')]));
      expect(find.text('Going'), findsOneWidget);
      expect(find.byKey(_unread), findsNothing);
    });

    realtimeWidgetTest('a failed read of the events is the page error',
        (tester) async {
      await _open(tester, _Social(eventsFail: true));
      expect(find.byType(AppErrorState), findsOneWidget);
      expect(find.text('Retry'), findsOneWidget);
      expect(find.text('Events'), findsNothing);
    });
  });

  group('Retry beside an unread going count', () {
    Future<void> retry(WidgetTester tester) async {
      await tester.tap(find.descendant(
          of: find.byKey(_unread), matching: find.text('Retry')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pump(const Duration(milliseconds: 300));
    }

    realtimeWidgetTest('reads again, and the row goes once the count is read',
        (tester) async {
      final social = _Social(events: [_event(going: 0, countKnown: false)])
        ..eventsOnReread = [_event(going: 4)];
      await _openEvents(tester, social);
      expect(find.byKey(_unread), findsOneWidget);
      final reads = social.eventReads;

      await retry(tester);

      expect(social.eventReads, reads + 1);
      expect(find.byKey(_unread), findsNothing);
      expect(find.text('4 going'), findsWidgets);
    });

    realtimeWidgetTest('keeps the row when the count fails again',
        (tester) async {
      final social = _Social(events: [_event(going: 0, countKnown: false)]);
      await _openEvents(tester, social);
      final reads = social.eventReads;

      await retry(tester);

      expect(social.eventReads, reads + 1);
      expect(find.byKey(_unread), findsOneWidget);
      expect(find.text('Long run'), findsWidgets);
      expect(find.text('0 going'), findsNothing);
    });

    realtimeWidgetTest('an unread answer is read again the same way',
        (tester) async {
      final social = _Social(events: [_event(rsvpKnown: false)])
        ..eventsOnReread = [_event(rsvp: 'going')];
      await _openEvents(tester, social);
      expect(find.byKey(_unread), findsOneWidget);
      expect(find.text('Going'), findsNothing);

      await retry(tester);

      expect(find.byKey(_unread), findsNothing);
      expect(find.text('Going'), findsWidgets);
    });
  });

  group('called-off dates', () {
    const row = Key('club-cancellations-unread');
    const card = ValueKey('club-next-event-dates-unread');
    const said = "Couldn't check whether any date was called off.";

    realtimeWidgetTest('read cancellations say nothing', (tester) async {
      await _open(tester, _Social(events: [_event()]));
      expect(find.byKey(card), findsNothing);
      await tester.tap(find.text('Events'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byKey(row), findsNothing);
      expect(find.text(said), findsNothing);
    });

    realtimeWidgetTest(
        'cancellations that could not be read keep the event and say the '
        'date was not checked, on the Next event card and the Events tab',
        (tester) async {
      final social = _Social(events: [_event(cancellationsKnown: false)]);
      await _open(tester, social);
      expect(find.byType(AppErrorState), findsNothing);
      expect(find.text('Long run'), findsOneWidget);
      expect(find.byKey(card), findsOneWidget);
      expect(find.text(said), findsOneWidget);
      await tester.tap(find.text('Events'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Long run'), findsWidgets);
      expect(find.byKey(row), findsOneWidget);
      expect(
        find.descendant(of: find.byKey(row), matching: find.text('Retry')),
        findsOneWidget,
      );
      expect(find.byKey(_unread), findsNothing);
    });
  });

  group('post authors', () {
    realtimeWidgetTest(
        'a post whose author could not be read is shown under the '
        "runner's handle", (tester) async {
      await _open(tester, _Social(posts: [_post(2, author: null)]));
      expect(find.byType(AppErrorState), findsNothing);
      expect(find.text('Meet at the boathouse at nine.'), findsOneWidget);
      expect(find.text('Runner #SOME'), findsOneWidget);
      expect(find.text('2 replies'), findsOneWidget);
    });
  });

  group('reply counts', () {
    realtimeWidgetTest('a read count is shown', (tester) async {
      await _open(tester, _Social(posts: [_post(3)]));
      expect(find.text('3 replies'), findsOneWidget);
    });

    realtimeWidgetTest('no replies offers Reply', (tester) async {
      await _open(tester, _Social(posts: [_post(0)]));
      expect(find.text('Reply'), findsOneWidget);
      expect(find.text('Show replies'), findsNothing);
    });

    realtimeWidgetTest(
        'a count that could not be read shows the post and Show replies, '
        'with no number', (tester) async {
      await _open(tester, _Social(posts: [_post(null)]));
      expect(find.text('Meet at the boathouse at nine.'), findsOneWidget);
      expect(find.text('Show replies'), findsOneWidget);
      expect(find.text('Reply'), findsNothing);
      expect(find.textContaining('replies'), findsOneWidget);
    });

    realtimeWidgetTest(
        'replies that cannot be read say so, and the thread opens on the '
        'next tap', (tester) async {
      final social = _Social(posts: [_post(null)])..repliesFail = true;
      await _open(tester, social);
      await tester.tap(find.text('Show replies'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(tester.takeException(), isNull);
      expect(social.replyReads, 1);
      expect(find.text('Something went wrong. Please try again.'),
          findsOneWidget);
      expect(find.text('See you there.'), findsNothing);
      expect(find.text('Show replies'), findsOneWidget);
      await tester.pump(const Duration(seconds: 7));

      social.repliesFail = false;
      await tester.tap(find.text('Show replies'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(social.replyReads, 2);
      expect(find.text('See you there.'), findsOneWidget);
    });
  });

  group('reply threads', () {
    realtimeWidgetTest(
        'Retry on the failed-read banner leaves open a thread a second tap '
        'already opened', (tester) async {
      final social = _Social(posts: [_post(null)])..repliesFail = true;
      await _open(tester, social);
      await tester.tap(find.text('Show replies'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Something went wrong. Please try again.'),
          findsOneWidget);

      social.repliesFail = false;
      await tester.tap(find.text('Show replies'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('See you there.'), findsOneWidget);

      await tester.tap(find.text('Retry'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('See you there.'), findsOneWidget);
      await tester.pump(const Duration(seconds: 7));
    });

    realtimeWidgetTest(
        'a reply that was sent is not called failed when the thread cannot '
        'be read after it', (tester) async {
      final social = _Social(posts: [_post(null)]);
      await _open(tester, social);
      await tester.tap(find.text('Show replies'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('See you there.'), findsOneWidget);

      social.repliesFail = true;
      await tester.enterText(
          find.widgetWithText(TextField, 'Write a reply…'), 'On my way.');
      await tester.ensureVisible(find.text('Send'));
      await tester.pump();
      await tester.tap(find.text('Send'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(social.postsCreated, 1);
      expect(find.textContaining('Could not post reply'), findsNothing);
      expect(find.text('Something went wrong. Please try again.'),
          findsOneWidget);
      expect(find.text('On my way.'), findsNothing);
      await tester.pump(const Duration(seconds: 7));
    });
  });

  group('Report club', () {
    const report = Key('club-detail-report');

    for (final role in ['owner', 'admin']) {
      realtimeWidgetTest('an $role is not offered it', (tester) async {
        await _open(tester, _Social(role: role));
        await _openMenu(tester);
        expect(find.text('Add logo'), findsOneWidget);
        expect(find.byKey(report), findsNothing);
        expect(find.text('Report club'), findsNothing);
      });
    }

    for (final role in ['member', 'event_organiser', null]) {
      realtimeWidgetTest(
          'a signed-in ${role ?? 'visitor'} is offered it', (tester) async {
        await _open(tester, _Social(role: role));
        await _openMenu(tester);
        expect(find.byKey(report), findsOneWidget);
        expect(find.text('Report club'), findsOneWidget);
      });
    }

    realtimeWidgetTest('a signed-out visitor is not offered it',
        (tester) async {
      await _open(tester, _Social(role: null, signedIn: false));
      expect(find.byTooltip('More'), findsNothing);
      expect(find.byKey(report), findsNothing);
      expect(find.text('Report club'), findsNothing);
    });
  });
}
