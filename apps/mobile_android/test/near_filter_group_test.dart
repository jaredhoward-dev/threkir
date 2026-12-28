import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';

import '../lib/geocoding.dart';
import '../lib/l10n/gen/app_localizations.dart';
import '../lib/l10n/gen/app_localizations_en.dart';
import '../lib/widgets/near_filter_group.dart';

/// The Near filter the Events tab and Races & courses share (decisions
/// § 3493): what each choice does to one still on its way.
GeocodedPlace _placeAt(double lat) => GeocodedPlace(
    name: 'x', lng: -77, lat: lat, radiusM: 1000, placeType: 'place');

final _here = Position(
  latitude: 37.5,
  longitude: -77.4,
  timestamp: DateTime(2026, 12, 27),
  accuracy: 10,
  altitude: 0,
  altitudeAccuracy: 0,
  heading: 0,
  headingAccuracy: 0,
  speed: 0,
  speedAccuracy: 0,
);

void main() {
  final l10n = AppLocalizationsEn();
  final looked = <String>[];
  late Future<PlaceLookup> Function(String) lookup;
  late Future<Position> Function() locate;
  late int changes;
  late NearFilter filter;

  setUp(() {
    looked.clear();
    changes = 0;
    lookup = (_) async => PlaceLookup.found(_placeAt(37));
    locate = () async => _here;
    filter = NearFilter(
      locate: () => locate(),
      lookup: (term) {
        looked.add(term);
        return lookup(term);
      },
      onChanged: () => changes++,
    );
  });

  Future<void> mount(WidgetTester tester) async {
    addTearDown(filter.dispose);
    await tester.pumpWidget(MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(body: NearFilterGroup(keyPrefix: 't', filter: filter)),
    ));
  }

  final field = find.byKey(const Key('t-near-place'));

  testWidgets('looks up once, when typing pauses', (tester) async {
    await mount(tester);
    for (final typed in ['Ri', 'Rich', 'Richmond']) {
      await tester.enterText(field, typed);
      await tester.pump(const Duration(milliseconds: 200));
    }
    expect(looked, isEmpty);
    await tester.pump(NearFilter.lookupPause);
    expect(looked, ['Richmond']);
    expect(filter.chipLabel(l10n), 'Near Richmond');
    expect(changes, 1);
  });

  testWidgets('the search key looks up at once, and not twice',
      (tester) async {
    await mount(tester);
    await tester.enterText(field, 'Richmond');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pump();
    expect(looked, ['Richmond']);
    await tester.pump(NearFilter.lookupPause);
    expect(looked, ['Richmond']);
  });

  testWidgets('the search key tries again after a lookup that failed',
      (tester) async {
    lookup = (_) async => throw StateError('offline');
    await mount(tester);
    await tester.enterText(field, 'Richmond');
    await tester.pump(NearFilter.lookupPause);
    await tester.pump();
    expect(find.text('Place search is unavailable right now.'), findsOneWidget);
    expect(filter.place, isNull);

    lookup = (_) async => PlaceLookup.found(_placeAt(37));
    await tester.showKeyboard(field);
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pump();
    await tester.pump();
    expect(looked, ['Richmond', 'Richmond']);
    expect(find.text('Place search is unavailable right now.'), findsNothing);
    expect(filter.place?.lat, 37);
  });

  testWidgets('a lookup that answers after Near me or Anywhere changes nothing',
      (tester) async {
    var answer = Completer<PlaceLookup>();
    lookup = (_) => answer.future;
    await mount(tester);
    await tester.enterText(field, 'Richmond');
    await tester.pump(NearFilter.lookupPause);
    await tester.tap(find.byKey(const Key('t-near-me')));
    await tester.pump();
    await tester.pump();
    expect(filter.isNearMe, isTrue);
    expect(filter.chipLabel(l10n), 'Near me');
    answer.complete(PlaceLookup.found(_placeAt(1)));
    await tester.pump();
    expect(filter.isNearMe, isTrue);
    expect(filter.place?.lat, 37.5);

    answer = Completer<PlaceLookup>();
    await tester.enterText(field, 'Raleigh');
    await tester.pump(NearFilter.lookupPause);
    await tester.tap(find.byKey(const Key('t-near-anywhere')));
    await tester.pump();
    answer.complete(PlaceLookup.found(_placeAt(2)));
    await tester.pump();
    expect(filter.place, isNull);
  });

  testWidgets('a refusal does not lose the place being looked up',
      (tester) async {
    locate = () async => throw const PermissionDeniedException('no');
    await mount(tester);
    await tester.enterText(field, 'Richmond');
    await tester.tap(find.byKey(const Key('t-near-me')));
    await tester.pump();
    expect(find.byKey(const Key('t-near-problem')), findsOneWidget);
    await tester.pump(NearFilter.lookupPause);
    await tester.pump();
    expect(filter.chipLabel(l10n), 'Near Richmond');
  });

  testWidgets('typing drops a position on its way and frees Near me',
      (tester) async {
    final fix = Completer<Position>();
    locate = () => fix.future;
    await mount(tester);
    await tester.tap(find.byKey(const Key('t-near-me')));
    await tester.pump();
    expect(filter.locating, isTrue);
    await tester.enterText(field, 'Richmond');
    expect(filter.locating, isFalse);
    fix.complete(_here);
    await tester.pump(NearFilter.lookupPause);
    await tester.pump();
    expect(filter.chipLabel(l10n), 'Near Richmond');
  });

  test('an answer after the screen is gone changes nothing', () async {
    final fix = Completer<Position>();
    locate = () => fix.future;
    final asked = filter.nearMe();
    filter.dispose();
    fix.complete(_here);
    await asked;
    expect(changes, 0);
  });
}
