import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart';
import 'package:flutter/material.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_map/flutter_map.dart' show FlutterMap, MarkerLayer;
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart' show Position;
import 'package:latlong2/latlong.dart' show LatLng;
import 'package:shared_preferences/shared_preferences.dart';

import '../lib/l10n/gen/app_localizations.dart';
import 'package:ui_kit/ui_kit.dart' show EmptyState, PageHeading;

import '../lib/fitness_surface_requests.dart';
import '../lib/screens/global_segments_screen.dart';
import '../lib/screens/park_courses_screen.dart';
import '../lib/screens/parks_screen.dart';
import '../lib/screens/races_screen.dart';
import '../lib/routes_views.dart';
import '../lib/widgets/explore_segments_map.dart' show segmentPinNearView;
import '../lib/widgets/track_preview.dart';
import '../lib/widgets/verified_effort_badge.dart';
import 'pump_until.dart';
import 'supabase_test_init.dart';
import 'worst_case_layout.dart';

GlobalSegmentRow _segment({
  required String id,
  required String name,
  String surface = 'road',
  String? region,
  double distanceM = 1200,
  double? elevationM = 12,
  String? description,
  List<Map<String, dynamic>> waypoints = const [],
}) =>
    GlobalSegmentRow(
      id: id,
      name: name,
      description: description,
      waypoints: waypoints,
      distanceM: distanceM,
      elevationM: elevationM,
      surface: surface,
      region: region,
      isActive: true,
      createdAt: DateTime.parse('2026-01-01T00:00:00Z'),
    );

final _catalogue = [
  _segment(
    id: 'a',
    name: 'Champs-Élysées Sprint',
    region: 'Paris, FR',
    distanceM: 2135,
    elevationM: 0,
    waypoints: const [
      {'lat': 48.8698, 'lng': 2.3075},
      {'lat': 48.8738, 'lng': 2.2950},
    ],
  ),
  _segment(
    id: 'b',
    name: 'Harlem Hill',
    region: 'New York, US',
    surface: 'trail',
    distanceM: 857,
    elevationM: 18,
    waypoints: const [
      {'lat': 40.7967, 'lng': -73.9530},
      {'lat': 40.7990, 'lng': -73.9555},
    ],
  ),
];

/// A catalogue row as the explore read answers it: its stored preview, here
/// the row's line as `{line: [[lat, lng], ...]}`, never the line itself.
GlobalSegmentSummary _summaryOf(GlobalSegmentRow s) => GlobalSegmentSummary(
      id: s.id,
      name: s.name,
      surface: s.surface,
      region: s.region,
      distanceM: s.distanceM,
      elevationM: s.elevationM,
      preview: s.waypoints.isEmpty
          ? null
          : {
              'line': [
                for (final w in s.waypoints) [w['lat'], w['lng']],
              ],
            },
    );

/// Serves summaries it was handed, so a test can give a segment a preview
/// that differs from its line, or a catalogue past the old 500-row cap.
class _SummaryApi extends _CatalogueApi {
  _SummaryApi(this.summaries, [List<GlobalSegmentRow> rows = const []])
      : super(rows);

  final List<GlobalSegmentSummary> summaries;

  @override
  Future<List<GlobalSegmentSummary>> fetchGlobalSegmentSummaries() async =>
      summaries;
}

class _CatalogueApi extends ApiClient {
  _CatalogueApi(
    this.segments, {
    this.viewer = 'viewer-1',
    this.credit,
    this.parkCourse = false,
  });

  final List<GlobalSegmentRow> segments;
  final String? viewer;

  /// The park course credit (`park_courses.attribution`) every segment
  /// reads as; null for a segment no park course is built on.
  final String? credit;

  /// The park course every segment is built on, carrying [credit]; null for
  /// none.
  final bool parkCourse;

  @override
  Future<({ParkListing park, ParkCourseListing course})?>
      fetchParkCourseForSegment(String segmentId) async {
    if (!parkCourse && credit == null) return null;
    final segment = segments.firstWhere((s) => s.id == segmentId);
    final created = DateTime.parse('2026-01-01T00:00:00Z');
    return (
      park: ParkListing(
        park: ParkRow(
          id: 'p1',
          slug: 'beaver-lake',
          name: 'Beaver Lake Park',
          kind: 'park',
          agency: 'state',
          regionCode: 'US-VA',
          countryCode: 'US',
          timezone: 'America/New_York',
          isActive: true,
          createdAt: created,
        ),
        season: 2026,
        month: 11,
      ),
      course: ParkCourseListing(
        course: ParkCourseRow(
          id: 'c1',
          parkId: 'p1',
          globalSegmentId: segmentId,
          slug: 'loop',
          courseShape: 'loop',
          status: 'open',
          geometrySource: 'osm',
          checkpoints: const [],
          seasonalClosures: const [],
          seasonOpenEnded: false,
          attribution: credit,
          createdAt: created,
        ),
        segment: segment,
      ),
    );
  }

  @override
  String? get userId => viewer;

  /// The ids the detail screen read whole, in order.
  final List<String> opened = [];

  @override
  Future<List<GlobalSegmentSummary>> fetchGlobalSegmentSummaries() async =>
      [for (final s in segments) _summaryOf(s)];

  @override
  Future<GlobalSegmentRow?> fetchGlobalSegment(String id) async {
    opened.add(id);
    return segments.where((s) => s.id == id).firstOrNull;
  }

  @override
  Future<List<GlobalSegmentLeaderboardEntry>> fetchGlobalSegmentLeaderboard(
    String segmentId, {
    String? gender,
    String? ageBand,
    String? clubId,
    int? season,
    int? month,
    int limit = 50,
  }) async =>
      const [];
}

class _NoParksApi extends _CatalogueApi {
  _NoParksApi() : super(const []);

  @override
  Future<List<ParkListing>> fetchParks() async => const [];
}

class _ThrowingCatalogueApi extends ApiClient {
  @override
  String? get userId => 'viewer-1';

  @override
  Future<List<GlobalSegmentSummary>> fetchGlobalSegmentSummaries() async =>
      throw StateError('catalogue network down');
}

class _BoardApi extends _CatalogueApi {
  _BoardApi(super.segments, this.board);

  final List<GlobalSegmentLeaderboardEntry> board;

  @override
  Future<List<GlobalSegmentLeaderboardEntry>> fetchGlobalSegmentLeaderboard(
    String segmentId, {
    String? gender,
    String? ageBand,
    String? clubId,
    int? season,
    int? month,
    int limit = 50,
  }) async =>
      board;
}

class _ZoneNoteApi extends _CatalogueApi {
  _ZoneNoteApi(super.segments, {required this.hasZone});

  final bool hasZone;
  int asked = 0;

  @override
  Future<bool> globalSegmentHasZoneEfforts(String segmentId) async {
    asked++;
    return hasZone;
  }
}

GlobalSegmentRow _gatedSegment(String id) => GlobalSegmentRow(
      id: id,
      name: 'Harlem Hill',
      waypoints: const [],
      distanceM: 857,
      surface: 'road',
      isActive: true,
      createdAt: DateTime.parse('2026-01-01T00:00:00Z'),
      startGateLat: 40.79,
      startGateLng: -73.95,
      startGateBearingDeg: 0,
      startGateHalfWidthM: 15,
      startGateSource: 'derived',
      endGateLat: 40.8,
      endGateLng: -73.95,
      endGateBearingDeg: 0,
      endGateHalfWidthM: 15,
      endGateSource: 'derived',
    );

const _oldMatchNote = 'Some older efforts were measured the old way, by '
    'passing near the start and finish rather than crossing the lines. Each is '
    're-measured the next time its runner opens the run.';

class _ThrowingBoardApi extends _CatalogueApi {
  _ThrowingBoardApi(super.segments);

  @override
  Future<List<GlobalSegmentLeaderboardEntry>> fetchGlobalSegmentLeaderboard(
    String segmentId, {
    String? gender,
    String? ageBand,
    String? clubId,
    int? season,
    int? month,
    int limit = 50,
  }) async =>
      throw StateError('leaderboard network down');
}

GlobalSegmentLeaderboardEntry _entry(
  String userId,
  String name,
  int rank, {
  bool verified = false,
}) =>
    GlobalSegmentLeaderboardEntry(
      effort: GlobalSegmentEffortRow(
        id: 'e-$userId',
        globalSegmentId: 'a',
        runId: 'r-$userId',
        userId: userId,
        timeSeconds: 300.0 + rank,
        startedAt: DateTime.parse('2026-02-01T00:00:00Z'),
        createdAt: DateTime.parse('2026-02-01T00:00:00Z'),
        matchedBy: 'zone',
        state: 'ok',
      ),
      athlete: PublicProfile(id: userId, displayName: name),
      rank: rank,
      verified: verified,
    );

Widget _host(Widget child) => MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: child,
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

void main() {
  setUpAll(_ensureEnvironment);

  // Explore segments is map first (decisions § 2611): every segment on the
  // map with its start pin, a tapped one as a card, the segments in view as
  // a list page of their own.
  group('GlobalSegmentsScreen — browse', () {
    Future<void> settle(WidgetTester tester) => pumpUntil(
          tester,
          () => find.byKey(const ValueKey('explore-segment-pin-a')).evaluate().isNotEmpty,
          describe: 'the catalogue on the map',
        );

    Future<void> openList(WidgetTester tester) async {
      await tester.tap(find.byKey(const ValueKey('explore-list-pill')));
      await pumpUntil(tester,
          () => find.byKey(const ValueKey('explore-list-page')).evaluate().isNotEmpty,
          describe: 'the list page');
      await tester.pump(const Duration(milliseconds: 500));
    }

    worstCaseTestWidgets('a segment card on the map', (tester, locale) async {
      await tester.pumpWidget(worstCaseApp(
        locale: locale,
        home: GlobalSegmentsScreen(api: _CatalogueApi(_catalogue)),
      ));
      await settle(tester);
      expectNoOverflow(tester, 'Explore segments at rest');
      tester
          .widget<GestureDetector>(
              find.byKey(const ValueKey('explore-segment-pin-a')))
          .onTap!();
      await tester.pump();
      expect(find.byKey(const ValueKey('explore-card-name')), findsOneWidget);
    });

    worstCaseTestWidgets('the list of segments in view', (tester, locale) async {
      await tester.pumpWidget(worstCaseApp(
        locale: locale,
        home: GlobalSegmentsScreen(api: _CatalogueApi(_catalogue)),
      ));
      await settle(tester);
      await openList(tester);
      expect(find.byKey(const ValueKey('segment-list-card-a')), findsOneWidget);
    });

    testWidgets('the map draws every segment; List counts them and its page '
        'shows one card per segment with its region', (tester) async {
      await tester.pumpWidget(_host(GlobalSegmentsScreen(api: _CatalogueApi(_catalogue))));
      await settle(tester);
      expect(find.byKey(const ValueKey('explore-segment-pin-b')), findsOneWidget);
      expect(find.text('List · 2 segments'), findsOneWidget);
      await openList(tester);
      expect(find.text('Segments on the map'), findsWidgets);
      expect(find.text('Champs-Élysées Sprint'), findsOneWidget);
      expect(find.text('Paris, FR'), findsOneWidget);
      expect(find.text('Harlem Hill'), findsOneWidget);
    });

    testWidgets('the list search folds accents and says when nothing matches',
        (tester) async {
      await tester.pumpWidget(_host(GlobalSegmentsScreen(api: _CatalogueApi(_catalogue))));
      await settle(tester);
      await openList(tester);
      await tester.enterText(find.byType(TextField), 'elysees');
      await tester.pump();
      expect(find.text('Champs-Élysées Sprint'), findsOneWidget);
      expect(find.text('Harlem Hill'), findsNothing);
      await tester.enterText(find.byType(TextField), 'nowhere at all');
      await tester.pump();
      expect(find.text('No segments here'), findsOneWidget);
    });

    testWidgets('a tapped pin opens a card; Details opens the segment',
        (tester) async {
      await tester.pumpWidget(_host(GlobalSegmentsScreen(api: _CatalogueApi(_catalogue))));
      await settle(tester);
      await tester.tap(find.byKey(const ValueKey('explore-segment-pin-b')));
      await tester.pump();
      expect(tester.widget<Text>(find.byKey(const ValueKey('explore-card-name'))).data,
          'Harlem Hill');
      expect(find.text('New York, US'), findsOneWidget);
      expect(find.byKey(const ValueKey('explore-list-pill')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('explore-card-details')));
      await pumpUntil(tester,
          () => find.text('Elevation gain').evaluate().isNotEmpty,
          describe: 'the segment page');
      expect(find.byType(GlobalSegmentDetailScreen), findsOneWidget);
    });

    testWidgets('a list card returns to the map with that segment open',
        (tester) async {
      await tester.pumpWidget(_host(GlobalSegmentsScreen(api: _CatalogueApi(_catalogue))));
      await settle(tester);
      await openList(tester);
      await tester.tap(find.byKey(const ValueKey('segment-list-card-a')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.byKey(const ValueKey('explore-list-page')), findsNothing);
      expect(tester.widget<Text>(find.byKey(const ValueKey('explore-card-name'))).data,
          'Champs-Élysées Sprint');
    });

    testWidgets('the surface filter narrows the map and the count',
        (tester) async {
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(_host(GlobalSegmentsScreen(api: _CatalogueApi(_catalogue))));
      await settle(tester);
      await tester.tap(find.byTooltip('Filters'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      await tester.tap(find.widgetWithText(ChoiceChip, 'Trail'));
      await tester.pump();
      expect(tester.widget<ChoiceChip>(find.widgetWithText(ChoiceChip, 'Trail')).selected,
          isTrue);
      await tester.tap(find.text('Done'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.byKey(const ValueKey('explore-segment-pin-a')), findsNothing);
      expect(find.byKey(const ValueKey('explore-segment-pin-b')), findsOneWidget);
    });

    testWidgets('the map and list draw each segment from its preview, and '
        'only the opened segment is read whole', (tester) async {
      // Decisions § 2728: the explore read carries a 60-point preview, never
      // the line; the detail screen reads the one segment it opens.
      final api = _SummaryApi([
        GlobalSegmentSummary(
          id: 'b',
          name: 'Harlem Hill',
          surface: 'trail',
          region: 'New York, US',
          distanceM: 857,
          preview: const {
            'line': [
              [40.7967, -73.9530],
              [40.7980, -73.9540],
              [40.7990, -73.9555],
            ],
            'box': [40.7967, -73.9555, 40.7990, -73.9530],
          },
        ),
        const GlobalSegmentSummary(
          id: 'none',
          name: 'No preview',
          surface: 'road',
          distanceM: 100,
        ),
      ], _catalogue);
      await tester.pumpWidget(_host(GlobalSegmentsScreen(api: api)));
      await pumpUntil(
          tester,
          () => find
              .byKey(const ValueKey('explore-segment-pin-b'))
              .evaluate()
              .isNotEmpty,
          describe: 'the catalogue on the map');
      expect(find.byKey(const ValueKey('explore-segment-pin-none')),
          findsNothing, reason: 'a segment with no preview has no pin');
      expect(api.opened, isEmpty, reason: 'browsing reads no line');
      await openList(tester);
      final thumb = tester.widget<TrackPreview>(find.descendant(
        of: find.byKey(const ValueKey('segment-list-card-b')),
        matching: find.byType(TrackPreview),
      ));
      expect([for (final p in thumb.points) (p.lat, p.lng)], [
        (40.7967, -73.9530),
        (40.7980, -73.9540),
        (40.7990, -73.9555),
      ]);
      await tester.tap(find.byKey(const ValueKey('segment-list-card-b')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      await tester.tap(find.byKey(const ValueKey('explore-card-details')));
      await pumpUntil(tester,
          () => find.text('Elevation gain').evaluate().isNotEmpty,
          describe: 'the segment page');
      expect(api.opened, ['b']);
    });

    testWidgets('a catalogue past the old 500-row cap is listed whole',
        (tester) async {
      const count = 620;
      final api = _SummaryApi([
        for (var i = 0; i < count; i++)
          GlobalSegmentSummary(
            id: 's$i',
            name: 'Segment $i',
            surface: 'trail',
            distanceM: 1000,
            preview: {
              'line': [
                [10 + i * 0.05, 20.0],
                [10 + i * 0.05, 20.01],
              ],
            },
          ),
      ]);
      await tester.pumpWidget(_host(GlobalSegmentsScreen(api: api)));
      await pumpUntil(
          tester,
          () => find.text('List · $count segments').evaluate().isNotEmpty,
          describe: 'every segment counted');
    });

    GlobalSegmentSummary gridSegment(String id, double lat, double lng) =>
        GlobalSegmentSummary(
          id: id,
          name: 'Segment $id',
          surface: 'trail',
          distanceM: 1000,
          preview: {
            'line': [
              [lat, lng],
              [lat, lng + 0.01],
            ],
          },
        );

    test('a segment takes part in clustering within one map of the screen',
        () {
      const size = Size(360, 640);
      expect(segmentPinNearView(const Offset(180, 320), size), isTrue);
      expect(segmentPinNearView(const Offset(-360, -640), size), isTrue);
      expect(segmentPinNearView(const Offset(720, 1280), size), isTrue);
      expect(segmentPinNearView(const Offset(-361, 320), size), isFalse);
      expect(segmentPinNearView(const Offset(721, 320), size), isFalse);
      expect(segmentPinNearView(const Offset(180, -641), size), isFalse);
      expect(segmentPinNearView(const Offset(180, 1281), size), isFalse);
    });

    testWidgets('zoomed in on a catalogue of 2,500 segments, only the segments '
        'near the view are clustered and marked (decisions § 2756)',
        (tester) async {
      // A degree apart on a 50 x 50 grid: at zoom 9 a degree is ~364 dp, so
      // no two pins cluster and every segment clustered would be a marker of
      // its own. Within a map of the screen there are a few dozen at most.
      final api = _SummaryApi([
        for (var i = 0; i < 50; i++)
          for (var j = 0; j < 50; j++)
            gridSegment('g$i-$j', 10.0 + i * 0.8, -100.0 + j),
      ]);
      await tester.pumpWidget(_host(GlobalSegmentsScreen(api: api)));
      await pumpUntil(
          tester,
          () => find.text('List · 2500 segments').evaluate().isNotEmpty,
          describe: 'the catalogue on the map');
      tester
          .widget<FlutterMap>(
              find.byKey(const ValueKey('explore-segments-map')))
          .mapController!
          .move(const LatLng(30, -75), 9);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      final layer = tester.widget<MarkerLayer>(
          find.byKey(const ValueKey('explore-segment-pins')));
      expect(layer.markers.length, inInclusiveRange(1, 60));
      expect(find.byKey(const ValueKey('explore-segment-pin-g25-25')),
          findsOneWidget);
    });

    testWidgets('the list of 1,500 segments in view builds only the cards near '
        'the screen (decisions § 2756)', (tester) async {
      const count = 1500;
      final api = _SummaryApi([
        for (var i = 0; i < count; i++) gridSegment('s$i', 40 + i * 0.001, -74),
      ]);
      await tester.pumpWidget(_host(GlobalSegmentsScreen(api: api)));
      await pumpUntil(
          tester,
          () => find.text('List · $count segments').evaluate().isNotEmpty,
          describe: 'every segment in view');
      await openList(tester);
      expect(find.byType(TrackPreview).evaluate().length, lessThan(30),
          reason: 'a thumbnail is drawn only for a card near the screen');
    });

    testWidgets('a failed catalogue load offers a retry over the map',
        (tester) async {
      await tester.pumpWidget(_host(GlobalSegmentsScreen(api: _ThrowingCatalogueApi())));
      await pumpUntil(tester, () => find.text('Retry').evaluate().isNotEmpty,
          describe: 'the retry');
      expect(find.byKey(const ValueKey('explore-segments-map')), findsOneWidget);
      expect(find.byType(EmptyState), findsNothing);
    });

    testWidgets('the zoom pair steps the map, and Locate marks the place '
        'without zooming out', (tester) async {
      await tester.pumpWidget(_host(GlobalSegmentsScreen(
        api: _CatalogueApi(_catalogue),
        locate: () async => Position(
          latitude: 35.9,
          longitude: -78.7,
          timestamp: DateTime.utc(2026),
          accuracy: 10,
          altitude: 0,
          altitudeAccuracy: 0,
          heading: 0,
          headingAccuracy: 0,
          speed: 0,
          speedAccuracy: 0,
        ),
      )));
      await settle(tester);
      final map =
          tester.widget<FlutterMap>(find.byType(FlutterMap)).mapController!;
      final framed = map.camera.zoom;
      await tester.tap(find.byKey(const Key('segments-zoom-in')));
      await tester.pump();
      expect(map.camera.zoom, closeTo(framed + 1, 0.001));
      await tester.tap(find.byKey(const Key('segments-zoom-out')));
      await tester.pump();
      expect(map.camera.zoom, closeTo(framed, 0.001));
      for (var i = 0; i < 16; i++) {
        await tester.tap(find.byKey(const Key('segments-zoom-in')));
        await tester.pump();
      }
      final before = map.camera.zoom;
      expect(before, greaterThan(12));
      expect(find.byKey(const ValueKey('segments-reader-place')), findsNothing);
      await tester.tap(find.byKey(const Key('segments-locate')));
      await pumpUntil(
        tester,
        () => find
            .byKey(const ValueKey('segments-reader-place'))
            .evaluate()
            .isNotEmpty,
        describe: 'the reader place dot',
      );
      // Closer in than a locate's own zoom, so it stays where it was.
      expect(map.camera.zoom, before);
      expect(map.camera.center.latitude, closeTo(35.9, 0.0001));
      expect(map.camera.center.longitude, closeTo(-78.7, 0.0001));
      await tester.pump(const Duration(milliseconds: 300));
    });

    testWidgets('a chrome puts the view menu on the map', (tester) async {
      await tester.pumpWidget(_host(GlobalSegmentsScreen(
        api: _CatalogueApi(_catalogue),
        chrome: const RoutesExploreChrome(menu: Text('Explore segments')),
      )));
      await settle(tester);
      expect(find.text('Explore segments'), findsOneWidget);
    });

    testWidgets('the empty catalogue points to the Courses view of Races & '
        'courses', (tester) async {
      await tester.pumpWidget(_host(GlobalSegmentsScreen(api: _NoParksApi())));
      await pumpUntil(tester, () => find.byType(EmptyState).evaluate().isNotEmpty,
          describe: 'the empty state');
      await tester.tap(find.descendant(
          of: find.byType(EmptyState), matching: find.text('Park courses')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byType(ParksScreen), findsNothing);
      expect(tester.widget<RacesScreen>(find.byType(RacesScreen)).initialShow,
          RacesShow.courses);
    });

    testWidgets('with a shell listening, Park courses asks it for Races & '
        'courses on Courses and pushes nothing', (tester) async {
      final drained = <FitnessSurfaceRequest?>[];
      void shell() => drained.add(fitnessSurfaceRequests.take());
      fitnessSurfaceRequests.addListener(shell);
      addTearDown(() => fitnessSurfaceRequests.removeListener(shell));
      await tester.pumpWidget(_host(GlobalSegmentsScreen(api: _NoParksApi())));
      await tester.pump();
      await tester.tap(find.byKey(const Key('segments-parks-link')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(drained, [
        (tab: FitnessTab.races, racesShow: RacesShow.courses, routesShow: null),
      ]);
      expect(find.byType(RacesScreen), findsNothing);
    });

    testWidgets('a signed-out viewer still browses the world-readable catalogue',
        (tester) async {
      await tester.pumpWidget(
        _host(GlobalSegmentsScreen(api: _CatalogueApi(_catalogue, viewer: null))),
      );
      await settle(tester);
      expect(find.byKey(const ValueKey('explore-segment-pin-b')), findsOneWidget);
    });
  });

  group('GlobalSegmentDetailScreen', () {
    testWidgets('renders the segment stats and description', (tester) async {
      final api = _CatalogueApi([
        _segment(
          id: 'a',
          name: 'Harlem Hill',
          region: 'New York, US',
          distanceM: 857,
          elevationM: 18,
          description: 'The classic north-end climb.',
        ),
      ]);
      await tester.pumpWidget(
        _host(GlobalSegmentDetailScreen(api: api, segmentId: 'a')),
      );
      await tester.pumpAndSettle();
      expect(find.widgetWithText(PageHeading, 'Harlem Hill'), findsOneWidget);
      expect(find.text('The classic north-end climb.'), findsOneWidget);
      expect(find.byKey(const Key('help-how-this-works')), findsOneWidget);
      expect(find.text('Distance'), findsOneWidget);
      expect(find.text('Elevation gain'), findsOneWidget);
      expect(find.text('Road'), findsOneWidget);
    });

    testWidgets(
        'a park course segment shows its credit once, beside a description '
        'that no longer carries it', (tester) async {
      final api = _CatalogueApi(
        [_segment(id: 'a', name: 'Beaver Lake Trail', description: 'Run it clockwise.')],
        credit: '© OpenStreetMap contributors (ODbL); elevation: USGS 3DEP',
      );
      await tester.pumpWidget(
        _host(GlobalSegmentDetailScreen(api: api, segmentId: 'a')),
      );
      await tester.pumpAndSettle();
      expect(find.text('Run it clockwise.'), findsOneWidget);
      expect(
        find.text('© OpenStreetMap contributors (ODbL); elevation: USGS 3DEP'),
        findsOneWidget,
      );
      expect(find.byKey(const Key('segment-course-credit')), findsOneWidget);
    });

    testWidgets('a park course segment links to its course page',
        (tester) async {
      final api = _CatalogueApi(
        [_segment(id: 'a', name: 'Beaver Lake Trail')],
        parkCourse: true,
      );
      await tester.pumpWidget(
        _host(GlobalSegmentDetailScreen(api: api, segmentId: 'a')),
      );
      await tester.pumpAndSettle();
      final link = find.byKey(const Key('segment-park-course-link'));
      expect(
          find.descendant(
              of: link, matching: find.text('Park course at Beaver Lake Park')),
          findsOneWidget);
      expect(find.byKey(const Key('segment-course-credit')), findsNothing);
      await tester.ensureVisible(link);
      await tester.tap(link);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byType(ParkCourseScreen), findsOneWidget);
    });

    testWidgets('a segment no park course is built on shows no credit',
        (tester) async {
      final api = _CatalogueApi([_segment(id: 'a', name: 'Harlem Hill')]);
      await tester.pumpWidget(
        _host(GlobalSegmentDetailScreen(api: api, segmentId: 'a')),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('segment-course-credit')), findsNothing);
      expect(find.byKey(const Key('segment-park-course-link')), findsNothing);
    });

    testWidgets('a segment with geometry lays its preview out in a bounded box',
        (tester) async {
      final api = _CatalogueApi([
        _segment(
          id: 'a',
          name: 'Harlem Hill',
          waypoints: const [
            {'lat': 40.7963, 'lng': -73.9582},
            {'lat': 40.7988, 'lng': -73.9575},
          ],
        ),
      ]);
      await tester.pumpWidget(
        _host(GlobalSegmentDetailScreen(api: api, segmentId: 'a')),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.byType(AspectRatio), findsOneWidget);
    });

    testWidgets('an unknown or retired segment renders the not-found state',
        (tester) async {
      await tester.pumpWidget(
        _host(GlobalSegmentDetailScreen(api: _CatalogueApi(const []), segmentId: 'gone')),
      );
      await tester.pumpAndSettle();
      expect(
        find.descendant(
            of: find.byType(EmptyState),
            matching: find.text('Segment not found')),
        findsOneWidget,
      );
      expect(find.text('Leaderboard'), findsNothing);
    });

    testWidgets('the leaderboard marks the crown holder and the viewer',
        (tester) async {
      final api = _BoardApi(
        [_segment(id: 'a', name: 'Harlem Hill')],
        [_entry('other-1', 'Rival', 1), _entry('viewer-1', 'Me', 2)],
      );
      await tester.pumpWidget(
        _host(GlobalSegmentDetailScreen(api: api, segmentId: 'a')),
      );
      await tester.pumpAndSettle();
      expect(find.text('Rival'), findsOneWidget);
      expect(find.text('Me'), findsOneWidget);
      expect(find.text('You'), findsOneWidget);
      expect(find.text('#2'), findsOneWidget);
      expect(find.byIcon(Icons.emoji_events), findsOneWidget);
    });

    testWidgets(
        'a verified time carries the verified badge on its board row; an '
        'unverified one does not (decisions § 2639)', (tester) async {
      final api = _BoardApi(
        [_segment(id: 'a', name: 'Harlem Hill')],
        [
          _entry('other-1', 'Rival', 1, verified: true),
          _entry('viewer-1', 'Me', 2),
        ],
      );
      await tester.pumpWidget(
        _host(GlobalSegmentDetailScreen(api: api, segmentId: 'a')),
      );
      await tester.pumpAndSettle();
      Finder rowOf(String name) =>
          find.ancestor(of: find.text(name), matching: find.byType(Row)).first;
      expect(find.byType(VerifiedEffortBadge), findsOneWidget);
      expect(
        find.descendant(
            of: rowOf('Rival'), matching: find.byType(VerifiedEffortBadge)),
        findsOneWidget,
      );
      expect(
        find.descendant(
            of: rowOf('Me'), matching: find.byType(VerifiedEffortBadge)),
        findsNothing,
      );
    });

    testWidgets('the viewer holding rank 1 sees the crown banner',
        (tester) async {
      final api = _BoardApi(
        [_segment(id: 'a', name: 'Harlem Hill')],
        [_entry('viewer-1', 'Me', 1)],
      );
      await tester.pumpWidget(
        _host(GlobalSegmentDetailScreen(api: api, segmentId: 'a')),
      );
      await tester.pumpAndSettle();
      expect(
        find.text('You hold this crown — Fastest overall.'),
        findsOneWidget,
      );
    });

    testWidgets('a failed leaderboard offers a retry, not "No efforts yet"',
        (tester) async {
      final api = _ThrowingBoardApi([_segment(id: 'a', name: 'Harlem Hill')]);
      await tester.pumpWidget(
        _host(GlobalSegmentDetailScreen(api: api, segmentId: 'a')),
      );
      await tester.pumpAndSettle();
      expect(find.text("Couldn't load the leaderboard"), findsOneWidget);
      expect(
        find.text('No efforts yet — be the first to run this segment.'),
        findsNothing,
      );
    });

    testWidgets(
        'a signed-out viewer is asked to sign in rather than shown a doomed retry',
        (tester) async {
      final api = _CatalogueApi(
        [_segment(id: 'a', name: 'Harlem Hill')],
        viewer: null,
      );
      await tester.pumpWidget(
        _host(GlobalSegmentDetailScreen(api: api, segmentId: 'a')),
      );
      await tester.pumpAndSettle();
      expect(find.text('Leaderboard'), findsOneWidget);
      expect(find.text("Couldn't load the leaderboard"), findsNothing);
      expect(find.text('Loading…'), findsNothing);
    });

    testWidgets(
        'a segment timed by its lines with old circle efforts shows the note '
        '(issue #1308)', (tester) async {
      final api = _ZoneNoteApi([_gatedSegment('a')], hasZone: true);
      await tester.pumpWidget(
        _host(GlobalSegmentDetailScreen(api: api, segmentId: 'a')),
      );
      await tester.pumpAndSettle();
      expect(find.text(_oldMatchNote), findsOneWidget);
    });

    testWidgets(
        'no note when every effort is a line match, or the segment has no '
        'lines (and then nothing is asked)', (tester) async {
      final gated = _ZoneNoteApi([_gatedSegment('a')], hasZone: false);
      await tester.pumpWidget(
        _host(GlobalSegmentDetailScreen(api: gated, segmentId: 'a')),
      );
      await tester.pumpAndSettle();
      expect(find.text(_oldMatchNote), findsNothing);

      final plain = _ZoneNoteApi([_segment(id: 'b', name: 'Plain')],
          hasZone: true);
      await tester.pumpWidget(
        _host(GlobalSegmentDetailScreen(api: plain, segmentId: 'b')),
      );
      await tester.pumpAndSettle();
      expect(find.text(_oldMatchNote), findsNothing);
      expect(plain.asked, 0);
    });
  });
}
