// ignore_for_file: avoid_relative_lib_imports
// The Social feed opening on the phone's saved copy (decisions § 3645): it
// shows at once, is never taken for current, gives way to the first good
// answer without moving under the reader, and never outlives the account or
// the follow it came from.
import 'dart:async';
import 'dart:io';

import 'package:core_models/core_models.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ui_kit/ui_kit.dart' show ListSkeleton;

import '../lib/backend_timeout.dart';
import '../lib/engagement_cache.dart';
import '../lib/feed_cache.dart';
import '../lib/follow_state.dart';
import '../lib/l10n/gen/app_localizations.dart';
import '../lib/local_route_store.dart';
import '../lib/screens/feed_screen.dart';
import '../lib/screens/public_run_screen.dart';
import '../lib/screens/social_screen.dart';
import '../lib/training_service.dart';
import '../lib/widgets/error_state.dart';
import '../lib/widgets/run_track_preview.dart';
import 'social_hub_fakes.dart';
import 'worst_case_layout.dart';

const _offline = SocketException('no route');

/// Post [n], `n` hours old; its distance names it on the card.
RunFeedEntry _post(int n, {String author = 'u-1', bool map = false}) =>
    RunFeedEntry(
      run: RunRow(
        id: 'r$n',
        userId: author,
        startedAt: DateTime.now().subtract(Duration(hours: n, minutes: 1)),
        durationS: 1500,
        distanceM: 1000.0 * n,
        source: 'app',
        activityType: 'run',
        isDnf: false,
        followersOnly: false,
        safetyAudience: false,
        isPublic: true,
        trackUrl: map ? '$author/r$n.json.gz' : null,
      ),
      author: PublicProfile(id: author, displayName: 'Runner $author'),
    );

Finder _card(int n) => find.text('${n.toStringAsFixed(2)} km');

typedef _Counts = ({int kudosCount, bool viewerHasKudos, int commentCount});

/// Every feed read waits in [reads] for the test to answer it.
class _Api extends SocialHubFakeApi {
  String? user = 'me';
  final _auth = StreamController<String?>.broadcast();
  final reads = <Completer<List<ActivityFeedEntry>>>[];
  List<String> followees = const ['u-1', 'u-2'];
  Map<String, _Counts> counts = const {};
  List<BadgeAwardEntry> awards = const [];
  Object? kudosError;
  final gave = <String>[];
  final trackReads = <String>[];
  int olderReads = 0;

  @override
  String? get userId => user;

  @override
  Stream<String?> get authUserChanges => _auth.stream;

  void signInAs(String? id) {
    user = id;
    _auth.add(id);
  }

  @override
  Future<List<String>> fetchFolloweeIds() async => followees;

  @override
  Future<List<ActivityFeedEntry>> fetchFollowingActivityFeed({
    int limit = 20,
    ({DateTime startedAt, String id})? cursor,
    String? authorId,
    String? activityType,
    int feedWindowDays = 14,
    List<String>? followeeIds,
  }) {
    if (cursor != null) {
      olderReads++;
      return Future.value(const []);
    }
    final read = Completer<List<ActivityFeedEntry>>();
    reads.add(read);
    return read.future;
  }

  @override
  Future<Map<String, _Counts>> fetchEngagementSummaries(
          List<String> runIds) async =>
      counts;

  @override
  Future<List<BadgeAwardEntry>> fetchFollowingBadgeAwards({
    int limit = 20,
    ({DateTime earnedAt, String id})? cursor,
    DateTime? since,
    String? authorId,
    List<String>? followeeIds,
  }) async =>
      cursor == null ? awards : const [];

  @override
  Future<bool> giveKudos(String runId) async {
    gave.add(runId);
    if (kudosError case final error?) throw error;
    return true;
  }

  @override
  Future<List<Waypoint>> fetchClippedTrackForRun(String runId) async {
    trackReads.add(runId);
    return const [];
  }
}

/// A store that hands over what it read only when the test says.
class _SlowCache extends FeedCache {
  final gate = Completer<void>();

  @override
  Future<List<ActivityFeedEntry>> read(String userId, {DateTime? now}) async {
    final copy = await super.read(userId, now: now);
    await gate.future;
    return copy;
  }
}

Widget _app(Widget home, {double textScale = 1}) => MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(textScale)),
        child: child!,
      ),
      home: home,
    );

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 10));
  }
}

/// Leaves the page with a read still out, whose time limit is a timer.
Future<void> _leave(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(kBackendLoadTimeout);
}

Future<void> _drainBanner(WidgetTester tester) async {
  await tester.pump(const Duration(seconds: 10));
  await tester.pump(const Duration(seconds: 1));
}

void main() {
  late AppLocalizations l10n;
  setUpAll(() async {
    await ensureSocialTestSupabase();
    l10n = await AppLocalizations.delegate.load(const Locale('en'));
  });

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FeedCache.instance = FeedCache();
    EngagementCache.instance.clear();
    FollowState.instance.clear();
  });

  Future<List<String>> saved([String user = 'me']) async =>
      [for (final e in await FeedCache.instance.read(user)) e.id];

  Future<_Api> open(WidgetTester tester, List<ActivityFeedEntry> copy,
      {double textScale = 1}) async {
    if (copy.isNotEmpty) await FeedCache.instance.save('me', copy);
    final api = _Api();
    await tester.pumpWidget(_app(FeedScreen(api: api), textScale: textScale));
    await _settle(tester);
    return api;
  }

  group('opening', () {
    testWidgets('the saved posts show while the read runs, then give way',
        (tester) async {
      final api = await open(tester, [_post(2), _post(3)]);
      expect(api.reads, hasLength(1), reason: 'the read did not wait');
      expect(find.byType(ListSkeleton), findsNothing);
      expect(_card(2), findsOneWidget);
      expect(find.byKey(const ValueKey('feed-filter-bar')), findsOneWidget,
          reason: 'arriving later it would push the posts down');
      expect(find.byKey(const ValueKey('feed-stale')), findsNothing);

      // Post 3 was deleted or made private since; post 1 is new.
      api.reads.single.complete([_post(1), _post(2)]);
      await _settle(tester);
      expect(_card(1), findsOneWidget);
      expect(_card(2), findsOneWidget);
      expect(_card(3), findsNothing);
      expect(await saved(), ['r1', 'r2']);
    });

    testWidgets('a slow store holds up neither the first frame nor the read, '
        'and its copy never replaces the answer', (tester) async {
      await FeedCache.instance.save('me', [_post(9)]);
      final slow = _SlowCache();
      FeedCache.instance = slow;
      final api = _Api();
      await tester.pumpWidget(_app(FeedScreen(api: api)));
      await _settle(tester);
      expect(find.byType(ListSkeleton), findsOneWidget);
      expect(api.reads, hasLength(1));

      api.reads.single.complete([_post(1)]);
      await _settle(tester);
      expect(_card(1), findsOneWidget);

      slow.gate.complete();
      await _settle(tester);
      expect(_card(1), findsOneWidget);
      expect(_card(9), findsNothing);
    });

    testWidgets('a read that fails before the store answers still ends on the '
        'saved posts, marked', (tester) async {
      await FeedCache.instance.save('me', [_post(9)]);
      final slow = _SlowCache();
      FeedCache.instance = slow;
      final api = _Api();
      await tester.pumpWidget(_app(FeedScreen(api: api)));
      await _settle(tester);
      api.reads.single.completeError(_offline);
      await _settle(tester);
      slow.gate.complete();
      await _settle(tester);
      expect(_card(9), findsOneWidget);
      expect(find.text(l10n.commonStaleOffline), findsOneWidget);
    });

    testWidgets('no map is asked for until the read says the post is there, '
        'and its place is kept', (tester) async {
      final api = await open(tester, [_post(2, map: true)]);
      expect(api.trackReads, isEmpty);
      expect(find.byType(RunTrackPreview), findsNothing);
      final before = tester.getTopLeft(_card(2));

      api.reads.single.complete([_post(2, map: true)]);
      await _settle(tester);
      expect(api.trackReads, ['r2']);
      expect(tester.getTopLeft(_card(2)), before);
    });

    testWidgets('the end of the saved posts does not read older ones',
        (tester) async {
      final api = await open(tester, [for (var n = 1; n <= 20; n++) _post(n)]);
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -9000));
      await _settle(tester);
      expect(api.olderReads, 0);
      expect(find.text(l10n.feedLoadMore), findsNothing);
      await _leave(tester);
    });
  });

  group('a failed or empty answer', () {
    testWidgets('failed: the posts stay, say they are not current, and Retry '
        'reads again', (tester) async {
      final api = await open(tester, [_post(2)]);
      api.reads.single.completeError(_offline);
      await _settle(tester);
      expect(_card(2), findsOneWidget);
      expect(find.text(l10n.commonStaleOffline), findsOneWidget);
      expect(find.text(l10n.feedNoActivityTitle), findsNothing);
      expect(await saved(), ['r2'], reason: 'a failure clears nothing');
      await tester.pump(const Duration(minutes: 1));
      expect(find.text(l10n.commonStaleOffline), findsOneWidget,
          reason: 'it is said for as long as it is true');

      await tester.tap(find.text(l10n.errorStateRetry));
      await _settle(tester);
      expect(api.reads, hasLength(2));
      expect(find.text(l10n.commonStaleOffline), findsOneWidget);
      api.reads.last.complete([_post(1)]);
      await _settle(tester);
      expect(find.text(l10n.commonStaleOffline), findsNothing);
      expect(_card(1), findsOneWidget);
      expect(_card(2), findsNothing);
    });

    testWidgets('a retry that fails again says so', (tester) async {
      final api = await open(tester, [_post(2)]);
      api.reads.single.completeError(Exception('500'));
      await _settle(tester);
      expect(find.text(l10n.commonStaleRefreshFailed), findsOneWidget);
      await tester.tap(find.text(l10n.errorStateRetry));
      await _settle(tester);
      api.reads.last.completeError(Exception('500'));
      await _settle(tester);
      expect(find.text(l10n.commonStaleRefreshFailed), findsNWidgets(2));
      await _drainBanner(tester);
      expect(find.text(l10n.commonStaleRefreshFailed), findsOneWidget);
    });

    testWidgets('a read that never answers is a failed one', (tester) async {
      await open(tester, [_post(2)]);
      expect(find.text(l10n.commonStaleOffline), findsNothing);
      await tester.pump(kBackendLoadTimeout);
      await _settle(tester);
      expect(find.text(l10n.commonStaleOffline), findsOneWidget);
    });

    testWidgets('empty: the list and the copy are cleared', (tester) async {
      final api = await open(tester, [_post(2)]);
      api.reads.single.complete(const []);
      await _settle(tester);
      expect(_card(2), findsNothing);
      expect(find.text(l10n.feedNoActivityTitle), findsOneWidget);
      expect(await saved(), isEmpty);
    });

    testWidgets('with no copy a failure is an error, never "no posts"',
        (tester) async {
      final api = await open(tester, const []);
      api.reads.single.completeError(_offline);
      await _settle(tester);
      expect(find.byType(ErrorState), findsOneWidget);
      expect(find.text(l10n.feedNoActivityTitle), findsNothing);
    });

    testWidgets('a filter is not saved, and clearing it offline brings the '
        'saved posts back', (tester) async {
      final api = await open(tester, [_post(2)]);
      await tester.tap(find.widgetWithText(ChoiceChip, 'Walk'));
      await _settle(tester);
      expect(_card(2), findsNothing);
      api.reads.last.complete([_post(5)]);
      api.reads.first.complete(const []);
      await _settle(tester);
      expect(await saved(), ['r2']);

      await tester.tap(find.widgetWithText(ChoiceChip, 'All'));
      await _settle(tester);
      api.reads.last.completeError(_offline);
      await _settle(tester);
      expect(_card(2), findsOneWidget);
      expect(find.text(l10n.commonStaleOffline), findsOneWidget);
    });
  });

  group('whose posts', () {
    testWidgets('another account never sees them', (tester) async {
      await FeedCache.instance.save('me', [_post(2)]);
      final api = _Api()..user = 'other';
      await tester.pumpWidget(_app(FeedScreen(api: api)));
      await _settle(tester);
      expect(_card(2), findsNothing);
      expect(find.byType(ListSkeleton), findsOneWidget);
      await _leave(tester);
    });

    testWidgets('signing out takes them off a feed left open, and an answer '
        'still on its way is neither shown nor saved', (tester) async {
      final api = await open(tester, [_post(2)]);
      api.signInAs(null);
      await FeedCache.instance.clear();
      await _settle(tester);
      expect(_card(2), findsNothing);
      api.reads.first.complete([_post(1)]);
      await _settle(tester);
      expect(_card(1), findsNothing);
      expect(await saved(), isEmpty);

      api.signInAs('other');
      await _settle(tester);
      api.reads.last.complete([_post(4)]);
      await _settle(tester);
      expect(_card(4), findsOneWidget);
      expect(await saved('other'), ['r4']);
      await _leave(tester);
    });

    testWidgets('an answer landing between the sign-out and the word of it is '
        'not saved', (tester) async {
      final api = await open(tester, const []);
      api.user = null;
      api.reads.single.complete([_post(1)]);
      await _settle(tester);
      expect(_card(1), findsNothing);
      expect(await saved(), isEmpty);
    });

    testWidgets('someone blocked or unfollowed here is not drawn, from the '
        'copy or on a list already open', (tester) async {
      final slow = _SlowCache();
      await FeedCache.instance
          .save('me', [_post(2), _post(3, author: 'u-2'), _post(4, author: 'u-3')]);
      FeedCache.instance = slow;
      final api = _Api();
      await tester.pumpWidget(_app(FeedScreen(api: api)));
      FollowState.instance.put('me', 'u-1', following: false);
      slow.gate.complete();
      await _settle(tester);
      expect(_card(2), findsNothing);
      expect(_card(3), findsOneWidget);

      FollowState.instance.put('me', 'u-2', following: false);
      await _settle(tester);
      expect(_card(3), findsNothing);
      expect(_card(4), findsOneWidget);
      await _leave(tester);
    });

    testWidgets('an answer older than the block does not bring them back',
        (tester) async {
      final api = await open(tester, const []);
      FollowState.instance.put('me', 'u-1', following: false);
      api.reads.single.complete([_post(1), _post(2, author: 'u-2')]);
      await _settle(tester);
      expect(_card(1), findsNothing);
      expect(_card(2), findsOneWidget);
      expect(await saved(), ['r2']);
    });

    testWidgets('followed again somewhere else, they are back',
        (tester) async {
      FollowState.instance.put('me', 'u-1', following: false);
      final api = await open(tester, const []);
      api.reads.single.complete([_post(1)]);
      await _settle(tester);
      expect(_card(1), findsOneWidget);
      expect(await saved(), ['r1']);
    });
  });

  group('kudos and comments on a saved post', () {
    testWidgets('no number and no write until the read lands, then the real '
        'ones', (tester) async {
      final api = await open(tester, [_post(2)]);
      api.counts = {
        'r2': (kudosCount: 7, viewerHasKudos: true, commentCount: 3),
      };
      expect(find.text('0'), findsNothing);
      await tester.tap(find.byIcon(Icons.favorite_border));
      await _settle(tester);
      expect(api.gave, isEmpty,
          reason: 'whether kudos was already given is not known yet');
      api.reads.single.complete([_post(2)]);
      await _settle(tester);
      expect(find.text('7'), findsOneWidget);
      expect(find.byIcon(Icons.favorite), findsOneWidget);
    });

    testWidgets('after a failed refresh kudos can be given, with no invented '
        'number', (tester) async {
      final api = await open(tester, [_post(2)]);
      api.reads.single.completeError(Exception('500'));
      await _settle(tester);
      await tester.tap(find.byIcon(Icons.favorite_border));
      await _settle(tester);
      expect(api.gave, ['r2']);
      expect(find.byIcon(Icons.favorite), findsOneWidget);
      expect(find.text('1'), findsNothing);
    });

    testWidgets('kudos that could not be sent is taken back and said',
        (tester) async {
      final api = await open(tester, [_post(2)])
        ..kudosError = _offline;
      api.reads.single.completeError(_offline);
      await _settle(tester);
      await tester.tap(find.byIcon(Icons.favorite_border));
      await _settle(tester);
      expect(find.byIcon(Icons.favorite_border), findsOneWidget);
      expect(find.text('0'), findsNothing);
      expect(find.textContaining('Could not update kudos'), findsOneWidget);
      await _drainBanner(tester);
    });

    testWidgets('a run opened for its comments stays open when the read lands',
        (tester) async {
      final api = await open(tester, [_post(2)]);
      await tester.tap(find.byIcon(Icons.chat_bubble_outline));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      final page = tester.state(find.byType(PublicRunScreen));
      api.reads.single.complete([_post(1)]);
      await _settle(tester);
      expect(tester.state(find.byType(PublicRunScreen)), same(page));
      tester.takeException();
    });
  });

  group('the refresh does not move the list', () {
    final copy = [for (var n = 5; n <= 24; n++) _post(n)];

    /// The first post whose card is on screen, and where it is.
    (int, double) reading(WidgetTester tester) {
      final top = tester.getTopLeft(find.byType(CustomScrollView)).dy;
      for (var n = 5; n <= 24; n++) {
        if (_card(n).evaluate().isEmpty) continue;
        final y = tester.getTopLeft(_card(n)).dy;
        if (y > top + 60) return (n, y);
      }
      fail('no post on screen');
    }

    Future<void> scrollDown(WidgetTester tester) async {
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -1300));
      await _settle(tester);
    }

    testWidgets('scrolled down, new posts and badges above leave it be',
        (tester) async {
      final api = await open(tester, copy);
      api.awards = [
        BadgeAwardEntry(
          badge: AchievementRow(
            id: 'b1',
            userId: 'u-1',
            badgeKey: 'streak',
            tier: 'gold',
            sourceKind: 'streak',
            earnedAt: DateTime.now().subtract(const Duration(minutes: 90)),
            isPublic: true,
          ),
          authorId: 'u-1',
          authorName: 'Runner u-1',
        ),
      ];
      await scrollDown(tester);
      final (n, y) = reading(tester);
      api.reads.single.complete([_post(1), _post(2), ...copy.take(18)]);
      await _settle(tester);
      expect(tester.getTopLeft(_card(n)).dy, moreOrLessEquals(y, epsilon: 0.5));

      // Nothing was lost on the way: the new posts are above, once.
      await tester.drag(find.byType(CustomScrollView), const Offset(0, 9000));
      await _settle(tester);
      expect(_card(1), findsOneWidget);
      expect(find.textContaining('earned the'), findsOneWidget);
      expect(find.text(l10n.feedLast14Days), findsOneWidget);
    });

    testWidgets('scrolled down, posts gone from above leave it be',
        (tester) async {
      final api = await open(tester, copy);
      await scrollDown(tester);
      final (n, y) = reading(tester);
      expect(n, greaterThan(7));
      api.reads.single.complete(copy.skip(2).toList());
      await _settle(tester);
      expect(tester.getTopLeft(_card(n)).dy, moreOrLessEquals(y, epsilon: 0.5));
    });

    testWidgets('scrolled down, a failure is said over the list, not in it',
        (tester) async {
      final api = await open(tester, copy);
      await scrollDown(tester);
      final (n, y) = reading(tester);
      api.reads.single.completeError(_offline);
      await _settle(tester);
      expect(tester.getTopLeft(_card(n)).dy, moreOrLessEquals(y, epsilon: 0.5));
      expect(find.text(l10n.commonStaleOffline), findsOneWidget);
      expect(find.text(l10n.errorStateRetry), findsOneWidget);
      await _drainBanner(tester);
    });

    testWidgets('at the top the new posts show, unless a finger is on it',
        (tester) async {
      final api = await open(tester, copy);
      final y = tester.getTopLeft(_card(5)).dy;
      final finger = await tester.startGesture(tester.getCenter(_card(5)));
      await tester.pump(const Duration(milliseconds: 20));
      api.reads.single.complete([_post(1), ...copy.take(19)]);
      await _settle(tester);
      expect(tester.getTopLeft(_card(5)).dy, moreOrLessEquals(y, epsilon: 0.5));
      await finger.cancel();
      await _settle(tester);

      await tester.drag(find.byType(CustomScrollView), const Offset(0, 2000));
      await tester.pumpAndSettle();
      if (api.reads.length > 1) {
        api.reads.last.complete([_post(1), ...copy.take(19)]);
        await tester.pumpAndSettle();
      }
      expect(tester.getTopLeft(_card(1)).dy, moreOrLessEquals(y, epsilon: 0.5));
    });

    testWidgets('at the top with nobody touching it, the new post is first',
        (tester) async {
      final api = await open(tester, copy);
      final y = tester.getTopLeft(_card(5)).dy;
      api.reads.single.complete([_post(1), ...copy.take(19)]);
      await _settle(tester);
      expect(tester.getTopLeft(_card(1)).dy, y);
    });

    testWidgets('a fling under way carries on from where it is',
        (tester) async {
      final api = await open(tester, copy);
      await tester.fling(
          find.byType(CustomScrollView), const Offset(0, -500), 1500);
      await tester.pump(const Duration(milliseconds: 100));
      final (n, y) = reading(tester);
      api.reads.single.complete([_post(1), _post(2), ...copy.take(18)]);
      await tester.pump();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 16));
      final moved = y - tester.getTopLeft(_card(n)).dy;
      expect(moved, inInclusiveRange(0, 80),
          reason: 'one frame of the fling, not the height of two posts');
      await tester.pumpAndSettle();
    });

    testWidgets('in the Social hub, under its collapsed title',
        (tester) async {
      await FeedCache.instance.save('me', copy);
      final api = _Api();
      final dir = Directory.systemTemp.createTempSync('feed_hub_');
      addTearDown(() => dir.deleteSync(recursive: true));
      final routes = LocalRouteStore();
      await routes.init(overrideDirectory: dir);
      await tester.pumpWidget(_app(SocialScreen(
        api: api,
        social: SocialHubFakeService(),
        training: TrainingService(),
        routeStore: routes,
        selectedTab: ValueNotifier(SocialTab.feed),
        unreadMessages: FixedUnreadMessages(0),
      )));
      await _settle(tester);
      expect(_card(5), findsOneWidget);
      await scrollDown(tester);
      await tester.pumpAndSettle();
      final (n, y) = reading(tester);
      api.reads.single.complete([_post(1), _post(2), ...copy.take(18)]);
      await _settle(tester);
      expect(tester.getTopLeft(_card(n)).dy, moreOrLessEquals(y, epsilon: 0.5));
      await tester.drag(find.byType(CustomScrollView).last, const Offset(0, 9000));
      await tester.pumpAndSettle();
      expect(_card(1), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  worstCaseTestWidgets('the saved feed after a failed refresh',
      (tester, locale) async {
    await FeedCache.instance.save('me', [_post(2, map: true)]);
    final api = _Api();
    await tester.pumpWidget(
        worstCaseApp(locale: locale, home: FeedScreen(api: api)));
    await _settle(tester);
    api.reads.single.completeError(_offline);
    await _settle(tester);
    expect(find.byKey(const ValueKey('feed-stale')), findsOneWidget);
    expectNoOverflow(tester, 'saved feed [$locale]');
  });
}
