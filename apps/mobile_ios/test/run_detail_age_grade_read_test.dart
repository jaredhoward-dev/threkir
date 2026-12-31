import 'dart:io';

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart';
import 'package:flutter/material.dart' hide Route;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../lib/l10n/gen/app_localizations.dart';
import '../lib/local_route_store.dart';
import '../lib/local_run_store.dart';
import '../lib/preferences.dart';
import '../lib/screens/run_detail_screen.dart';
import '../lib/settings_sync.dart';
import '../lib/viewer_gender.dart';
import 'pump_until.dart';

/// A run without its age grade says why when the sex or the date of birth the
/// grade needs could not be read (decisions § 3646).
class _Api extends ApiClient {
  _Api({this.uid = 'u1', this.gender = 'male', this.fail = false});

  final String? uid;
  final String? gender;
  bool fail;
  int profileReads = 0;

  @override
  String? get userId => uid;

  @override
  Future<UserProfileRow?> fetchMyProfile() async {
    profileReads++;
    if (fail) throw Exception('offline');
    return UserProfileRow(
      profilePrivate: false,
      id: 'u1',
      shadowHidden: false,
      gender: gender,
    );
  }
}

class _Settings extends SettingsService {
  _Settings({this.dob, this.hydrated = true})
      : super(deviceId: 'd1', platform: 'android');

  final String? dob;
  bool hydrated;

  @override
  bool get isServerHydrated => hydrated;

  @override
  Future<SettingsService> load() async => this;

  @override
  T? effective<T>(String key, {T? fallback}) =>
      hydrated && key == SettingsKeys.dateOfBirth ? dob as T? : fallback;
}

class _Sync extends SettingsSyncService {
  _Sync(Preferences prefs, this._svc) : super(preferences: prefs);

  final _Settings _svc;

  @override
  SettingsService? get service => _svc;

  @override
  Future<SettingsService> reloadedService() => _svc.load();
}

const _errorKey = Key('runDetailAgeGradeError');

Future<void> _pump(
  WidgetTester tester,
  _Api api,
  _Settings settings, {
  double distanceMetres = 5000,
  Map<String, dynamic> metadata = const {'activity_type': 'run'},
}) async {
  tester.view.physicalSize = const Size(400, 4000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  SharedPreferences.setMockInitialValues({});
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
    const MethodChannel('dev.fluttercommunity.plus/connectivity_status'),
    (_) async => null,
  );
  final prefs = Preferences();
  final runStore = LocalRunStore();
  final dir = Directory.systemTemp.createTempSync('run_detail_age_grade_');
  addTearDown(() => dir.deleteSync(recursive: true));
  await tester.runAsync(() async {
    await prefs.init();
    await runStore.init(overrideDirectory: dir);
  });
  await tester.pumpWidget(
    MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: RunDetailScreen(
        apiClient: api,
        settingsSync: _Sync(prefs, settings),
        run: Run(
          id: 'run-age-grade',
          startedAt: DateTime.utc(2026, 4, 15, 7, 30),
          duration: const Duration(minutes: 23),
          distanceMetres: distanceMetres,
          source: RunSource.app,
          metadata: metadata,
        ),
        runStore: runStore,
        routeStore: LocalRouteStore(),
        preferences: prefs,
      ),
    ),
  );
  if (api.uid != null) {
    await pumpUntil(tester, () => api.profileReads > 0,
        describe: 'the profile to be asked for');
  }
  for (var i = 0; i < 4; i++) {
    await tester.pump();
  }
}

void main() {
  test('the sex is read through the profile call, and a failure is told',
      () async {
    expect(await fetchViewerGender(_Api(gender: 'female')),
        (gender: 'female', failed: false));
    expect(await fetchViewerGender(_Api(gender: null)),
        (gender: null, failed: false));
    expect(await fetchViewerGender(_Api(fail: true)),
        (gender: null, failed: true));
    expect(await fetchViewerGender(_Api(uid: null, fail: true)),
        (gender: null, failed: false));
  });

  testWidgets('an unread profile is said, and Retry brings the grade',
      (tester) async {
    final api = _Api(fail: true);
    await _pump(tester, api, _Settings(dob: '1990-01-01'));
    expect(find.byKey(_errorKey), findsOneWidget);
    expect(find.text('Age grade'), findsNothing);

    api.fail = false;
    await tester.tap(find.descendant(
        of: find.byKey(_errorKey), matching: find.text('Retry')));
    await pumpUntil(tester, () => find.byKey(_errorKey).evaluate().isEmpty,
        describe: 'the failure row to leave');
    expect(find.text('Age grade'), findsOneWidget);
  });

  testWidgets('settings nobody has read are said too', (tester) async {
    final settings = _Settings(dob: '1990-01-01', hydrated: false);
    await _pump(tester, _Api(), settings);
    expect(find.byKey(_errorKey), findsOneWidget);
  });

  testWidgets('a runner with no date of birth or no sex sees nothing new',
      (tester) async {
    await _pump(tester, _Api(fail: true), _Settings());
    expect(find.byKey(_errorKey), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await _pump(tester, _Api(gender: null), _Settings(dob: '1990-01-01'));
    expect(find.byKey(_errorKey), findsNothing);
    expect(find.text('Age grade'), findsNothing);
  });

  testWidgets('nothing is said signed out, or on a run that takes no grade',
      (tester) async {
    await _pump(
        tester, _Api(uid: null, fail: true), _Settings(dob: '1990-01-01'));
    expect(find.byKey(_errorKey), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await _pump(tester, _Api(fail: true), _Settings(dob: '1990-01-01'),
        distanceMetres: 7000);
    expect(find.byKey(_errorKey), findsNothing);
  });

  for (final activity in ['cycle', 'walk', 'hike']) {
    testWidgets('a $activity takes no grade and misses none; a stored one shows',
        (tester) async {
      final settings = _Settings(dob: '1990-01-01');
      await _pump(tester, _Api(), settings,
          metadata: {'activity_type': activity});
      expect(find.text('Age grade'), findsNothing);
      await tester.pumpWidget(const SizedBox());
      await _pump(tester, _Api(fail: true), settings,
          metadata: {'activity_type': activity});
      expect(find.byKey(_errorKey), findsNothing);
      await tester.pumpWidget(const SizedBox());
      await _pump(tester, _Api(), settings,
          metadata: {'activity_type': activity, 'age_grade': '55.42%'});
      expect(find.text('55.42%'), findsOneWidget);
    });
  }
}
