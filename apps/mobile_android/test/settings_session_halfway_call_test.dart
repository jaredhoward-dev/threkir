// The "Halfway call in sessions" tile on the Recording preferences page: off
// by default, device-local, and only offered while the voice is on.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../lib/l10n/gen/app_localizations.dart';
import '../lib/preferences.dart';
import '../lib/screens/settings_preferences_screen.dart';

const _title = 'Halfway call in sessions';

Future<Preferences> _pump(
  WidgetTester tester,
  Map<String, Object> stored,
) async {
  SharedPreferences.setMockInitialValues(stored);
  final prefs = Preferences();
  await prefs.init();
  await tester.pumpWidget(
    MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: SettingsPreferencesScreen(
          page: PreferencesPage.recording,
          preferences: prefs,
          settingsSync: null),
    ),
  );
  await tester.pumpAndSettle();
  return prefs;
}

Future<void> _show(WidgetTester tester, String title) async {
  await tester.scrollUntilVisible(
    find.text(title),
    250,
    scrollable: find.byType(Scrollable).first,
  );
  await tester.ensureVisible(find.text(title));
  await tester.pumpAndSettle();
}

void main() {
  setUp(() async {
    await initializeDateFormatting();
  });

  testWidgets('is off by default and toggles the device pref', (tester) async {
    final prefs = await _pump(tester, {});
    await _show(tester, _title);
    final tile = tester
        .widget<SwitchListTile>(find.widgetWithText(SwitchListTile, _title));
    expect(tile.value, isFalse);
    expect(prefs.sessionHalfwayCall, isFalse);

    await tester.tap(find.text(_title));
    await tester.pumpAndSettle();
    expect(prefs.sessionHalfwayCall, isTrue);

    final reloaded = Preferences();
    await reloaded.init();
    expect(reloaded.sessionHalfwayCall, isTrue,
        reason: 'the choice must survive a relaunch');
  });

  testWidgets('is not offered with the voice turned off', (tester) async {
    await _pump(tester, {'audio_cues': false});
    await _show(tester, 'Vibration cues');
    expect(find.text(_title), findsNothing);
  });

  test('sign-out leaves it alone: it belongs to the phone', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = Preferences();
    await prefs.init();
    await prefs.setSessionHalfwayCall(true);
    await prefs.resetAccountScopedPrefs();
    expect(prefs.sessionHalfwayCall, isTrue);
  });
}
