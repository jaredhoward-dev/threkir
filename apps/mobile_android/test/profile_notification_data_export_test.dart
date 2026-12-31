// What the phone's inbox says about a data export (issue #1638, decisions
// § 3212): the finished line gives the 7 days, the expired one says how to get
// another, and both open Download my data. A run removed because it was deleted
// on Strava says so and opens Recently deleted (decisions § 3412). A safety
// contact who can no longer be alerted opens the safety list (§ 3508). A row
// that carries its export's format names it; one that does not, or carries a
// format this build does not know, keeps the unnamed line (§ 3618).

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../lib/l10n/gen/app_localizations.dart';
import '../lib/screens/profile_screen.dart';
import '../lib/settings_destination.dart';
import 'supabase_test_init.dart';

class _NotifApi extends ApiClient {
  _NotifApi(this.kind, {this.exportFormat});

  final String kind;
  final String? exportFormat;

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
  }) async => [
    NotificationView(
      row: NotificationRow(
        id: 'n1',
        userId: 'me',
        kind: kind,
        createdAt: DateTime.utc(2028, 4, 23, 9),
        refunded: false,
        exportFormat: exportFormat,
      ),
    ),
  ];

  @override
  Future<void> markNotificationRead(String id) async {}
}

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    await initializeTestSupabase();
  });

  for (final (kind, line, opens) in [
    (
      'data_export_ready',
      'Your data export is ready to download. It is kept for 7 days',
      SettingsDestination.downloadMyData,
    ),
    (
      'data_export_expired',
      'Your data export has expired. Ask for another if you still need it',
      SettingsDestination.downloadMyData,
    ),
    (
      'strava_run_removed',
      'You deleted a run on Strava, so it was removed here too. It is erased '
          'for good within 2 days, even if you restore it',
      SettingsDestination.recentlyDeleted,
    ),
    (
      'safety_contact_gone',
      'One of your safety contacts is no longer available. Check your list',
      SettingsDestination.safety,
    ),
  ]) {
    testWidgets('$kind says so and opens ${opens.name}', (tester) async {
      pendingSettingsDestination.value = null;
      addTearDown(() => pendingSettingsDestination.value = null);
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: ProfileScreen(
            api: _NotifApi(kind),
            userId: 'me',
            initialTab: ProfileTab.notifications,
          ),
        ),
      );
      await tester.pump();
      await tester.pump();
      await tester.tap(find.text(line));
      await tester.pump();
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(pendingSettingsDestination.value, opens);
    });
  }

  for (final (kind, format, line) in [
    ('data_export_ready', 'backup', 'Everything: your download is ready'),
    (
      'data_export_failed',
      'gpx',
      "Cloud export (GPX zip): we couldn't make your download. Try again "
          'from Settings',
    ),
    (
      'data_export_expired',
      'csv',
      'A list of my runs: your download was removed after 7 days. Ask for a '
          'new one any time',
    ),
    (
      'data_export_ready',
      'parquet',
      'Your data export is ready to download. It is kept for 7 days',
    ),
  ]) {
    testWidgets('$kind for $format reads "$line"', (tester) async {
      pendingSettingsDestination.value = null;
      addTearDown(() => pendingSettingsDestination.value = null);
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: ProfileScreen(
            api: _NotifApi(kind, exportFormat: format),
            userId: 'me',
            initialTab: ProfileTab.notifications,
          ),
        ),
      );
      await tester.pump();
      await tester.pump();
      await tester.tap(find.text(line));
      await tester.pump();
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(
        pendingSettingsDestination.value,
        SettingsDestination.downloadMyData,
      );
    });
  }
}
