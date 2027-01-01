import 'dart:async';

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart' as cm;
import 'package:flutter/material.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ui_kit/ui_kit.dart' show AppTabBar, AppTheme, PageHeader, ReaderPlaceDot;

import '../lib/fitness_surface_requests.dart';
import '../lib/geocoding.dart' show GeocodingFetcher;
import '../lib/l10n/gen/app_localizations.dart';
import '../lib/main.dart' show pendingArmRunWithRoute;
import '../lib/map_browse.dart';
import '../lib/map_view_memory.dart' show kExploreViewKey;
import '../lib/preferences.dart';
import '../lib/quiet_location.dart' show LocationPermanentlyDeniedException;
import '../lib/routes_views.dart';
import '../lib/screens/explore_screen.dart';
import '../lib/screens/group_run_form_screen.dart' show GroupRunForm;
import '../lib/screens/parks_screen.dart' show ParksListScreen;
import '../lib/screens/race_detail_screen.dart' show RaceDetailScreen;
import '../lib/social_service.dart' show SocialService;
import '../lib/widgets/map_attribution.dart';
import 'app_font.dart';
import 'map_page_actions.dart';
import 'map_page_seat.dart';
import 'pump_until.dart';
import 'shell_harness.dart';
import 'store_write_watch.dart';
import 'supabase_test_init.dart';
import 'worst_case_layout.dart';

// The Explore map (issue #1558, decisions § 2886): one map whose layers are
// switches in Filters, a sheet that counts what is in view and becomes a
// tapped pin's card, and an empty view that offers the closest thing per
// layer instead of a bare "nothing here".

class _FlagSocial extends SocialService {
  _FlagSocial(this.flag);

  final bool flag;

  @override
  Future<bool> fetchClublessGroupRunsEnabled() async => flag;
}

cm.DiscoverableRoutePin _pin(String id, String name,
        {double lat = 20, double lng = 0}) =>
    cm.DiscoverableRoutePin(
      id: id,
      name: name,
      featured: false,
      distanceM: 12500,
      elevationM: 80,
      surface: 'trail',
      runCount: 3,
      lat: lat,
      lng: lng,
    );

cm.ParkListing _park(String id, String name,
        {double lat = 30, double lng = 10, String region = 'US-VA'}) =>
    cm.ParkListing(
      park: cm.ParkRow(
        id: id,
        slug: id,
        name: name,
        kind: 'park',
        agency: 'state',
        regionCode: region,
        countryCode: 'US',
        timezone: 'America/New_York',
        centroidLat: lat,
        centroidLng: lng,
        isActive: true,
        createdAt: DateTime.utc(2026),
      ),
      season: 2026,
      month: 6,
    );

cm.UpcomingRacePin _race(String id, String name,
        {double lat = 20, double lng = 5}) =>
    cm.UpcomingRacePin(
      id: id,
      name: name,
      raceDate: '2027-04-18',
      distanceM: 21097,
      locationLabel: 'Richmond, VA',
      lat: lat,
      lng: lng,
    );

Position _fix(double lat, double lng, {double accuracy = 50}) => Position(
      latitude: lat,
      longitude: lng,
      timestamp: DateTime.utc(2026, 1, 1),
      accuracy: accuracy,
      altitude: 0,
      altitudeAccuracy: 0,
      heading: 0,
      headingAccuracy: 0,
      speed: 0,
      speedAccuracy: 0,
    );

const _line = [
  cm.Waypoint(lat: 20, lng: 0),
  cm.Waypoint(lat: 20.01, lng: 0.01),
];

class _Api extends ApiClient {
  _Api({
    this.pins = const [],
    this.parks = const [],
    this.nearest = const [],
    this.failRoutes = false,
    this.tickedParks = const [],
    this.failTicks = false,
    this.failBookmarks = false,
    this.failCourses = false,
    this.signedIn = true,
    this.races = const [],
    this.failRaces = false,
    this.events = const [],
    this.courses = const [],
    this.segments = const [],
  });

  final List<cm.ParkCourseSummary> courses;
  final List<cm.GlobalSegmentSummary> segments;

  final List<cm.PublicEventPin> events;
  int eventReads = 0;

  @override
  Future<List<cm.PublicEventPin>> fetchPublicEventsInBbox({
    required double minLng,
    required double minLat,
    required double maxLng,
    required double maxLat,
  }) async {
    eventReads++;
    return events;
  }

  final List<cm.UpcomingRacePin> races;
  final bool failRaces;
  int raceReads = 0;
  bool? lastOfficialOnly;
  List<String>? lastNearestLayers;

  @override
  Future<List<cm.UpcomingRacePin>> fetchUpcomingRacesInBbox({
    required double minLng,
    required double minLat,
    required double maxLng,
    required double maxLat,
    int limit = 100,
    bool officialOnly = false,
  }) async {
    raceReads++;
    lastOfficialOnly = officialOnly;
    if (failRaces) throw StateError('offline');
    return races;
  }

  final List<cm.DiscoverableRoutePin> pins;
  final List<cm.ParkListing> parks;
  final List<cm.ExploreNearestHit> nearest;
  final bool failRoutes;
  final List<String> tickedParks;
  final bool failTicks;
  final bool signedIn;
  int routeReads = 0;
  int nearestReads = 0;
  int tickReads = 0;
  bool failBookmarks;
  bool failCourses;
  String? lastFilter;

  @override
  String? get userId => signedIn ? 'u1' : null;

  @override
  Future<List<cm.ParkTickRow>> fetchParkTicks() async {
    tickReads++;
    if (failTicks) throw StateError('offline');
    return [
      for (final id in tickedParks)
        cm.ParkTickRow(parkId: id, doneAt: '2026-06-01'),
    ];
  }

  @override
  Future<List<cm.Route>> fetchBookmarkedRoutes({int limit = 200}) async =>
      failBookmarks
          ? throw StateError('offline')
          : [
              for (final p in pins)
                cm.Route(
                    id: p.id,
                    name: p.name,
                    waypoints: _line,
                    distanceMetres: 5000),
            ];

  @override
  Future<List<cm.DiscoverableRoutePin>> fetchDiscoverableRoutesInBbox({
    required double minLng,
    required double minLat,
    required double maxLng,
    required double maxLat,
    int limit = 100,
    String filter = 'popular',
    List<double>? distMin,
    List<double?>? distMax,
  }) async {
    routeReads++;
    lastFilter = filter;
    if (failRoutes) throw StateError('offline');
    return pins;
  }

  @override
  Future<List<cm.ParkListing>> fetchParks() async => parks;

  @override
  Future<List<cm.ParkCourseSummary>> fetchAllParkCourses() async =>
      failCourses ? throw StateError('offline') : courses;

  @override
  Future<List<cm.GlobalSegmentSummary>> fetchGlobalSegmentSummaries() async =>
      segments;

  @override
  Future<List<cm.ExploreNearestHit>> fetchExploreNearest({
    required double lat,
    required double lng,
    List<String> layers = const ['routes', 'races'],
    String filter = 'popular',
    double? distMin,
    double? distMax,
  }) async {
    nearestReads++;
    lastNearestLayers = layers;
    return nearest;
  }

  @override
  Future<({cm.Route? route, String? ownerId})> fetchRouteById(
          String routeId) async =>
      (
        route: cm.Route(
          id: routeId,
          name: pins.firstWhere((p) => p.id == routeId).name,
          waypoints: _line,
          distanceMetres: 12500,
        ),
        ownerId: 'someone-else',
      );

  @override
  Future<List<cm.Waypoint>> clipRouteForViewer(String routeId) async => _line;
}

/// [_Api] whose account changes while a bookmark is being removed.
class _SwitchingApi extends _Api {
  _SwitchingApi({super.pins});

  final removal = Completer<void>();
  final _users = StreamController<String?>.broadcast();
  String _user = 'u1';

  void switchTo(String id) {
    _user = id;
    _users.add(id);
  }

  @override
  String? get userId => _user;

  @override
  Stream<String?> get authUserChanges => _users.stream;

  @override
  Future<void> unbookmarkRoute(String routeId) => removal.future;
}

/// [_Api] as the shell's own client: Today hydrates the gym and food caches
/// from it on mount, and these answer at once so those writes land inside the
/// test instead of after the shell's request timeouts.
class _ShellApi extends _Api {
  _ShellApi({super.pins});

  /// A consented, onboarded account, so no gate covers the shell.
  @override
  Future<cm.UserProfileRow?> fetchMyProfile() async => cm.UserProfileRow(
        profilePrivate: false,
        shadowHidden: false,
        id: 'u1',
        displayName: 'Runner',
        ageConfirmedAt: DateTime.utc(2026, 10, 6),
        termsAcceptedAt: DateTime.utc(2026, 10, 6),
        onboardedAt: DateTime.utc(2026, 10, 6),
      );

  @override
  Future<List<({Map<String, dynamic> workout, List<Map<String, dynamic>> sets})>>
      fetchGymWorkoutsWithSets({int limit = 50}) async => const [];

  @override
  Future<List<cm.Run>> getRuns({int limit = 50, DateTime? before}) async =>
      const [];

  @override
  Future<List<({String id, String trackUrl})>> getRunsWithTrack(
          {required int limit}) async =>
      const [];

  @override
  Future<List<cm.FoodLogRow>> fetchRecentFoodLog({required int limit}) async =>
      const [];
}

/// [_Api] whose two catalogue reads each wait for the test to let them go,
/// and fail when told to, so the order they land in is the test's.
class _CatalogueApi extends _Api {
  _CatalogueApi({
    super.parks,
    super.segments,
    this.failParks = false,
    this.failSegments = false,
  });

  final bool failParks;
  final bool failSegments;
  final parksGate = Completer<void>();
  final segmentsGate = Completer<void>();
  bool parksAnswered = false;
  bool segmentsAnswered = false;

  @override
  Future<List<cm.ParkListing>> fetchParks() async {
    await parksGate.future;
    parksAnswered = true;
    if (failParks) throw StateError('offline');
    return parks;
  }

  @override
  Future<List<cm.GlobalSegmentSummary>> fetchGlobalSegmentSummaries() async {
    await segmentsGate.future;
    segmentsAnswered = true;
    if (failSegments) throw StateError('offline');
    return segments;
  }
}

class _SwitchApi extends _Api {
  _SwitchApi({super.parks, super.tickedParks});

  String? _user = 'u1';
  final _changes = StreamController<String?>.broadcast(sync: true);
  final List<String?> tickedFor = [];

  @override
  String? get userId => _user;

  @override
  Stream<String?> get authUserChanges => _changes.stream;

  void become(String? id) {
    _user = id;
    _changes.add(id);
  }

  @override
  Future<List<cm.ParkTickRow>> fetchParkTicks() {
    tickedFor.add(_user);
    return super.fetchParkTicks();
  }
}

Future<void> _pump(
  WidgetTester tester,
  ApiClient api, {
  List<MapLayerId> layers = defaultLayers,
  Future<Position> Function()? locateFn,
  VoidCallback? onBuildRoute,
  String query = '',
  GeocodingFetcher? geocodingFetcher,
  Map<String, Object> stored = const {},
  Stream<Position> Function()? quietFixes,
  Size size = const Size(412, 915),
  MapFacets facets = anyFacets,
  double textScale = 1,
  SocialService? social,
  FakeViewPadding bars = FakeViewPadding.zero,
  TextDirection direction = TextDirection.ltr,
  ThemeData? theme,
}) async {
  SharedPreferences.setMockInitialValues(stored);
  final prefs = Preferences();
  await prefs.init();
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  tester.view.padding = bars;
  tester.view.viewPadding = bars;
  addTearDown(tester.view.reset);
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  await tester.pumpWidget(MaterialApp(
    theme: theme,
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    builder: (_, child) => Directionality(textDirection: direction, child: child!),
    home: ExploreScreen(
      apiClient: api,
      preferences: prefs,
      initialLayers: layers,
      initialQuery: query,
      initialFacets: facets,
      locateFn: locateFn,
      onBuildRoute: onBuildRoute,
      quietFixes: quietFixes ?? () => const Stream.empty(),
      geocodingFetcher: geocodingFetcher ?? (_) async => '[]',
      social: social,
    ),
  ));
}

Future<Preferences> _prefs(WidgetTester tester) async {
  SharedPreferences.setMockInitialValues(const {});
  final prefs = Preferences();
  await prefs.init();
  return prefs;
}

Future<void> _settle(WidgetTester tester, Finder what, String describe) =>
    pumpUntil(tester, () => what.evaluate().isNotEmpty, describe: describe);

Finder _count(int n) => find.text('$n in view');

Finder _summary(String text) => find.byWidgetPredicate((w) =>
    w is Text && w.key == const ValueKey('map-browse-summary') && w.data == text);

MapController _mapOf(WidgetTester tester) =>
    tester.widget<FlutterMap>(find.byKey(const ValueKey('explore-map'))).mapController!;

/// Lets the sheet's raise animation (a note or a card coming into view) run.
String? _barQuery(WidgetTester tester) => tester
    .widget<Text>(find.byKey(const ValueKey('map-browse-query')))
    .data;

cm.GlobalSegmentSummary _segment(String id, String name, double lng,
        {String surface = 'trail'}) =>
    cm.GlobalSegmentSummary(
      id: id,
      name: name,
      surface: surface,
      region: 'Virginia, US',
      distanceM: 900,
      preview: {
        'line': [
          [10.0, lng],
          [10.01, lng + 0.01],
        ],
      },
    );

Future<void> _unmount(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 5));
}

Future<void> _raised(WidgetTester tester) async {
  for (var i = 0; i < 3; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

/// The picked pin is on the map still showing, between the search bar and the
/// raised sheet.
void expectPinClear(WidgetTester tester, String id) {
  final pin = tester.getRect(find.byKey(ValueKey('explore-pin-$id')));
  final sheet = find.descendant(
      of: find.byKey(const ValueKey('map-first-sheet')),
      matching: find.byType(Material));
  expect(pin.bottom, lessThan(tester.getRect(sheet.first).top));
  expect(pin.top,
      greaterThan(tester.getRect(find.byKey(const ValueKey('explore-search'))).bottom));
}

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    dotenv.loadFromString(isOptional: true);
    await initializeTestSupabase();
  });

  testWidgets('pushed, the title is in the bar and the map starts under it',
      (tester) async {
    await _pump(tester, _Api());
    expect(find.byType(PageHeader), findsNothing);
    final bar = find.byType(AppBar);
    expect(find.descendant(of: bar, matching: find.text('Explore')),
        findsOneWidget);
    expect(tester.getRect(find.byType(FlutterMap)).top,
        tester.getRect(bar).bottom);
  });

  testWidgets('the control stack takes the map page seat above the resting '
      'sheet and nothing is under a 3-button navigation bar', (tester) async {
    simulateThreeButtonBar(tester);
    final api = _Api(pins: [_pin('a', 'Alpha')]);
    await tester.pumpWidget(MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: ExploreScreen(
        apiClient: api,
        preferences: await _prefs(tester),
        quietFixes: () => const Stream.empty(),
        geocodingFetcher: (_) async => '[]',
      ),
    ));
    await _settle(tester, _count(1), 'one route in view');
    await tester.pump(const Duration(milliseconds: 400));
    expect(tester.takeException(), isNull);
    expectMapPageSeat(tester);
    expectMapPageActions(tester, filled: null);
    expect(tester.widget<AppBar>(find.byType(AppBar)).actions ?? const [],
        isEmpty,
        reason: 'the bar holds the title alone');
  });

  worstCaseTestWidgets('Explore, its stack in the seat above the sheet',
      (tester, locale) async {
    final api = _Api(pins: [_pin('a', 'Alpha')]);
    await tester.pumpWidget(worstCaseApp(
      locale: locale,
      home: ExploreScreen(
        apiClient: api,
        preferences: await _prefs(tester),
        quietFixes: () => const Stream.empty(),
        geocodingFetcher: (_) async => '[]',
      ),
    ));
    await _settle(
        tester,
        find.text(l10nFor(locale).exploreInView(1)),
        'one route in view');
    await tester.pump(const Duration(milliseconds: 400));
    expectMapPageSeat(tester);
  });

  testWidgets('the bar names the layers that are on, the sheet counts what is '
      'in view across them, and the locate, search and Filters buttons are '
      'there', (tester) async {
    final api = _Api(
      pins: [_pin('a', 'Alpha'), _pin('b', 'Bravo', lng: 30)],
      parks: [_park('p1', 'Beaver Lake Park')],
    );
    await _pump(tester, api);
    await _settle(tester, _count(3), 'two routes and a park in view');
    expect(_summary('Routes · Park courses'), findsOneWidget);
    for (final key in ['explore-search', 'explore-filters', 'explore-locate']) {
      expect(find.byKey(ValueKey(key)).hitTestable(), findsOneWidget, reason: key);
    }
    expect(find.byKey(const ValueKey('explore-pin-a')), findsOneWidget);
    expect(find.byKey(const ValueKey('explore-pin-p1')), findsOneWidget);
    expect(find.byKey(const ValueKey('explore-row-a')), findsOneWidget);
    expect(api.lastFilter, 'popular');
  });

  testWidgets('Filters switches a layer off and on, and with every layer off '
      'the sheet says so instead of counting', (tester) async {
    final api = _Api(
      pins: [_pin('a', 'Alpha')],
      parks: [_park('p1', 'Beaver Lake Park')],
    );
    await _pump(tester, api);
    await _settle(tester, _count(2), 'a route and a park in view');

    await tester.tap(find.byKey(const ValueKey('explore-filters')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('map-layer-parks')));
    await tester.pumpAndSettle();
    expect(_summary('Routes'), findsOneWidget);
    expect(_count(1), findsOneWidget);
    expect(find.byKey(const ValueKey('explore-pin-p1')), findsNothing);

    await tester.tap(find.byKey(const ValueKey('map-layer-routes')));
    await tester.pumpAndSettle();
    expect(_summary('Nothing shown'), findsOneWidget);
    expect(find.byKey(const ValueKey('explore-nothing-shown')), findsOneWidget);
    expect(find.byKey(const ValueKey('explore-pin-a')), findsNothing);

    await tester.tap(find.byKey(const ValueKey('map-layer-parks')));
    await tester.pumpAndSettle();
    expect(_summary('Park courses'), findsOneWidget);
    expect(find.byKey(const ValueKey('explore-pin-p1')), findsOneWidget);
    expect(find.byKey(const ValueKey('explore-nothing-shown')), findsNothing);
  });

  testWidgets('a tapped route pin is a card with Run this route, its name '
      'the way to its page, '
      'and Close returns to the peek', (tester) async {
    final api = _Api(pins: [_pin('a', 'Alpha')]);
    await _pump(tester, api, layers: const [MapLayerId.routes]);
    await _settle(tester, _count(1), 'a route in view');

    await tester.tap(find.byKey(const ValueKey('explore-pin-a')));
    await _settle(tester, find.byKey(const ValueKey('explore-card-a')), 'the card');
    await _raised(tester);
    expect(find.byKey(const ValueKey('explore-card-run')), findsOneWidget);
    expect(find.byKey(const ValueKey('explore-card-open')), findsOneWidget);
    expect(find.byKey(const ValueKey('explore-card-save')), findsOneWidget);
    expect(_count(1), findsNothing, reason: 'the card replaces the peek');
    expectPinClear(tester, 'a');
    expectMapPageActions(tester,
        filled: find.byKey(const ValueKey('explore-card-run')));
    expect(tester.widget<AppBar>(find.byType(AppBar)).actions ?? const [],
        isEmpty,
        reason: 'the bar holds the title alone');

    await tester.tap(find.byKey(const ValueKey('explore-card-close')));
    await tester.pump();
    expect(find.byKey(const ValueKey('explore-card-a')), findsNothing);
    expect(_count(1), findsOneWidget);
    await _raised(tester);
    expect(tester.getRect(_count(1)).top, greaterThan(700),
        reason: 'the sheet goes back to its peek with the card');
  });

  testWidgets('pushed on its own, Back closes an open card, then leaves',
      (tester) async {
    final api = _Api(pins: [_pin('a', 'Alpha')]);
    await _pump(tester, api, layers: const [MapLayerId.routes]);
    await _settle(tester, _count(1), 'a route in view');
    await tester.tap(find.byKey(const ValueKey('explore-pin-a')));
    await _settle(tester, find.byKey(const ValueKey('explore-card-a')), 'the card');
    final route = ModalRoute.of(tester.element(find.byType(ExploreScreen)))!;
    expect(route.popDisposition, RoutePopDisposition.doNotPop);

    await tester.binding.handlePopRoute();
    await tester.pump();
    expect(find.byKey(const ValueKey('explore-card-a')), findsNothing);
    expect(find.byType(ExploreScreen), findsOneWidget);
    expect(route.popDisposition, isNot(RoutePopDisposition.doNotPop));
  });

  testWidgets("a route card's Run this route, on the shell's Routes tab, lands "
      'on the recorder with the route loaded', (tester) async {
    addTearDown(() => pendingArmRunWithRoute.value = null);
    final routes = captureRouteRequests();
    final starts = captureStartRequests();
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    // The pin sits north of the opening camera's centre, clear of the Routes
    // tab's labelled map buttons, which the test font draws several times
    // wider than a device does.
    await pumpShell(tester, await makeShellStores(),
        api: _ShellApi(pins: [_pin('a', 'Alpha', lat: 60)]));
    fitnessSurfaceRequests.request(FitnessTab.routes,
        routesShow: RoutesShow.routes);
    await settleShell(tester);
    await _settle(tester, _count(1), 'a route in view');

    await tester.tap(find.byKey(const ValueKey('explore-pin-a')));
    await _settle(tester, find.byKey(const ValueKey('explore-card-a')), 'the card');
    await _raised(tester);
    await tester.tap(find.byKey(const ValueKey('explore-card-run')));
    await settleShell(tester);
    expect(shellNavigator(tester).canPop(), isFalse);
    expect(shellPage(tester), shellRunPage);
    expect(routes, ['a']);
    expect(pendingArmRunWithRoute.value, isNull);
    expect(starts, isEmpty, reason: 'loaded, not started');
    // Today hydrates the gym and food stores from the api it was given; the
    // writes must land before the temp directories go.
    await pumpUntilStoreWritesSettle(tester);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });

  group('under the Training tab', () {
    const views = ValueKey('routes-view-bar');

    Future<void> openExplore(WidgetTester tester, Size size,
        FakeViewPadding bars, double textScale) async {
      await loadAppFont();
      // Two credits, as the MapTiler basemap has on a phone.
      dotenv.loadFromString(
          envString: 'TILE_URL_TEMPLATE='
              'offline-no-network://tiles/{z}/{x}/{y}.png');
      addTearDown(() => dotenv.loadFromString(isOptional: true));
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      tester.view.padding = bars;
      tester.view.viewPadding = bars;
      addTearDown(tester.view.reset);
      tester.platformDispatcher.textScaleFactorTestValue = textScale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await pumpShell(tester, await makeShellStores(),
          api: _ShellApi(pins: [_pin('a', 'Alpha')]), theme: AppTheme.light);
      fitnessSurfaceRequests.request(FitnessTab.routes,
          routesShow: RoutesShow.routes);
      await settleShell(tester);
      await _settle(tester, _count(1), 'a route in view');
      // The offline notice lies over the page while it shows.
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(seconds: 1));
      }
    }

    Future<void> close(WidgetTester tester) async {
      await pumpUntilStoreWritesSettle(tester);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 5));
    }

    Rect mapRect(WidgetTester tester) =>
        tester.getRect(find.byKey(const ValueKey('explore-map')));

    void expectStack(WidgetTester tester, Rect room) {
      for (final f in [
        find.byKey(const ValueKey('explore-locate')),
        find.byTooltip('Zoom in'),
        find.byTooltip('Zoom out'),
      ]) {
        expect(f.hitTestable(), findsOneWidget, reason: '$f');
        final r = tester.getRect(f);
        expect(r.width, greaterThanOrEqualTo(48));
        expect(r.height, greaterThanOrEqualTo(48));
        expect(room.contains(r.topLeft) && room.contains(r.bottomRight), isTrue,
            reason: '$f $r outside $room');
      }
    }

    for (final (size, bars, textScale, least) in const [
      (Size(640, 360), FakeViewPadding(top: 24, right: 48), 1.0, 220.0),
      (Size(640, 360), FakeViewPadding(top: 24, right: 48), 1.5, 200.0),
      (Size(640, 360), FakeViewPadding(top: 24, left: 48), 1.5, 200.0),
      (Size(640, 360), FakeViewPadding(top: 24, bottom: 24), 1.0, 196.0),
      (Size(640, 360), FakeViewPadding(top: 24, bottom: 24), 1.5, 188.0),
      (Size(800, 360), FakeViewPadding(top: 24, right: 48), 1.5, 200.0),
      (Size(844, 390), FakeViewPadding(left: 47, right: 47, bottom: 21), 1.5,
          300.0),
    ]) {
      testWidgets(
          '${size.width.toInt()}x${size.height.toInt()} at ${textScale}x over '
          'bars ${bars.left.toInt()}/${bars.right.toInt()}/'
          '${bars.bottom.toInt()}: the map has its height, Locate me and the '
          'zoom pair, and every tab, view and destination is in reach',
          (tester) async {
        final semantics = tester.ensureSemantics();
        await openExplore(tester, size, bars, textScale);

        final map = mapRect(tester);
        expect(map.height, greaterThanOrEqualTo(least));
        final search = tester.getRect(find.byKey(const ValueKey('explore-search')));
        expectStack(
            tester,
            Rect.fromLTRB(
                search.left, search.bottom, map.right, map.bottom));
        expect(
            tester
                .getRect(find.byType(MapAttribution))
                .overlaps(search.deflate(0.5)),
            isFalse,
            reason: 'the search bar is clear of the credit');
        final nav = find.byKey(const ValueKey('shell-nav-bar'));
        if (tester.any(nav)) {
          expectMapPageSeat(tester, shellBar: tester.getRect(nav).top);
          final button = tester.getRect(find.byType(FloatingActionButton));
          for (final credit in find
              .descendant(
                  of: find.byType(MapAttribution), matching: find.byType(Text))
              .evaluate()) {
            expect(tester.getRect(find.byWidget(credit.widget)).overlaps(button),
                isFalse,
                reason: 'the docked button covers no credit');
          }
        }

        expect(find.semantics.byLabel('Training'), findsAtLeast(1));
        final strip = find.byType(AppTabBar);
        for (final tab in const ['Runs', 'Plans', 'Races & courses', 'Routes']) {
          final f = find.descendant(of: strip, matching: find.text(tab));
          await tester.ensureVisible(f);
          await tester.pump();
          expect(f.hitTestable(), findsOneWidget, reason: tab);
        }
        for (final view in RoutesShow.values) {
          final f = find.descendant(
              of: find.byKey(views),
              matching: find.byKey(ValueKey('tab-view-${view.name}')));
          await tester.ensureVisible(f);
          await tester.pump();
          expect(f.hitTestable(), findsOneWidget, reason: view.name);
          expect(tester.getSize(f).height, greaterThanOrEqualTo(48));
        }
        for (final destination in const ['Home', 'Social', 'You']) {
          expect(find.text(destination).hitTestable(), findsOneWidget);
        }

        final mine = find.byKey(const ValueKey('tab-view-mine'));
        await tester.ensureVisible(mine);
        await tester.pump();
        await tester.tap(mine);
        await settleShell(tester);
        expect(find.byKey(const ValueKey('explore-map')).hitTestable(),
            findsNothing);
        expect(find.byKey(const Key('hub-menu')).hitTestable(), findsOneWidget,
            reason: "My routes keeps its menu, at the strip's end");
        expect(tester.getSize(find.byKey(const Key('hub-menu'))).height,
            greaterThanOrEqualTo(48));
        await tester.tap(find.byKey(const Key('hub-menu')));
        await settleShell(tester);
        expect(
            find.byKey(const ValueKey('routes-import-action')).hitTestable(),
            findsOneWidget);
        expect(tester.takeException(), isNull);
        semantics.dispose();
        await close(tester);
      });
    }

    testWidgets('upright, the title, the tabs, the views and the bar stand '
        'where they did, and a turn there and back keeps the map',
        (tester) async {
      const upright = Size(360, 780);
      const uprightBars = FakeViewPadding(top: 24, bottom: 48);
      await openExplore(tester, upright, uprightBars, 1);
      void expectUpright() {
        expect(tester.getRect(find.byType(AppTabBar)).top, 24 + 56);
        final bar = tester.getRect(find.byKey(views));
        expect(bar.top, 24 + 56 + 48);
        expect(bar.width, 360);
        expect(mapRect(tester),
            Rect.fromLTRB(0, 24 + 56 + 48, 360, 780 - 48 - 64));
      }

      expectUpright();
      final map = _mapOf(tester);
      tester.view.physicalSize = const Size(640, 360);
      tester.view.padding = const FakeViewPadding(top: 24, right: 48);
      tester.view.viewPadding = const FakeViewPadding(top: 24, right: 48);
      await settleShell(tester);
      expect(tester.getRect(find.byType(AppTabBar)).top, 24);
      expect(_mapOf(tester), same(map));
      tester.view.physicalSize = upright;
      tester.view.padding = uprightBars;
      tester.view.viewPadding = uprightBars;
      await settleShell(tester);
      expectUpright();
      expect(_mapOf(tester), same(map));
      expect(tester.takeException(), isNull);
      await close(tester);
    });
  });

  group('a phone on its side', () {
    Rect sheetRect(WidgetTester tester) => tester.getRect(find
        .descendant(
            of: find.byKey(const ValueKey('map-first-sheet')),
            matching: find.byType(Material))
        .first);

    /// The map in sight beside the sheet, under the search bar.
    Rect free(WidgetTester tester, Size size, FakeViewPadding bars,
        {bool rtl = false}) {
      final sheet = sheetRect(tester);
      final map = tester.getRect(find.byType(FlutterMap));
      final top = tester
          .getRect(find.byKey(const ValueKey('explore-search')))
          .bottom;
      return rtl
          ? Rect.fromLTRB(bars.left, top, sheet.left, map.bottom)
          : Rect.fromLTRB(
              sheet.right, top, size.width - bars.right, map.bottom);
    }

    void expectInside(Rect outer, Rect inner, String what) {
      expect(outer.contains(inner.topLeft) && outer.contains(inner.bottomRight),
          isTrue,
          reason: '$what $inner outside $outer');
    }

    for (final (size, bars) in const [
      (Size(640, 360), FakeViewPadding(top: 24, right: 48)),
      (Size(800, 360), FakeViewPadding(top: 24, left: 48)),
      (Size(800, 360), FakeViewPadding(top: 24, left: 32, right: 32, bottom: 21)),
    ]) {
      for (final textScale in const [1.0, 1.5]) {
        for (final rtl in const [false, true]) {
          testWidgets(
              '${size.width.toInt()}x${size.height.toInt()} bars '
              '${bars.left.toInt()}/${bars.right.toInt()} at ${textScale}x'
              '${rtl ? ', right to left' : ''}: the sheet stands beside the '
              'map, and a pick, its card and the controls are in sight',
              (tester) async {
            await _pump(tester, _Api(pins: [_pin('a', 'Alpha')]),
                layers: const [MapLayerId.routes],
                size: size,
                bars: bars,
                textScale: textScale,
                direction: rtl ? TextDirection.rtl : TextDirection.ltr);
            await _settle(tester, _count(1), 'a route in view');
            await _raised(tester);

            final sheet = sheetRect(tester);
            expect(sheet.width, size.width / 2);
            expect(sheet.bottom, size.height);
            expect(rtl ? sheet.right : sheet.left, rtl ? size.width : 0);
            final room = free(tester, size, bars, rtl: rtl);
            void expectControls() {
              for (final key in const ['explore-search', 'explore-filters']) {
                final r = tester.getRect(find.byKey(ValueKey(key)));
                expect(r.left, greaterThanOrEqualTo(room.left), reason: key);
                expect(r.right, lessThanOrEqualTo(room.right), reason: key);
                expect(find.byKey(ValueKey(key)).hitTestable(), findsOneWidget);
              }
              for (final f in [
                find.byKey(const ValueKey('explore-locate')),
                find.byTooltip('Zoom in'),
                find.byTooltip('Zoom out'),
              ]) {
                expect(f.hitTestable(), findsOneWidget);
                expectInside(room, tester.getRect(f), '$f');
              }
            }

            expectControls();
            if (bars.bottom > 0 && !rtl) expectMapPageSeat(tester);

            await tester.tap(find.byKey(const ValueKey('explore-pin-a')));
            await _settle(tester, find.byKey(const ValueKey('explore-card-a')),
                'the card');
            await _raised(tester);
            expect(sheetRect(tester), sheet, reason: 'a pick moves nothing');
            expectInside(
                room,
                tester.getRect(find.byKey(const ValueKey('explore-pin-a'))),
                'the picked pin');
            expectControls();
            final card =
                tester.getRect(find.byKey(const ValueKey('explore-card-a')));
            expect(card.left, greaterThanOrEqualTo(rtl ? sheet.left : bars.left));
            expect(card.right,
                lessThanOrEqualTo(rtl ? size.width - bars.right : sheet.right));
            final run = find.byKey(const ValueKey('explore-card-run'));
            await tester.ensureVisible(run);
            await tester.pump();
            expect(run.hitTestable(), findsOneWidget);
            expect(tester.getRect(run).bottom,
                lessThanOrEqualTo(size.height - bars.bottom));
            expect(tester.takeException(), isNull);
            await _unmount(tester);
          });
        }
      }
    }

    testWidgets('568x320 at 2x text: Locate me and the zoom pair fit under the '
        'search bar in every language', (tester) async {
      await loadAppFont();
      dotenv.loadFromString(
          envString: 'TILE_URL_TEMPLATE='
              'offline-no-network://tiles/{z}/{x}/{y}.png');
      addTearDown(() => dotenv.loadFromString(isOptional: true));
      addTearDown(tester.platformDispatcher.clearLocaleTestValue);
      addTearDown(tester.platformDispatcher.clearLocalesTestValue);
      const size = Size(568, 320);
      const bars = FakeViewPadding(top: 24, right: 48);
      for (final locale in AppLocalizations.supportedLocales) {
        tester.platformDispatcher.localeTestValue = locale;
        tester.platformDispatcher.localesTestValue = [locale];
        await _pump(tester, _Api(pins: [_pin('a', 'Alpha')]),
            layers: const [MapLayerId.routes],
            size: size,
            bars: bars,
            textScale: 2,
            theme: AppTheme.light);
        await _settle(tester, find.byKey(const ValueKey('explore-pin-a')),
            'a route in view');
        await _raised(tester);
        final search =
            tester.getRect(find.byKey(const ValueKey('explore-search')));
        final l10n =
            AppLocalizations.of(tester.element(find.byType(ExploreScreen)));
        for (final f in [
          find.byKey(const ValueKey('explore-locate')),
          find.byTooltip(l10n.exploreMapZoomIn),
          find.byTooltip(l10n.exploreMapZoomOut),
        ]) {
          expect(f.hitTestable(), findsOneWidget, reason: '$locale $f');
          expect(tester.getRect(f).top, greaterThanOrEqualTo(search.bottom),
              reason: '$locale');
        }
        expect(tester.takeException(), isNull, reason: '$locale');
        await _unmount(tester);
      }
    });

    testWidgets('everything found is framed in the map beside the sheet',
        (tester) async {
      const size = Size(640, 360);
      const bars = FakeViewPadding(top: 24, right: 48);
      await _pump(
          tester,
          _Api(parks: [
            _park('p1', 'Alpha Park'),
            _park('p2', 'Alpha Woods', lat: 31, lng: 12),
            _park('p3', 'Bravo Park', lng: 100),
          ]),
          layers: const [MapLayerId.parks],
          query: 'alpha',
          size: size,
          bars: bars);
      await _settle(tester, _count(2), 'both parks the search names');
      await _raised(tester);
      final room = free(tester, size, bars);
      for (final id in const ['p1', 'p2']) {
        expect(
            room.contains(
                tester.getCenter(find.byKey(ValueKey('explore-pin-$id')))),
            isTrue,
            reason: id);
      }
      await _unmount(tester);
    });

    testWidgets('turning the phone with a pin picked keeps it picked and in '
        'sight both ways, and Close returns the sheet to its peek',
        (tester) async {
      const upright = Size(360, 800);
      const turned = Size(800, 360);
      const bars = FakeViewPadding(top: 24, right: 48);
      await _pump(tester, _Api(pins: [_pin('a', 'Alpha')]),
          layers: const [MapLayerId.routes], size: upright);
      await _settle(tester, _count(1), 'a route in view');
      await tester.pump(const Duration(milliseconds: 400));
      final peek = sheetRect(tester);
      await tester.tap(find.byKey(const ValueKey('explore-pin-a')));
      await _settle(
          tester, find.byKey(const ValueKey('explore-card-a')), 'the card');
      await _raised(tester);
      expectPinClear(tester, 'a');
      final raised = sheetRect(tester);

      tester.view.physicalSize = turned;
      tester.view.padding = tester.view.viewPadding = bars;
      await _raised(tester);
      expect(find.byKey(const ValueKey('explore-card-a')), findsOneWidget);
      expectInside(
          free(tester, turned, bars),
          tester.getRect(find.byKey(const ValueKey('explore-pin-a'))),
          'the picked pin');

      tester.view.physicalSize = upright;
      tester.view.padding = tester.view.viewPadding = FakeViewPadding.zero;
      await _raised(tester);
      expect(sheetRect(tester), raised);
      expectPinClear(tester, 'a');
      await tester.tap(find.byKey(const ValueKey('explore-card-close')));
      await _raised(tester);
      await _raised(tester);
      expect(sheetRect(tester), peek);
      await _unmount(tester);
    });

    testWidgets('Locate me after a pick is not undone by turning the phone',
        (tester) async {
      await _pump(tester, _Api(pins: [_pin('a', 'Alpha')]),
          layers: const [MapLayerId.routes],
          size: const Size(360, 800),
          locateFn: () async => _fix(40, 50));
      await _settle(tester, _count(1), 'a route in view');
      await tester.tap(find.byKey(const ValueKey('explore-pin-a')));
      await _settle(
          tester, find.byKey(const ValueKey('explore-card-a')), 'the card');
      await _raised(tester);
      await tester.tap(find.byKey(const ValueKey('explore-locate')));
      await pumpUntil(tester, () => _mapOf(tester).camera.zoom == 12,
          describe: 'the map at the reader');
      await _raised(tester);
      final at = _mapOf(tester).camera.center;
      tester.view.physicalSize = const Size(800, 360);
      await _raised(tester);
      expect(_mapOf(tester).camera.center, at);
      await _unmount(tester);
    });

    testWidgets('a map the reader has moved since the pick stays where they '
        'put it', (tester) async {
      await _pump(tester, _Api(pins: [_pin('a', 'Alpha')]),
          layers: const [MapLayerId.routes], size: const Size(360, 800));
      await _settle(tester, _count(1), 'a route in view');
      await tester.tap(find.byKey(const ValueKey('explore-pin-a')));
      await _settle(
          tester, find.byKey(const ValueKey('explore-card-a')), 'the card');
      await _raised(tester);
      await tester.dragFrom(const Offset(100, 200), const Offset(60, 120));
      await _raised(tester);
      final at = _mapOf(tester).camera.center;
      tester.view.physicalSize = const Size(800, 360);
      await _raised(tester);
      expect(_mapOf(tester).camera.center, at);
      await _unmount(tester);
    });
  });

  testWidgets('a park pin is a card whose one action opens the park',
      (tester) async {
    final api = _Api(parks: [_park('p1', 'Beaver Lake Park')]);
    await _pump(tester, api, layers: const [MapLayerId.parks]);
    await _settle(tester, _count(1), 'a park in view');
    expect(_summary('Park courses'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('explore-pin-p1')));
    await tester.pump();
    expect(find.byKey(const ValueKey('explore-card-p1')), findsOneWidget);
    expect(find.text('Beaver Lake Park'), findsWidgets);
    expect(find.byKey(const ValueKey('explore-card-open-park')), findsOneWidget);
    expect(find.byKey(const ValueKey('explore-card-run')), findsNothing);

    await tester.tap(find.byKey(const ValueKey('explore-card-close')));
    await tester.pump();
    expect(find.byKey(const ValueKey('explore-card-p1')), findsNothing);
  });

  testWidgets('an empty view offers the closest route from the server and the '
      'closest park from the catalogue, and Build a route here', (tester) async {
    var built = 0;
    final api = _Api(
      parks: [_park('p1', 'Far Park', lat: -40, lng: 150)],
      nearest: const [
        cm.ExploreNearestHit(
            layer: 'routes',
            id: 'far',
            name: 'Far loop',
            lat: 10,
            lng: 100,
            distanceM: 12000),
      ],
    );
    await _pump(tester, api, onBuildRoute: () => built++);
    await _settle(tester, find.byKey(const ValueKey('explore-empty-view')),
        'the empty view');
    await tester.drag(
        find.byKey(const ValueKey('map-browse-count')), const Offset(0, -400));
    await _raised(tester);
    await _settle(tester, find.byKey(const ValueKey('explore-nearest-routes')),
        'the server nearest route');
    expect(find.text('Far loop'), findsOneWidget);
    expect(find.byKey(const ValueKey('explore-nearest-parks')), findsOneWidget);
    expect(find.text('Far Park'), findsOneWidget);
    expect(api.nearestReads, 1);

    await tester.ensureVisible(find.byKey(const ValueKey('explore-build-route')));
    await tester.tap(find.byKey(const ValueKey('explore-build-route')));
    expect(built, 1);

    await tester.ensureVisible(find.byKey(const ValueKey('explore-nearest-parks')));
    await tester.tap(find.byKey(const ValueKey('explore-nearest-parks')));
    await tester.pump();
    expect(find.byKey(const ValueKey('explore-card-p1')), findsOneWidget,
        reason: 'the closest park opens as its card');
  });

  testWidgets('a failed routes read is a note in the sheet with Retry',
      (tester) async {
    final api = _Api(failRoutes: true);
    await _pump(tester, api, layers: const [MapLayerId.routes]);
    await _settle(tester, find.byKey(const ValueKey('explore-load-failed')),
        'the failed note');
    expect(_count(0), findsNothing, reason: 'nothing was counted');
    await _raised(tester);
    final reads = api.routeReads;
    await tester.ensureVisible(find.byKey(const ValueKey('explore-retry')));
    await tester.tap(find.byKey(const ValueKey('explore-retry')));
    await tester.pump();
    expect(api.routeReads, reads + 1);
  });

  testWidgets('a refused location is a note in the sheet offering Settings, '
      'never a toast over the map', (tester) async {
    final api = _Api(pins: [_pin('a', 'Alpha')]);
    await _pump(tester, api,
        layers: const [MapLayerId.routes],
        locateFn: () async => throw const LocationPermanentlyDeniedException());
    await _settle(tester, _count(1), 'a route in view');
    await tester.tap(find.byKey(const ValueKey('explore-locate')));
    await _settle(tester, find.byKey(const ValueKey('explore-locate-note')),
        'the location note');
    await _raised(tester);
    expect(
        find.byKey(const Key('locate-open-settings')).hitTestable(),
        findsOneWidget,
        reason: 'the sheet rises to show why Locate did nothing');
    expect(find.byType(SnackBar), findsNothing);
    expect(_count(1), findsOneWidget, reason: 'the list stays under the note');
  });

  testWidgets('a refused location shows above an open card too',
      (tester) async {
    final api = _Api(pins: [_pin('a', 'Alpha')]);
    await _pump(tester, api,
        layers: const [MapLayerId.routes],
        locateFn: () async => throw const LocationPermanentlyDeniedException());
    await _settle(tester, _count(1), 'a route in view');
    await tester.tap(find.byKey(const ValueKey('explore-pin-a')));
    await _settle(tester, find.byKey(const ValueKey('explore-card-a')), 'the card');
    await _raised(tester);
    await tester.tap(find.byKey(const ValueKey('explore-locate')));
    await tester.pump();
    await _raised(tester);
    expect(find.byKey(const ValueKey('explore-locate-note')).hitTestable(),
        findsOneWidget);
    expect(find.byKey(const ValueKey('explore-card-a')), findsOneWidget);
  });

  testWidgets('the locate button goes to the reader at a nearby zoom, never '
      'zooms out from a closer view, and marks their place with the accuracy '
      'ring', (tester) async {
    var fixes = 0;
    final api = _Api(pins: [_pin('a', 'Alpha')]);
    await _pump(tester, api, layers: const [MapLayerId.routes], locateFn: () async {
      fixes++;
      return _fix(20.001, 0.001, accuracy: 40);
    });
    await _settle(tester, _count(1), 'a route in view');
    final map = _mapOf(tester);
    expect(map.camera.zoom, 2, reason: 'the map opened on the world');
    expect(find.byKey(const ValueKey('explore-reader-place')), findsNothing);

    await tester.tap(find.byKey(const ValueKey('explore-locate')));
    await pumpUntil(tester, () => fixes == 1 && map.camera.zoom == 12,
        describe: 'the nearby zoom');
    await tester.pump();
    expect(map.camera.center.latitude, closeTo(20.001, 1e-6));
    expect(map.camera.center.longitude, closeTo(0.001, 1e-6));
    expect(find.byKey(const ValueKey('explore-reader-place')), findsOneWidget);
    expect(find.byType(ReaderPlaceDot), findsOneWidget);
    final ring = tester.widget<CircleLayer>(find.byType(CircleLayer));
    expect(ring.circles.single.radius, 40);
    expect(ring.circles.single.useRadiusInMeter, isTrue);
    expect(find.byKey(const ValueKey('explore-locate-note')), findsNothing);

    map.move(const LatLng(21, 1), 15);
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('explore-locate')));
    await pumpUntil(tester, () => fixes == 2 && map.camera.center.latitude < 20.5,
        describe: 'the second fix');
    await tester.pump();
    expect(map.camera.zoom, 15, reason: 'a closer view keeps its zoom');
    expect(find.byKey(const ValueKey('explore-reader-place')), findsOneWidget,
        reason: 'the marker stays while the place is known');
  });

  testWidgets('signing out takes the map, the search and the ticks off the '
      'account; signing in keeps the map where the reader put it',
      (tester) async {
    final api = _SwitchApi(
        parks: [_park('p1', 'Alpha Park', lat: 20, lng: 0)],
        tickedParks: const ['p1']);
    await _pump(tester, api, layers: const [MapLayerId.parks]);
    await _settle(tester, _count(1), 'the park');
    final map = _mapOf(tester);
    map.move(const LatLng(37.5, -77.4), 14);
    await tester.pump(const Duration(seconds: 1));
    expect((await SharedPreferences.getInstance()).getString(kExploreViewKey),
        isNotNull);
    await (await SharedPreferences.getInstance()).remove(kExploreViewKey);

    api.become(null);
    await tester.pump(const Duration(seconds: 1));
    expect(map.camera.zoom, 2);
    expect(map.camera.center.latitude, closeTo(20, 1e-6));
    expect((await SharedPreferences.getInstance()).getString(kExploreViewKey),
        isNull, reason: 'the last view is not written back');

    map.move(const LatLng(48.1, 11.5), 13);
    await tester.pump(const Duration(seconds: 1));
    api.become('u2');
    await tester.pump(const Duration(seconds: 1));
    expect(map.camera.zoom, 13);
    expect(api.tickedFor, ['u1', 'u2'], reason: 'each account its own ticks');
  });

  testWidgets('the list follows the view, and Show all parks opens the whole '
      'catalogue one step further', (tester) async {
    final api = _Api(parks: [
      _park('p1', 'Beaver Lake Park'),
      _park('p2', 'Far Park', lat: 30, lng: 60),
    ]);
    await _pump(tester, api, layers: const [MapLayerId.parks]);
    await _settle(tester, _count(2), 'both parks in the opening view');

    _mapOf(tester).move(const LatLng(30, 10), 10);
    // The view's read waits on the screen's 300 ms debounce, a fake-clock timer.
    await tester.pump(const Duration(milliseconds: 350));
    await _settle(tester, _count(1), 'one park in the moved view');
    await tester.drag(
        find.byKey(const ValueKey('map-browse-count')), const Offset(0, -400));
    await _raised(tester);
    expect(find.byKey(const ValueKey('explore-row-p1')), findsOneWidget);
    expect(find.byKey(const ValueKey('explore-row-p2')), findsNothing,
        reason: 'the list is the view, not the catalogue');
    expect(find.byKey(const ValueKey('explore-show-all-parks')), findsOneWidget);
    await tester.ensureVisible(find.byKey(const ValueKey('explore-show-all-parks')));
    await tester.tap(find.byKey(const ValueKey('explore-show-all-parks')));
    await tester.pumpAndSettle();
    expect(find.byType(ParksListScreen), findsOneWidget);
    expect(find.text('Far Park'), findsOneWidget);
    expect(find.text('Beaver Lake Park'), findsOneWidget);
  });

  // Decisions § 2945: Show all parks hands Explore's ticks to the full list.
  testWidgets('Show all parks carries the ticks into the whole catalogue',
      (tester) async {
    final api = _Api(
      parks: [
        _park('p1', 'Beaver Lake Park'),
        _park('p2', 'Far Park', lat: 30, lng: 60),
      ],
      tickedParks: ['p1'],
    );
    await _pump(tester, api, layers: const [MapLayerId.parks]);
    await _settle(tester, find.byKey(const ValueKey('explore-pin-done-p1')),
        'the tick on the done park');
    await tester.drag(
        find.byKey(const ValueKey('map-browse-count')), const Offset(0, -400));
    await _raised(tester);
    await tester.ensureVisible(find.byKey(const ValueKey('explore-show-all-parks')));
    await tester.tap(find.byKey(const ValueKey('explore-show-all-parks')));
    await tester.pumpAndSettle();
    expect(find.byType(ParksListScreen), findsOneWidget);
    expect(find.byKey(const ValueKey('park-card-done-p1')), findsOneWidget);
    expect(find.byKey(const ValueKey('park-card-done-p2')), findsNothing);
  });

  // Decisions § 2939, § 2986: a park the reader has done (`park_ticks()`, in
  // a collection or not) carries a check on its pin, its row and its card,
  // never colour alone.
  testWidgets('a ticked park has a check on its pin, its row and its card, '
      'and is read as done', (tester) async {
    final api = _Api(
      parks: [
        _park('p1', 'Beaver Lake Park'),
        _park('p2', 'Far Park', lat: 30, lng: 60),
      ],
      tickedParks: ['p1'],
    );
    final semantics = tester.ensureSemantics();
    await _pump(tester, api, layers: const [MapLayerId.parks]);
    await _settle(tester, find.byKey(const ValueKey('explore-pin-done-p1')),
        'the tick on the done park');
    expect(find.byKey(const ValueKey('explore-pin-done-p2')), findsNothing);
    expect(find.bySemanticsLabel('Beaver Lake Park, Done'), findsOneWidget);
    expect(find.bySemanticsLabel('Far Park'), findsOneWidget);

    await tester.drag(
        find.byKey(const ValueKey('map-browse-count')), const Offset(0, -400));
    await _raised(tester);
    expect(find.byKey(const ValueKey('explore-row-done-p1')), findsOneWidget);
    expect(find.byKey(const ValueKey('explore-row-done-p2')), findsNothing);

    await tester.tap(find.byKey(const ValueKey('explore-pin-p1')));
    await tester.pump();
    expect(find.byKey(const ValueKey('explore-card-done')), findsOneWidget);
    expect(find.byKey(const ValueKey('explore-pin-done-p1')), findsOneWidget,
        reason: 'the selected pin keeps its tick');
    await tester.tap(find.byKey(const ValueKey('explore-card-close')));
    await tester.pump();
    // The raised sheet covers the far pin; its row opens the same card.
    await tester.tap(find.byKey(const ValueKey('explore-row-p2')));
    await tester.pump();
    expect(find.byKey(const ValueKey('explore-card-p2')), findsOneWidget);
    expect(find.byKey(const ValueKey('explore-card-done')), findsNothing);
    semantics.dispose();
  });

  testWidgets('a saved route is not offered for saving when the saved ones '
      'were not read', (tester) async {
    final api = _Api(pins: [_pin('a', 'Alpha')], failBookmarks: true);
    await _pump(tester, api, layers: const [MapLayerId.routes]);
    await _settle(tester, find.byKey(const ValueKey('explore-pin-a')), 'the pin');
    await tester.tap(find.byKey(const ValueKey('explore-pin-a')));
    await _raised(tester);
    final save = find.byKey(const ValueKey('explore-card-save'));
    expect(save, findsNothing);
    expect(find.text('Could not load your bookmarked routes'), findsOneWidget);

    api.failBookmarks = false;
    await tester.tap(find.descendant(
        of: find.byKey(const ValueKey('explore-card-save-unread')),
        matching: find.text('Retry')));
    await _settle(tester, save, 'the save button');
    expect(tester.widget<IconButton>(save).tooltip, 'Remove from your library');
    expect(find.byKey(const ValueKey('explore-card-save-unread')), findsNothing);
  });

  testWidgets('a save that fails after the account changed does not make the '
      'next one\'s saved routes known', (tester) async {
    final api = _SwitchingApi(pins: [_pin('a', 'Alpha')]);
    await _pump(tester, api, layers: const [MapLayerId.routes]);
    await _settle(tester, find.byKey(const ValueKey('explore-pin-a')), 'the pin');
    await tester.tap(find.byKey(const ValueKey('explore-pin-a')));
    await _raised(tester);
    final save = find.byKey(const ValueKey('explore-card-save'));
    await tester.tap(save);
    await tester.pump();

    api.failBookmarks = true;
    api.switchTo('u2');
    await tester.pump();
    await tester.pump();
    api.removal.completeError(StateError('offline'));
    await tester.pump(const Duration(seconds: 1));
    await _settle(tester, find.byKey(const ValueKey('explore-pin-a')), 'the pin');
    await tester.tap(find.byKey(const ValueKey('explore-pin-a')));
    await _settle(
        tester, find.byKey(const ValueKey('explore-card-a')), 'the card');
    await _raised(tester);
    expect(save, findsNothing);
    expect(
        find.byKey(const ValueKey('explore-card-save-unread')), findsOneWidget);
  });

  testWidgets('parks whose courses were not read say so, with Retry',
      (tester) async {
    final api =
        _Api(parks: [_park('p1', 'Beaver Lake Park')], failCourses: true);
    await _pump(tester, api, layers: const [MapLayerId.parks]);
    final failed = find.byKey(const ValueKey('explore-load-failed'));
    await _settle(tester, failed, 'the note');
    expect(find.byKey(const ValueKey('explore-pin-p1')), findsOneWidget);

    api.failCourses = false;
    await _raised(tester);
    await tester.ensureVisible(find.byKey(const ValueKey('explore-retry')));
    await tester.tap(find.byKey(const ValueKey('explore-retry')));
    await pumpUntil(tester, () => failed.evaluate().isEmpty,
        describe: 'the note gone');
  });

  testWidgets('a failed ticks read leaves the parks as they are, with no tick',
      (tester) async {
    final api = _Api(
      parks: [_park('p1', 'Beaver Lake Park')],
      tickedParks: ['p1'],
      failTicks: true,
    );
    await _pump(tester, api, layers: const [MapLayerId.parks]);
    await _settle(tester, _count(1), 'the park in view');
    await pumpUntil(tester, () => api.tickReads > 0,
        describe: 'the ticks read was made');
    await tester.pump();
    expect(find.byKey(const ValueKey('explore-pin-p1')), findsOneWidget);
    expect(find.byKey(const ValueKey('explore-pin-done-p1')), findsNothing);
    expect(find.byKey(const ValueKey('explore-load-failed')), findsNothing,
        reason: 'an auxiliary read is not the map failing');
    await tester.tap(find.byKey(const ValueKey('explore-pin-p1')));
    await tester.pump();
    expect(find.byKey(const ValueKey('explore-card-p1')), findsOneWidget);
    expect(find.byKey(const ValueKey('explore-card-done')), findsNothing);
  });

  testWidgets('Races is a switch in Filters with its colour and note, and '
      'turning it on reads the view and draws flagged race pins and rows',
      (tester) async {
    final api = _Api(
      pins: [_pin('a', 'Alpha')],
      races: [_race('r1', 'River Half'), _race('r2', '  ')],
    );
    final semantics = tester.ensureSemantics();
    await _pump(tester, api, layers: const [MapLayerId.routes]);
    await _settle(tester, _count(1), 'a route in view');
    expect(api.raceReads, 0, reason: 'the layer is off');

    await tester.tap(find.byKey(const ValueKey('explore-filters')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('map-layer-races')), findsOneWidget);
    expect(find.text('Upcoming races with a location'), findsOneWidget);
    expect(find.byKey(const ValueKey('map-layer-colour-races')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('map-layer-races')));
    await tester.pumpAndSettle();
    Navigator.of(tester.element(find.byKey(const ValueKey('map-layer-races'))))
        .pop();
    await tester.pumpAndSettle();

    await _settle(tester, _count(2), 'the route and the named race');
    expect(api.raceReads, greaterThan(0));
    expect(api.lastOfficialOnly, isFalse);
    expect(_summary('Routes · Races'), findsOneWidget);
    expect(find.byKey(const ValueKey('explore-pin-r1')), findsOneWidget);
    expect(find.byKey(const ValueKey('explore-pin-r2')), findsNothing,
        reason: 'a race with no name is left out, as on web');
    expect(find.byKey(const ValueKey('explore-pin-glyph-r1')), findsOneWidget,
        reason: 'a race pin carries a flag, never colour alone');
    expect(find.bySemanticsLabel('River Half, Race'), findsOneWidget);
    expect(find.byKey(const ValueKey('explore-pin-a')), findsOneWidget);

    await tester.drag(
        find.byKey(const ValueKey('map-browse-count')), const Offset(0, -400));
    await _raised(tester);
    expect(find.byKey(const ValueKey('explore-row-r1')), findsOneWidget);
    expect(find.textContaining('Richmond, VA'), findsOneWidget);
    semantics.dispose();
  });

  testWidgets('the Events layer is off by default; on, a club pin is a card '
      'listing its upcoming events (issue #1596)', (tester) async {
    final soon = DateTime.now().toUtc().add(const Duration(days: 2));
    cm.PublicEventPin ev(String id, String title, DateTime at,
            {Object? parkCourse}) =>
        cm.PublicEventPin(
          id: id,
          title: title,
          startsAt: at,
          timezone: 'UTC',
          clubId: 'club1',
          clubName: 'Riverside Runners',
          clubSlug: 'riverside',
          lat: 20,
          lng: 5,
          parkCourse: parkCourse,
        );
    final api = _Api(events: [
      ev('e2', 'Track night', soon.add(const Duration(days: 1))),
      ev('e1', 'Saturday long run', soon, parkCourse: const {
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
    await _pump(tester, api, layers: defaultLayers);
    await tester.pump(const Duration(milliseconds: 500));
    expect(api.eventReads, 0, reason: 'the layer is off by default');
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));

    await _pump(tester, api, layers: const [MapLayerId.events]);
    await _settle(tester, _count(1), 'a club in view');
    expect(_summary('Club events'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('explore-pin-club1')));
    await tester.pump();
    await _raised(tester);
    expect(find.byKey(const ValueKey('explore-card-club1')), findsOneWidget);
    expect(find.byKey(const ValueKey('explore-card-event-e1')), findsOneWidget);
    expect(find.byKey(const ValueKey('explore-card-event-e2')), findsOneWidget);
    expect(
        tester.getTopLeft(find.byKey(const ValueKey('explore-card-event-e1'))).dy,
        lessThan(tester
            .getTopLeft(find.byKey(const ValueKey('explore-card-event-e2')))
            .dy),
        reason: 'soonest first');
    // An event on a park course names it (issue #1627).
    expect(
        find.descendant(
            of: find.byKey(const ValueKey('explore-card-event-e1')),
            matching: find.textContaining('Runs Lake Loop 5 km')),
        findsOneWidget);
    expect(
        find.descendant(
            of: find.byKey(const ValueKey('explore-card-event-e2')),
            matching: find.textContaining('Runs ')),
        findsNothing);
    expect(find.byKey(const ValueKey('explore-card-zoom')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('a race pin is a card with Race page and Zoom to it, and Race '
      'page opens the race', (tester) async {
    final api = _Api(races: [_race('r1', 'River Half')]);
    await _pump(tester, api, layers: const [MapLayerId.races]);
    await _settle(tester, _count(1), 'a race in view');
    expect(_summary('Races'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('explore-pin-r1')));
    await tester.pump();
    await _raised(tester);
    expect(find.byKey(const ValueKey('explore-card-r1')), findsOneWidget);
    expect(find.byKey(const ValueKey('explore-card-open-race')), findsOneWidget);
    expect(find.byKey(const ValueKey('explore-card-zoom')), findsOneWidget);
    expect(find.byKey(const ValueKey('explore-card-run')), findsNothing);

    final map = _mapOf(tester);
    await tester.tap(find.byKey(const ValueKey('explore-card-zoom')));
    await tester.pump();
    expect(map.camera.zoom, 13);
    expect(map.camera.center.longitude, closeTo(5, 1e-6));
    expectPinClear(tester, 'r1');

    await tester.tap(find.byKey(const ValueKey('explore-card-open-race')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(RaceDetailScreen), findsOneWidget);
    expect(
        tester.widget<RaceDetailScreen>(find.byType(RaceDetailScreen)).listingId,
        'r1');
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('a failed races read is a note in the sheet with Retry, and the '
      'routes stay drawn', (tester) async {
    final api = _Api(pins: [_pin('a', 'Alpha')], failRaces: true);
    await _pump(tester, api,
        layers: const [MapLayerId.routes, MapLayerId.races]);
    await _settle(tester, find.byKey(const ValueKey('explore-load-failed')),
        'the failed note');
    expect(find.byKey(const ValueKey('explore-pin-a')), findsOneWidget,
        reason: 'a failed races read leaves the other layers drawing');
    expect(_count(1), findsOneWidget);
    await _raised(tester);
    expect(find.byKey(const ValueKey('explore-row-a')), findsOneWidget,
        reason: 'and listed under the note');
    final reads = api.raceReads;
    final routeReads = api.routeReads;
    await tester.ensureVisible(find.byKey(const ValueKey('explore-retry')));
    await tester.tap(find.byKey(const ValueKey('explore-retry')));
    await tester.pump();
    expect(api.raceReads, reads + 1);
    expect(api.routeReads, routeReads, reason: 'only the failed read is retried');
  });

  testWidgets('the Official lens narrows races to official organisers',
      (tester) async {
    final api = _Api(races: [_race('r1', 'River Half')]);
    await _pump(tester, api,
        layers: const [MapLayerId.routes, MapLayerId.races]);
    await _settle(tester, find.byKey(const ValueKey('explore-pin-r1')),
        'the race pin');
    final reads = api.raceReads;
    await tester.tap(find.byKey(const ValueKey('explore-filters')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const ValueKey('explore-lens-official')));
    await tester.tap(find.byKey(const ValueKey('explore-lens-official')));
    await tester.pumpAndSettle();
    expect(api.raceReads, reads + 1);
    expect(api.lastOfficialOnly, isTrue);
  });

  testWidgets('an empty view with Races on offers the closest race from the '
      'server, which opens as its card', (tester) async {
    final api = _Api(
      nearest: const [
        cm.ExploreNearestHit(
            layer: 'races',
            id: 'far-race',
            name: 'Far Marathon',
            lat: 10,
            lng: 100,
            distanceM: 90000),
      ],
    );
    await _pump(tester, api, layers: const [MapLayerId.races]);
    await _settle(tester, find.byKey(const ValueKey('explore-empty-view')),
        'the empty view');
    await tester.drag(
        find.byKey(const ValueKey('map-browse-count')), const Offset(0, -400));
    await _raised(tester);
    await _settle(tester, find.byKey(const ValueKey('explore-nearest-races')),
        'the server nearest race');
    expect(api.lastNearestLayers, ['races']);
    expect(find.text('Far Marathon'), findsOneWidget);
    await tester.ensureVisible(find.byKey(const ValueKey('explore-nearest-races')));
    await tester.tap(find.byKey(const ValueKey('explore-nearest-races')));
    await tester.pump();
    expect(find.byKey(const ValueKey('explore-card-far-race')), findsOneWidget);
    expect(find.byKey(const ValueKey('explore-card-open-race')), findsOneWidget);
  });

  testWidgets('an empty view with Events on offers the closest club event '
      'from the server (issue #1596)', (tester) async {
    final api = _Api(
      nearest: const [
        cm.ExploreNearestHit(
            layer: 'events',
            id: 'far-club',
            name: 'Far Harriers',
            lat: 10,
            lng: 100,
            distanceM: 90000),
      ],
    );
    await _pump(tester, api, layers: const [MapLayerId.events]);
    await _settle(tester, find.byKey(const ValueKey('explore-empty-view')),
        'the empty view');
    await tester.drag(
        find.byKey(const ValueKey('map-browse-count')), const Offset(0, -400));
    await _raised(tester);
    await _settle(tester, find.byKey(const ValueKey('explore-nearest-events')),
        'the server nearest club event');
    expect(api.lastNearestLayers, ['events']);
    expect(find.text('Far Harriers'), findsOneWidget);
    expect(find.textContaining('Nearest club event'), findsOneWidget);
  });

  testWidgets('an empty view with Events on offers Post a group run while '
      'posting is open, as a secondary action that opens the form',
      (tester) async {
    var built = 0;
    await _pump(tester, _Api(),
        layers: const [MapLayerId.events],
        onBuildRoute: () => built++,
        social: _FlagSocial(true));
    await _settle(tester, find.byKey(const ValueKey('explore-empty-view')),
        'the empty view');
    final post = find.byKey(const ValueKey('explore-post-group-run'));
    expect(post, findsOneWidget);
    expect(tester.widget(post), isA<OutlinedButton>());
    expect(
        find.descendant(of: post, matching: find.text('Post a group run')),
        findsOneWidget);
    expect(find.byKey(const ValueKey('explore-build-route')), findsOneWidget);

    await tester.drag(
        find.byKey(const ValueKey('map-browse-count')), const Offset(0, -400));
    await _raised(tester);
    await tester.ensureVisible(post);
    await tester.tap(post);
    await tester.pumpAndSettle();
    expect(find.byType(GroupRunForm), findsOneWidget);
    expect(built, 0);
  });

  testWidgets('an empty view does not offer Post a group run while posting is '
      'closed, or with the Events layer off', (tester) async {
    await _pump(tester, _Api(),
        layers: const [MapLayerId.events], social: _FlagSocial(false));
    await _settle(tester, find.byKey(const ValueKey('explore-empty-view')),
        'the empty view');
    expect(find.byKey(const ValueKey('explore-post-group-run')), findsNothing);

    await _pump(tester, _Api(),
        layers: const [MapLayerId.routes], social: _FlagSocial(true));
    await _settle(tester, find.byKey(const ValueKey('explore-empty-view')),
        'the empty view');
    expect(find.byKey(const ValueKey('explore-post-group-run')), findsNothing);
  });

  testWidgets('turning Races on over the same empty view asks for the closest '
      'race too', (tester) async {
    final api = _Api();
    await _pump(tester, api, layers: const [MapLayerId.routes]);
    await _settle(tester, find.byKey(const ValueKey('explore-empty-view')),
        'the empty view');
    await pumpUntil(tester, () => api.nearestReads == 1,
        describe: 'the closest route asked for');
    expect(api.lastNearestLayers, ['routes']);

    await tester.tap(find.byKey(const ValueKey('explore-filters')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('map-layer-races')));
    await tester.pumpAndSettle();
    Navigator.of(tester.element(find.byKey(const ValueKey('map-layer-races'))))
        .pop();
    await tester.pumpAndSettle();

    await pumpUntil(tester, () => api.nearestReads == 2,
        describe: 'the closest route and race asked for again');
    expect(api.lastNearestLayers, ['routes', 'races'],
        reason: 'the map did not move, but what is asked for did');
  });

  testWidgets('signed out, ticks are not asked for and no park is ticked',
      (tester) async {
    final api = _Api(
      parks: [_park('p1', 'Beaver Lake Park')],
      tickedParks: ['p1'],
      signedIn: false,
    );
    await _pump(tester, api, layers: const [MapLayerId.parks]);
    await _settle(tester, _count(1), 'the park in view');
    expect(api.tickReads, 0);
    expect(find.byKey(const ValueKey('explore-pin-done-p1')), findsNothing);
  });

  // Decisions § 2965: the kept search narrows every layer, as web's `?q=`.
  testWidgets('a search the map opens on narrows every layer by name, the bar '
      'shows it with a clear, and clearing it brings everything back',
      (tester) async {
    final api = _Api(
      pins: [_pin('a', 'Alpha Loop'), _pin('b', 'Bravo', lng: 40)],
      parks: [_park('p1', 'Beaver Lake Park')],
      races: [
        _race('r1', 'River Half'),
        _race('r2', 'Álpha Trail 10K', lng: 50),
      ],
      segments: [
        _segment('s1', 'Alpha Hill', 0),
        _segment('s2', 'Harlem', 45),
        _segment('s3', 'Alpha Far', 60),
      ],
    );
    await _pump(
      tester,
      api,
      layers: const [
        MapLayerId.routes,
        MapLayerId.parks,
        MapLayerId.races,
        MapLayerId.segments,
      ],
      query: ' alpha ',
    );
    await _settle(tester, _count(4), 'a route, a race and two segments named');
    expect(_barQuery(tester), 'alpha');
    expect(find.byKey(const ValueKey('explore-pin-a')), findsOneWidget);
    expect(find.byKey(const ValueKey('explore-pin-r2')), findsOneWidget,
        reason: 'case and accents are ignored');
    expect(find.byKey(const ValueKey('explore-pin-s1')), findsOneWidget);
    for (final gone in ['b', 'p1', 'r1', 's2']) {
      expect(find.byKey(ValueKey('explore-pin-$gone')), findsNothing,
          reason: gone);
    }

    await tester.tap(find.byTooltip('Clear search'));
    await _settle(tester, _count(8), 'every layer whole again');
    expect(_barQuery(tester), 'Search by name or place…');
    expect(find.byKey(const ValueKey('map-browse-clear')), findsNothing);
    await _unmount(tester);
  });

  testWidgets('the facets the map opens with narrow it, and count on Filters',
      (tester) async {
    final api = _Api(segments: [
      _segment('s1', 'Trail Hill', 0),
      _segment('s2', 'Road Hill', 0.02, surface: 'road'),
    ]);
    await _pump(tester, api,
        layers: const [MapLayerId.segments],
        facets: const MapFacets(surface: 'trail'));
    await _settle(tester, _count(1), 'the trail segment');
    expect(find.byKey(const ValueKey('explore-pin-s1')), findsOneWidget);
    expect(find.byKey(const ValueKey('explore-pin-s2')), findsNothing);
    expect(
        find.descendant(
            of: find.byKey(const ValueKey('explore-filters')),
            matching: find.text('1')),
        findsOneWidget);
    await _unmount(tester);
  });

  for (final scale in [1.0, 2.0]) {
    testWidgets('at 320 dp and ${scale}x the bar keeps room to read a kept '
        'query, and every control keeps 48 dp',
        (tester) async {
      await _pump(tester, _Api(),
          query: 'pocahontas',
          size: const Size(320, 640),
          textScale: scale);
      await tester.pump();
      expect(tester.takeException(), isNull, reason: 'no overflow stripe');
      expect(
          tester.getSize(find.byKey(const ValueKey('map-browse-query'))).width,
          greaterThanOrEqualTo(68));
      for (final control in [
        find.byKey(const ValueKey('map-browse-clear')),
        find.byKey(const ValueKey('explore-filters')),
      ]) {
        final rect = tester.getRect(control.hitTestable().first);
        expect(rect.width, greaterThanOrEqualTo(48), reason: '$control');
        expect(rect.height, greaterThanOrEqualTo(48), reason: '$control');
        expect(rect.left, greaterThanOrEqualTo(0), reason: '$control');
        expect(rect.right, lessThanOrEqualTo(320), reason: '$control');
      }
      await _unmount(tester);
    });
  }

  // Decisions § 2971: a handed search outranks the kept view and the fix.
  testWidgets('a search handed to the map frames what it names over the kept '
      'view, and a later fix does not take the map back', (tester) async {
    final fixes = StreamController<Position>();
    addTearDown(fixes.close);
    final api = _Api(parks: [
      _park('p1', 'Alpha Park'),
      _park('p2', 'Alpha Woods', lat: 31, lng: 12),
      _park('p3', 'Bravo Park', lng: 100),
    ]);
    await _pump(tester, api,
        layers: const [MapLayerId.parks],
        query: 'alpha',
        stored: const {kExploreViewKey: '30.0,-45.0,9.0'},
        quietFixes: () => fixes.stream);
    await _settle(tester, _count(2), 'both parks the search names');
    final map = _mapOf(tester);
    expect(map.camera.center.longitude, closeTo(11, 0.5));
    expect(map.camera.center.latitude, closeTo(30.5, 1.5));
    expect(map.camera.zoom, greaterThan(4));
    expect(map.camera.zoom, lessThanOrEqualTo(13));
    final framed = map.camera;

    fixes.add(_fix(0, 0));
    await tester.pump(const Duration(milliseconds: 400));
    expect(map.camera.center, framed.center);
    expect(map.camera.zoom, framed.zoom);
    await _unmount(tester);
  });

  testWidgets('a handed search naming one thing opens on it at the pick zoom',
      (tester) async {
    final api = _Api(parks: [
      _park('p1', 'Alpha Park'),
      _park('p2', 'Bravo Park', lng: 100),
    ]);
    await _pump(tester, api, layers: const [MapLayerId.parks], query: 'alpha');
    await _settle(tester, _count(1), 'the one park the search names');
    final map = _mapOf(tester);
    expect(map.camera.zoom, 13);
    expect(map.camera.center.latitude, closeTo(30, 1e-6));
    expect(map.camera.center.longitude, closeTo(10, 1e-6));
    await _unmount(tester);
  });

  testWidgets('several matches for a handed search are framed no closer than '
      'zoom 12, as web frames them', (tester) async {
    final api = _Api(parks: [
      _park('p1', 'Alpha Park'),
      _park('p2', 'Alpha Woods', lat: 30.0004, lng: 10.0004),
      _park('p3', 'Bravo Park', lng: 100),
    ]);
    await _pump(tester, api, layers: const [MapLayerId.parks], query: 'alpha');
    await _settle(tester, _count(2), 'both parks the search names');
    final map = _mapOf(tester);
    expect(map.camera.zoom, 12);
    expect(map.camera.center.longitude, closeTo(10.0002, 0.01));
    await _unmount(tester);
  });

  testWidgets('a handed search still gets its answer when the parks read '
      'fails after the segments have loaded', (tester) async {
    final api = _CatalogueApi(
      failParks: true,
      segments: [
        _segment('s1', 'Alpha Climb', 20),
        _segment('s2', 'Alpha Dash', 22),
        _segment('s3', 'Bravo Climb', 100),
      ],
    );
    await _pump(tester, api,
        layers: const [MapLayerId.parks, MapLayerId.segments],
        query: 'alpha',
        stored: const {kExploreViewKey: '30.0,-45.0,9.0'});
    final map = _mapOf(tester);
    await pumpUntil(tester, () => map.camera.zoom == 9,
        describe: 'the kept view');

    api.segmentsGate.complete();
    await pumpUntil(tester, () => api.segmentsAnswered,
        describe: 'the segments read');
    await tester.pump();
    expect(map.camera.center.longitude, closeTo(-45, 1e-6),
        reason: 'the parks are still loading, so the search is not answered');

    api.parksGate.complete();
    await pumpUntil(tester, () => map.camera.center.longitude > 0,
        describe: 'the map moving to what the search names');
    expect(map.camera.center.longitude, closeTo(21, 1));
    expect(map.camera.center.latitude, closeTo(10, 1));
    await _unmount(tester);
  });

  testWidgets('a handed search still gets its answer when the segments read '
      'fails after the parks have loaded', (tester) async {
    final api = _CatalogueApi(
      failSegments: true,
      parks: [
        _park('p1', 'Alpha Park'),
        _park('p2', 'Alpha Woods', lat: 31, lng: 12),
        _park('p3', 'Bravo Park', lng: 100),
      ],
    );
    await _pump(tester, api,
        layers: const [MapLayerId.parks, MapLayerId.segments],
        query: 'alpha',
        stored: const {kExploreViewKey: '30.0,-45.0,9.0'});
    final map = _mapOf(tester);
    await pumpUntil(tester, () => map.camera.zoom == 9,
        describe: 'the kept view');

    api.parksGate.complete();
    await pumpUntil(tester, () => api.parksAnswered,
        describe: 'the parks read');
    await tester.pump();
    expect(map.camera.center.longitude, closeTo(-45, 1e-6),
        reason: 'the segments are still loading, so the search is not answered');

    api.segmentsGate.complete();
    await pumpUntil(tester, () => map.camera.center.longitude > 0,
        describe: 'the map moving to what the search names');
    expect(map.camera.center.longitude, closeTo(11, 0.5));
    expect(map.camera.center.latitude, closeTo(30.5, 1.5));
    await _unmount(tester);
  });

  testWidgets('a handed search naming nothing in the catalogues opens on the '
      'kept view, as a map with no search does', (tester) async {
    final api = _Api(parks: [_park('p1', 'Alpha Park')]);
    await _pump(tester, api,
        layers: const [MapLayerId.parks],
        query: 'zulu',
        stored: const {kExploreViewKey: '30.0,-45.0,9.0'});
    final map = _mapOf(tester);
    await pumpUntil(tester, () => map.camera.zoom == 9,
        describe: 'the kept view');
    await tester.pump(const Duration(milliseconds: 400));
    expect(map.camera.zoom, 9);
    expect(map.camera.center.longitude, closeTo(-45, 1e-6));
    expect(find.byKey(const ValueKey('explore-pin-p1')), findsNothing);
    await _unmount(tester);
  });

  testWidgets('a park is found by its place and by a course it holds; a '
      'search typed in the sheet narrows the map, the search key keeps it, '
      'and picking a match opens it and lets the search go', (tester) async {
    final api = _Api(
      parks: [
        _park('p1', 'Beaver Lake Park'),
        _park('p2', 'Far Park', lng: 60, region: 'US-NC'),
        _park('p3', 'Third Park', lng: 70),
      ],
      courses: const [
        cm.ParkCourseSummary(
          id: 'c1',
          parkId: 'p2',
          slug: 'swift-creek-5k',
          status: 'live',
          courseShape: 'loop',
          segmentId: 'seg1',
          name: 'Swift Creek 5K',
          distanceM: 5000,
        ),
      ],
    );
    await _pump(tester, api,
        layers: const [MapLayerId.parks], query: 'virginia');
    await _settle(tester, _count(2), 'the parks in Virginia');
    expect(find.byKey(const ValueKey('explore-pin-p1')), findsOneWidget);
    expect(find.byKey(const ValueKey('explore-pin-p2')), findsNothing);
    final opened = _mapOf(tester).camera;

    await tester.tap(find.byKey(const ValueKey('map-browse-query')));
    await tester.pumpAndSettle();
    final field = find.byKey(const ValueKey('explore-search-field'));
    expect(find.descendant(of: field, matching: find.text('virginia')),
        findsOneWidget,
        reason: 'the sheet opens on the kept search');
    await tester.enterText(field, 'swift cr');
    await tester.pump(const Duration(milliseconds: 450));
    await _settle(tester, find.byKey(const ValueKey('explore-search-hit-p2')),
        'the park holding the course');
    expect(find.byKey(const ValueKey('explore-search-hit-p1')), findsNothing);
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    expect(field, findsNothing);
    expect(_barQuery(tester), 'swift cr');
    expect(_count(1), findsOneWidget);
    expect(_mapOf(tester).camera.center, opened.center,
        reason: 'a search typed here narrows in place');
    expect(_mapOf(tester).camera.zoom, opened.zoom);
    expect(find.byKey(const ValueKey('explore-pin-p2')), findsOneWidget);
    expect(find.byKey(const ValueKey('explore-pin-p1')), findsNothing);

    await tester.tap(find.byKey(const ValueKey('map-browse-query')));
    await tester.pumpAndSettle();
    await _settle(tester, find.byKey(const ValueKey('explore-search-hit-p2')),
        'the kept search run again');
    await tester.tap(find.byKey(const ValueKey('explore-search-hit-p2')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('explore-card-p2')), findsOneWidget);
    expect(_barQuery(tester), 'Search by name or place…');
    await _unmount(tester);
  });

  testWidgets('Show all parks opens the catalogue on the kept search, and a '
      'search typed there narrows the map once back', (tester) async {
    final api = _Api(parks: [
      _park('p1', 'Beaver Lake Park'),
      _park('p2', 'Far Park', lng: 60),
      _park('p3', 'Far Side Park', lng: -40),
    ]);
    await _pump(tester, api, layers: const [MapLayerId.parks], query: 'far');
    await _settle(tester, _count(2), 'the two parks named');
    await tester.drag(
        find.byKey(const ValueKey('map-browse-count')), const Offset(0, -400));
    await _raised(tester);
    await tester.ensureVisible(find.byKey(const ValueKey('explore-show-all-parks')));
    await tester.tap(find.byKey(const ValueKey('explore-show-all-parks')));
    await tester.pumpAndSettle();
    expect(find.byType(ParksListScreen), findsOneWidget);
    expect(find.byKey(const ValueKey('parks-park-p2')), findsOneWidget);
    expect(find.byKey(const ValueKey('parks-park-p1')), findsNothing);
    await tester.enterText(find.byKey(const Key('parks-list-search')), 'beaver');
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(_barQuery(tester), 'beaver');
    expect(find.byKey(const ValueKey('explore-pin-p1')), findsOneWidget);
    expect(find.byKey(const ValueKey('explore-pin-p2')), findsNothing);
    await _unmount(tester);
  });

  testWidgets("a club's events are found by the club's name, all of them, or "
      'by an event title, only those', (tester) async {
    final soon = DateTime.now().toUtc().add(const Duration(days: 2));
    cm.PublicEventPin ev(String id, String title, DateTime at) =>
        cm.PublicEventPin(
          id: id,
          title: title,
          startsAt: at,
          timezone: 'UTC',
          clubId: 'club1',
          clubName: 'Riverside Runners',
          clubSlug: 'riverside',
          lat: 20,
          lng: 5,
        );
    final api = _Api(events: [
      ev('e2', 'Track night', soon.add(const Duration(days: 1))),
      ev('e1', 'Saturday long run', soon),
    ]);
    Future<void> openCard(String query) async {
      await _pump(tester, api, layers: const [MapLayerId.events], query: query);
      await _settle(tester, _count(1), 'the club in view for "$query"');
      await tester.tap(find.byKey(const ValueKey('explore-pin-club1')));
      await tester.pump();
      await _raised(tester);
    }

    await openCard('track');
    expect(find.byKey(const ValueKey('explore-card-event-e2')), findsOneWidget);
    expect(find.byKey(const ValueKey('explore-card-event-e1')), findsNothing);
    await _unmount(tester);

    await openCard('riverside');
    expect(find.byKey(const ValueKey('explore-card-event-e2')), findsOneWidget);
    expect(find.byKey(const ValueKey('explore-card-event-e1')), findsOneWidget);
    await _unmount(tester);

    await _pump(tester, api, layers: const [MapLayerId.events], query: 'zzz');
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump();
    expect(find.byKey(const ValueKey('explore-pin-club1')), findsNothing);
    await _unmount(tester);
  });

  // Decisions § 2969: the search finds places too, as web's does.
  testWidgets('the search lists places after the named hits, and picking one '
      'moves the map there, lets the search go and keeps the layers',
      (tester) async {
    final api = _Api(parks: [
      _park('p1', 'Beaver Lake Park'),
      _park('p2', 'Far Park', lng: 60),
    ]);
    final asked = <Uri>[];
    await _pump(tester, api, layers: const [MapLayerId.parks],
        geocodingFetcher: (url) async {
      asked.add(url);
      return '[{"display_name":"Beaver, Utah","lat":"30.001","lon":"60.001"}]';
    });
    await _settle(tester, find.byKey(const ValueKey('explore-pin-p1')),
        'the parks on the map');

    await tester.tap(find.byKey(const ValueKey('map-browse-query')));
    await tester.pumpAndSettle();
    await tester.enterText(
        find.byKey(const ValueKey('explore-search-field')), 'beaver');
    await tester.pump(const Duration(milliseconds: 450));
    final named = find.byKey(const ValueKey('explore-search-hit-p1'));
    final place = find.text('Beaver, Utah');
    await _settle(tester, named, 'the park the search names');
    await _settle(tester, place, 'the place the search finds');
    final heading = find.byKey(const ValueKey('explore-search-places'));
    expect(find.descendant(of: heading, matching: find.text('PLACES')),
        findsOneWidget);
    expect(tester.getTopLeft(heading).dy,
        greaterThan(tester.getTopLeft(named).dy));
    expect(tester.getTopLeft(place).dy,
        greaterThan(tester.getTopLeft(heading).dy));
    expect(asked, hasLength(1));
    expect(asked.single.queryParameters,
        containsPair('q', 'beaver'));
    expect(asked.single.queryParameters, containsPair('limit', '4'));
    expect(asked.single.queryParameters.keys,
        unorderedEquals(['q', 'format', 'limit', 'addressdetails', 'email']),
        reason: 'nothing more than the other place searches send');

    await tester.tap(place);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('explore-search-field')), findsNothing);
    expect(_barQuery(tester), 'Search by name or place…');
    final camera = _mapOf(tester).camera;
    expect(camera.center.latitude, closeTo(30.001, 1e-6));
    expect(camera.center.longitude, closeTo(60.001, 1e-6));
    expect(camera.zoom, 13);
    await _settle(tester, find.byKey(const ValueKey('explore-pin-p2')),
        'the park beside the place, which the typed name would have hidden');
    await _unmount(tester);
  });

  testWidgets('a place lookup that fails says so and leaves the named hits '
      'to pick', (tester) async {
    final api = _Api(parks: [_park('p1', 'Beaver Lake Park')]);
    await _pump(tester, api,
        layers: const [MapLayerId.parks],
        geocodingFetcher: (_) async => throw StateError('offline'));
    await _settle(tester, find.byKey(const ValueKey('explore-pin-p1')),
        'the park on the map');

    await tester.tap(find.byKey(const ValueKey('map-browse-query')));
    await tester.pumpAndSettle();
    await tester.enterText(
        find.byKey(const ValueKey('explore-search-field')), 'beaver');
    await tester.pump(const Duration(milliseconds: 450));
    final named = find.byKey(const ValueKey('explore-search-hit-p1'));
    await _settle(tester, named, 'the park the search names');
    await _settle(tester, find.byKey(const Key('place-search-unavailable')),
        'the failed place lookup');
    expect(find.byKey(const ValueKey('explore-search-failed')), findsNothing);

    await tester.tap(named);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('explore-card-p1')), findsOneWidget);
    await _unmount(tester);
  });

  testWidgets('with no .env loaded the place search runs keyless, and the '
      'unreadable key is logged rather than thrown', (tester) async {
    dotenv.clean();
    addTearDown(() => dotenv.loadFromString(isOptional: true));
    final logged = <String>[];
    final print = debugPrint;
    debugPrint = (String? message, {int? wrapWidth}) {
      if (message != null) logged.add(message);
    };
    addTearDown(() => debugPrint = print);

    final api = _Api(parks: [_park('p1', 'Beaver Lake Park')]);
    final asked = <Uri>[];
    await _pump(tester, api, layers: const [MapLayerId.parks],
        geocodingFetcher: (url) async {
      asked.add(url);
      return '[{"display_name":"Beaver, Utah","lat":"30.001","lon":"60.001"}]';
    });
    await _settle(tester, find.byKey(const ValueKey('explore-pin-p1')),
        'the park on the map');

    await tester.tap(find.byKey(const ValueKey('map-browse-query')));
    await tester.pumpAndSettle();
    await tester.enterText(
        find.byKey(const ValueKey('explore-search-field')), 'beaver');
    await tester.pump(const Duration(milliseconds: 450));
    await _settle(tester, find.text('Beaver, Utah'), 'the place the search finds');
    debugPrint = print;

    expect(tester.takeException(), isNull);
    expect(asked.single.queryParameters.containsKey('key'), isFalse);
    expect(logged.where((m) => m.contains('MAPTILER_KEY unreadable')),
        isNotEmpty);
    Navigator.of(tester.element(find.byKey(const ValueKey('explore-search-field')))).pop();
    await tester.pumpAndSettle();
    await _unmount(tester);
  });
}
