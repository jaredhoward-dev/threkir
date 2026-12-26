import 'dart:async';
import 'dart:convert';

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart';
import 'package:flutter/material.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart' show Position;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ui_kit/ui_kit.dart'
    show AppSearchField, FilterBar, SheetScaffold;

import '../lib/any_time_courses.dart' show coursesPageSize;
import '../lib/geocoding.dart';
import '../lib/l10n/gen/app_localizations.dart';
import '../lib/last_browse_fix.dart';
import '../lib/race_service.dart';
import '../lib/screens/park_courses_screen.dart';
import '../lib/map_browse.dart' show MapLayerId;
import '../lib/screens/explore_screen.dart' show ExploreScreen;
import '../lib/screens/parks_screen.dart';
import '../lib/screens/races_screen.dart';
import '../lib/training.dart' show toIsoDate;
import '../lib/widgets/run_any_time_section.dart';
import 'pump_until.dart';
import 'supabase_test_init.dart';
import 'worst_case_layout.dart';

/// Races & courses (issue #1352): the race calendar and the parks whose
/// courses can be run any day, as two sections that load and fail on their
/// own. Run any time lists parks; a course is listed on its own only when the
/// search finds it by its own name (decisions § 2550).

class _Races extends RaceService {
  final List<RaceListingView> results;
  final bool fail;

  _Races({this.results = const [], this.fail = false});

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
    if (fail) throw StateError('race search down');
    return results;
  }
}

RaceListingView _race(String id, String name) => RaceListingView(
      id: id,
      provider: 'manual',
      providerRaceId: null,
      name: name,
      raceDate: toIsoDate(DateTime.now().add(const Duration(days: 90))),
      distanceM: 10000,
      locationLabel: 'Richmond, VA',
      entryUrl: 'https://example.com/register',
      resultsUrl: null,
      isVerified: true,
      distanceMAway: null,
      organiserIsOfficial: false,
    );

final _created = DateTime.parse('2026-01-01T00:00:00Z');

ParkListing _park(String id, String name) => ParkListing(
      park: ParkRow(
        id: id,
        slug: name.toLowerCase().replaceAll(' ', '-'),
        name: name,
        kind: 'park',
        agency: 'state',
        regionCode: 'US-VA',
        countryCode: 'US',
        timezone: 'America/New_York',
        isActive: true,
        createdAt: _created,
      ),
      season: 2026,
      month: 11,
    );

/// A park list row: the course's facts and its stored preview, which starts
/// at [lat] (decisions § 2706).
ParkCourseSummary _course(
  String id,
  String parkId,
  String name, {
  double distanceM = 5000,
  int? laps,
  String surface = 'trail',
  String status = 'open',
  required double lat,
}) =>
    ParkCourseSummary(
      id: id,
      parkId: parkId,
      slug: id,
      status: status,
      laps: laps,
      courseShape: 'loop',
      segmentId: 's-$id',
      name: name,
      distanceM: distanceM,
      surface: surface,
      preview: {
        'line': [
          [lat, -77.5],
          [lat + 0.01, -77.5],
        ],
        'box': [lat, -77.5, lat + 0.01, -77.5],
      },
    );

class _ParksApi extends ApiClient {
  _ParksApi({
    this.viewer = 'viewer-1',
    this.failCourses = false,
    this.failRecords = false,
    this.extraParks = 0,
    this.closed = const {},
    this.ticked = const {},
    this.failTicks = false,
  });

  /// Parks the reader has done (`park_ticks()`). No collection holds any
  /// of them: the collection ticks are empty, so a card's check can only
  /// come from the park ticks (decisions § 2986).
  final Set<String> ticked;
  final bool failTicks;
  int tickReads = 0;

  @override
  Future<List<ParkCollectionTickRow>> fetchParkCollectionTicks() async =>
      const [];

  @override
  Future<List<ParkTickRow>> fetchParkTicks() async {
    tickReads++;
    if (failTicks) throw StateError('ticks down');
    return [
      for (final id in ticked) ParkTickRow(parkId: id, doneAt: '2026-06-01'),
    ];
  }

  final String? viewer;
  final bool failCourses;
  final bool failRecords;
  final int extraParks;

  /// Course ids listed as closed.
  final Set<String> closed;
  int recordCalls = 0;

  /// Holds the records read until completed.
  Completer<void>? recordsGate;

  @override
  String? get userId => viewer;

  @override
  Future<List<ParkListing>> fetchParks() async {
    if (failCourses) throw StateError('parks down');
    return [
      _park('p1', 'Pocahontas'),
      _park('p2', 'Swift Creek'),
      // Named to sort after the two parks the tests look for.
      for (var i = 0; i < extraParks; i++) _park('px-$i', 'Zz Extra Park $i'),
    ];
  }

  /// Every id a course screen read its course by.
  final List<String> courseByIdReads = [];

  /// The course screen's own read; none of these courses is still listed, so
  /// the screen settles on its "gone" state without reading boards.
  @override
  Future<({ParkListing park, ParkCourseListing course})?> fetchParkCourseById(
    String courseId,
  ) async {
    courseByIdReads.add(courseId);
    return null;
  }

  @override
  Future<List<ParkCourseSummary>> fetchAllParkCourses() async {
    if (failCourses) throw StateError('courses down');
    return [
      _course('far', 'p1', 'Far Loop',
          lat: 38.5, status: closed.contains('far') ? 'closed' : 'open'),
      _course('near', 'p2', 'Near Loop',
          distanceM: 10000, laps: 2, surface: 'road', lat: 37.51),
      // A course whose park the reader cannot see is not listed.
      _course('hidden', 'p-gone', 'Hidden Loop', lat: 37.5),
      for (var i = 0; i < extraParks; i++)
        _course('extra-$i', 'px-$i', 'Extra Loop $i', lat: 37.6 + i / 100),
    ];
  }

  @override
  Future<Map<String, ParkCourseRecord>> fetchParkCourseRecords() async {
    recordCalls++;
    await recordsGate?.future;
    if (failRecords) throw StateError('records down');
    return const {
      'far': ParkCourseRecord(season: 2026, timeSeconds: 1500, displayName: 'Bea'),
      'near': ParkCourseRecord(season: 2026, timeSeconds: 2700),
    };
  }
}

Widget _app(Widget home) => MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: home,
    );

bool _supabaseReady = false;

Future<void> _ensureEnvironment() async {
  if (_supabaseReady) return;
  TestWidgetsFlutterBinding.ensureInitialized();
  SharedPreferences.setMockInitialValues({});
  dotenv.loadFromString(envString: '', isOptional: true);
  dotenv.env.clear();
  await initializeTestSupabase();
  _supabaseReady = true;
}

Position _at(double lat, double lng) => Position(
      latitude: lat,
      longitude: lng,
      timestamp: DateTime.now(),
      accuracy: 10,
      altitude: 0,
      altitudeAccuracy: 0,
      heading: 0,
      headingAccuracy: 0,
      speed: 0,
      speedAccuracy: 0,
    );

void main() {
  setUpAll(_ensureEnvironment);

  void tallView(WidgetTester tester) {
    tester.view.physicalSize = const Size(800, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
  }

  Finder anyTime(Finder f) =>
      find.descendant(of: find.byKey(const Key('races-any-time')), matching: f);

  Future<void> coursesListed(WidgetTester tester) => pumpUntil(
        tester,
        () => find
            .byKey(const ValueKey('races-any-time-park-p1'))
            .evaluate()
            .isNotEmpty,
        describe: 'the parks to list',
      );

  Finder keyed(String prefix, {List<String> not = const []}) =>
      anyTime(find.byWidgetPredicate((w) {
        final key = w.key;
        if (key is! ValueKey<String>) return false;
        return key.value.startsWith(prefix) &&
            !not.any((n) => key.value.startsWith(n));
      }));
  // The park link on a course card and the distance line share the prefix.
  Finder parkCards() => keyed('races-any-time-park-', not: [
        'races-any-time-park-away-',
        'races-any-time-park-link-',
      ]);
  Finder courseCards() => keyed('races-any-time-course-');

  // The section builds only the rows near the viewport, so every park it
  // lists is read from its list's rows rather than from the built cards.
  Set<String> listedParks() {
    final list = find
        .descendant(
          of: find.byKey(const Key('races-any-time')),
          matching: find.byType(SliverList),
        )
        .evaluate()
        .single
        .widget as SliverList;
    final rows = list.delegate as SliverChildListDelegate;
    return {
      for (final row in rows.children)
        if (row.key case ValueKey<String>(:final value)
            when value.startsWith('races-any-time-park-'))
          value,
    };
  }

  Future<void> type(WidgetTester tester, String text) async {
    await tester.enterText(find.byKey(const Key('races-search')), text);
    // Past the 250 ms debounce.
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();
  }

  worstCaseTestWidgets('the race cards and park cards', (tester, locale) async {
    await tester.pumpWidget(worstCaseApp(
      locale: locale,
      home: RacesScreen(
        service: _Races(results: [_race('r1', 'Richmond 10K')]),
        api: _ParksApi(),
      ),
    ));
    // The parks are below a 320 x 640 viewport and the list builds lazily, so
    // wait for the race, then scroll to the park card before reading it; by
    // the end of the walk the card is past the cache extent and not built.
    await pumpUntil(
      tester,
      () => find.text('Richmond 10K').evaluate().isNotEmpty,
      describe: 'the race to list',
    );
    await tester.pump();
    await tester.scrollUntilVisible(
      find.text('Pocahontas'),
      200,
      scrollable: primaryScrollable(),
    );
    expect(find.text('Pocahontas'), findsOneWidget);
    await walkScrollable(tester, primaryScrollable(), 'Races & courses');
  });

  testWidgets(
      'shows Upcoming races and Run any time, which lists the parks and not '
      'their courses', (tester) async {
    tallView(tester);
    await tester.pumpWidget(_app(RacesScreen(
      service: _Races(results: [_race('r1', 'Richmond 10K')]),
      api: _ParksApi(),
    )));
    await coursesListed(tester);
    expect(
        find.descendant(
            of: find.byType(AppBar), matching: find.text('Races & courses')),
        findsOneWidget);
    expect(find.text('Upcoming races'), findsOneWidget);
    expect(find.text('Run any time'), findsOneWidget);
    expect(find.text('Richmond 10K'), findsOneWidget);
    expect(parkCards(), findsNWidgets(2));
    expect(anyTime(find.text('Swift Creek')), findsOneWidget);
    expect(anyTime(find.byType(ParkCard)), findsNWidgets(2));
    // The park, not its courses again: they are on its page.
    expect(courseCards(), findsNothing);
    expect(anyTime(find.text('Near Loop')), findsNothing);
    expect(anyTime(find.text('Far Loop')), findsNothing);
    expect(anyTime(find.textContaining('Fastest in')), findsNothing);
    // A course whose park the reader cannot see brings no park with it.
    expect(anyTime(find.text('Hidden Loop')), findsNothing);
    expect(
        tester
            .widget<Text>(find.byKey(const ValueKey('parks-park-summary-p2')))
            .data,
        startsWith('1 course'));
    // One list, so no Parks sub-heading.
    expect(anyTime(find.text('Parks')), findsNothing);
    // Upcoming races leads, as on web.
    expect(tester.getTopLeft(find.text('Upcoming races')).dy,
        lessThan(tester.getTopLeft(find.text('Run any time')).dy));
  });

  testWidgets('a failed race search leaves the parks listed', (tester) async {
    tallView(tester);
    await tester.pumpWidget(_app(RacesScreen(
      service: _Races(fail: true),
      api: _ParksApi(),
    )));
    await coursesListed(tester);
    expect(
        find.text("Couldn't load races. Check your connection and try again."),
        findsOneWidget);
    expect(find.byKey(const Key('races-any-time-error')), findsNothing);
    expect(anyTime(find.text('Pocahontas')), findsOneWidget);
  });

  testWidgets('a failed course read leaves the races listed, with a retry',
      (tester) async {
    tallView(tester);
    await tester.pumpWidget(_app(RacesScreen(
      service: _Races(results: [_race('r1', 'Richmond 10K')]),
      api: _ParksApi(failCourses: true),
    )));
    await pumpUntil(
      tester,
      () => find.byKey(const Key('races-any-time-error')).evaluate().isNotEmpty,
      describe: 'the course failure to show',
    );
    expect(find.text('Richmond 10K'), findsOneWidget);
    expect(
        anyTime(find.text("Couldn't load park courses.")), findsOneWidget);
    expect(
        anyTime(find.widgetWithText(OutlinedButton, 'Retry')), findsOneWidget);
    // No park loaded is no park to put on a map.
    expect(find.byKey(const Key('races-any-time-map')), findsNothing);
  });

  testWidgets('a screen reader is told when the courses fail to load',
      (tester) async {
    final handle = tester.ensureSemantics();
    tallView(tester);
    await tester.pumpWidget(_app(RacesScreen(
      service: _Races(results: [_race('r1', 'Richmond 10K')]),
      api: _ParksApi(failCourses: true),
    )));
    await pumpUntil(
      tester,
      () => find.byKey(const Key('races-any-time-error')).evaluate().isNotEmpty,
      describe: 'the course failure to show',
    );
    expect(
      tester.getSemantics(anyTime(find.text("Couldn't load park courses."))),
      isSemantics(
          label: "Couldn't load park courses.", isLiveRegion: true),
    );
    handle.dispose();
  });

  testWidgets(
      'a course found by name carries its record, and failed records leave it '
      'listed without one', (tester) async {
    tallView(tester);
    await tester.pumpWidget(_app(RacesScreen(
      service: _Races(),
      api: _ParksApi(),
    )));
    await coursesListed(tester);
    await type(tester, 'far loop');
    expect(anyTime(find.text('Fastest in 2026: 25:00 by Bea')), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(_app(RacesScreen(
      service: _Races(),
      api: _ParksApi(failRecords: true),
    )));
    await coursesListed(tester);
    await type(tester, 'near loop');
    await pumpUntil(
      tester,
      () => find
          .byKey(const Key('races-any-time-records-failed'))
          .evaluate()
          .isNotEmpty,
      describe: 'the records failure to show',
    );
    final handle = tester.ensureSemantics();
    await tester.pump();
    expect(
      tester.getSemantics(find
          .descendant(
            of: find.byKey(const Key('races-any-time-records-failed')),
            matching: find.byType(Text),
          )
          .first),
      isSemantics(isLiveRegion: true),
    );
    handle.dispose();
    expect(anyTime(find.text('Near Loop')), findsOneWidget);
    expect(anyTime(find.textContaining('Fastest in')), findsNothing);
  });

  testWidgets(
      'a course found by name says nothing of its record until the records '
      'answer', (tester) async {
    tallView(tester);
    final api = _ParksApi()..recordsGate = Completer<void>();
    await tester.pumpWidget(_app(RacesScreen(service: _Races(), api: api)));
    await coursesListed(tester);
    await type(tester, 'far loop');
    expect(anyTime(find.text('Far Loop')), findsOneWidget);
    // "No time yet this season" would be untrue of a course with a record.
    expect(anyTime(find.textContaining('No time yet')), findsNothing);
    expect(anyTime(find.textContaining('Fastest in')), findsNothing);

    api.recordsGate!.complete();
    await pumpUntil(
      tester,
      () => anyTime(find.text('Fastest in 2026: 25:00 by Bea'))
          .evaluate()
          .isNotEmpty,
      describe: 'the record to show once read',
    );
  });

  testWidgets('signed out, the parks list with no record read at all',
      (tester) async {
    tallView(tester);
    final api = _ParksApi(viewer: null);
    await tester.pumpWidget(_app(RacesScreen(service: _Races(), api: api)));
    await coursesListed(tester);
    expect(api.recordCalls, 0);
    await type(tester, 'far loop');
    expect(anyTime(find.text('Far Loop')), findsOneWidget);
    expect(anyTime(find.textContaining('Fastest in')), findsNothing);
    expect(find.byKey(const Key('races-any-time-records-failed')),
        findsNothing);
  });

  testWidgets(
      'the Show switch hides either section, and Courses lists every park',
      (tester) async {
    tallView(tester);
    await tester.pumpWidget(_app(RacesScreen(
      service: _Races(results: [_race('r1', 'Richmond 10K')]),
      api: _ParksApi(extraParks: 8),
    )));
    await coursesListed(tester);
    expect(find.text('Upcoming races'), findsOneWidget);
    expect(listedParks(), hasLength(kRunAnyTimeLimit));

    await tester.tap(find.widgetWithText(ChoiceChip, 'Courses'));
    await tester.pump();
    expect(find.text('Upcoming races'), findsNothing);
    expect(find.text('Richmond 10K'), findsNothing);
    // Its Filters holds the course filters (issue #1556).
    expect(find.byKey(const Key('filter-bar-filters')), findsOneWidget);
    // The section is kept, not rebuilt, so every park is listed, and the
    // whole list still has its way to the map (decisions § 2613).
    expect(listedParks(), hasLength(10));
    expect(find.byKey(const Key('races-any-time-map')), findsOneWidget);

    await tester.tap(find.widgetWithText(ChoiceChip, 'Races'));
    await tester.pump();
    expect(find.byKey(const Key('races-any-time')), findsNothing);
    expect(find.text('Upcoming races'), findsOneWidget);
    expect(find.text('Richmond 10K'), findsOneWidget);

    await tester.tap(find.widgetWithText(ChoiceChip, 'All'));
    await tester.pump();
    expect(find.text('Upcoming races'), findsOneWidget);
    await coursesListed(tester);
    expect(listedParks(), hasLength(kRunAnyTimeLimit));
  });

  testWidgets(
      'the Courses view builds only the park cards near the screen, not '
      'every park at once', (tester) async {
    // Every card carries a live tile map, and mounting all of them at once
    // ran a phone out of memory once the catalogue reached 48 parks.
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.75;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(_app(RacesScreen(
      service: _Races(),
      api: _ParksApi(extraParks: 60),
    )));
    await coursesListed(tester);
    await tester.tap(find.widgetWithText(ChoiceChip, 'Courses'));
    await tester.pump();
    final built = parkCards().evaluate().length;
    expect(built, greaterThan(0));
    expect(built, lessThan(10),
        reason: 'only the rows near the viewport are built, of 62 parks');
    // The first page of 62 (issue #1628).
    expect(listedParks(), hasLength(coursesPageSize));
  });

  testWidgets(
      'All previews eight parks and its See all opens the Courses view, which '
      'pages every park by 20 with Load more, finds a park past the first '
      'page, and keeps what it revealed across a park page', (tester) async {
    tallView(tester);
    await tester.pumpWidget(_app(RacesScreen(
      service: _Races(),
      api: _ParksApi(extraParks: 43),
    )));
    await coursesListed(tester);
    expect(listedParks(), hasLength(kRunAnyTimeLimit));
    final loadMore = find.byKey(const Key('races-any-time-load-more'));
    expect(loadMore, findsNothing);

    await tester.tap(find.byKey(const Key('races-any-time-see-all')));
    await tester.pump();
    expect(
        tester
            .widget<ChoiceChip>(find.widgetWithText(ChoiceChip, 'Courses'))
            .selected,
        isTrue);
    expect(find.byKey(const Key('races-any-time-see-all')), findsNothing);
    expect(find.byKey(const Key('races-any-time-map')), findsOneWidget);
    expect(listedParks(), hasLength(20));

    Future<void> tapLoadMore(String label) async {
      await tester.scrollUntilVisible(loadMore, 400,
          scrollable: primaryScrollable());
      expect(find.descendant(of: loadMore, matching: find.text(label)),
          findsOneWidget);
      await tester.tap(loadMore);
      await tester.pump();
    }

    await tapLoadMore('Load 20 more');
    expect(listedParks(), hasLength(40));
    await tapLoadMore('Load 5 more');
    expect(listedParks(), hasLength(45));
    expect(loadMore, findsNothing);

    // The count outlives a park page pushed over the tab.
    await tester.drag(primaryScrollable(), const Offset(0, 100000));
    await tester.pump();
    await tester.tap(find.descendant(
        of: find.byKey(const ValueKey('races-any-time-park-p1')),
        matching: find.text('Pocahontas')));
    await pumpUntil(
      tester,
      () => find.byType(ParkScreen).evaluate().isNotEmpty,
      describe: 'the park screen to open',
    );
    Navigator.of(tester.element(find.byType(ParkScreen))).pop();
    await pumpUntil(
      tester,
      () => find.byType(ParkScreen).evaluate().isEmpty,
      describe: 'the park screen to close',
    );
    expect(listedParks(), hasLength(45));

    // The search runs over every park, so one past the first page is found,
    // and a new search starts again at the first page.
    await type(tester, 'extra park 42');
    expect(listedParks(), {'races-any-time-park-px-42'});
    await type(tester, '');
    expect(listedParks(), hasLength(20));
  });

  testWidgets('a park card opens its park page, in every view', (tester) async {
    tallView(tester);
    await tester.pumpWidget(_app(RacesScreen(
      service: _Races(),
      api: _ParksApi(),
      initialShow: RacesShow.courses,
    )));
    await coursesListed(tester);
    // The stable order, without a fix: Pocahontas first.
    expect(
        tester
            .getTopLeft(find.byKey(const ValueKey('races-any-time-park-p1')))
            .dy,
        lessThan(tester
            .getTopLeft(find.byKey(const ValueKey('races-any-time-park-p2')))
            .dy));
    await tester.tap(find.descendant(
        of: find.byKey(const ValueKey('races-any-time-park-p2')),
        matching: find.text('Swift Creek')));
    await pumpUntil(
      tester,
      () => find.byType(ParkScreen).evaluate().isNotEmpty,
      describe: 'the park screen to open',
    );
    expect(
        tester.widget<ParkScreen>(find.byType(ParkScreen)).listing.park.id, 'p2');
  });

  testWidgets('a course found by name names its park as a link of its own',
      (tester) async {
    tallView(tester);
    await tester.pumpWidget(_app(RacesScreen(
      service: _Races(),
      api: _ParksApi(),
    )));
    await coursesListed(tester);
    await type(tester, 'near loop');
    final link = find.byKey(const ValueKey('races-any-time-park-link-near'));
    expect(
      tester.getSemantics(link),
      matchesSemantics(
        label: 'Swift Creek, Virginia: park page',
        isLink: true,
        hasTapAction: true,
      ),
    );
    await tester.tap(link);
    await pumpUntil(
      tester,
      () => find.byType(ParkScreen).evaluate().isNotEmpty,
      describe: 'the park screen to open',
    );
    expect(find.byType(ParkCourseScreen), findsNothing);
  });

  testWidgets(
      'a course card opens its course screen by id, never with the list '
      'row\'s copy (decisions § 2706)', (tester) async {
    tallView(tester);
    final api = _ParksApi();
    await tester.pumpWidget(_app(RacesScreen(service: _Races(), api: api)));
    await coursesListed(tester);
    await type(tester, 'near loop');
    await tester.tap(find.byKey(const ValueKey('races-any-time-course-near')));
    await pumpUntil(
      tester,
      () => find.byType(ParkCourseScreen).evaluate().isNotEmpty,
      describe: 'the course screen to open',
    );
    final screen = tester.widget<ParkCourseScreen>(find.byType(ParkCourseScreen));
    expect(screen.course, isNull);
    expect(screen.courseId, 'near');
    expect(screen.listing.park.id, 'p2');
    await pumpUntil(
      tester,
      () => api.courseByIdReads.isNotEmpty,
      describe: 'the course screen to read its course',
    );
    expect(api.courseByIdReads, ['near']);
  });

  testWidgets('a host notifier opens the tab on the view it names',
      (tester) async {
    tallView(tester);
    final show = ValueNotifier(RacesShow.all);
    addTearDown(show.dispose);
    await tester.pumpWidget(_app(RacesScreen(
      service: _Races(results: [_race('r1', 'Richmond 10K')]),
      api: _ParksApi(),
      show: show,
    )));
    await coursesListed(tester);
    show.value = RacesShow.courses;
    await tester.pump();
    expect(find.text('Upcoming races'), findsNothing);
    expect(
      tester
          .widget<ChoiceChip>(find.widgetWithText(ChoiceChip, 'Courses'))
          .selected,
      isTrue,
    );
    await tester.tap(find.widgetWithText(ChoiceChip, 'Races'));
    await tester.pump();
    expect(show.value, RacesShow.races);
  });

  testWidgets('without a client the races stand alone', (tester) async {
    await tester.pumpWidget(_app(RacesScreen(
      service: _Races(results: [_race('r1', 'Richmond 10K')]),
    )));
    await pumpUntil(
      tester,
      () => find.text('Richmond 10K').evaluate().isNotEmpty,
      describe: 'the race to list',
    );
    expect(find.byKey(const Key('races-any-time')), findsNothing);
    expect(find.widgetWithText(ChoiceChip, 'Courses'), findsNothing,
        reason: 'no client, so no courses view to switch to');
  });

  group('RunAnyTimeSection', () {
    Widget section(_ParksApi api, {Stream<Position> Function()? positions}) =>
        _app(Scaffold(
          body: CustomScrollView(
            slivers: [RunAnyTimeSection(api: api, positions: positions)],
          ),
        ));

    // Decisions § 2945, § 2986: a done park's card carries the check, from
    // one park ticks read, though no collection holds the park; none signed
    // out, none after a failed read.
    testWidgets("a done park's card carries a check, from one read",
        (tester) async {
      tallView(tester);
      final api = _ParksApi(ticked: const {'p1'});
      await tester.pumpWidget(
          section(api, positions: () => const Stream.empty()));
      await coursesListed(tester);
      await pumpUntil(
        tester,
        () => find
            .byKey(const ValueKey('park-card-done-p1'))
            .evaluate()
            .isNotEmpty,
        describe: 'the tick to land',
      );
      expect(find.byKey(const ValueKey('park-card-done-p2')), findsNothing);
      expect(api.tickReads, 1);
    });

    testWidgets('signed out no ticks read; a failed one ticks nothing',
        (tester) async {
      tallView(tester);
      final out = _ParksApi(viewer: null, ticked: const {'p1'});
      await tester.pumpWidget(
          section(out, positions: () => const Stream.empty()));
      await coursesListed(tester);
      expect(out.tickReads, 0);
      expect(find.byIcon(Icons.check_circle), findsNothing);
      final failed = _ParksApi(ticked: const {'p1'}, failTicks: true);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(
          section(failed, positions: () => const Stream.empty()));
      await coursesListed(tester);
      expect(failed.tickReads, 1);
      expect(find.byIcon(Icons.check_circle), findsNothing);
      expect(find.text('Pocahontas'), findsOneWidget);
    });

    testWidgets('without a fix, a stable order: region, then park name',
        (tester) async {
      tallView(tester);
      await tester.pumpWidget(
          section(_ParksApi(), positions: () => const Stream.empty()));
      await coursesListed(tester);
      expect(tester.getTopLeft(find.text('Pocahontas')).dy,
          lessThan(tester.getTopLeft(find.text('Swift Creek')).dy));
      expect(find.textContaining(' away'), findsNothing);
    });

    testWidgets(
        'with a fix, the park with the nearest course first, with how far it '
        'is', (tester) async {
      tallView(tester);
      final fixes = StreamController<Position>();
      addTearDown(fixes.close);
      await tester.pumpWidget(
          section(_ParksApi(), positions: () => fixes.stream));
      await coursesListed(tester);
      fixes.add(_at(37.5, -77.5));
      await pumpUntil(
        tester,
        () => find.textContaining(' away').evaluate().isNotEmpty,
        describe: 'the fix to reorder the parks',
      );
      expect(tester.getTopLeft(find.text('Swift Creek')).dy,
          lessThan(tester.getTopLeft(find.text('Pocahontas')).dy));
      expect(
          find.byKey(const ValueKey('races-any-time-park-away-p2')),
          findsOneWidget);
    });

    testWidgets(
        'no fix on opening, then one once the app comes back: the parks '
        'reorder nearest first', (tester) async {
      tallView(tester);
      var reads = 0;
      await tester.pumpWidget(section(
        _ParksApi(),
        positions: () => reads++ == 0
            ? const Stream.empty()
            : Stream.value(_at(37.5, -77.5)),
      ));
      await coursesListed(tester);
      expect(find.textContaining(' away'), findsNothing);
      tester.binding
          .handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await pumpUntil(
        tester,
        () => find.textContaining(' away').evaluate().isNotEmpty,
        describe: 'the fix read on resume to reorder the parks',
      );
      expect(reads, 2);
      expect(tester.getTopLeft(find.text('Swift Creek')).dy,
          lessThan(tester.getTopLeft(find.text('Pocahontas')).dy));
      // Resuming starts supabase_flutter's token refresh: a first tick at
      // once and a ticker. The pump runs the first, pausing stops the second,
      // so the test does not end with a timer pending.
      await tester.pump(const Duration(milliseconds: 1));
      for (final s in [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(s);
      }
    });

    testWidgets(
        'a park opens its park page; Map in the heading opens Explore on its '
        'Park courses and Races layers, narrowed by the same search',
        (tester) async {
      tallView(tester);
      await tester.pumpWidget(_app(Scaffold(
        body: CustomScrollView(
          slivers: [
            RunAnyTimeSection(
              api: _ParksApi(extraParks: 8),
              positions: () => const Stream.empty(),
              query: ' pocahontas ',
            ),
          ],
        ),
      )));
      await coursesListed(tester);
      await tester.tap(find.text('Pocahontas'));
      await pumpUntil(
        tester,
        () => find.byType(ParkScreen).evaluate().isNotEmpty,
        describe: 'the park page to open',
      );
      Navigator.of(tester.element(find.byType(ParkScreen))).pop();
      await pumpUntil(
        tester,
        () => find.byType(ParkScreen).evaluate().isEmpty,
        describe: 'the park page to close',
      );
      await tester.tap(find.byKey(const Key('races-any-time-map')));
      await pumpUntil(
        tester,
        () => find.byType(ExploreScreen).evaluate().isNotEmpty,
        describe: 'Explore to open',
      );
      final explore = tester.widget<ExploreScreen>(find.byType(ExploreScreen));
      expect(explore.initialLayers, [MapLayerId.parks, MapLayerId.races]);
      expect(explore.initialQuery, ' pocahontas ');
      expect(
        tester
            .widget<Text>(find.byKey(const ValueKey('map-browse-query')))
            .data,
        'pocahontas',
      );
      expect(find.byKey(const ValueKey('map-browse-clear')), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 5));
    });

    testWidgets(
        'Map shows whenever a park is listed, cut short or whole, in the '
        'heading row', (tester) async {
      tallView(tester);
      await tester.pumpWidget(
          section(_ParksApi(), positions: () => const Stream.empty()));
      await coursesListed(tester);
      final map = find.byKey(const Key('races-any-time-map'));
      expect(map, findsOneWidget,
          reason: 'two parks fit under the limit of eight, and still map');
      expect(find.descendant(of: map, matching: find.text('Map')),
          findsOneWidget);
      // In the heading row, not under the last card.
      expect(tester.getCenter(map).dy,
          moreOrLessEquals(tester.getCenter(find.text('Run any time')).dy,
              epsilon: 24));

      // A new section, not the old one handed a new client.
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(section(_ParksApi(extraParks: 8),
          positions: () => const Stream.empty()));
      await pumpUntil(
        tester,
        () => find.byKey(const Key('races-any-time-map')).evaluate().isNotEmpty,
        describe: 'the cut-short list to offer the map',
      );
    });

    testWidgets('Map is read aloud as the map of park courses',
        (tester) async {
      tallView(tester);
      final semantics = tester.ensureSemantics();
      await tester.pumpWidget(
          section(_ParksApi(), positions: () => const Stream.empty()));
      await coursesListed(tester);
      expect(find.bySemanticsLabel('Map of park courses'), findsOneWidget);
      semantics.dispose();
    });

    testWidgets('a course far away reads in whole, grouped kilometres',
        (tester) async {
      tallView(tester);
      final fixes = StreamController<Position>();
      addTearDown(fixes.close);
      await tester.pumpWidget(
          section(_ParksApi(), positions: () => fixes.stream));
      await coursesListed(tester);
      // About 3,900 km south of the courses: once "3901.14 km away".
      fixes.add(_at(2.5, -77.5));
      await pumpUntil(
        tester,
        () => find.textContaining(' away').evaluate().isNotEmpty,
        describe: 'the fix to measure the parks',
      );
      final lines = [
        for (final e in find.textContaining(' away').evaluate())
          (e.widget as Text).data!,
      ];
      expect(lines, isNotEmpty);
      for (final line in lines) {
        expect(line, matches(RegExp(r'\d,\d{3} km away$')), reason: line);
        expect(line, isNot(contains('.')), reason: line);
      }
    });

    group('the remembered browse fix', () {
      void remember(String raw) {
        SharedPreferences.setMockInitialValues({kLastBrowseFixKey: raw});
        addTearDown(() => SharedPreferences.setMockInitialValues({}));
      }

      void rememberAt(double lat, double lng) => remember(jsonEncode(
          {'lat': lat, 'lng': lng, 'at': '2026-12-01T08:00:00.000Z'}));

      testWidgets(
          'orders the parks nearest it, with how far, while no fix comes',
          (tester) async {
        tallView(tester);
        rememberAt(37.5, -77.5);
        final fixes = StreamController<Position>();
        addTearDown(fixes.close);
        await tester.pumpWidget(
            section(_ParksApi(), positions: () => fixes.stream));
        await coursesListed(tester);
        await pumpUntil(
          tester,
          () => find.textContaining(' away').evaluate().isNotEmpty,
          describe: 'the remembered fix to order the parks',
        );
        expect(tester.getTopLeft(find.text('Swift Creek')).dy,
            lessThan(tester.getTopLeft(find.text('Pocahontas')).dy));
        expect(find.byKey(const ValueKey('races-any-time-park-away-p2')),
            findsOneWidget);
      });

      testWidgets('a fix that then lands reorders the parks and remeasures',
          (tester) async {
        tallView(tester);
        rememberAt(37.5, -77.5);
        final fixes = StreamController<Position>();
        addTearDown(fixes.close);
        await tester.pumpWidget(
            section(_ParksApi(), positions: () => fixes.stream));
        await coursesListed(tester);
        await pumpUntil(
          tester,
          () => find.textContaining(' away').evaluate().isNotEmpty,
          describe: 'the remembered fix to order the parks',
        );
        String far() => (tester.widget(find.byKey(
                const ValueKey('races-any-time-park-away-p1'))) as Text)
            .data!;
        final farBefore = far();
        // Under Pocahontas' course start: it becomes the nearer park.
        fixes.add(_at(38.5, -77.5));
        await pumpUntil(
          tester,
          () => tester.getTopLeft(find.text('Pocahontas')).dy <
              tester.getTopLeft(find.text('Swift Creek')).dy,
          describe: 'the fix to reorder the parks',
        );
        expect(far(), isNot(farBefore));
        expect(far(), startsWith('0'));
      });

      testWidgets('a corrupt value is ignored: the stable order, no distance',
          (tester) async {
        tallView(tester);
        remember('{"lat": 91, "lng": 0, "at": "2026-12-01T08:00:00.000Z"}');
        await tester.pumpWidget(
            section(_ParksApi(), positions: () => const Stream.empty()));
        await coursesListed(tester);
        await tester.pump();
        expect(tester.getTopLeft(find.text('Pocahontas')).dy,
            lessThan(tester.getTopLeft(find.text('Swift Creek')).dy));
        expect(find.textContaining(' away'), findsNothing);
      });
    });
  });

  group('the search', () {
    testWidgets(
        'is in the FilterBar, with help beside the ⋮ at the end of the title '
        'bar and Add a race behind the ⋮, in every view',
        (tester) async {
      tallView(tester);
      await tester.pumpWidget(_app(RacesScreen(
        service: _Races(),
        api: _ParksApi(),
      )));
      await coursesListed(tester);
      for (final view in ['All', 'Courses', 'Races']) {
        await tester.tap(find.widgetWithText(ChoiceChip, view));
        await tester.pump();
        final bar = find.byKey(const Key('races-filter-bar'));
        final search = find.descendant(
            of: bar, matching: find.byType(AppSearchField));
        expect(search, findsOneWidget, reason: view);
        // Help is a page action: at the end of the title bar before the ⋮,
        // never in the filters or on a line of its own.
        final help = find.byKey(const Key('help-how-this-works'));
        final menu = find.byKey(const Key('hub-menu'));
        expect(find.descendant(of: find.byType(AppBar), matching: help),
            findsOneWidget,
            reason: view);
        expect(find.descendant(of: bar, matching: help), findsNothing,
            reason: view);
        expect(tester.getRect(help).right,
            lessThanOrEqualTo(tester.getRect(menu).left),
            reason: view);
        expect(tester.getCenter(help).dy,
            moreOrLessEquals(tester.getCenter(menu).dy, epsilon: 1),
            reason: view);
        expect(find.byKey(const Key('hub-menu')), findsOneWidget,
            reason: view);
        expect(find.widgetWithText(OutlinedButton, 'Add a race'), findsNothing,
            reason: view);
      }
      expect(find.byType(FilterBar), findsOneWidget);
    });

    testWidgets(
        'finds parks by name and place and courses by their own name after a '
        'pause, and keeps doing so in the Courses view', (tester) async {
      tallView(tester);
      await tester.pumpWidget(_app(RacesScreen(
        service: _Races(results: [_race('r1', 'Richmond 10K')]),
        api: _ParksApi(),
      )));
      await coursesListed(tester);
      expect(parkCards(), findsNWidgets(2));
      expect(courseCards(), findsNothing);

      await tester.enterText(find.byKey(const Key('races-search')), 'far');
      await tester.pump();
      expect(parkCards(), findsNWidgets(2),
          reason: 'debounced: nothing refilters on the keystroke');
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump();
      // By course name: the course on its own, under Courses, with its park.
      expect(courseCards(), findsOneWidget);
      expect(anyTime(find.text('Far Loop')), findsOneWidget);
      expect(anyTime(find.text('Pocahontas, Virginia')), findsOneWidget);
      expect(parkCards(), findsNothing);
      expect(anyTime(find.text('Courses')), findsOneWidget);

      // By park, with an accent and in capitals: the park, not its course.
      await type(tester, 'SWÏFT');
      expect(find.byKey(const ValueKey('races-any-time-park-p2')),
          findsOneWidget);
      expect(parkCards(), findsOneWidget);
      expect(courseCards(), findsNothing);

      // By place: both parks are in Virginia.
      await type(tester, 'virginia');
      expect(parkCards(), findsNWidgets(2));
      expect(courseCards(), findsNothing);

      // Words combine across course and park.
      await type(tester, 'pocahontas loop');
      expect(courseCards(), findsOneWidget);
      expect(anyTime(find.text('Far Loop')), findsOneWidget);
      expect(parkCards(), findsNothing);

      await tester.tap(find.widgetWithText(ChoiceChip, 'Courses'));
      await tester.pump();
      expect(courseCards(), findsOneWidget);
      expect(
          find.descendant(
              of: find.byKey(const Key('races-search')),
              matching: find.text('Search parks and courses…')),
          findsOneWidget);
    });

    testWidgets('no match says so, and Clear search brings every course back',
        (tester) async {
      tallView(tester);
      await tester.pumpWidget(_app(RacesScreen(
        service: _Races(),
        api: _ParksApi(),
      )));
      await coursesListed(tester);
      await type(tester, 'zzz');
      final none = find.byKey(const Key('races-any-time-no-match'));
      expect(none, findsOneWidget);
      expect(find.descendant(of: none, matching: find.text('No courses match “zzz”')),
          findsOneWidget);
      await tester.tap(find.descendant(
          of: none, matching: find.widgetWithText(FilledButton, 'Clear search')));
      await tester.pump();
      expect(none, findsNothing);
      expect(parkCards(), findsNWidgets(2));
      expect(
          tester
              .widget<TextField>(find.descendant(
                  of: find.byKey(const Key('races-search')),
                  matching: find.byType(TextField)))
              .controller!
              .text,
          isEmpty);
    });

    worstCaseTestWidgets('the no-match state in the Courses view',
        (tester, locale) async {
      await tester.pumpWidget(worstCaseApp(
        locale: locale,
        home: RacesScreen(
          service: _Races(),
          api: _ParksApi(),
          initialShow: RacesShow.courses,
        ),
      ));
      // The heading gets Map once the parks load; at 320 dp the cards
      // themselves sit below the viewport, where none is built.
      await pumpUntil(
        tester,
        () =>
            find.byKey(const Key('races-any-time-map')).evaluate().isNotEmpty,
        describe: 'the parks to load',
      );
      await tester.enterText(
          find.byKey(const Key('races-search')), 'a long search with no match');
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump();
      await tester.scrollUntilVisible(
        find.byKey(const Key('races-any-time-no-match')),
        200,
        scrollable: primaryScrollable(),
      );
      expect(find.byKey(const Key('races-any-time-no-match')), findsOneWidget);
      await walkScrollable(tester, primaryScrollable(), 'Courses, no match');
    });

    worstCaseTestWidgets('the cut-short list with Map in its heading',
        (tester, locale) async {
      await tester.pumpWidget(worstCaseApp(
        locale: locale,
        home: Scaffold(
          body: CustomScrollView(
            slivers: [
              RunAnyTimeSection(
                api: _ParksApi(extraParks: 8),
                positions: () => const Stream.empty(),
              ),
            ],
          ),
        ),
      ));
      await pumpUntil(
        tester,
        () => find.byKey(const Key('races-any-time-map')).evaluate().isNotEmpty,
        describe: 'Map to show',
      );
      expectNoOverflow(tester, 'Run any time heading');
    });
  });

  group('All park courses', () {
    // The parks as a list, which Explore's "Show all parks" opens on the
    // map's search (decisions § 2965).
    Future<Widget> index({String query = ''}) async {
      final api = _ParksApi();
      final byPark = <String, List<ParkCourseSummary>>{};
      for (final c in await api.fetchAllParkCourses()) {
        (byPark[c.parkId] ??= []).add(c);
      }
      return ParksListScreen(
        api: api,
        parks: await api.fetchParks(),
        coursesByPark: byPark,
        search: TextEditingController(text: query),
        onSearch: (_) {},
      );
    }

    Future<void> openIndex(WidgetTester tester, {String query = ''}) async {
      tallView(tester);
      await tester.pumpWidget(_app(await index(query: query)));
      await pumpUntil(
        tester,
        () => find
            .byKey(const ValueKey('parks-park-p1'))
            .evaluate()
            .isNotEmpty ||
            find.byKey(const Key('parks-no-match')).evaluate().isNotEmpty ||
            find.byKey(const ValueKey('parks-park-p2')).evaluate().isNotEmpty,
        describe: 'the parks to list',
      );
    }

    testWidgets('finds a park by a course it holds, and says when none match',
        (tester) async {
      await openIndex(tester);
      expect(find.byKey(const ValueKey('parks-park-p1')), findsOneWidget);
      expect(find.byKey(const ValueKey('parks-park-p2')), findsOneWidget);

      await tester.enterText(find.byKey(const Key('parks-list-search')), 'near loop');
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump();
      expect(find.byKey(const ValueKey('parks-park-p2')), findsOneWidget);
      expect(find.byKey(const ValueKey('parks-park-p1')), findsNothing);

      await tester.enterText(find.byKey(const Key('parks-list-search')), 'zzz');
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump();
      final none = find.byKey(const Key('parks-no-match'));
      expect(find.descendant(
              of: none, matching: find.text('No parks or courses match “zzz”')),
          findsOneWidget);
      await tester.tap(find.descendant(
          of: none, matching: find.widgetWithText(FilledButton, 'Clear search')));
      await tester.pump();
      expect(find.byKey(const ValueKey('parks-park-p1')), findsOneWidget);
      expect(find.byKey(const ValueKey('parks-park-p2')), findsOneWidget);
    });

    testWidgets('opens on the search the map carried', (tester) async {
      await openIndex(tester, query: 'pocahontas');
      expect(find.byKey(const ValueKey('parks-park-p1')), findsOneWidget);
      expect(find.byKey(const ValueKey('parks-park-p2')), findsNothing);
      expect(
        find.descendant(
          of: find.byKey(const Key('parks-list-search')),
          matching: find.text('pocahontas'),
        ),
        findsOneWidget,
      );
    });

    worstCaseTestWidgets('the index with its search', (tester, locale) async {
      await tester.pumpWidget(worstCaseApp(
        locale: locale,
        home: await index(query: 'zzz'),
      ));
      await pumpUntil(
        tester,
        () => find.byKey(const Key('parks-no-match')).evaluate().isNotEmpty,
        describe: 'the no-match state',
      );
      await walkScrollable(tester, primaryScrollable(), 'Park courses, no match');
    });
  });

  // Issue #1556: the Courses view had a search and no filters.
  group('the course filters', () {
    Future<void> openFilters(WidgetTester tester) async {
      await tester.tap(find.byKey(const Key('filter-bar-filters')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
    }

    Future<void> closeFilters(WidgetTester tester) async {
      await tester.tap(find.byKey(const Key('filter-sheet-done')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
    }

    Future<void> pick(WidgetTester tester, String key) async {
      await openFilters(tester);
      await tester.ensureVisible(find.byKey(Key(key)));
      await tester.tap(find.byKey(Key(key)));
      await tester.pump();
      await closeFilters(tester);
    }

    Future<void> showCourses(WidgetTester tester, _ParksApi api) async {
      tallView(tester);
      await tester.pumpWidget(_app(RacesScreen(service: _Races(), api: api)));
      await coursesListed(tester);
      await tester.tap(find.widgetWithText(ChoiceChip, 'Courses'));
      await tester.pump();
    }

    const both = {'races-any-time-park-p1', 'races-any-time-park-p2'};

    testWidgets(
        'a length band narrows the parks and shows as a chip that removes it',
        (tester) async {
      await showCourses(tester, _ParksApi());
      expect(listedParks(), both);

      // Far Loop is 5 km, Near Loop 10 km.
      await pick(tester, 'races-course-dist-upTo5k');
      expect(listedParks(), {'races-any-time-park-p1'});
      final chip = find.widgetWithText(InputChip, 'Up to 5K');
      expect(chip, findsOneWidget);
      expect(
          find.descendant(of: find.byType(FilterBar), matching: find.text('1')),
          findsOneWidget,
          reason: 'the Filters badge');

      tester.widget<InputChip>(chip).onDeleted!();
      await tester.pump();
      expect(listedParks(), both);
      expect(find.byType(InputChip), findsNothing);
    });

    testWidgets(
        'surface and shape narrow together, and a filter that leaves nothing '
        'says so with a way to clear them', (tester) async {
      await showCourses(tester, _ParksApi());

      await pick(tester, 'races-course-surface-road');
      expect(listedParks(), {'races-any-time-park-p2'});
      expect(find.widgetWithText(InputChip, 'Road'), findsOneWidget);

      await pick(tester, 'races-course-shape-point_to_point');
      expect(find.byKey(const Key('races-any-time-no-filter-match')),
          findsOneWidget);
      expect(find.text('No park courses match these filters.'), findsOneWidget);

      await tester.tap(find.text('Clear course filters'));
      await tester.pump();
      expect(listedParks(), both);
      expect(find.byType(InputChip), findsNothing);
    });

    testWidgets('Hide closed courses drops a park whose courses are all closed',
        (tester) async {
      await showCourses(tester, _ParksApi(closed: {'far'}));
      expect(listedParks(), both);
      await pick(tester, 'races-course-hide-closed');
      expect(listedParks(), {'races-any-time-park-p2'});
      expect(find.widgetWithText(InputChip, 'Hide closed courses'),
          findsOneWidget);
    });

    testWidgets(
        'All holds both sets of filters; Races drops the course ones and '
        'their chips', (tester) async {
      tallView(tester);
      await tester.pumpWidget(_app(RacesScreen(
        service: _Races(results: [_race('r1', 'Richmond 10K')]),
        api: _ParksApi(),
      )));
      await coursesListed(tester);

      await openFilters(tester);
      expect(find.text('Distance'), findsOneWidget);
      expect(find.text('Course length'), findsOneWidget);
      await tester.ensureVisible(
          find.byKey(const Key('races-course-surface-trail')));
      await tester.tap(find.byKey(const Key('races-course-surface-trail')));
      await tester.pump();
      await closeFilters(tester);
      expect(listedParks(), {'races-any-time-park-p1'});
      expect(find.widgetWithText(InputChip, 'Trail'), findsOneWidget);

      await tester.tap(find.widgetWithText(ChoiceChip, 'Races'));
      await tester.pump();
      expect(find.widgetWithText(InputChip, 'Trail'), findsNothing);
      await openFilters(tester);
      expect(find.text('Distance'), findsOneWidget);
      expect(find.byKey(const Key('races-course-dist-any')), findsNothing);
      await closeFilters(tester);

      // Back to Courses, the filter set in All still narrows the parks.
      await tester.tap(find.widgetWithText(ChoiceChip, 'Courses'));
      await tester.pump();
      await coursesListed(tester);
      expect(listedParks(), {'races-any-time-park-p1'});
      expect(find.widgetWithText(InputChip, 'Trail'), findsOneWidget);
    });
  });

  worstCaseTestWidgets('the Filters sheet with the race and course filters',
      (tester, locale) async {
    await tester.pumpWidget(worstCaseApp(
      locale: locale,
      home: RacesScreen(service: _Races(), api: _ParksApi()),
    ));
    await pumpUntil(
      tester,
      () => find.byKey(const Key('filter-bar-filters')).evaluate().isNotEmpty,
      describe: 'the Filters button',
    );
    await tester.tap(find.byKey(const Key('filter-bar-filters')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byKey(const Key('races-course-hide-closed')), findsOneWidget);
    await walkScrollable(
      tester,
      find
          .descendant(
            of: find.byType(SheetScaffold),
            matching: find.byType(Scrollable),
          )
          .first,
      'Races & courses Filters sheet',
    );
  });
}
