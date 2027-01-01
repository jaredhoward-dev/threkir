// ignore_for_file: avoid_relative_lib_imports
// The Social feed opening on the phone's saved copy (decisions § 3671): it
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
import '../lib/widgets/track_preview.dart';
import 'social_hub_fakes.dart';
import 'worst_case_layout.dart';

const _offline = SocketException('no route');

/// Drawn tracks are cached by address for the life of the app, so each post
/// has its own.
int _urls = 0;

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
        trackUrl: map ? '$author/r$n-${_urls++}.json.gz' : null,
      ),
      author: PublicProfile(id: author, displayName: 'Runner $author'),
    );

Finder _card(int n) => find.text('${n.toStringAsFixed(2)} km');

final _line = [
  for (var i = 0; i < 20; i++) Waypoint(lat: 51 + i * 0.001, lng: i * 0.001),
];

Finder get _mapPlace => find.byKey(const Key('feedCardTrackThumb'));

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

  /// Holds a give until the test lets it land.
  Completer<void>? kudosGate;

  /// Whether a give adds kudos that was not there.
  bool newKudos = true;
  Completer<void>? countsGate;
  final took = <String>[];
  final gave = <String>[];
  final trackReads = <String>[];

  /// What a run's track answers: a line, an error to throw, or a completer to
  /// wait for. A line when a run is not named here.
  final tracks = <String, Object>{};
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
      List<String> runIds) async {
    final answer = counts;
    await countsGate?.future;
    return answer;
  }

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
    await kudosGate?.future;
    if (kudosError case final error?) throw error;
    return newKudos;
  }

  @override
  Future<bool> rescindKudos(String runId) async {
    took.add(runId);
    return true;
  }

  @override
  Future<List<Waypoint>> fetchClippedTrackForRun(String runId) async {
    trackReads.add(runId);
    final answer = tracks[runId] ?? _line;
    if (answer is Completer<List<Waypoint>>) return answer.future;
    if (answer is List<Waypoint>) return answer;
    throw answer;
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

    for (final (name, before) in [
      ('followed again here and then blocked', [true, false]),
      ('followed again on another device and then blocked here', [false]),
    ]) {
      testWidgets('$name while a read runs, they stay away', (tester) async {
        FollowState.instance.put('me', 'u-1', following: false);
        final api = await open(tester, const []);
        for (final following in before) {
          FollowState.instance.put('me', 'u-1', following: following);
        }
        api.reads.single.complete([_post(1), _post(2, author: 'u-2')]);
        await _settle(tester);
        expect(_card(1), findsNothing);
        expect(_card(2), findsOneWidget);
        expect(FollowState.instance.of('me', 'u-1'), isFalse);
        expect(await saved(), ['r2']);
      });
    }
  });

  group('kudos and comments on a saved post', () {
    const theirs = (kudosCount: 7, viewerHasKudos: false, commentCount: 3);
    const withOurs = (kudosCount: 8, viewerHasKudos: true, commentCount: 3);

    testWidgets('a tap before the counts gives at once, with no number until '
        'they land', (tester) async {
      final api = await open(tester, [_post(2)]);
      api.counts = {'r2': withOurs};
      await tester.tap(find.byIcon(Icons.favorite_border));
      await tester.pump();
      expect(find.byIcon(Icons.favorite), findsOneWidget);
      await _settle(tester);
      expect(api.gave, ['r2']);
      expect(find.text('0'), findsNothing);
      expect(find.text('1'), findsNothing);
      api.reads.single.complete([_post(2)]);
      await _settle(tester);
      expect(find.text('8'), findsOneWidget);
      expect(find.byIcon(Icons.favorite), findsOneWidget);
    });

    testWidgets('kudos already given is given again, never taken back',
        (tester) async {
      final api = await open(tester, [_post(2)])
        ..newKudos = false
        ..counts = {'r2': withOurs};
      await tester.tap(find.byIcon(Icons.favorite_border));
      await _settle(tester);
      expect(api.took, isEmpty);
      api.reads.single.complete([_post(2)]);
      await _settle(tester);
      expect(find.text('8'), findsOneWidget);
      expect(api.took, isEmpty);
    });

    testWidgets('counts read before the kudos landed do not empty the heart',
        (tester) async {
      final api = await open(tester, [_post(2)])
        ..counts = {'r2': theirs}
        ..countsGate = Completer<void>();
      api.reads.single.complete([_post(2)]);
      await _settle(tester);
      await tester.tap(find.byIcon(Icons.favorite_border));
      await _settle(tester);
      api.countsGate!.complete();
      await _settle(tester);
      expect(find.byIcon(Icons.favorite), findsOneWidget);
      expect(find.text('8'), findsOneWidget);
    });

    testWidgets('counts landing while the kudos is being sent wait for it',
        (tester) async {
      final api = await open(tester, [_post(2)])
        ..counts = {'r2': theirs}
        ..kudosGate = Completer<void>();
      await tester.tap(find.byIcon(Icons.favorite_border));
      api.reads.single.complete([_post(2)]);
      await _settle(tester);
      expect(find.byIcon(Icons.favorite), findsOneWidget);
      expect(find.text('7'), findsNothing);
      api.kudosGate!.complete();
      await _settle(tester);
      expect(find.byIcon(Icons.favorite), findsOneWidget);
      expect(find.text('8'), findsOneWidget);
    });

    testWidgets('a kudos that fails as the counts land shows theirs',
        (tester) async {
      final api = await open(tester, [_post(2)])
        ..counts = {'r2': theirs}
        ..kudosGate = Completer<void>()
        ..kudosError = _offline;
      await tester.tap(find.byIcon(Icons.favorite_border));
      api.reads.single.complete([_post(2)]);
      await _settle(tester);
      api.kudosGate!.complete();
      await _settle(tester);
      expect(find.byIcon(Icons.favorite_border), findsOneWidget);
      expect(find.text('7'), findsOneWidget);
      expect(find.textContaining('Could not update kudos'), findsOneWidget);
      await _drainBanner(tester);
    });

    testWidgets('a read begun after the kudos has the last word',
        (tester) async {
      final api = await open(tester, [_post(2)]);
      await tester.tap(find.byIcon(Icons.favorite_border));
      await _settle(tester);
      // Taken back on another device before the read began.
      api.counts = {'r2': theirs};
      api.reads.single.complete([_post(2)]);
      await _settle(tester);
      expect(find.byIcon(Icons.favorite_border), findsOneWidget);
      expect(find.text('7'), findsOneWidget);
    });

    /// A tapped button is kept alive until its ripple is over, so the card
    /// only goes once that is.
    Future<void> awayAndMaybeBack(WidgetTester tester, {bool back = true}) async {
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 1));
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -4000));
      await _settle(tester);
      expect(find.text('1.00 km', skipOffstage: false), findsNothing);
      if (!back) return;
      tester
          .state<ScrollableState>(find.descendant(
              of: find.byType(CustomScrollView),
              matching: find.byType(Scrollable)))
          .position
          .jumpTo(0);
      await _settle(tester);
      expect(_card(1), findsOneWidget);
    }

    testWidgets('counted kudos that fails once its card has scrolled away is '
        'taken back and said', (tester) async {
      final posts = [for (var n = 1; n <= 20; n++) _post(n)];
      final api = await open(tester, posts)
        ..counts = {'r1': theirs}
        ..kudosGate = Completer<void>()
        ..kudosError = _offline;
      api.reads.single.complete(posts);
      await _settle(tester);
      await tester.tap(find.byIcon(Icons.favorite_border).first);
      await _settle(tester);
      expect(find.text('8'), findsOneWidget);
      await awayAndMaybeBack(tester, back: false);
      api.kudosGate!.complete();
      await _settle(tester);
      expect(find.textContaining('Could not update kudos'), findsOneWidget);
      expect(EngagementCache.instance.of('me', 'r1')!.viewerHasKudos, isFalse);
      expect(EngagementCache.instance.of('me', 'r1')!.kudosCount, 7);
      await _drainBanner(tester);
    });

    testWidgets('a failure for an account that has signed out touches nothing',
        (tester) async {
      final api = await open(tester, [_post(1)])
        ..counts = {'r1': theirs}
        ..kudosGate = Completer<void>()
        ..kudosError = _offline;
      api.reads.single.complete([_post(1)]);
      await _settle(tester);
      await tester.tap(find.byIcon(Icons.favorite_border));
      await _settle(tester);
      EngagementCache.instance.clear();
      api.signInAs('other');
      await _settle(tester);
      api.kudosGate!.complete();
      await _settle(tester);
      expect(EngagementCache.instance.of('me', 'r1'), isNull);
      expect(EngagementCache.instance.of('other', 'r1'), isNull);
      expect(find.textContaining('Could not update kudos'), findsNothing);
      await _leave(tester);
    });

    testWidgets('a second tap while the first is still being sent does '
        'nothing, on a card scrolled away and back too', (tester) async {
      final posts = [for (var n = 1; n <= 20; n++) _post(n)];
      final api = await open(tester, posts)
        ..counts = {'r1': theirs}
        ..kudosGate = Completer<void>();
      await tester.tap(find.byIcon(Icons.favorite_border).first);
      await _settle(tester);
      await awayAndMaybeBack(tester, back: false);
      api.reads.single.complete(posts);
      await _settle(tester);
      await awayAndMaybeBack(tester);
      expect(find.byIcon(Icons.favorite), findsOneWidget);
      await tester.tap(find.byIcon(Icons.favorite), warnIfMissed: false);
      await _settle(tester);
      expect(api.gave, ['r1']);
      expect(api.took, isEmpty);
      api.kudosGate!.complete();
      await _settle(tester);
      expect(find.byIcon(Icons.favorite), findsOneWidget);
      expect(find.text('8'), findsOneWidget);
    });

    testWidgets('kudos given without counts is still there after scrolling '
        'away, and can be taken back', (tester) async {
      final api =
          await open(tester, [for (var n = 1; n <= 20; n++) _post(n)]);
      api.reads.single.completeError(_offline);
      await _settle(tester);
      await tester.tap(find.byIcon(Icons.favorite_border).first);
      await _settle(tester);
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -4000));
      await _settle(tester);
      expect(_card(1), findsNothing);
      await tester.drag(find.byType(CustomScrollView), const Offset(0, 9000));
      await _settle(tester);
      expect(find.byIcon(Icons.favorite), findsOneWidget);
      await tester.tap(find.byIcon(Icons.favorite));
      await _settle(tester);
      expect(api.took, ['r1']);
      expect(find.byIcon(Icons.favorite), findsNothing);
      await _drainBanner(tester);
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

  group('a map that cannot load', () {
    testWidgets('on a saved post: its place stays while the read runs, goes '
        'when it fails, and comes back with the map', (tester) async {
      final api = await open(tester, [_post(2, map: true)]);
      expect(_mapPlace, findsOneWidget);
      api.reads.single.completeError(_offline);
      await _settle(tester);
      expect(_card(2), findsOneWidget);
      expect(_mapPlace, findsNothing);
      expect(api.trackReads, isEmpty);

      final track = api.tracks['r2'] = Completer<List<Waypoint>>();
      await tester.tap(find.text(l10n.errorStateRetry));
      await _settle(tester);
      expect(_mapPlace, findsNothing);
      api.reads.last.complete([_post(2, map: true)]);
      await _settle(tester);
      expect(api.trackReads, ['r2']);
      expect(_mapPlace, findsNothing, reason: 'not before there is a map');
      track.complete(_line);
      await _settle(tester);
      expect(_mapPlace, findsOneWidget);
      expect(find.byType(TrackPreview), findsOneWidget);
    });

    testWidgets('a copy that arrives after the failure has no place for one',
        (tester) async {
      await FeedCache.instance.save('me', [_post(2, map: true)]);
      final slow = _SlowCache();
      FeedCache.instance = slow;
      final api = _Api();
      await tester.pumpWidget(_app(FeedScreen(api: api)));
      await _settle(tester);
      api.reads.single.completeError(_offline);
      await _settle(tester);
      slow.gate.complete();
      await _settle(tester);
      expect(_card(2), findsOneWidget);
      expect(_mapPlace, findsNothing);
    });

    testWidgets('one failed track in a loaded feed goes the same way, and a '
        'refresh asks for it again', (tester) async {
      final api = await open(tester, const []);
      final held = api.tracks['r2'] = Completer<List<Waypoint>>();
      final posts = [_post(1, map: true), _post(2, map: true)];
      api.reads.single.complete(posts);
      await _settle(tester);
      expect(_mapPlace, findsNWidgets(2), reason: 'still loading');
      held.completeError(_offline);
      await _settle(tester);
      expect(_mapPlace, findsOneWidget);

      Future<void> refresh() async {
        unawaited(tester
            .state<RefreshIndicatorState>(find.byType(RefreshIndicator))
            .show());
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
        api.reads.last.complete(posts);
        await _settle(tester);
        await tester.pump(const Duration(seconds: 1));
      }

      api.tracks['r2'] = _offline;
      await refresh();
      expect(api.trackReads, ['r1', 'r2', 'r2']);
      expect(_mapPlace, findsOneWidget);
      api.tracks['r2'] = _line;
      await refresh();
      expect(_mapPlace, findsNWidgets(2));
    });

    testWidgets('a track with nothing to draw has no place either',
        (tester) async {
      final api = await open(tester, const [])
        ..tracks['r2'] = const <Waypoint>[];
      api.reads.single.complete([_post(2, map: true)]);
      await _settle(tester);
      expect(_card(2), findsOneWidget);
      expect(_mapPlace, findsNothing);
    });

    testWidgets('under a finger nothing moves until it lifts', (tester) async {
      final api = await open(tester, const []);
      final held = api.tracks['r1'] = Completer<List<Waypoint>>();
      api.reads.single.complete([_post(1, map: true), _post(2)]);
      await _settle(tester);
      final y = tester.getTopLeft(_card(2)).dy;
      final finger = await tester.startGesture(tester.getCenter(_card(1)));
      held.completeError(_offline);
      await _settle(tester);
      expect(tester.getTopLeft(_card(2)).dy, y);
      await finger.cancel();
      await _settle(tester);
      expect(_mapPlace, findsNothing);
      expect(tester.getTopLeft(_card(2)).dy, lessThan(y - 100));
    });

    for (final (name, scroll) in [
      ('out of sight above', 500.0),
      ('cut off by the top edge', 300.0),
    ]) {
      testWidgets('one $name goes and comes back without moving the reader',
          (tester) async {
        final posts = [_post(1, map: true), for (var n = 2; n <= 12; n++) _post(n)];
        final api = await open(tester, posts);
        await tester.drag(find.byType(CustomScrollView), Offset(0, -scroll));
        await _settle(tester);
        final y = tester.getTopLeft(_card(3)).dy;
        api.reads.single.completeError(_offline);
        await _settle(tester);
        expect(tester.getTopLeft(_card(3)).dy, moreOrLessEquals(y, epsilon: 0.5));
        await _drainBanner(tester);

        final list = tester
            .state<ScrollableState>(find.descendant(
                of: find.byType(CustomScrollView),
                matching: find.byType(Scrollable)))
            .position;
        list.jumpTo(0);
        await _settle(tester);
        expect(_mapPlace, findsNothing);
        list.jumpTo(scroll - 100);
        await _settle(tester);
        final next = tester.getTopLeft(_card(2)).dy;
        final track = api.tracks['r1'] = Completer<List<Waypoint>>();
        unawaited(tester
            .state<RefreshIndicatorState>(find.byType(RefreshIndicator))
            .show());
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
        api.reads.last.complete(posts);
        await _settle(tester);
        final before = tester.getTopLeft(_card(2)).dy;
        expect(before, moreOrLessEquals(next, epsilon: 0.5));
        track.complete(_line);
        await _settle(tester);
        expect(tester.getTopLeft(_card(2)).dy,
            moreOrLessEquals(before, epsilon: 0.5));
        await tester.pump(const Duration(seconds: 1));
      });
    }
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
