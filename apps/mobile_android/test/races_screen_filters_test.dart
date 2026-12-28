import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';

import '../lib/geocoding.dart';
import '../lib/l10n/gen/app_localizations.dart';
import '../lib/race_service.dart';
import '../lib/screens/races_screen.dart';

class _FakeRaceService extends RaceService {
  final List<RaceListingView> results;
  int searches = 0;
  GeocodedPlace? lastNear;
  String? lastQuery;
  String? lastDistance;

  _FakeRaceService({this.results = const []});

  @override
  Future<List<RaceListingView>> searchRaceListings({
    String? query,
    String? distance,
    String? from,
    String? to,
    GeocodedPlace? near,
    int limit = 60,
    bool newestFirst = false,
  }) async {
    searches++;
    lastNear = near;
    lastQuery = query;
    lastDistance = distance;
    if (distance == '5k') return const [];
    if (query != null && query.isNotEmpty) {
      return results.where((r) => r.name.contains(query)).toList();
    }
    return results;
  }
}

RaceListingView _listing(String id, String name) => RaceListingView(
      id: id,
      provider: 'manual',
      providerRaceId: null,
      name: name,
      raceDate: '2099-05-10',
      distanceM: 10000,
      locationLabel: 'Richmond, VA',
      entryUrl: null,
      resultsUrl: null,
      isVerified: true,
      distanceMAway: null,
    );

const _richmond = GeocodedPlace(
  name: 'Richmond, Virginia',
  lng: -77.43,
  lat: 37.54,
  radiusM: 20000,
  placeType: 'place',
);

const _raleigh = GeocodedPlace(
  name: 'Raleigh, North Carolina',
  lng: -78.64,
  lat: 35.78,
  radiusM: 20000,
  placeType: 'place',
);

Widget _app(RaceService service,
        {Future<PlaceLookup> Function(String)? placeLookup,
        Future<Position> Function()? locate}) =>
    MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: RacesScreen(
        service: service,
        placeLookup: placeLookup,
        locate: locate ?? () async => throw StateError('no fix'),
      ),
    );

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

/// A fixed pump past the sheet's entrance rather than pumpAndSettle, which
/// never settles while the loading skeleton shimmers.
Future<void> _openFilters(WidgetTester tester) async {
  await tester.tap(find.byKey(const Key('filter-bar-filters')));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
}

Future<void> _closeFilters(WidgetTester tester) async {
  await tester.tap(find.text('Done'));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
}

Future<void> _typePlace(WidgetTester tester, String place) async {
  await tester.enterText(find.byKey(const Key('races-near-place')), place);
  await tester.pump(const Duration(milliseconds: 350));
  await tester.pump();
  await tester.pump();
}

void main() {
  group('Near a place', () {
    testWidgets('a place that can\'t be found says so and narrows nothing',
        (tester) async {
      final service = _FakeRaceService(results: [_listing('r1', 'Far 10K')]);
      await tester.pumpWidget(_app(service,
          placeLookup: (_) async => const PlaceLookup.noMatch()));
      await tester.pump();
      await _openFilters(tester);
      await _typePlace(tester, 'Zzzzzz');

      expect(find.text("Couldn't find that place."), findsOneWidget);
      expect(find.text('Near Zzzzzz'), findsNothing,
          reason: 'no chip claims a filter that is not applied');
      expect(service.lastNear, isNull);
      await _closeFilters(tester);
      expect(find.text('Far 10K'), findsOneWidget);
    });

    testWidgets('a lookup that fails reads as an outage, not a missing place',
        (tester) async {
      final service = _FakeRaceService();
      await tester.pumpWidget(_app(service,
          placeLookup: (_) async => throw StateError('offline')));
      await tester.pump();
      await _openFilters(tester);
      await _typePlace(tester, 'Richmond');

      expect(find.text('Place search is unavailable right now.'),
          findsOneWidget);
      expect(find.text("Couldn't find that place."), findsNothing);
      expect(find.text('Near Richmond'), findsNothing);
      expect(service.lastNear, isNull);
    });

    testWidgets('with no key the place field says the search is unavailable',
        (tester) async {
      final service = _FakeRaceService();
      await tester.pumpWidget(_app(service));
      await tester.pump();
      await _openFilters(tester);
      await _typePlace(tester, 'Richmond');

      expect(find.text('Place search is unavailable right now.'),
          findsOneWidget);
      expect(find.text('Near Richmond'), findsNothing);
    });

    testWidgets('a found place narrows the races and only then shows its chip',
        (tester) async {
      final service = _FakeRaceService();
      await tester.pumpWidget(_app(service,
          placeLookup: (_) async => const PlaceLookup.found(_richmond)));
      await tester.pump();
      await _openFilters(tester);
      await tester.enterText(
          find.byKey(const Key('races-near-place')), 'Richmond');
      await tester.pump();
      expect(find.text('Near Richmond'), findsNothing,
          reason: 'the chip waits for the place to resolve');
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pump();
      await tester.pump();

      expect(find.text('Near Richmond'), findsOneWidget);
      expect(service.lastNear, same(_richmond));

      await tester.enterText(find.byKey(const Key('races-near-place')), '');
      await tester.pump();
      await tester.pump();
      expect(find.text('Near Richmond'), findsNothing);
      expect(service.lastNear, isNull);
    });

    testWidgets('a place found after one that was not clears the message',
        (tester) async {
      final service = _FakeRaceService();
      await tester.pumpWidget(_app(service,
          placeLookup: (q) async => q == 'Richmond'
              ? const PlaceLookup.found(_richmond)
              : const PlaceLookup.noMatch()));
      await tester.pump();
      await _openFilters(tester);
      await _typePlace(tester, 'Zzzzzz');
      expect(find.text("Couldn't find that place."), findsOneWidget);
      await _typePlace(tester, 'Richmond');
      expect(find.text("Couldn't find that place."), findsNothing);
      expect(find.text('Near Richmond'), findsOneWidget);
    });

    testWidgets('a slow answer for an earlier place does not replace the '
        'place typed after it', (tester) async {
      final service = _FakeRaceService();
      final answers = <String, Completer<PlaceLookup>>{};
      await tester.pumpWidget(_app(service,
          placeLookup: (q) =>
              (answers[q] = Completer<PlaceLookup>()).future));
      await tester.pump();
      await _openFilters(tester);
      await _typePlace(tester, 'Richmond');
      await _typePlace(tester, 'Raleigh');
      expect(answers.keys, ['Richmond', 'Raleigh']);

      answers['Raleigh']!.complete(const PlaceLookup.found(_raleigh));
      await tester.pump();
      await tester.pump();
      expect(find.text('Near Raleigh'), findsOneWidget);

      answers['Richmond']!.complete(const PlaceLookup.found(_richmond));
      await tester.pump();
      await tester.pump();
      expect(find.text('Near Raleigh'), findsOneWidget);
      expect(find.text('Near Richmond'), findsNothing);
      expect(service.lastNear, same(_raleigh));
    });
  });

  group('Near me', () {
    const nearMe = Key('races-near-me');
    ChoiceChip chip(WidgetTester tester, Key key) =>
        tester.widget<ChoiceChip>(find.byKey(key));

    void narrow(WidgetTester tester) {
      tester.view
        ..physicalSize = const Size(320, 640)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
    }

    Future<void> tapNearMe(WidgetTester tester) async {
      await tester.tap(find.byKey(nearMe));
      await tester.pump();
      await tester.pump();
    }

    testWidgets('narrows the races to the position, with the server\'s radius, '
        'and its chip turns it off', (tester) async {
      narrow(tester);
      final service = _FakeRaceService();
      await tester.pumpWidget(_app(service, locate: () async => _here));
      await tester.pump();
      await _openFilters(tester);
      expect(chip(tester, const Key('races-near-anywhere')).selected, isTrue);
      expect(service.lastNear, isNull);

      await tapNearMe(tester);
      expect(tester.takeException(), isNull);
      expect(service.lastNear?.lat, 37.5);
      expect(service.lastNear?.lng, -77.4);
      expect(service.lastNear?.radiusM, isNull);
      expect(chip(tester, nearMe).selected, isTrue);
      expect(chip(tester, const Key('races-near-anywhere')).selected, isFalse);

      await _closeFilters(tester);
      expect(find.widgetWithText(InputChip, 'Near me'), findsOneWidget);
      await tester.tap(find.byTooltip('Remove filter: Near me'));
      await tester.pump();
      await tester.pump();
      expect(service.lastNear, isNull);
      expect(find.widgetWithText(InputChip, 'Near me'), findsNothing);
    });

    for (final (name, error, reason) in <(String, Object, String)>[
      (
        'a refusal',
        const PermissionDeniedException('denied'),
        'Location is off for this app',
      ),
      ('no fix in time', TimeoutException('fix'), 'No position yet'),
    ]) {
      testWidgets('$name says why and narrows nothing',
          (tester) async {
        narrow(tester);
        final service = _FakeRaceService();
        await tester
            .pumpWidget(_app(service, locate: () async => throw error));
        await tester.pump();
        await _openFilters(tester);
        await tapNearMe(tester);

        expect(tester.takeException(), isNull);
        expect(find.textContaining(reason), findsOneWidget);
        expect(
            find.byKey(Key(error is PermissionDeniedException
                ? 'locate-open-settings'
                : 'locate-try-again')),
            findsOneWidget);
        expect(service.lastNear, isNull);
        expect(chip(tester, nearMe).selected, isFalse);
        expect(chip(tester, nearMe).onSelected, isNotNull,
            reason: 'it can be tried again');
      });
    }

    testWidgets('a refusal keeps the place already found', (tester) async {
      final service = _FakeRaceService();
      await tester.pumpWidget(_app(service,
          placeLookup: (_) async => const PlaceLookup.found(_richmond),
          locate: () async => throw const PermissionDeniedException('denied')));
      await tester.pump();
      await _openFilters(tester);
      await _typePlace(tester, 'Richmond');
      await tapNearMe(tester);
      expect(service.lastNear, same(_richmond));
      expect(find.text('Near Richmond'), findsOneWidget);
    });

    testWidgets('one position at a time, and one that answers after a place '
        'was typed changes nothing', (tester) async {
      final service = _FakeRaceService();
      var asked = 0;
      final fix = Completer<Position>();
      await tester.pumpWidget(_app(service,
          placeLookup: (_) async => const PlaceLookup.found(_richmond),
          locate: () {
            asked++;
            return fix.future;
          }));
      await tester.pump();
      await _openFilters(tester);
      await tapNearMe(tester);
      expect(chip(tester, nearMe).onSelected, isNull);
      await tapNearMe(tester);
      expect(asked, 1);

      await _typePlace(tester, 'Richmond');
      fix.complete(_here);
      await tester.pump();
      await tester.pump();
      expect(service.lastNear, same(_richmond));
      expect(find.text('Near Richmond'), findsOneWidget);
      expect(chip(tester, nearMe).onSelected, isNotNull);
    });
  });

  group('an empty race list', () {
    testWidgets('filters that leave nothing offer Clear filters, which '
        'brings the races back', (tester) async {
      final service = _FakeRaceService(results: [_listing('r1', 'Spring 10K')]);
      await tester.pumpWidget(_app(service));
      await tester.pump();
      expect(find.text('Spring 10K'), findsOneWidget);

      await _openFilters(tester);
      await tester.tap(find.widgetWithText(ChoiceChip, '5K'));
      await tester.pump();
      await tester.pump();
      await _closeFilters(tester);

      expect(find.text('Spring 10K'), findsNothing);
      final clear = find.descendant(
          of: find.byKey(const Key('races-empty')),
          matching: find.text('Clear filters'));
      expect(clear, findsOneWidget);
      expect(find.text('Clear search'), findsNothing);

      await tester.tap(clear);
      await tester.pump();
      await tester.pump();
      expect(service.lastDistance, isNull);
      expect(find.text('Spring 10K'), findsOneWidget);
      expect(find.byKey(const Key('races-empty')), findsNothing);
    });

    testWidgets('Clear filters also drops a found place and the search',
        (tester) async {
      final service = _FakeRaceService(results: [_listing('r1', 'Spring 10K')]);
      await tester.pumpWidget(_app(service,
          placeLookup: (_) async => const PlaceLookup.found(_richmond)));
      await tester.pump();
      await tester.enterText(find.byType(EditableText).first, 'Autumn');
      await tester.pump(const Duration(milliseconds: 250));
      await tester.pump();
      await _openFilters(tester);
      await _typePlace(tester, 'Richmond');
      await _closeFilters(tester);
      expect(service.lastNear, same(_richmond));

      await tester.tap(find.descendant(
          of: find.byKey(const Key('races-empty')),
          matching: find.text('Clear filters')));
      await tester.pump();
      await tester.pump();
      expect(service.lastNear, isNull);
      expect(service.lastQuery, '');
      expect(find.text('Near Richmond'), findsNothing);
      expect(find.text('Spring 10K'), findsOneWidget);
    });

    testWidgets('with nothing on, an empty calendar offers nothing to clear',
        (tester) async {
      await tester.pumpWidget(_app(_FakeRaceService()));
      await tester.pump();
      expect(find.byKey(const Key('races-empty')), findsOneWidget);
      expect(find.text('Clear filters'), findsNothing);
      expect(find.text('Clear search'), findsNothing);
    });

    testWidgets('Clear search waits for the search the list answers',
        (tester) async {
      final service = _FakeRaceService();
      await tester.pumpWidget(_app(service));
      await tester.pump();
      final before = service.searches;

      await tester.enterText(find.byType(EditableText).first, 'Autumn');
      // A rebuild while the text is still being typed, as a parent causes.
      await tester.pumpWidget(_app(service));
      expect(service.searches, before,
          reason: 'the search has not run for the typed text yet');
      expect(
          find.descendant(
              of: find.byKey(const Key('races-empty')),
              matching: find.text('Clear search')),
          findsNothing,
          reason: 'the empty list on screen is not this search\'s answer');

      await tester.pump(const Duration(milliseconds: 250));
      await tester.pump();
      expect(service.lastQuery, 'Autumn');
      expect(
          find.descendant(
              of: find.byKey(const Key('races-empty')),
              matching: find.text('Clear search')),
          findsOneWidget);
    });
  });
}
