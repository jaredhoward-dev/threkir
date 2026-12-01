// The Park courses voice cue (#1438): one toggle under Voice cues for every
// spoken park course cue ("Timing started", each checkpoint, the
// missed-checkpoint warning and "Finished!"), on unless the runner turns it
// off, like every other cue. Its info sheet says what it speaks, the
// missed-checkpoint warning included.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ui_kit/ui_kit.dart' show AppTheme, ListRow;

import '../lib/l10n/gen/app_localizations.dart';
import '../lib/preferences.dart';
import '../lib/preferences_page.dart';
import '../lib/screens/settings_preferences_screen.dart';

Future<Preferences> _prefs([Map<String, Object> seed = const {}]) async {
  SharedPreferences.setMockInitialValues(seed);
  final prefs = Preferences();
  await prefs.init();
  return prefs;
}

Future<void> _pump(WidgetTester tester, Preferences prefs) async {
  tester.view.physicalSize = const Size(400, 8000);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.light,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: SettingsPreferencesScreen(
        page: PreferencesPage.recording,
        preferences: prefs,
        settingsSync: null,
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Finder _row(String title) => find.ancestor(
    of: find.text(title), matching: find.byType(ListRow));

Finder _switchOf(String title) =>
    find.descendant(of: _row(title), matching: find.byType(Switch));

void main() {
  setUpAll(() async {
    await initializeDateFormatting('en');
  });

  const title = 'Park courses';

  testWidgets('the park course cue is on by default and turns off',
      (tester) async {
    final prefs = await _prefs();
    expect(prefs.voiceCueEnabled(VoiceCue.parkCourse), isTrue);
    await _pump(tester, prefs);

    expect(_switchOf(title), findsOneWidget);
    expect(tester.widget<Switch>(_switchOf(title)).value, isTrue);

    await tester.tap(_switchOf(title));
    await tester.pumpAndSettle();
    expect(prefs.voiceCueEnabled(VoiceCue.parkCourse), isFalse);
    expect(tester.widget<Switch>(_switchOf(title)).value, isFalse);
    // The other cues are untouched.
    expect(prefs.voiceCueEnabled(VoiceCue.startFinish), isTrue);

    await tester.tap(_switchOf(title));
    await tester.pumpAndSettle();
    expect(prefs.voiceCueEnabled(VoiceCue.parkCourse), isTrue);
  });

  testWidgets('a stored off reads off', (tester) async {
    final prefs =
        await _prefs({'voice_cue_types': '{"park_course":false}'});
    await _pump(tester, prefs);
    expect(tester.widget<Switch>(_switchOf(title)).value, isFalse);
  });

  testWidgets('its info sheet names the checkpoint cue and the warning',
      (tester) async {
    await _pump(tester, await _prefs());
    await tester.tap(find.descendant(
        of: _row(title), matching: find.byIcon(Icons.info_outline)));
    await tester.pumpAndSettle();
    expect(find.textContaining('Checkpoint 2 of 6'), findsOneWidget);
    expect(find.textContaining("the run won't count unless you go back"),
        findsOneWidget);
  });

  testWidgets('with voice cues off, the row is not shown', (tester) async {
    await _pump(tester, await _prefs({'audio_cues': false}));
    expect(find.text(title), findsNothing);
  });
}
