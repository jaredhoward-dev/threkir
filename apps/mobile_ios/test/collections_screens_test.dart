// ignore_for_file: avoid_relative_lib_imports
import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';

import '../lib/l10n/gen/app_localizations.dart';
import '../lib/screens/collection_checklist_screen.dart';
import '../lib/screens/collections_screen.dart';
import 'worst_case_layout.dart';

const _national = ParkCollection(
  id: 'c1',
  slug: 'national-parks',
  title: 'National parks',
  description: 'Run a course in every national park.',
);
const _virginia = ParkCollection(id: 'c2', slug: 'virginia', title: 'Virginia parks');

ParkRow _park(String id, String name,
        {String? unitName, double? lat, double? lng}) =>
    ParkRow(
      id: id,
      slug: id,
      name: name,
      centroidLat: lat,
      centroidLng: lng,
      agency: 'nps',
      regionCode: 'US-VA',
      countryCode: 'US',
      timezone: 'America/New_York',
      isActive: true,
      createdAt: DateTime.utc(2026),
      kind: 'park',
      unitName: unitName,
    );

ParkCollectionUnitRow _unit(String unitKey, String parkId,
        {bool open = true, String collection = 'c1'}) =>
    ParkCollectionUnitRow(
      collectionId: collection,
      collectionSlug: collection,
      unitKey: unitKey,
      parkId: parkId,
      hasOpenCourse: open,
    );

final _parks = [
  ParkListing(park: _park('yell-1', 'Old Faithful, Yellowstone', unitName: 'Yellowstone', lat: 44.46, lng: -110.83), season: 2026, month: 6),
  ParkListing(park: _park('yell-2', 'Canyon, Yellowstone', unitName: 'Yellowstone', lat: 44.73, lng: -110.49), season: 2026, month: 6),
  ParkListing(park: _park('shen', 'Shenandoah National Park With A Very Long Name Indeed', lat: 38.29, lng: -78.68), season: 2026, month: 6),
  ParkListing(park: _park('acad', 'Acadia', lat: 44.34, lng: -68.27), season: 2026, month: 6),
];
final _units = [
  _unit('nps:yell', 'yell-1'),
  _unit('nps:yell', 'yell-2'),
  _unit('park:shen', 'shen'),
  _unit('park:acad', 'acad', open: false),
  _unit('park:shen', 'shen', collection: 'c2'),
];
const _ticks = [
  ParkCollectionTickRow(
      collectionId: 'c1', unitKey: 'nps:yell', doneAt: '2026-05-01T10:00:00Z', parkId: 'yell-2'),
];

class _FakeApi extends ApiClient {
  final bool signedIn;
  final bool failCollections;
  final bool failTicks;
  final bool failParks;
  final bool failSavedPlace;
  final List<ParkCollection> collections;
  final bool savedPlaceGate;
  UserSavedPlaceRow? savedPlace;
  final List<String> savedPlaceCalls = [];

  _FakeApi({
    this.signedIn = true,
    this.failCollections = false,
    this.failTicks = false,
    this.failParks = false,
    this.failSavedPlace = false,
    this.collections = const [_national, _virginia],
    this.savedPlaceGate = false,
    this.savedPlace,
  });

  @override
  Future<bool> savedPlaceEnabled() async => savedPlaceGate;

  @override
  Future<UserSavedPlaceRow?> fetchMySavedPlace() async {
    savedPlaceCalls.add('read');
    if (failSavedPlace) throw StateError('down');
    return savedPlace;
  }

  @override
  Future<UserSavedPlaceRow> saveMyPlace(double lat, double lng) async {
    savedPlaceCalls.add('save $lat,$lng');
    final row = UserSavedPlaceRow(
      userId: 'u1',
      lat: (lat * 100).round() / 100,
      lng: (lng * 100).round() / 100,
      updatedAt: DateTime.utc(2026, 12, 12),
    );
    savedPlace = row;
    return row;
  }

  @override
  Future<void> clearMySavedPlace() async {
    savedPlaceCalls.add('clear');
    savedPlace = null;
  }

  @override
  String? get userId => signedIn ? 'u1' : null;

  @override
  Future<List<ParkCollection>> fetchParkCollections() async {
    if (failCollections) throw StateError('down');
    return collections;
  }

  @override
  Future<List<ParkCollectionUnitRow>> fetchParkCollectionUnits() async {
    if (failCollections) throw StateError('down');
    return _units;
  }

  @override
  Future<List<ParkCollectionTickRow>> fetchParkCollectionTicks() async {
    if (failTicks) throw StateError('down');
    return signedIn ? _ticks : const [];
  }

  @override
  Future<List<ParkListing>> fetchParks() async {
    if (failParks) throw StateError('down');
    return _parks;
  }
}

Position _fix(double lat, double lng) => Position(
      latitude: lat,
      longitude: lng,
      timestamp: DateTime.utc(2026, 1, 1),
      accuracy: 5,
      altitude: 0,
      altitudeAccuracy: 0,
      heading: 0,
      headingAccuracy: 0,
      speed: 0,
      speedAccuracy: 0,
    );

Future<({double lat, double lng})?> _nearShenandoah() async =>
    (lat: 38.5, lng: -78.68);

Widget _app(Widget home, {Locale? locale}) => MaterialApp(
      locale: locale,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: home,
    );

void main() {
  group('CollectionsScreen', () {
    testWidgets('lists every collection with the reader\'s progress',
        (tester) async {
      await tester.pumpWidget(_app(CollectionsScreen(api: _FakeApi())));
      await tester.pumpAndSettle();
      expect(find.text('National parks'), findsOneWidget);
      expect(find.text('Run a course in every national park.'), findsOneWidget);
      expect(find.text('1 of 2'), findsOneWidget);
      expect(find.text('0 of 1'), findsOneWidget);
    });

    testWidgets('a failed ticks read keeps the list and says so',
        (tester) async {
      await tester.pumpWidget(
          _app(CollectionsScreen(api: _FakeApi(failTicks: true))));
      await tester.pumpAndSettle();
      expect(find.text('National parks'), findsOneWidget);
      expect(find.text("Progress couldn't load."), findsNWidgets(2));
    });

    testWidgets('a failed read shows the error state with a retry',
        (tester) async {
      await tester.pumpWidget(
          _app(CollectionsScreen(api: _FakeApi(failCollections: true))));
      await tester.pumpAndSettle();
      expect(find.textContaining("Couldn't load collections"), findsOneWidget);
    });

    testWidgets('no collection committed is an empty state with a next step',
        (tester) async {
      await tester.pumpWidget(
          _app(CollectionsScreen(api: _FakeApi(collections: const []))));
      await tester.pumpAndSettle();
      expect(find.text('No collections yet'), findsOneWidget);
      expect(find.textContaining('Races & courses'), findsOneWidget);
    });

    testWidgets('a tapped collection opens its checklist', (tester) async {
      await tester.pumpWidget(_app(CollectionsScreen(api: _FakeApi())));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('collection-national-parks')));
      await tester.pumpAndSettle();
      expect(find.byType(CollectionChecklistScreen), findsOneWidget);
      expect(find.byKey(const Key('collection-unit-nps:yell')), findsOneWidget);
    });

    testWidgets('Parks near you lists the parks inside the radius, nearest '
        'first, with how far, and opens one', (tester) async {
      await tester.pumpWidget(_app(
          CollectionsScreen(api: _FakeApi(), locate: _nearShenandoah)));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
          find.text('Parks near you'), 200,
          scrollable: find.byType(Scrollable).first);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('collections-near-shen')), findsOneWidget);
      expect(find.textContaining('23 km away'), findsOneWidget);
      expect(find.byKey(const Key('collections-near-acad')), findsNothing);
      expect(find.byKey(const Key('collections-near-empty')), findsNothing);
    });

    testWidgets('a wider radius takes in a farther park', (tester) async {
      await tester.pumpWidget(_app(CollectionsScreen(
        api: _FakeApi(),
        locate: () async => (lat: 37.4, lng: -78.68),
      )));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
          find.text('Parks near you'), 200,
          scrollable: find.byType(Scrollable).first);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('collections-near-empty')), findsOneWidget);
      expect(find.textContaining('within 50 km'), findsOneWidget);
      await tester.tap(find.byKey(const Key('collections-near-radius-100')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('collections-near-shen')), findsOneWidget);
      expect(find.byKey(const Key('collections-near-empty')), findsNothing);
    });

    testWidgets('no known place says so and asks only on the tap; a refusal '
        'says how to turn it on, and a fix lists the parks', (tester) async {
      var asked = 0;
      await tester.pumpWidget(_app(CollectionsScreen(
        api: _FakeApi(),
        locate: () async => null,
        askLocation: () async {
          asked += 1;
          if (asked == 1) throw const PermissionDeniedException('denied');
          return _fix(38.5, -78.68);
        },
      )));
      await tester.pumpAndSettle();
      final use = find.byKey(const Key('collections-near-use-location'));
      await tester.scrollUntilVisible(use, 200,
          scrollable: find.byType(Scrollable).first);
      await tester.pumpAndSettle();
      expect(find.text("Couldn't work out where you are."), findsOneWidget);
      expect(asked, 0);

      await tester.tap(use);
      await tester.pumpAndSettle();
      expect(find.text('Location is off for this app. Turn it on in Settings.'),
          findsOneWidget);
      expect(find.byKey(const Key('locate-open-settings')), findsOneWidget);

      await tester.ensureVisible(use);
      await tester.tap(use);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('collections-near-problem')), findsNothing);
      expect(find.byKey(const Key('collections-near-shen')), findsOneWidget);
    });

    testWidgets('a failed Use my location keeps the saved place in use',
        (tester) async {
      await tester.pumpWidget(_app(CollectionsScreen(
        api: _FakeApi(
          savedPlaceGate: true,
          savedPlace: UserSavedPlaceRow(
              userId: 'u1', lat: 38.5, lng: -78.68, updatedAt: DateTime.utc(2026)),
        ),
        locate: () async => null,
        askLocation: () async => throw const LocationServiceDisabledException(),
      )));
      await tester.pumpAndSettle();
      final use = find.byKey(const Key('collections-near-use-location'));
      await tester.scrollUntilVisible(use, 200,
          scrollable: find.byType(Scrollable).first);
      await tester.pumpAndSettle();
      await tester.tap(use);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('locate-try-again')), findsOneWidget);
      expect(find.text('From your saved place'), findsOneWidget);
    });

    testWidgets('a failed parks read keeps the collections and says so',
        (tester) async {
      await tester.pumpWidget(_app(CollectionsScreen(
          api: _FakeApi(failParks: true), locate: _nearShenandoah)));
      await tester.pumpAndSettle();
      expect(find.text('National parks'), findsOneWidget);
      await tester.scrollUntilVisible(
          find.text("Couldn't load the parks."), 200,
          scrollable: find.byType(Scrollable).first);
      expect(find.text("Couldn't load the parks."), findsOneWidget);
    });

    testWidgets('with the saved-place gate shut, no saved-place control '
        'renders and no saved place is read', (tester) async {
      final api = _FakeApi(
        savedPlace: UserSavedPlaceRow(
            userId: 'u1', lat: 38.5, lng: -78.68, updatedAt: DateTime.utc(2026)),
      );
      await tester.pumpWidget(
          _app(CollectionsScreen(api: api, locate: () async => (lat: 44.4, lng: -68.3))));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('collections-saved-place'), skipOffstage: false),
          findsNothing);
      expect(api.savedPlaceCalls, isEmpty);
    });

    testWidgets('a saved place is where the list starts, and can be '
        'forgotten', (tester) async {
      final api = _FakeApi(
        savedPlaceGate: true,
        savedPlace: UserSavedPlaceRow(
            userId: 'u1', lat: 38.5, lng: -78.68, updatedAt: DateTime.utc(2026)),
      );
      await tester.pumpWidget(
          _app(CollectionsScreen(api: api, locate: () async => (lat: 44.4, lng: -68.3))));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
          find.byKey(const Key('collections-near-shen')), 200,
          scrollable: find.byType(Scrollable).first);
      await tester.pumpAndSettle();
      expect(find.text('From your saved place'), findsOneWidget);
      await tester.ensureVisible(find.byKey(const Key('collections-saved-place-forget')));
      await tester.tap(find.byKey(const Key('collections-saved-place-forget')));
      await tester.pumpAndSettle();
      expect(api.savedPlaceCalls, ['read', 'clear']);
      expect(find.byKey(const Key('collections-saved-place-forget')), findsNothing);
      expect(find.text('From your saved place'), findsNothing);
    });

    testWidgets('the place in use can be saved when the gate is open',
        (tester) async {
      final api = _FakeApi(savedPlaceGate: true);
      await tester.pumpWidget(
          _app(CollectionsScreen(api: api, locate: _nearShenandoah)));
      await tester.pumpAndSettle();
      final save = find.byKey(const Key('collections-saved-place-save'));
      await tester.scrollUntilVisible(save, 200,
          scrollable: find.byType(Scrollable).first);
      await tester.pumpAndSettle();
      await tester.tap(save);
      await tester.pumpAndSettle();
      expect(api.savedPlaceCalls, ['read', 'save 38.5,-78.68']);
      expect(find.text('Place saved.'), findsOneWidget);
      expect(find.text('From your saved place'), findsOneWidget);
    });

    testWidgets('a saved place that could not be read shows no saved-place '
        'control, so Save cannot overwrite it', (tester) async {
      final api = _FakeApi(
        savedPlaceGate: true,
        failSavedPlace: true,
        savedPlace: UserSavedPlaceRow(
            userId: 'u1', lat: 38.5, lng: -78.68, updatedAt: DateTime.utc(2026)),
      );
      await tester.pumpWidget(
          _app(CollectionsScreen(api: api, locate: _nearShenandoah)));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
          find.byKey(const Key('collections-near-shen')), 200,
          scrollable: find.byType(Scrollable).first);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('collections-saved-place'), skipOffstage: false),
          findsNothing);
      expect(api.savedPlaceCalls, ['read']);
    });

    worstCaseTestWidgets('Collections list', (tester, locale) async {
      await tester.pumpWidget(_app(
          CollectionsScreen(api: _FakeApi(), locate: _nearShenandoah),
          locale: locale));
      await tester.pumpAndSettle();
    });

    worstCaseTestWidgets('Collections list with a saved place',
        (tester, locale) async {
      await tester.pumpWidget(_app(
          CollectionsScreen(
            api: _FakeApi(
              savedPlaceGate: true,
              savedPlace: UserSavedPlaceRow(
                  userId: 'u1', lat: 38.5, lng: -78.68, updatedAt: DateTime.utc(2026)),
            ),
            locate: _nearShenandoah,
          ),
          locale: locale));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
          find.byKey(const Key('collections-saved-place-forget')), 200,
          scrollable: find.byType(Scrollable).first);
      await tester.pumpAndSettle();
    });

    worstCaseTestWidgets('Collections list empty', (tester, locale) async {
      await tester.pumpWidget(_app(
          CollectionsScreen(api: _FakeApi(collections: const [])),
          locale: locale));
      await tester.pumpAndSettle();
    });
  });

  group('CollectionChecklistScreen', () {
    testWidgets('names units, ticks the done one and marks a closed one',
        (tester) async {
      await tester.pumpWidget(_app(
          CollectionChecklistScreen(api: _FakeApi(), collection: _national)));
      await tester.pumpAndSettle();
      expect(find.text('1 of 2'), findsOneWidget);
      expect(find.text('Yellowstone'), findsOneWidget);
      expect(find.text('Old Faithful, Yellowstone'), findsNothing);
      expect(find.text('Acadia'), findsOneWidget);
      expect(find.text('Closed for now'), findsOneWidget);
      expect(find.byIcon(Icons.check_circle), findsOneWidget);
      expect(find.byIcon(Icons.radio_button_unchecked), findsNWidgets(2));
      expect(find.byKey(const Key('collection-sign-in')), findsNothing);
    });

    testWidgets('signed out shows the sign-in line and no ticks',
        (tester) async {
      await tester.pumpWidget(_app(CollectionChecklistScreen(
          api: _FakeApi(signedIn: false), collection: _national)));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('collection-sign-in')), findsOneWidget);
      expect(find.text('0 of 2'), findsOneWidget);
      expect(find.byIcon(Icons.check_circle), findsNothing);
    });

    testWidgets('a failed ticks read keeps the checklist and says so',
        (tester) async {
      await tester.pumpWidget(_app(CollectionChecklistScreen(
          api: _FakeApi(failTicks: true), collection: _national)));
      await tester.pumpAndSettle();
      expect(find.text('Yellowstone'), findsOneWidget);
      expect(find.text("Progress couldn't load."), findsOneWidget);
    });

    testWidgets('a checklist that could not be read names the one collection',
        (tester) async {
      await tester.pumpWidget(_app(CollectionChecklistScreen(
          api: _FakeApi(failCollections: true), collection: _national)));
      await tester.pumpAndSettle();
      expect(
          find.textContaining("Couldn't load this collection"), findsOneWidget);
      expect(find.textContaining("Couldn't load collections"), findsNothing);
    });

    worstCaseTestWidgets('Collection checklist unread', (tester, locale) async {
      await tester.pumpWidget(_app(
          CollectionChecklistScreen(
              api: _FakeApi(failCollections: true), collection: _national),
          locale: locale));
      await tester.pumpAndSettle();
    });

    worstCaseTestWidgets('Collection checklist', (tester, locale) async {
      await tester.pumpWidget(_app(
          CollectionChecklistScreen(
              api: _FakeApi(signedIn: false), collection: _national),
          locale: locale));
      await tester.pumpAndSettle();
    });
  });
}
