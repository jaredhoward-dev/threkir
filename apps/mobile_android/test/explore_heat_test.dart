import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart' as cm;
import 'package:flutter/material.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../lib/l10n/gen/app_localizations.dart';
import '../lib/local_run_store.dart';
import '../lib/map_browse.dart';
import '../lib/preferences.dart';
import '../lib/screens/explore_screen.dart';
import 'pump_until.dart';
import 'supabase_test_init.dart';

// Explore's Heat layer (issue #1558): everyone's heat per view or, signed
// in, the runner's own tracks; club pins behind a switch; and no Heat read
// that fails takes another layer with it.

class _Api extends ApiClient {
  _Api({
    this.signedIn = true,
    this.failHeat = false,
    this.failClubs = false,
    this.failRuns = false,
    this.runs = const [],
  });

  final bool signedIn;
  final bool failHeat;
  final bool failClubs;
  bool failRuns;
  final List<cm.Run> runs;
  int heatReads = 0;
  int clubReads = 0;
  int runReads = 0;

  @override
  String? get userId => signedIn ? 'u1' : null;

  @override
  Future<List<cm.HeatmapPoint>> fetchHeatmapPoints({
    required double minLng,
    required double minLat,
    required double maxLng,
    required double maxLat,
    int maxPoints = 5000,
  }) async {
    heatReads++;
    if (failHeat) throw StateError('offline');
    return const [cm.HeatmapPoint(lat: 20, lng: 0)];
  }

  @override
  Future<List<cm.ClubPin>> fetchClubsInBbox({
    required double minLng,
    required double minLat,
    required double maxLng,
    required double maxLat,
    int limit = 100,
  }) async {
    clubReads++;
    if (failClubs) throw StateError('offline');
    return const [
      cm.ClubPin(id: 'c1', name: 'Harbour Harriers', memberCount: 12, lat: 20, lng: 1),
    ];
  }

  @override
  Future<List<cm.Run>> getRuns({int limit = 50, DateTime? before}) async {
    runReads++;
    if (failRuns) throw StateError('offline');
    return runs;
  }

  @override
  Future<List<cm.Waypoint>> fetchTrackByPath(String path) async => const [
        cm.Waypoint(lat: 20, lng: 0),
        cm.Waypoint(lat: 20.001, lng: 0.001),
      ];

  @override
  Future<List<cm.Route>> fetchBookmarkedRoutes({int limit = 200}) async =>
      const [];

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
  }) async =>
      const [
        cm.DiscoverableRoutePin(
          id: 'a',
          name: 'Alpha',
          featured: false,
          distanceM: 12500,
          surface: 'trail',
          runCount: 3,
          lat: 20,
          lng: 0,
        ),
      ];

  @override
  Future<List<cm.ExploreNearestHit>> fetchExploreNearest({
    required double lat,
    required double lng,
    List<String> layers = const ['routes', 'races'],
    String filter = 'popular',
    double? distMin,
    double? distMax,
  }) async =>
      const [];
}

cm.Run _run(String id) => cm.Run(
      id: id,
      startedAt: DateTime.utc(2026, 6, 1),
      duration: const Duration(minutes: 30),
      distanceMetres: 5000,
      track: const [],
      source: cm.RunSource.app,
      metadata: {'track_url': 'u1/$id.json.gz'},
    );

class _Store extends LocalRunStore {
  _Store(this._runs);

  final List<cm.Run> _runs;

  @override
  List<cm.Run> get runs => _runs;
}

Future<void> _pump(WidgetTester tester, ApiClient api,
    {List<MapLayerId> layers = const [MapLayerId.heat],
    LocalRunStore? runStore}) async {
  SharedPreferences.setMockInitialValues({});
  final prefs = Preferences();
  await prefs.init();
  tester.view.physicalSize = const Size(412, 915);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: ExploreScreen(
      apiClient: api,
      preferences: prefs,
      runStore: runStore,
      initialLayers: layers,
      quietFixes: () => const Stream.empty(),
    ),
  ));
}

Future<void> _settle(WidgetTester tester, Finder what, String describe) =>
    pumpUntil(tester, () => what.evaluate().isNotEmpty, describe: describe);

Future<void> _openFilters(WidgetTester tester) async {
  await tester.tap(find.byKey(const ValueKey('explore-filters')));
  await tester.pumpAndSettle();
}

const _popular = ValueKey('explore-heat-popular');
const _mine = ValueKey('explore-heat-mine');
const _sourceMine = ValueKey('explore-heat-source-mine');
const _clubsSwitch = ValueKey('explore-heat-clubs-switch');

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    dotenv.loadFromString(isOptional: true);
    await initializeTestSupabase();
  });

  testWidgets('Heat is a switch in Filters with its note; on, it draws '
      "everyone's heat for the view and the bar names it", (tester) async {
    final api = _Api();
    await _pump(tester, api, layers: const [MapLayerId.routes]);
    await _settle(tester, find.byKey(const ValueKey('explore-pin-a')), 'the route pin');
    expect(find.byKey(_popular), findsNothing);
    expect(api.heatReads, 0);

    await _openFilters(tester);
    expect(find.text('Where people run most'), findsOneWidget);
    expect(find.byKey(_clubsSwitch), findsNothing);
    await tester.ensureVisible(find.byKey(const ValueKey('map-layer-heat')));
    await tester.tap(find.byKey(const ValueKey('map-layer-heat')));
    await tester.pumpAndSettle();
    expect(find.byKey(_clubsSwitch), findsOneWidget);
    expect(find.byKey(_popular), findsOneWidget);
    expect(api.heatReads, 1);
    expect(api.clubReads, 0);
    expect(find.text('Routes · Heat'), findsWidgets);
  });

  testWidgets("signed in, Heat from offers Where you've run: it reads the "
      "runner's own tracks once, draws them and says how many", (tester) async {
    final api = _Api(runs: [_run('r1'), _run('r2')]);
    await _pump(tester, api);
    await _settle(tester, find.byKey(_popular), "everyone's heat");

    await _openFilters(tester);
    await tester.ensureVisible(find.byKey(_sourceMine));
    await tester.tap(find.byKey(_sourceMine));
    await tester.pumpAndSettle();
    Navigator.of(tester.element(find.byKey(_sourceMine))).pop();
    await tester.pumpAndSettle();

    expect(find.byKey(_mine), findsOneWidget);
    expect(find.byKey(_popular), findsNothing);
    expect(find.byKey(const ValueKey('explore-heat-mine-summary')), findsOneWidget);
    expect(api.runReads, 1);
  });

  testWidgets('a runner with no mapped runs is told so, not shown an empty map',
      (tester) async {
    final api = _Api();
    await _pump(tester, api);
    await _settle(tester, find.byKey(_popular), "everyone's heat");
    await _openFilters(tester);
    await tester.ensureVisible(find.byKey(_sourceMine));
    await tester.tap(find.byKey(_sourceMine));
    await tester.pumpAndSettle();
    Navigator.of(tester.element(find.byKey(_sourceMine))).pop();
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('explore-heat-mine-empty')), findsOneWidget);
    expect(find.byKey(_mine), findsNothing);
  });

  testWidgets("a failed read of the runner's runs is a note with Retry, and "
      'the route pins stay drawn', (tester) async {
    final api = _Api(failRuns: true, runs: [_run('r1')]);
    await _pump(tester, api,
        layers: const [MapLayerId.routes, MapLayerId.heat]);
    await _settle(tester, find.byKey(const ValueKey('explore-pin-a')), 'the route pin');
    await _openFilters(tester);
    await tester.ensureVisible(find.byKey(_sourceMine));
    await tester.tap(find.byKey(_sourceMine));
    await tester.pumpAndSettle();
    Navigator.of(tester.element(find.byKey(_sourceMine))).pop();
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('explore-heat-mine-failed')), findsOneWidget);
    expect(find.byKey(const ValueKey('explore-pin-a')), findsOneWidget);
    expect(find.byKey(const ValueKey('explore-load-failed')), findsNothing);

    api.failRuns = false;
    await tester.ensureVisible(find.byKey(const ValueKey('explore-heat-mine-retry')));
    await tester.tap(find.byKey(const ValueKey('explore-heat-mine-retry')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('explore-heat-mine-summary')), findsOneWidget);
    expect(find.byKey(_mine), findsOneWidget);
  });

  testWidgets("signed out, Heat is everyone's and Filters offers no source",
      (tester) async {
    final api = _Api(signedIn: false);
    await _pump(tester, api);
    await _settle(tester, find.byKey(_popular), "everyone's heat");
    await _openFilters(tester);
    expect(find.byKey(_clubsSwitch), findsOneWidget);
    expect(find.byKey(_sourceMine), findsNothing);
    expect(find.text('Heat from'), findsNothing);
    expect(api.runReads, 0);
  });

  testWidgets("signed out with a run on this device, Where you've run is "
      'offered and draws it without asking the server', (tester) async {
    final api = _Api(signedIn: false);
    final local = cm.Run(
      id: 'local-1',
      startedAt: DateTime.utc(2026, 6, 1),
      duration: const Duration(minutes: 30),
      distanceMetres: 5000,
      track: const [
        cm.Waypoint(lat: 20, lng: 0),
        cm.Waypoint(lat: 20.001, lng: 0.001),
      ],
      source: cm.RunSource.app,
    );
    await _pump(tester, api, runStore: _Store([local]));
    await _settle(tester, find.byKey(_popular), "everyone's heat");
    await _openFilters(tester);
    await tester.ensureVisible(find.byKey(_sourceMine));
    await tester.tap(find.byKey(_sourceMine));
    await tester.pumpAndSettle();
    Navigator.of(tester.element(find.byKey(_sourceMine))).pop();
    await tester.pumpAndSettle();
    expect(find.byKey(_mine), findsOneWidget);
    expect(find.byKey(const ValueKey('explore-heat-mine-summary')), findsOneWidget);
    expect(api.runReads, 0);
  });

  testWidgets("signed in with a run on this device, a failed read of the "
      "synced runs still draws the device's own", (tester) async {
    final api = _Api(failRuns: true);
    final local = cm.Run(
      id: 'local-1',
      startedAt: DateTime.utc(2026, 6, 1),
      duration: const Duration(minutes: 30),
      distanceMetres: 5000,
      track: const [
        cm.Waypoint(lat: 20, lng: 0),
        cm.Waypoint(lat: 20.001, lng: 0.001),
      ],
      source: cm.RunSource.app,
    );
    await _pump(tester, api, runStore: _Store([local]));
    await _settle(tester, find.byKey(_popular), "everyone's heat");
    await _openFilters(tester);
    await tester.ensureVisible(find.byKey(_sourceMine));
    await tester.tap(find.byKey(_sourceMine));
    await tester.pumpAndSettle();
    Navigator.of(tester.element(find.byKey(_sourceMine))).pop();
    await tester.pumpAndSettle();
    expect(find.byKey(_mine), findsOneWidget);
    expect(find.byKey(const ValueKey('explore-heat-mine-summary')), findsOneWidget);
    expect(find.byKey(const ValueKey('explore-heat-mine-failed')), findsNothing);
  });

  testWidgets('the Clubs switch draws the club pins of the view',
      (tester) async {
    final api = _Api();
    await _pump(tester, api);
    await _settle(tester, find.byKey(_popular), "everyone's heat");
    expect(api.clubReads, 0);
    await _openFilters(tester);
    await tester.ensureVisible(find.byKey(_clubsSwitch));
    await tester.tap(find.byKey(_clubsSwitch));
    await tester.pumpAndSettle();
    expect(api.clubReads, 1);
    expect(find.byKey(const ValueKey('explore-club-c1')), findsOneWidget);
    expect(find.bySemanticsLabel('Harbour Harriers'), findsOneWidget);
  });

  testWidgets('failed heat and club reads leave the routes drawn and counted, '
      'with no failed note', (tester) async {
    final api = _Api(failHeat: true, failClubs: true);
    await _pump(tester, api,
        layers: const [MapLayerId.routes, MapLayerId.heat]);
    await _settle(tester, find.byKey(const ValueKey('explore-pin-a')), 'the route pin');
    await _openFilters(tester);
    await tester.ensureVisible(find.byKey(_clubsSwitch));
    await tester.tap(find.byKey(_clubsSwitch));
    await tester.pumpAndSettle();
    expect(api.heatReads, greaterThan(0));
    expect(api.clubReads, 1);
    expect(find.byKey(_popular), findsNothing);
    expect(find.byKey(const ValueKey('explore-pin-a')), findsOneWidget);
    expect(find.text('1 in view'), findsOneWidget);
    expect(find.byKey(const ValueKey('explore-load-failed')), findsNothing);
  });
}
