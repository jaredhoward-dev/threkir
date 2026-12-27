import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';

import '../lib/l10n/gen/app_localizations.dart';
import '../lib/screens/group_run_pin_screen.dart';
import 'map_page_actions.dart';
import 'map_page_seat.dart';
import 'worst_case_layout.dart';

void main() {
  testWidgets('the control stack takes the map page seat and nothing is '
      'under a 3-button navigation bar', (tester) async {
    simulateThreeButtonBar(tester);
    await tester.pumpWidget(MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: GroupRunPinScreen(
        initial: const LatLng(37.53, -77.45),
        knownPlace: () async => null,
        geocoder: (_) async => null,
      ),
    ));
    await tester.pump(const Duration(seconds: 1));
    expect(tester.takeException(), isNull);
    expectMapPageSeat(tester);
  });

  for (final (name, initial) in const [
    ('a pin dropped', LatLng(37.53, -77.45)),
    ('no pin yet', null),
  ]) {
    testWidgets('with $name, Use this pin in the panel is the one filled '
        'button, the bar holds the title alone and nothing labelled floats',
        (tester) async {
      simulateThreeButtonBar(tester);
      await tester.pumpWidget(MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: GroupRunPinScreen(
          initial: initial,
          knownPlace: () async => null,
          geocoder: (_) async => null,
        ),
      ));
      await tester.pump(const Duration(seconds: 1));
      expect(tester.takeException(), isNull);
      final use = find.byKey(const ValueKey('group-run-pin-use'));
      expectMapPageActions(tester, filled: use);
      expect(tester.widget<FilledButton>(use).enabled, initial != null);
      expect(tester.widget<AppBar>(find.byType(AppBar)).actions, isNull);
      final panel = find.byKey(const ValueKey('map-first-panel'));
      expect(
          find.descendant(
              of: panel,
              matching: find.byWidgetPredicate((w) => w is ButtonStyleButton)),
          findsOneWidget,
          reason: 'the panel has one button');
    });
  }

  worstCaseTestWidgets('The meeting point map, its stack in the seat',
      (tester, locale) async {
    await tester.pumpWidget(worstCaseApp(
      locale: locale,
      home: GroupRunPinScreen(
        initial: const LatLng(37.53, -77.45),
        knownPlace: () async => null,
        geocoder: (_) async => null,
      ),
    ));
    await tester.pump(const Duration(seconds: 1));
    expectMapPageSeat(tester);
  });
}
