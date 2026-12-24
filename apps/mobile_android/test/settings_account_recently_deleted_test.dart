import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../lib/deleted_items.dart';
import '../lib/l10n/gen/app_localizations.dart';
import '../lib/local_run_store.dart';
import '../lib/preferences.dart';
import '../lib/screens/recently_deleted_screen.dart';
import '../lib/screens/settings_account_screen.dart';

class _Api extends ApiClient {
  @override
  String? get userId => 'u1';
  @override
  String? get userEmail => 'runner@test.com';
  @override
  Stream<String?> get authUserChanges => const Stream.empty();
  @override
  Future<Map<String, dynamic>?> fetchAiDisclosure() async => null;
  @override
  Future<UserProfileRow?> fetchMyProfile() async => null;
}

class _Deleted implements DeletedItemsApi {
  _Deleted({this.error});
  final Object? error;

  @override
  Future<DeletedItemsPage> list({DateTime? before, int limit = 50}) async {
    final e = error;
    if (e != null) throw e;
    return const DeletedItemsPage(items: []);
  }

  @override
  Future<RestoreResult> restore(DeletedItem item) => throw UnimplementedError();
  @override
  Future<bool> deleteForGood(DeletedItem item) => throw UnimplementedError();
}

Future<void> _pump(WidgetTester tester, DeletedItemsApi items) async {
  tester.view.physicalSize = const Size(800, 4000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: SettingsAccountScreen(
      apiClient: _Api(),
      preferences: Preferences(),
      settingsSync: null,
      runStore: LocalRunStore(),
      deletedItemsApi: items,
    ),
  ));
  await tester.pumpAndSettle();
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  final row = find.byKey(const Key('account-recently-deleted'));

  testWidgets('no way in while the switch is off, or before it is known',
      (tester) async {
    for (final error in [const DeletedItemsOff(), StateError('down')]) {
      await _pump(tester, _Deleted(error: error));
      expect(find.byKey(const Key('account-download-my-data')), findsOneWidget);
      expect(row, findsNothing);
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('with it on, the Data section opens the page', (tester) async {
    await _pump(tester, _Deleted());
    await tester.tap(row);
    await tester.pumpAndSettle();
    expect(find.byType(RecentlyDeletedScreen), findsOneWidget);
    expect(find.text('Nothing here'), findsOneWidget);
  });
}
