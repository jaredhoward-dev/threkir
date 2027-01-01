// "My heart rate is affected by medication" on mobile Preferences (decisions
// § 2092). Art 9: the switch exists only under the deploy gate, can be turned
// on only with health-data consent on record, and asks for a measured max
// heart rate once it is on.

import 'dart:async';

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart' show UserProfileRow;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../lib/l10n/gen/app_localizations.dart';
import '../lib/preferences.dart';
import '../lib/screens/settings_preferences_screen.dart';
import '../lib/settings_sync.dart';

class _OnService extends SettingsService {
  _OnService() : super(deviceId: 'd', platform: 'android');

  @override
  T? effective<T>(String key, {T? fallback}) =>
      key == SettingsKeys.hrMedicationAffected ? true as T : fallback;
}

class _Sync extends SettingsSyncService {
  _Sync(Preferences prefs, {this.service}) : super(preferences: prefs);

  final List<Map<String, dynamic>> universalWrites = [];

  @override
  bool get synced => true;

  @override
  final SettingsService? service;

  @override
  Future<void> updateUniversal(Map<String, dynamic> changes) async {
    universalWrites.add(changes);
    notifyListeners();
  }
}

class _Api extends ApiClient {
  _Api({required this.consented, this.offline = false, this.answer});
  final Completer<void>? answer;
  final bool consented;
  final bool offline;

  @override
  Future<UserProfileRow?> fetchMyProfile() async {
    await answer?.future;
    if (offline) throw Exception('offline');
    return UserProfileRow(
      id: 'u1',
      profilePrivate: false,
      shadowHidden: false,
      healthDataConsentAt: consented ? DateTime.utc(2026, 1, 1) : null,
    );
  }

  @override
  Future<bool> fetchMyProfilePrivate() async => false;
}

Future<_Sync> _pump(WidgetTester tester,
    {required bool gate,
    required bool consented,
    bool offline = false,
    bool on = false,
    Completer<void>? answer}) async {
  SharedPreferences.setMockInitialValues({});
  final prefs = Preferences();
  await prefs.init();
  final sync = _Sync(prefs, service: on ? _OnService() : null);
  tester.view.physicalSize = const Size(400, 8000) * 2;
  tester.view.devicePixelRatio = 2.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: SettingsPreferencesScreen(
        page: PreferencesPage.training,
        apiClient: _Api(
            consented: consented, offline: offline, answer: answer),
        preferences: prefs,
        settingsSync: sync,
        hrPrescription: gate,
      ),
    ),
  );
  await tester.pumpAndSettle();
  return sync;
}

SwitchListTile _switch(WidgetTester tester) => tester.widget<SwitchListTile>(find.descendant(
        of: find.byKey(const Key('prefsHrMedicationAffected')),
        matching: find.byType(SwitchListTile),
      ));

void main() {
  setUp(initializeDateFormatting);

  testWidgets('with the gate off the switch does not exist', (tester) async {
    await _pump(tester, gate: false, consented: true);
    expect(find.byKey(const Key('prefsHrMedicationAffected')), findsNothing);
  });

  testWidgets('without health-data consent the switch says why and is off',
      (tester) async {
    await _pump(tester, gate: true, consented: false);
    expect(_switch(tester).onChanged, isNull);
    expect(
        find.text('This is health data, so it needs your health-data consent '
            'first.'),
        findsOneWidget);
  });

  testWidgets('a consent that could not be read is not called missing',
      (tester) async {
    await _pump(tester, gate: true, consented: true, offline: true);
    expect(find.textContaining('needs your health-data consent'), findsNothing);
    expect(find.text("Couldn't load this setting. Tap to retry."), findsWidgets);
  });

  testWidgets('with the switch on, a consent not read is not called missing, '
      'and the switch can still be turned off', (tester) async {
    await _pump(tester, gate: true, consented: true, offline: true, on: true);
    expect(find.textContaining('needs your health-data consent'), findsNothing);
    expect(_switch(tester).value, isTrue);
    expect(_switch(tester).onChanged, isNotNull);
  });

  testWidgets('while consent is still being read it is not called missing',
      (tester) async {
    final answer = Completer<void>();
    await _pump(tester, gate: true, consented: false, answer: answer);
    expect(find.textContaining('needs your health-data consent'), findsNothing);
    expect(_switch(tester).onChanged, isNull);

    answer.complete();
    await tester.pumpAndSettle();
    expect(
        find.textContaining('needs your health-data consent'), findsOneWidget);
  });

  testWidgets('with consent the switch writes the universal key', (tester) async {
    final sync = await _pump(tester, gate: true, consented: true);
    expect(_switch(tester).onChanged, isNotNull);
    await tester.tap(find.byKey(const Key('prefsHrMedicationAffected')));
    await tester.pumpAndSettle();
    expect(sync.universalWrites, [
      {'hr_medication_affected': true}
    ]);
  });
}
