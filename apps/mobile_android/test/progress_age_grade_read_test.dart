import 'dart:io';

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../lib/l10n/gen/app_localizations.dart';
import '../lib/local_gym_store.dart';
import '../lib/local_route_store.dart';
import '../lib/local_run_store.dart';
import '../lib/preferences.dart';
import '../lib/screens/progress_screen.dart';
import 'pump_until.dart';

/// A best time without its age grade says why when the profile the grade
/// needs could not be read (decisions § 3534).
class _Api extends ApiClient {
  _Api({this.uid = 'u1', this.distance = '5k', this.activityType = 'run'});

  final String? uid;
  final String distance;
  final String? activityType;
  bool fail = true;
  int profileReads = 0;

  @override
  String? get userId => uid;

  @override
  Future<({int current, int best})?> fetchRunStreaks({
    required String tz,
    String? source,
  }) async =>
      null;

  @override
  Future<List<PersonalRecord>> fetchPersonalRecords() async => [
        (
          row: PersonalRecordRow(
          userId: 'u1',
          distance: distance,
          bestTimeS: 1200,
          achievedAt: DateTime.utc(2016, 4, 1),
          updatedAt: DateTime.utc(2016, 4, 1),
          ),
          activityType: activityType,
        ),
      ];

  @override
  Future<UserProfileRow?> fetchMyProfile() async {
    profileReads++;
    if (fail) throw Exception('offline');
    return UserProfileRow(
      profilePrivate: false,
      id: 'u1',
      shadowHidden: false,
      gender: 'male',
      dateOfBirth: DateTime.utc(1990, 1, 1),
      healthDataConsentAt: DateTime.utc(2026, 1, 1),
    );
  }
}

const _errorKey = Key('progressAgeGradeError');

Future<void> _pump(WidgetTester tester, _Api api) async {
  tester.view.physicalSize = const Size(400, 8000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  SharedPreferences.setMockInitialValues({});
  final prefs = Preferences();
  final runStore = LocalRunStore();
  final dir = Directory.systemTemp.createTempSync('progress_age_grade_');
  addTearDown(() => dir.deleteSync(recursive: true));
  await tester.runAsync(() async {
    await prefs.init();
    await runStore.init(overrideDirectory: dir);
    await runStore.save(Run(
      id: 'r1',
      startedAt: DateTime.now(),
      duration: const Duration(minutes: 25),
      distanceMetres: 5000,
      source: RunSource.app,
    ));
  });
  await tester.pumpWidget(
    MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: ProgressScreen(
        apiClient: api,
        runStore: runStore,
        routeStore: LocalRouteStore(),
        gymStore: LocalGymStore(),
        preferences: prefs,
      ),
    ),
  );
  await pumpUntil(
    tester,
    () =>
        api.profileReads > 0 &&
        find.text('Personal Bests').evaluate().isNotEmpty,
    describe: 'the records card, with the profile asked for',
  );
  await tester.pump();
  await tester.pump();
}

void main() {
  setUpAll(() => initializeDateFormatting());

  testWidgets('an unread profile is said, and Retry brings the grade',
      (tester) async {
    final api = _Api();
    await _pump(tester, api);
    expect(find.byKey(_errorKey), findsOneWidget);
    expect(find.textContaining('% age grade'), findsNothing);

    api.fail = false;
    await tester.tap(find.descendant(
        of: find.byKey(_errorKey), matching: find.text('Retry')));
    await pumpUntil(tester, () => find.byKey(_errorKey).evaluate().isEmpty,
        describe: 'the failure row to leave');
    expect(find.textContaining('% age grade'), findsOneWidget);
  });

  for (final activityType in ['walk', 'hike', null]) {
    testWidgets('a record set on $activityType has no grade', (tester) async {
      await _pump(tester, _Api(activityType: activityType)..fail = false);
      expect(find.textContaining('% age grade'), findsNothing);
    });

    testWidgets('a record set on $activityType has no grade to miss',
        (tester) async {
      await _pump(tester, _Api(activityType: activityType));
      expect(find.byKey(_errorKey), findsNothing);
    });
  }

  testWidgets('signed out, nothing failed', (tester) async {
    await _pump(tester, _Api(uid: null));
    expect(find.byKey(_errorKey), findsNothing);
  });

  testWidgets('with no timed best there is no grade to miss', (tester) async {
    await _pump(tester, _Api(distance: 'other'));
    expect(find.byKey(_errorKey), findsNothing);
  });
}
