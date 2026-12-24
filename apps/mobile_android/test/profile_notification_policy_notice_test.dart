// A policy change notice in the phone's inbox (decisions § 3204): the line
// says what it is, a tap opens the policy section on the web, and a kind this
// build has never heard of still gives a readable row whose tap does nothing.

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../lib/l10n/gen/app_localizations.dart';
import '../lib/screens/profile_screen.dart';
import 'supabase_test_init.dart';

NotificationView _view(String kind) => NotificationView(
  row: NotificationRow(
    id: 'n1',
    userId: 'me',
    kind: kind,
    createdAt: DateTime.utc(2028, 4, 10, 9),
    refunded: false,
  ),
);

class _NotifApi extends ApiClient {
  _NotifApi(this._views);

  final List<NotificationView> _views;
  final List<String> read = [];

  @override
  String? get userId => 'me';

  @override
  Future<ProfileSummary?> fetchProfileSummary(String userId) async =>
      const ProfileSummary(
        id: 'me',
        displayName: 'Me',
        followerCount: 0,
        followingCount: 0,
        viewerFollows: false,
      );

  @override
  Future<List<RunRow>> fetchPublicRunsByUser(
    String userId, {
    int limit = 50,
  }) async => const [];

  @override
  Future<KeysetPage<UserProfileRow>> fetchFollowers(
    String userId, {
    int limit = 20,
    List<Object?>? after,
  }) async => const KeysetPage(<UserProfileRow>[], null);

  @override
  Future<KeysetPage<UserProfileRow>> fetchFollowing(
    String userId, {
    int limit = 20,
    List<Object?>? after,
  }) async => const KeysetPage(<UserProfileRow>[], null);

  @override
  Future<List<AchievementRow>> fetchUserBadges(String userId) async => const [];

  @override
  Future<List<NotificationView>> fetchNotificationViews({
    int limit = 100,
  }) async => _views;

  @override
  Future<void> markNotificationRead(String id) async => read.add(id);
}

const _launcher = MethodChannel('plugins.flutter.io/url_launcher');

Future<List<String>> _pumpAndTap(
  WidgetTester tester,
  _NotifApi api,
  String Function(AppLocalizations) line, {
  Locale locale = const Locale('en'),
}) async {
  final opened = <String>[];
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(_launcher, (
    call,
  ) async {
    if (call.method == 'launch') {
      opened.add((call.arguments as Map)['url'] as String);
    }
    return true;
  });
  addTearDown(
    () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      _launcher,
      null,
    ),
  );
  await tester.pumpWidget(
    MaterialApp(
      locale: locale,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: ProfileScreen(
        api: api,
        userId: 'me',
        initialTab: ProfileTab.notifications,
      ),
    ),
  );
  await tester.pump();
  await tester.pump();
  final text = find.text(line(await AppLocalizations.delegate.load(locale)));
  expect(text, findsOneWidget);
  await tester.tap(text);
  await tester.pump();
  await tester.pump();
  expect(tester.takeException(), isNull);
  return opened;
}

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    await initializeTestSupabase();
  });

  for (final locale in AppLocalizations.supportedLocales) {
    testWidgets('the notice opens the policy section it is about ($locale)', (
      tester,
    ) async {
      final api = _NotifApi([_view('policy_notice')]);
      final opened = await _pumpAndTap(
        tester,
        api,
        (l10n) => l10n.profileNotifPolicyNotice,
        locale: locale,
      );
      expect(opened, hasLength(1));
      expect(Uri.parse(opened.single).path, '/privacy');
      expect(Uri.parse(opened.single).fragment, 'ai-connectors');
      expect(api.read, ['n1']);
    });
  }

  testWidgets('a kind newer than this build says so and opens nothing', (
    tester,
  ) async {
    final api = _NotifApi([_view('a_kind_from_a_later_release')]);
    final opened = await _pumpAndTap(
      tester,
      api,
      (l10n) => l10n.profileNotifUnknown,
    );
    expect(opened, isEmpty);
    expect(api.read, ['n1']);
  });
}
