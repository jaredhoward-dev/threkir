import 'dart:async';
import 'dart:io';

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../lib/changed_items.dart';
import '../lib/l10n/gen/app_localizations.dart';
import '../lib/local_food_store.dart';
import '../lib/local_gym_store.dart';
import '../lib/local_route_store.dart';
import '../lib/local_run_store.dart';
import '../lib/preferences.dart';
import '../lib/screens/settings_account_screen.dart';
import '../lib/screens/today_screen.dart';
import '../lib/screens/waiting_for_you_screen.dart';

ChangeRequest _request({String status = 'waiting'}) => ChangeRequest(
      id: 'r',
      appName: 'Claude',
      itemKind: 'gym_workout',
      itemId: 'w',
      itemName: 'Leg day',
      action: 'edit',
      status: status,
      before: const {'title': 'Leg day'},
      after: const {'title': 'Legs'},
    );

class _Api extends ApiClient {
  List<ChangeRequest> requests = const [];
  Object? error;
  String? viewer = 'u1';
  final StreamController<String?> changes = StreamController.broadcast();

  @override
  String? get userId => viewer;
  @override
  String? get userEmail => 'runner@test.com';
  @override
  Stream<String?> get authUserChanges => changes.stream;
  @override
  Future<Map<String, dynamic>?> fetchAiDisclosure() async => null;
  @override
  Future<UserProfileRow?> fetchMyProfile() async => null;
  @override
  Future<List<ChangeRequest>> fetchChangeRequests() async {
    final e = error;
    if (e != null) throw e;
    return requests;
  }
}

Future<void> _pump(WidgetTester tester, Widget home) async {
  tester.view.physicalSize = const Size(800, 4000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: home,
  ));
  for (var i = 0; i < 5; i++) {
    await tester.pump();
  }
}

void main() {
  late _Api api;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    api = _Api();
  });
  tearDown(() => api.changes.close());

  group('Settings, Account', () {
    final row = find.byKey(const Key('account-waiting-for-you'));
    Future<void> pump(WidgetTester tester) => _pump(
          tester,
          SettingsAccountScreen(
            apiClient: api,
            preferences: Preferences(),
            settingsSync: null,
            runStore: LocalRunStore(),
          ),
        );

    testWidgets('no way in while the switch is off, or before it is known',
        (tester) async {
      for (final error in [
        const ChangeRequestsOff(),
        const SocketException('no network'),
      ]) {
        api.error = error;
        await pump(tester);
        expect(
            find.byKey(const Key('account-download-my-data')), findsOneWidget);
        expect(row, findsNothing);
        await tester.pumpWidget(const SizedBox());
      }
    });

    testWidgets('on, it is there with nothing waiting, and opens the page',
        (tester) async {
      await pump(tester);
      expect(
          find.text('Approve or undo what connected apps change'),
          findsOneWidget);
      await tester.tap(row);
      await tester.pumpAndSettle();
      expect(find.byType(WaitingForYouScreen), findsOneWidget);
    });

    testWidgets('it says how many wait', (tester) async {
      api.requests = [_request(), _request(status: 'applied')];
      await pump(tester);
      expect(
          find.text('1 change is waiting for your answer'), findsOneWidget);
    });
  });

  group('Today', () {
    final card = find.byKey(const Key('dashboardWaitingForYou'));
    late LocalGymStore gym;
    Future<void> pump(WidgetTester tester) async {
      gym = LocalGymStore();
      gym.rowsById['w'] = StoredGymWorkout(
        row: {'id': 'w', 'started_at': '2026-01-05T08:00:00Z'},
        sets: const [],
        syncState: GymSyncState.synced,
      );
      await _pump(
        tester,
        TodayScreen(
          apiClient: api,
          runStore: LocalRunStore(),
          routeStore: LocalRouteStore(),
          gymStore: gym,
          foodStore: LocalFoodStore(),
          preferences: Preferences(),
        ),
      );
    }

    testWidgets('draws nothing unless something waits', (tester) async {
      api.requests = [_request(status: 'applied')];
      await pump(tester);
      expect(card, findsNothing);
      await tester.pumpWidget(const SizedBox());
      api
        ..requests = [_request()]
        ..error = const ChangeRequestsOff();
      await pump(tester);
      expect(card, findsNothing);
    });

    testWidgets('one card while something waits; gone once it is answered',
        (tester) async {
      api.requests = [_request()];
      await pump(tester);
      expect(card, findsOneWidget);
      await tester.tap(card);
      await tester.pumpAndSettle();
      expect(find.byType(WaitingForYouScreen), findsOneWidget);

      tester.state<NavigatorState>(find.byType(Navigator)).pop();
      await tester.pumpAndSettle();
      expect(card, findsOneWidget);
      api.requests = const [];
      changeRequestsAnswered.value++;
      await tester.pump();
      await tester.pump();
      expect(card, findsNothing);
    });

    testWidgets('the next account starts without it', (tester) async {
      api.requests = [_request()];
      await pump(tester);
      api
        ..requests = const []
        ..viewer = 'u2';
      api.changes.add('u2');
      await tester.pump();
      await tester.pump();
      expect(card, findsNothing);
    });
  });
}
