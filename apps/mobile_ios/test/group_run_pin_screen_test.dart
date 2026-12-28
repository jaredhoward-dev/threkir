import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart' show PermissionDeniedException;
import 'package:latlong2/latlong.dart';

import '../lib/geocoding.dart';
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
        geocoder: (_) async => const PlaceLookup.noMatch(),
      ),
    ));
    await tester.pump(const Duration(seconds: 1));
    expect(tester.takeException(), isNull);
    expectMapPageSeat(tester);
  });

  testWidgets('a refused Locate says how to turn location on', (tester) async {
    await tester.pumpWidget(MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: GroupRunPinScreen(
        initial: const LatLng(37.53, -77.45),
        locate: () async => throw const PermissionDeniedException('denied'),
      ),
    ));
    await tester.pump(const Duration(seconds: 1));
    expect(find.byKey(const Key('locate-open-settings')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('group-run-pin-locate')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text('Location is off for this app. Turn it on in Settings.'),
        findsOneWidget);
    expect(find.byKey(const Key('locate-open-settings')), findsOneWidget);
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
          geocoder: (_) async => const PlaceLookup.noMatch(),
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

  for (final (answer, note) in const [
    (
      PlaceLookup.noMatch(),
      "Couldn't find that place. Tap the map to drop the pin.",
    ),
    (
      PlaceLookup.unavailable(),
      "Place lookup isn't working right now. Try again, or tap the map to drop the pin.",
    ),
  ]) {
    testWidgets('a named meeting point answered ${answer.status.name} says so',
        (tester) async {
      await tester.pumpWidget(MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: GroupRunPinScreen(
          placeQuery: 'Byrd Park',
          knownPlace: () async => null,
          geocoder: (_) async => answer,
        ),
      ));
      await tester.pump(const Duration(seconds: 1));
      expect(find.text(note), findsOneWidget);
    });
  }

  worstCaseTestWidgets('The meeting point map, its stack in the seat',
      (tester, locale) async {
    await tester.pumpWidget(worstCaseApp(
      locale: locale,
      home: GroupRunPinScreen(
        initial: const LatLng(37.53, -77.45),
        knownPlace: () async => null,
        geocoder: (_) async => const PlaceLookup.noMatch(),
      ),
    ));
    await tester.pump(const Duration(seconds: 1));
    expectMapPageSeat(tester);
  });
}
