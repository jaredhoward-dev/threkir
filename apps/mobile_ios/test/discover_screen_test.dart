// Widget tests for DiscoverScreen — the Social hub's cross-club activity
// Discover tab. Mirrors apps/web/src/lib/components/SocialDiscover.svelte +
// the search_public_events RPC. The api is faked (override searchPublicEvents)
// so the result-rendering + filter-wiring paths run without a live stack.

import 'dart:async';

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:ui_kit/ui_kit.dart' show FilterBar;

import '../lib/geocoding.dart' show GeocodedPlace, PlaceLookup;
import '../lib/l10n/gen/app_localizations.dart';
import '../lib/quiet_location.dart' show LocationPermanentlyDeniedException;
import '../lib/screens/discover_screen.dart';
import '../lib/social_service.dart';

class _FakeApi extends ApiClient {
  _FakeApi(this._rows);
  final List<PublicEventResult> _rows;
  Map<String, Object?> lastArgs = const {};

  @override
  Future<List<PublicEventResult>> searchPublicEvents({
    String? query,
    String? category,
    String? cadence,
    String? byday,
    String? paid,
    String? time,
    ({double lat, double lng})? center,
    double? radiusM,
    int limit = 60,
  }) async {
    lastArgs = {
      'query': query,
      'category': category,
      'cadence': cadence,
      'byday': byday,
      'paid': paid,
      'time': time,
      'center': center,
      'radiusM': radiusM,
    };
    return _rows;
  }
}

class _ThrowingApi extends ApiClient {
  // Throws until `failing` is flipped false, so a test can simulate recovery.
  bool failing = true;

  @override
  Future<List<PublicEventResult>> searchPublicEvents({
    String? query,
    String? category,
    String? cadence,
    String? byday,
    String? paid,
    String? time,
    ({double lat, double lng})? center,
    double? radiusM,
    int limit = 60,
  }) async {
    if (failing) throw Exception('simulated failure');
    return const [];
  }
}

PublicEventResult _ev({
  String id = 'ev1',
  String title = 'Sunday Long Run',
  String category = 'class',
  String? discipline = 'Reformer Pilates',
  String? freq = 'weekly',
  List<String>? byday = const ['MO'],
  int? priceCents = 1800,
  String? currency = 'usd',
  double? distanceM,
  Object? parkCourse,
}) =>
    PublicEventResult(
      id: id,
      clubId: 'club1',
      clubName: 'Norfolk Botanical Runners',
      clubSlug: 'norfolk-botanical-runners',
      title: title,
      category: category,
      discipline: discipline,
      startsAt: DateTime.utc(2026, 6, 15, 22, 0),
      timezone: 'America/New_York',
      durationMin: 50,
      recurrenceFreq: freq,
      recurrenceByday: byday,
      capacity: 6,
      priceCents: priceCents,
      currency: currency,
      distanceM: distanceM,
      parkCourse: parkCourse,
    );

Widget _wrap(Widget child) => MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(body: child),
    );

Future<void> _settle(WidgetTester tester) async {
  // The fake resolves immediately, but the loading state shows a
  // CircularProgressIndicator (an indefinite animation) so pumpAndSettle
  // would hang — pump twice to drain the microtask + one frame instead.
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 20));
}

/// Opens the Filters sheet, where cadence, weekday, time and price live.
Future<void> _openFilters(WidgetTester tester) async {
  await tester.tap(find.byKey(const Key('filter-bar-filters')));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
}

void main() {
  testWidgets('a result card shows its own title, when it is, its club and price',
      (tester) async {
    final api = _FakeApi([_ev()]);
    await tester.pumpWidget(_wrap(
      DiscoverScreen(api: api, social: SocialService()),
    ));
    await _settle(tester);

    // The title is the one the event's page opens with; the discipline sits
    // in the line under it. 22:00 UTC is 6:00 PM on the event's own clock.
    expect(find.text('Sunday Long Run'), findsOneWidget);
    expect(find.textContaining(RegExp(r'^Weekly · Mon · 6:00\sPM · Class · Reformer Pilates$')),
        findsOneWidget);
    expect(find.text('Norfolk Botanical Runners'), findsOneWidget);
    // Priced event → a currency-formatted chip on the card. ($18.00).
    // (The price *filter* row also has a "Free" chip, so we can't assert
    // the absence of "Free" globally — the formatted amount is the proof.)
    expect(find.textContaining('18.00'), findsOneWidget);
  });

  testWidgets('a run on a park course names the course (issue #1627)',
      (tester) async {
    final api = _FakeApi([
      _ev(category: 'run', discipline: null, parkCourse: const {
        'id': 'pc1',
        'slug': 'lake-loop',
        'status': 'open',
        'season_reopens_on': null,
        'global_segments': {'name': 'Lake Loop 5 km', 'distance_m': 5000},
        'parks': {
          'name': 'Pocahontas State Park',
          'slug': 'pocahontas',
          'region_code': 'US-VA',
        },
      }),
    ]);
    await tester.pumpWidget(_wrap(
      DiscoverScreen(api: api, social: SocialService()),
    ));
    await _settle(tester);
    expect(find.textContaining(' · Runs Lake Loop 5 km'), findsOneWidget);
  });

  testWidgets('a one-off event card names its date', (tester) async {
    await tester.pumpWidget(_wrap(
      DiscoverScreen(
          api: _FakeApi([_ev(freq: null, byday: null, discipline: null)]),
          social: SocialService()),
    ));
    await _settle(tester);
    expect(find.textContaining(RegExp(r'^Mon, Jun 15\W+6:00\sPM · Class$')),
        findsOneWidget);
  });

  testWidgets('long title + club name truncate with an ellipsis (no overflow)',
      (tester) async {
    final api = _FakeApi([
      _ev(
        title:
            'Extremely Long Reformer Pilates Mobility And Core Conditioning Class Name',
      ),
    ]);
    await tester.pumpWidget(_wrap(
      DiscoverScreen(api: api, social: SocialService()),
    ));
    await _settle(tester);

    final title = tester.widget<Text>(find.text(
        'Extremely Long Reformer Pilates Mobility And Core Conditioning Class Name'));
    expect(title.maxLines, 1);
    expect(title.overflow, TextOverflow.ellipsis);

    final club =
        tester.widget<Text>(find.text('Norfolk Botanical Runners'));
    expect(club.maxLines, 1);
    expect(club.overflow, TextOverflow.ellipsis);
  });

  testWidgets('falls back to the title when discipline is null',
      (tester) async {
    final api = _FakeApi([
      _ev(discipline: null, title: 'Saturday Sunrise 5K', category: 'run'),
    ]);
    await tester.pumpWidget(_wrap(
      DiscoverScreen(api: api, social: SocialService()),
    ));
    await _settle(tester);
    expect(find.text('Saturday Sunrise 5K'), findsOneWidget);
  });

  testWidgets('a free event shows the Free price label', (tester) async {
    final api = _FakeApi([_ev(priceCents: null, currency: null)]);
    await tester.pumpWidget(_wrap(
      DiscoverScreen(api: api, social: SocialService()),
    ));
    await _settle(tester);
    // The card's price pill; the price filter is in the Filters sheet now.
    expect(find.text('Free'), findsOneWidget);
    // …and no currency amount is shown for a free event.
    expect(find.textContaining('18.00'), findsNothing);
  });

  testWidgets('a yen price is not divided by a hundred', (tester) async {
    final api = _FakeApi([_ev(priceCents: 1500, currency: 'jpy')]);
    await tester.pumpWidget(_wrap(
      DiscoverScreen(api: api, social: SocialService()),
    ));
    await _settle(tester);
    expect(find.textContaining('1,500'), findsOneWidget);
    expect(find.textContaining('15.00'), findsNothing);
  });

  testWidgets('the search clear button carries a tooltip once a query is typed',
      (tester) async {
    final api = _FakeApi(const []);
    await tester.pumpWidget(_wrap(
      DiscoverScreen(api: api, social: SocialService()),
    ));
    await _settle(tester);

    // No query yet → no clear button.
    expect(find.byTooltip('Clear search'), findsNothing);

    await tester.enterText(find.byType(TextField).first, 'pilates');
    await _settle(tester);

    // The clear affordance is now an icon button with an accessible tooltip.
    expect(find.byTooltip('Clear search'), findsOneWidget);
  });

  testWidgets('search field exposes a persistent accessible name',
      (tester) async {
    final handle = tester.ensureSemantics();
    await tester.pumpWidget(_wrap(
      DiscoverScreen(api: _FakeApi(const []), social: SocialService()),
    ));
    await _settle(tester);
    expect(
      find.bySemanticsLabel(RegExp('Search classes, clubs')),
      findsAtLeastNWidgets(1),
    );
    handle.dispose();
  });

  testWidgets('search hint fits on a single line at a narrow field width',
      (tester) async {
    await tester.pumpWidget(_wrap(
      DiscoverScreen(api: _FakeApi(const []), social: SocialService()),
    ));
    await _settle(tester);

    final hint = tester.widget<Text>(find.text('Search classes, clubs…'));
    expect(hint.maxLines, 1);
    expect(hint.overflow, TextOverflow.ellipsis);
  });

  testWidgets('empty results render the empty state', (tester) async {
    final api = _FakeApi(const []);
    await tester.pumpWidget(_wrap(
      DiscoverScreen(api: api, social: SocialService()),
    ));
    await _settle(tester);
    expect(
        find.text('No public activities match these filters yet.'),
        findsOneWidget);
  });

  testWidgets('selecting the Paid chip re-queries with paid=paid',
      (tester) async {
    final api = _FakeApi(const []);
    await tester.pumpWidget(_wrap(
      DiscoverScreen(api: api, social: SocialService()),
    ));
    await _settle(tester);
    expect(api.lastArgs['paid'], isNull);

    await _openFilters(tester);
    await tester.ensureVisible(find.widgetWithText(ChoiceChip, 'Paid'));
    await tester.pump();
    await tester.tap(find.widgetWithText(ChoiceChip, 'Paid'));
    await _settle(tester);
    expect(api.lastArgs['paid'], 'paid');
  });

  testWidgets('a failed search shows the error state with Retry, not empty',
      (tester) async {
    final api = _ThrowingApi();
    await tester.pumpWidget(_wrap(
      DiscoverScreen(api: api, social: SocialService()),
    ));
    await _settle(tester);

    expect(
        find.text(
            "Couldn't load activities. Check your connection and try again."),
        findsOneWidget);
    expect(find.text('Retry'), findsOneWidget);
    // The empty state must NOT show — a failure is distinct from "no matches".
    expect(find.text('No public activities match these filters yet.'),
        findsNothing);
  });

  testWidgets('Retry after recovery clears the error and shows empty',
      (tester) async {
    final api = _ThrowingApi();
    await tester.pumpWidget(_wrap(
      DiscoverScreen(api: api, social: SocialService()),
    ));
    await _settle(tester);
    expect(find.text('Retry'), findsOneWidget);

    api.failing = false;
    await tester.tap(find.text('Retry'));
    await _settle(tester);

    expect(find.text('Retry'), findsNothing);
    expect(find.text('No public activities match these filters yet.'),
        findsOneWidget);
  });

  testWidgets('selecting a category chip re-queries with that category',
      (tester) async {
    final api = _FakeApi(const []);
    await tester.pumpWidget(_wrap(
      DiscoverScreen(api: api, social: SocialService()),
    ));
    await _settle(tester);

    await tester.tap(find.text('Class'));
    await _settle(tester);
    expect(api.lastArgs['category'], 'class');
  });

  testWidgets('selecting the Free chip re-queries with paid=free',
      (tester) async {
    final api = _FakeApi(const []);
    await tester.pumpWidget(_wrap(
      DiscoverScreen(api: api, social: SocialService()),
    ));
    await _settle(tester);
    expect(api.lastArgs['paid'], isNull);

    await _openFilters(tester);
    await tester.ensureVisible(find.widgetWithText(ChoiceChip, 'Free'));
    await tester.pump();
    await tester.tap(find.widgetWithText(ChoiceChip, 'Free'));
    await _settle(tester);
    expect(api.lastArgs['paid'], 'free');
  });

  testWidgets('selecting a cadence re-queries with that cadence',
      (tester) async {
    final api = _FakeApi(const []);
    await tester.pumpWidget(_wrap(
      DiscoverScreen(api: api, social: SocialService()),
    ));
    await _settle(tester);

    await _openFilters(tester);
    await tester.tap(find.widgetWithText(ChoiceChip, 'Weekly'));
    await _settle(tester);
    expect(api.lastArgs['cadence'], 'weekly');
  });

  testWidgets('selecting a weekday re-queries with that byday code',
      (tester) async {
    final api = _FakeApi(const []);
    await tester.pumpWidget(_wrap(
      DiscoverScreen(api: api, social: SocialService()),
    ));
    await _settle(tester);

    await _openFilters(tester);
    // "Sat" is the SA byday code's label.
    await tester.tap(find.widgetWithText(ChoiceChip, 'Sat'));
    await _settle(tester);
    expect(api.lastArgs['byday'], 'SA');
  });

  testWidgets('selecting a time-of-day re-queries with that bucket',
      (tester) async {
    final api = _FakeApi(const []);
    await tester.pumpWidget(_wrap(
      DiscoverScreen(api: api, social: SocialService()),
    ));
    await _settle(tester);

    await _openFilters(tester);
    await tester.ensureVisible(find.widgetWithText(ChoiceChip, 'Morning'));
    await tester.pump();
    await tester.tap(find.widgetWithText(ChoiceChip, 'Morning'));
    await _settle(tester);
    expect(api.lastArgs['time'], 'morning');
  });

  testWidgets('typing a query debounces before forwarding it to the RPC',
      (tester) async {
    final api = _FakeApi(const []);
    await tester.pumpWidget(_wrap(
      DiscoverScreen(api: api, social: SocialService()),
    ));
    await _settle(tester);

    await tester.enterText(find.byType(TextField).first, 'pilates');
    // Before the 250 ms debounce elapses, the query hasn't been forwarded.
    await tester.pump(const Duration(milliseconds: 100));
    expect(api.lastArgs['query'], isNull);
    // After the debounce window it is.
    await tester.pump(const Duration(milliseconds: 200));
    await _settle(tester);
    expect(api.lastArgs['query'], 'pilates');
  });

  testWidgets('a filter from the sheet shows as a removable chip, and '
      'removing it re-queries without it', (tester) async {
    final api = _FakeApi(const []);
    await tester.pumpWidget(_wrap(
      DiscoverScreen(api: api, social: SocialService()),
    ));
    await _settle(tester);

    await _openFilters(tester);
    await tester.tap(find.widgetWithText(ChoiceChip, 'Weekly'));
    await _settle(tester);
    await tester.tap(find.byKey(const Key('filter-sheet-done')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    final chip = find.widgetWithText(InputChip, 'Weekly');
    expect(chip, findsOneWidget);
    // The active chips follow the category chips on the one line, which
    // scrolls sideways rather than wrapping.
    await tester.ensureVisible(chip);
    await tester.pump();
    await tester.tap(find.byTooltip('Remove filter: Weekly'));
    await _settle(tester);
    expect(api.lastArgs['cadence'], isNull);
    expect(chip, findsNothing);
  });

  testWidgets('the controls are one FilterBar: no dropdowns before the '
      'results', (tester) async {
    await tester.pumpWidget(_wrap(
      DiscoverScreen(api: _FakeApi([_ev()]), social: SocialService()),
    ));
    await _settle(tester);
    expect(find.byType(FilterBar), findsOneWidget);
    expect(find.byType(DropdownButton<String>), findsNothing);
    expect(find.text('Sunday Long Run'), findsOneWidget);
  });

  testWidgets('a filtered search with no results offers Clear filters',
      (tester) async {
    final api = _FakeApi(const []);
    await tester.pumpWidget(_wrap(
      DiscoverScreen(api: api, social: SocialService()),
    ));
    await _settle(tester);
    expect(find.text('Clear filters'), findsNothing);

    await tester.tap(find.widgetWithText(ChoiceChip, 'Class'));
    await _settle(tester);
    await tester.tap(find.text('Clear filters'));
    await _settle(tester);
    expect(api.lastArgs['category'], isNull);
  });

  group('near (decisions § 2912)', () {
    const here = (lat: 37.54, lng: -77.43);

    final fix = Position(
      latitude: here.lat,
      longitude: here.lng,
      timestamp: DateTime.utc(2026, 1, 1),
      accuracy: 5,
      altitude: 0,
      altitudeAccuracy: 0,
      heading: 0,
      headingAccuracy: 0,
      speed: 0,
      speedAccuracy: 0,
    );

    Future<void> nearMe(WidgetTester tester) async {
      final chip = find.byKey(const Key('discover-near-me'));
      await tester.ensureVisible(chip);
      await tester.pump();
      await tester.tap(chip);
      await _settle(tester);
    }

    Future<void> nearPlace(WidgetTester tester, String term) async {
      final field = find.byKey(const Key('discover-near-place'));
      await tester.ensureVisible(field);
      await tester.pump();
      await tester.enterText(field, term);
      await tester.pump(const Duration(milliseconds: 350));
      await _settle(tester);
    }

    Future<void> closeFilters(WidgetTester tester) async {
      await tester.tap(find.byKey(const Key('filter-sheet-done')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
    }

    testWidgets('Near me sends where the runner is as the centre, names it '
        'on an active chip and shows each result\'s distance', (tester) async {
      final api = _FakeApi([_ev(distanceM: 3200)]);
      await tester.pumpWidget(_wrap(DiscoverScreen(
        api: api,
        social: SocialService(),
        locate: () async => fix,
      )));
      await _settle(tester);
      expect(api.lastArgs['center'], isNull);

      await _openFilters(tester);
      await nearMe(tester);
      expect(api.lastArgs['center'], here);
      expect(api.lastArgs['radiusM'], isNull);

      await closeFilters(tester);
      expect(find.widgetWithText(InputChip, 'Near me'), findsOneWidget);
      expect(find.text('Near: Near me'), findsNothing);
      expect(find.textContaining('3.2 km away'), findsOneWidget);
    });

    testWidgets('a typed place is geocoded to the centre and its radius',
        (tester) async {
      final api = _FakeApi(const []);
      String? asked;
      await tester.pumpWidget(_wrap(DiscoverScreen(
        api: api,
        social: SocialService(),
        geocoder: (term) async {
          asked = term;
          return const PlaceLookup.found(GeocodedPlace(
            name: 'Richmond, Virginia',
            lng: -77.43,
            lat: 37.54,
            radiusM: 12000,
            placeType: 'place',
          ));
        },
      )));
      await _settle(tester);

      await _openFilters(tester);
      await nearPlace(tester, 'Richmond');
      expect(asked, 'Richmond');
      expect(api.lastArgs['center'], (lat: 37.54, lng: -77.43));
      expect(api.lastArgs['radiusM'], 12000);

      await closeFilters(tester);
      final chip = find.widgetWithText(InputChip, 'Near Richmond');
      expect(chip, findsOneWidget);
      await tester.ensureVisible(chip);
      await tester.pump();
      await tester.tap(find.byTooltip('Remove filter: Near Richmond'));
      await _settle(tester);
      expect(api.lastArgs['center'], isNull);
      expect(find.text('Near Richmond'), findsNothing);
    });

    testWidgets('a slow answer for an earlier place does not replace the '
        'place typed after it', (tester) async {
      final api = _FakeApi(const []);
      final answers = <String, Completer<PlaceLookup>>{};
      PlaceLookup at(double lat) => PlaceLookup.found(GeocodedPlace(
          name: 'x', lng: -77, lat: lat, radiusM: 1000, placeType: 'place'));
      await tester.pumpWidget(_wrap(DiscoverScreen(
        api: api,
        social: SocialService(),
        geocoder: (term) => (answers[term] = Completer<PlaceLookup>()).future,
      )));
      await _settle(tester);
      await _openFilters(tester);
      await nearPlace(tester, 'Richmond');
      await nearPlace(tester, 'Raleigh');
      expect(answers.keys, ['Richmond', 'Raleigh']);

      answers['Raleigh']!.complete(at(35));
      await _settle(tester);
      answers['Richmond']!.complete(at(37));
      await _settle(tester);
      expect(api.lastArgs['center'], (lat: 35.0, lng: -77.0));
      await closeFilters(tester);
      expect(find.text('Near Raleigh'), findsOneWidget);
    });

    testWidgets('a place nothing matches says so and sends no centre',
        (tester) async {
      final api = _FakeApi(const []);
      await tester.pumpWidget(_wrap(DiscoverScreen(
        api: api,
        social: SocialService(),
        geocoder: (_) async => const PlaceLookup.noMatch(),
      )));
      await _settle(tester);

      await _openFilters(tester);
      await nearPlace(tester, 'Nowhere');
      expect(find.text("Couldn't find that place."), findsOneWidget);
      expect(api.lastArgs['center'], isNull);
    });

    for (final (name, geocoder) in <(
      String,
      Future<PlaceLookup> Function(String)
    )>[
      ('that answers unavailable', (_) async => const PlaceLookup.unavailable()),
      ('that throws', (_) async => throw StateError('offline')),
    ]) {
      testWidgets('a lookup $name reads as an outage, not a missing place',
          (tester) async {
        final api = _FakeApi(const []);
        await tester.pumpWidget(_wrap(DiscoverScreen(
          api: api,
          social: SocialService(),
          geocoder: geocoder,
        )));
        await _settle(tester);

        await _openFilters(tester);
        await nearPlace(tester, 'Richmond');
        expect(find.text('Place search is unavailable right now.'),
            findsOneWidget);
        expect(find.text("Couldn't find that place."), findsNothing);
        expect(api.lastArgs['center'], isNull);
      });
    }

    testWidgets('location is asked for by the tap on Near me and by nothing '
        'before it', (tester) async {
      var asked = 0;
      await tester.pumpWidget(_wrap(DiscoverScreen(
        api: _FakeApi(const []),
        social: SocialService(),
        locate: () async {
          asked++;
          return fix;
        },
      )));
      await _settle(tester);
      await _openFilters(tester);
      expect(asked, 0);
      await nearMe(tester);
      expect(asked, 1);
    });

    testWidgets('Near opens the sheet, as on Races & courses', (tester) async {
      await tester.pumpWidget(_wrap(DiscoverScreen(
          api: _FakeApi(const []), social: SocialService())));
      await _settle(tester);
      await _openFilters(tester);
      expect(
          tester.getTopLeft(find.byKey(const Key('discover-near-me'))).dy,
          lessThan(tester
              .getTopLeft(find.widgetWithText(ChoiceChip, 'Weekly'))
              .dy));
    });

    testWidgets('a refusal opens settings, no fix tries again, and the list '
        'keeps working', (tester) async {
      final api = _FakeApi([_ev()]);
      Object? error = const LocationPermanentlyDeniedException();
      await tester.pumpWidget(_wrap(DiscoverScreen(
        api: api,
        social: SocialService(),
        locate: () async => error == null ? fix : throw error,
      )));
      await _settle(tester);
      await _openFilters(tester);
      await nearMe(tester);
      expect(find.text('Location is off for this app. Turn it on in Settings.'),
          findsOneWidget);
      expect(find.byKey(const Key('locate-open-settings')), findsOneWidget);
      expect(api.lastArgs['center'], isNull);

      error = TimeoutException('fix');
      await nearMe(tester);
      expect(find.byKey(const Key('locate-open-settings')), findsNothing);
      error = null;
      await tester.tap(find.byKey(const Key('locate-try-again')));
      await _settle(tester);
      expect(find.byKey(const Key('discover-near-problem')), findsNothing);
      expect(api.lastArgs['center'], here);
    });

    testWidgets('a position that answers after Anywhere or a typed place '
        'changes nothing', (tester) async {
      final api = _FakeApi(const []);
      var pending = Completer<Position>();
      await tester.pumpWidget(_wrap(DiscoverScreen(
        api: api,
        social: SocialService(),
        locate: () => pending.future,
        geocoder: (_) async => const PlaceLookup.found(GeocodedPlace(
          name: 'Richmond, Virginia',
          lng: -77.0,
          lat: 38.0,
          radiusM: 12000,
          placeType: 'place',
        )),
      )));
      await _settle(tester);
      await _openFilters(tester);
      await nearMe(tester);
      await tester.tap(find.byKey(const Key('discover-near-anywhere')));
      await _settle(tester);
      pending.complete(fix);
      await _settle(tester);
      expect(api.lastArgs['center'], isNull);

      pending = Completer<Position>();
      await nearMe(tester);
      await nearPlace(tester, 'Richmond');
      pending.complete(fix);
      await _settle(tester);
      expect(api.lastArgs['center'], (lat: 38.0, lng: -77.0));
    });
  });
}
