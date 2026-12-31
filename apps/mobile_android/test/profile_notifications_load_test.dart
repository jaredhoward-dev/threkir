// The bell opens the profile on its Notifications tab. The list used to wait
// behind the whole profile: its skeleton stayed until the profile summary was
// in, and its read went out beside the runs, counts, followers, following and
// achievements reads. Now the list waits on its own read only, that read goes
// out first, and the list last loaded this session shows at once while the
// fresh one is read.

import 'dart:async';
import 'dart:io';

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../lib/l10n/gen/app_localizations.dart';
import '../lib/notification_inbox_memory.dart';
import '../lib/screens/profile_screen.dart';

NotificationView _view(String kind, {bool withActor = true}) =>
    NotificationView(
      row: NotificationRow(
        id: 'n-$kind',
        userId: 'me',
        actorId: 'u-ana',
        kind: kind,
        createdAt: DateTime.utc(2026, 10, 13, 9),
        refunded: false,
      ),
      actor: withActor
          ? const PublicProfile(id: 'u-ana', displayName: 'Ana', avatarUrl: null)
          : null,
    );

const _summary = ProfileSummary(
  id: 'me',
  displayName: 'Me',
  followerCount: 0,
  followingCount: 0,
  viewerFollows: false,
);

/// Every read is answered when the test says so, and noted when it is asked.
class _GatedApi extends ApiClient {
  String? viewerId = 'me';
  final asked = <String>[];

  final summary = Completer<ProfileSummary?>();
  final runs = Completer<List<RunRow>>();
  final followers = Completer<KeysetPage<UserProfileRow>>();
  final following = Completer<KeysetPage<UserProfileRow>>();

  /// One per notifications read, in the order they are asked.
  final notifications = <Future<List<NotificationView>>>[];

  @override
  String? get userId => viewerId;

  @override
  Future<ProfileSummary?> fetchProfileSummary(String userId) {
    asked.add('summary');
    return summary.future;
  }

  @override
  Future<({int publicCount, int? privateCount})> fetchProfileRunCounts(
    String userId, {
    required bool isSelf,
  }) async {
    asked.add('counts');
    return (publicCount: 0, privateCount: 0);
  }

  @override
  Future<List<RunRow>> fetchPublicRunsByUser(String userId, {int limit = 50}) {
    asked.add('runs');
    return runs.future;
  }

  @override
  Future<KeysetPage<UserProfileRow>> fetchFollowers(
    String userId, {
    int limit = 20,
    List<Object?>? after,
  }) {
    asked.add('followers');
    return followers.future;
  }

  @override
  Future<KeysetPage<UserProfileRow>> fetchFollowing(
    String userId, {
    int limit = 20,
    List<Object?>? after,
  }) {
    asked.add('following');
    return following.future;
  }

  @override
  Future<List<AchievementRow>> fetchUserBadges(String userId) async {
    asked.add('badges');
    return const [];
  }

  @override
  Future<List<NotificationView>> fetchNotificationViews({int limit = 100}) {
    asked.add('notifications');
    return notifications.removeAt(0);
  }

  void answerProfile() {
    summary.complete(_summary);
    runs.complete(const []);
    followers.complete(const KeysetPage(<UserProfileRow>[], null));
    following.complete(const KeysetPage(<UserProfileRow>[], null));
  }
}

Future<void> _open(
  WidgetTester tester,
  ApiClient api, {
  ProfileTab tab = ProfileTab.notifications,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: ProfileScreen(api: api, userId: 'me', initialTab: tab),
    ),
  );
  await tester.pump();
  await tester.pump();
}

Future<void> _close(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump();
}

void main() {
  late AppLocalizations l10n;
  late String kudos;
  late String follow;

  setUpAll(() async {
    l10n = await AppLocalizations.delegate.load(const Locale('en'));
    kudos = l10n.profileNotifKudos('Ana', l10n.profileNotifYourRun);
    follow = l10n.profileNotifFollow('Ana');
  });
  setUp(NotificationInboxMemory.instance.clear);
  tearDown(NotificationInboxMemory.instance.clear);

  const profileReads = [
    'summary',
    'runs',
    'counts',
    'followers',
    'following',
    'badges',
  ];

  testWidgets('the list is on screen while the profile summary is still out',
      (tester) async {
    final api = _GatedApi()
      ..notifications.add(Future.value([_view('kudos')]));
    await _open(tester, api);

    expect(api.summary.isCompleted, isFalse);
    expect(find.text(kudos), findsOneWidget);
    expect(find.byKey(const ValueKey('profile-stat-runs')), findsNothing,
        reason: 'the header is still waiting for the summary');

    api.answerProfile();
    await tester.pump();
    await tester.pump();
    expect(find.text(kudos), findsOneWidget);
    expect(find.byKey(const ValueKey('profile-stat-runs')), findsOneWidget);
  });

  testWidgets('a failed profile summary does not take the list away',
      (tester) async {
    final api = _GatedApi()
      ..notifications.add(Future.value([_view('kudos')]));
    await _open(tester, api);
    api.summary.completeError(Exception('summary boom'));
    api.runs.complete(const []);
    api.followers.complete(const KeysetPage(<UserProfileRow>[], null));
    api.following.complete(const KeysetPage(<UserProfileRow>[], null));
    await tester.pump();
    await tester.pump();

    expect(find.text(kudos), findsOneWidget);
    expect(find.text(l10n.profileLoadError), findsNothing);
  });

  testWidgets('opened on Notifications, that read goes out alone and the '
      'list does not wait for runs or followers', (tester) async {
    final gate = Completer<List<NotificationView>>();
    final api = _GatedApi()..notifications.add(gate.future);
    await _open(tester, api);
    expect(api.asked, ['notifications']);

    gate.complete([_view('kudos')]);
    await tester.pump();
    await tester.pump();

    expect(find.text(kudos), findsOneWidget);
    expect(api.asked, ['notifications', ...profileReads]);
    expect(api.runs.isCompleted, isFalse);
    expect(api.followers.isCompleted, isFalse);
    expect(api.following.isCompleted, isFalse);

    api.answerProfile();
    await tester.pump();
  });

  testWidgets('choosing another tab before the list is in starts the '
      'profile reads, once', (tester) async {
    final gate = Completer<List<NotificationView>>();
    final api = _GatedApi()..notifications.add(gate.future);
    await _open(tester, api);
    expect(api.asked, ['notifications']);

    await tester.tap(find.descendant(
      of: find.byType(TabBar),
      matching: find.text(l10n.profileTabRuns),
    ));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(api.asked, ['notifications', ...profileReads]);

    gate.complete([_view('kudos')]);
    api.answerProfile();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(api.asked, ['notifications', ...profileReads]);
  });

  testWidgets('opened on another tab, every read still goes out together',
      (tester) async {
    final api = _GatedApi()
      ..notifications.add(Completer<List<NotificationView>>().future);
    await _open(tester, api, tab: ProfileTab.runs);
    expect(api.asked, [...profileReads, 'notifications']);
    api.answerProfile();
    await tester.pump();
  });

  testWidgets('rows whose lookups failed still render, without the detail',
      (tester) async {
    final api = _GatedApi()
      ..notifications.add(Future.value([
        _view('kudos', withActor: false),
        _view('follow', withActor: false),
      ]));
    await _open(tester, api);

    expect(
      find.text(l10n.profileNotifKudos(
          l10n.profileNotifSomeone, l10n.profileNotifYourRun)),
      findsOneWidget,
    );
    expect(find.text(l10n.profileNotifFollow(l10n.profileNotifSomeone)),
        findsOneWidget);
    expect(find.text(l10n.profileSectionError), findsNothing);
    api.answerProfile();
    await tester.pump();
  });

  testWidgets('a second open shows the remembered list before the fresh read '
      'returns, then the fresh one', (tester) async {
    final api = _GatedApi()
      ..notifications.add(Future.value([_view('kudos')]));
    await _open(tester, api);
    expect(find.text(kudos), findsOneWidget);
    await _close(tester);

    final fresh = Completer<List<NotificationView>>();
    api.notifications.add(fresh.future);
    await _open(tester, api);
    expect(api.asked.where((a) => a == 'notifications'), hasLength(2));
    expect(find.text(kudos), findsOneWidget);
    expect(find.text(follow), findsNothing);

    fresh.complete([_view('follow'), _view('kudos')]);
    await tester.pump();
    await tester.pump();
    expect(find.text(kudos), findsOneWidget);
    expect(find.text(follow), findsOneWidget);
  });

  testWidgets('a fresh read that fails keeps the remembered list under a '
      'banner', (tester) async {
    final api = _GatedApi()
      ..notifications.add(Future.value([_view('kudos')]));
    await _open(tester, api);
    await _close(tester);

    final fresh = Completer<List<NotificationView>>();
    api.notifications.add(fresh.future);
    await _open(tester, api);
    expect(find.text(kudos), findsOneWidget);

    fresh.completeError(Exception('boom'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text(kudos), findsOneWidget);
    expect(find.text(l10n.profileSectionError), findsNothing);
    expect(find.text(l10n.commonStaleRefreshFailed), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('a first read that fails shows the tab\'s error, with the '
      'profile still loading behind it', (tester) async {
    final gate = Completer<List<NotificationView>>();
    final api = _GatedApi()..notifications.add(gate.future);
    await _open(tester, api);
    gate.completeError(Exception('boom'));
    await tester.pump();
    await tester.pump();
    expect(find.text(l10n.profileSectionError), findsOneWidget);
    expect(api.asked, ['notifications', ...profileReads]);
    api.answerProfile();
    await tester.pump();
  });

  testWidgets('sign-out clears the remembered list', (tester) async {
    final api = _GatedApi()
      ..notifications.add(Future.value([_view('kudos')]));
    await _open(tester, api);
    await _close(tester);

    NotificationInboxMemory.instance.clear();

    api.notifications.add(Completer<List<NotificationView>>().future);
    await _open(tester, api);
    expect(find.text(kudos), findsNothing);
  });

  group('NotificationInboxMemory', () {
    test('answers only the client and the account that stored it', () {
      final memory = NotificationInboxMemory();
      final api = _GatedApi();
      memory.remember(api, [_view('kudos')]);
      expect(memory.of(api), hasLength(1));
      expect(memory.of(_GatedApi()), isNull);

      api.viewerId = 'someone-else';
      expect(memory.of(api), isNull);
      api.viewerId = null;
      expect(memory.of(api), isNull);

      api.viewerId = 'me';
      memory.clear();
      expect(memory.of(api), isNull);
    });

    test('stores nothing for a signed-out client', () {
      final memory = NotificationInboxMemory();
      final api = _GatedApi()..viewerId = null;
      memory.remember(api, [_view('kudos')]);
      api.viewerId = 'me';
      expect(memory.of(api), isNull);
    });

    test('the sign-out handler clears it', () {
      final main = File('lib/main.dart').readAsStringSync();
      final signedOut =
          main.indexOf('event.event == AuthChangeEvent.signedOut');
      expect(signedOut, greaterThan(0));
      final next = main.indexOf('} else if (event.event ==', signedOut + 1);
      final branch = main.substring(signedOut, next > 0 ? next : main.length);
      expect(branch, contains('NotificationInboxMemory.instance.clear()'),
          reason: "the departing account's notifications must not outlive "
              'sign-out');
    });
  });
}
