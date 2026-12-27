import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ui_kit/ui_kit.dart' show AppTheme;

import '../lib/l10n/gen/app_localizations.dart';
import '../lib/widgets/top_banner.dart';
import 'app_font.dart';

/// Every string that tells an Android runner which location option to pick
/// must quote the label Android itself shows in that language, or the runner
/// hunts Settings for an option that does not exist. Spanish has one catalogue
/// and two Android labels, Spain's and Latin America's, so it quotes both.
void main() {
  final androidLabels = {
    const Locale('en'): ['Allow all the time'],
    const Locale('de'): ['Immer zulassen'],
    const Locale('fr'): ['Toujours autoriser'],
    const Locale('es'): ['Permitir siempre', 'Permitir todo el tiempo'],
    const Locale('ja'): ['常に許可'],
    const Locale('pt'): ['Permitir sempre'],
    const Locale('pt', 'BR'): ['Permitir o tempo todo'],
  };

  for (final entry in androidLabels.entries) {
    test('${entry.key} quotes ${entry.value} in every location string', () {
      final l10n = lookupAppLocalizations(entry.key);
      final strings = {
        'runBackgroundLocationNudgeBody': l10n.runBackgroundLocationNudgeBody,
        'runBackgroundLocationPaused': l10n.runBackgroundLocationPaused,
        'onboardingLocationBodyAndroid': l10n.onboardingLocationBodyAndroid,
      };
      for (final s in strings.entries) {
        for (final label in entry.value) {
          expect(s.value, contains(label), reason: s.key);
        }
      }
    });
  }

  test('the Android onboarding disclosure does not promise screen-off '
      'recording under the while-in-use grant it requests', () {
    final en = lookupAppLocalizations(const Locale('en'));
    expect(en.onboardingLocationBodyAndroid,
        isNot(contains('including while your screen is off')));
    expect(en.onboardingLocationBodyAndroid,
        contains('Android may stop sending your location'));
  });

  test('pt-PT names the option the way pt-PT Android does, not pt-BR', () {
    final pt = lookupAppLocalizations(const Locale('pt'));
    for (final s in [
      pt.runBackgroundLocationNudgeTitle,
      pt.runBackgroundLocationNudgeBody,
      pt.runBackgroundLocationPaused,
      pt.onboardingLocationBodyAndroid,
    ]) {
      expect(s, isNot(contains('tempo todo')));
    }
  });

  // Six seconds on screen, read mid-run beside a Settings button. The run
  // controls sit in the bottom quarter of the screen.
  for (final locale in androidLabels.keys) {
    testWidgets('$locale: the background-location banner is short enough to '
        'read and stays clear of the run controls', (tester) async {
      await loadAppFont();
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final l10n = lookupAppLocalizations(locale);
      final message = l10n.runBackgroundLocationPaused;
      expect(message.length, lessThanOrEqualTo(135));

      await tester.pumpWidget(MaterialApp(
        theme: AppTheme.light,
        locale: locale,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: const TextScaler.linear(1.5)),
          child: child!,
        ),
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => showTopBanner(context, message,
                actionLabel: l10n.runSettings, onAction: () {}),
            child: const Text('SHOW'),
          ),
        ),
      ));
      await tester.tap(find.text('SHOW'));
      await tester.pump();
      expect(tester.getRect(find.text(message)).bottom, lessThan(480));
      expect(tester.takeException(), isNull);
      hideTopBanner();
      await tester.pump();
    });
  }
}
