import 'dart:async';

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart';
import 'package:flutter/material.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_map/flutter_map.dart' show FlutterMap;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../lib/l10n/gen/app_localizations.dart';
import 'package:ui_kit/ui_kit.dart'
    show EmptyState, FilterBar, ListSkeleton, PageHeading;

import '../lib/fitness_surface_requests.dart';
import '../lib/map_browse.dart' show MapFacets, MapLayerId, anyFacets;
import '../lib/preferences.dart';
import '../lib/screens/explore_screen.dart';
import '../lib/screens/global_segments_screen.dart';
import '../lib/screens/park_courses_screen.dart';
import '../lib/screens/races_screen.dart';
import '../lib/routes_views.dart';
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
          trailNames: const [],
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

class _GatedApi extends _CatalogueApi {
  _GatedApi(this.gate) : super(const []);

  final Future<List<GlobalSegmentSummary>> gate;

  @override
  Future<List<GlobalSegmentSummary>> fetchGlobalSegmentSummaries() => gate;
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

Future<void> openMenu(WidgetTester tester) async {
  await tester.tap(find.byKey(const Key('hub-menu')));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
}

void main() {
  setUpAll(_ensureEnvironment);

  // The segments view is a list of the whole catalogue, as web's `/segments`
  // is; its map is Explore's Segments layer (issue #1558).
  group('GlobalSegmentsScreen — browse', () {
    Future<void> settle(WidgetTester tester) => pumpUntil(
          tester,
          () => find.byKey(const ValueKey('segments-summary')).evaluate().isNotEmpty,
          describe: 'the catalogue listed',
        );

    Future<void> pumpList(WidgetTester tester, ApiClient api,
        {Preferences? preferences}) async {
      await tester.pumpWidget(
          _host(GlobalSegmentsScreen(api: api, preferences: preferences)));
      await settle(tester);
    }

    Future<void> pickFilter(WidgetTester tester, String label) async {
      await tester.tap(find.byTooltip('Filters'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ChoiceChip, label));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();
    }

    double top(WidgetTester tester, String id) => tester
        .getTopLeft(find.byKey(ValueKey('segment-list-card-$id')))
        .dy;

    testWidgets('lists the whole catalogue by name, each card with its '
        'preview, and draws no map', (tester) async {
      await pumpList(tester, _CatalogueApi(_catalogue));
      expect(find.text('2 segments'), findsOneWidget);
      expect(find.text('Champs-Élysées Sprint'), findsOneWidget);
      expect(find.text('Paris, FR'), findsOneWidget);
      expect(find.text('Harlem Hill'), findsOneWidget);
      expect(top(tester, 'a'), lessThan(top(tester, 'b')));
      expect(find.byType(TrackPreview), findsNWidgets(2));
      expect(find.byType(FlutterMap), findsNothing);
      expect(find.text('Clear filters'), findsNothing);
    });

    testWidgets('a segment with no stored preview is still listed',
        (tester) async {
      await pumpList(
        tester,
        _CatalogueApi([..._catalogue, _segment(id: 'c', name: 'No Line Lane')]),
      );
      expect(find.text('3 segments'), findsOneWidget);
      expect(find.byKey(const ValueKey('segment-list-card-c')), findsOneWidget);
      expect(find.byType(TrackPreview), findsNWidgets(2));
    });

    testWidgets('the search folds accents, says when nothing matches, and '
        'Clear filters brings the catalogue back', (tester) async {
      await pumpList(tester, _CatalogueApi(_catalogue));
      await tester.enterText(find.byType(TextField), 'elysees sprint');
      await tester.pump();
      expect(find.text('1 segment'), findsOneWidget);
      expect(find.byKey(const ValueKey('segment-list-card-a')), findsOneWidget);
      expect(find.byKey(const ValueKey('segment-list-card-b')), findsNothing);

      await tester.enterText(find.byType(TextField), 'new york');
      await tester.pump();
      expect(find.byKey(const ValueKey('segment-list-card-b')), findsOneWidget,
          reason: 'the search reads the place as well as the name');

      await tester.enterText(find.byType(TextField), 'zzz');
      await tester.pump();
      expect(
          find.text('No segments match these filters — try widening them.'),
          findsOneWidget);
      expect(find.byKey(const ValueKey('segment-list-card-a')), findsNothing);
      await tester.tap(find.text('Clear filters'));
      await tester.pump();
      expect(find.text('2 segments'), findsOneWidget);
      expect(tester.widget<TextField>(find.byType(TextField)).controller!.text,
          isEmpty);
    });

    testWidgets('the region filter narrows the list and comes off at its chip',
        (tester) async {
      await pumpList(tester, _CatalogueApi(_catalogue));
      await pickFilter(tester, 'New York, US');
      expect(find.text('1 segment'), findsOneWidget);
      expect(find.byKey(const ValueKey('segment-list-card-b')), findsOneWidget);
      expect(find.byKey(const ValueKey('segment-list-card-a')), findsNothing);
      await tester.tap(find.byTooltip('Remove filter: New York, US'));
      await tester.pump();
      expect(find.text('2 segments'), findsOneWidget);
    });

    testWidgets('the surface filter narrows the list', (tester) async {
      await pumpList(tester, _CatalogueApi(_catalogue));
      await pickFilter(tester, 'Trail');
      expect(find.text('1 segment'), findsOneWidget);
      expect(find.byKey(const ValueKey('segment-list-card-b')), findsOneWidget);
    });

    testWidgets('the sort reorders the list', (tester) async {
      await pumpList(tester, _CatalogueApi(_catalogue));
      await pickFilter(tester, 'Shortest first');
      expect(top(tester, 'b'), lessThan(top(tester, 'a')));
      await pickFilter(tester, 'Most climb');
      expect(top(tester, 'b'), lessThan(top(tester, 'a')));
      await pickFilter(tester, 'Longest first');
      expect(top(tester, 'a'), lessThan(top(tester, 'b')));
      expect(find.byTooltip('Remove filter: Longest first'), findsOneWidget);
    });

    testWidgets('a row opens the segment\'s detail screen', (tester) async {
      final api = _CatalogueApi(_catalogue);
      await pumpList(tester, api);
      await tester.tap(find.byKey(const ValueKey('segment-list-card-b')));
      await pumpUntil(
        tester,
        () => find.byType(GlobalSegmentDetailScreen).evaluate().isNotEmpty,
        describe: 'the detail screen',
      );
      expect(
          tester
              .widget<GlobalSegmentDetailScreen>(
                  find.byType(GlobalSegmentDetailScreen))
              .segmentId,
          'b');
    });

    testWidgets('Map opens the Explore map with the Segments layer on',
        (tester) async {
      await pumpList(tester, _CatalogueApi(_catalogue),
          preferences: Preferences());
      await openMenu(tester);
      await tester.tap(find.byKey(const ValueKey('segments-map')));
      await pumpUntil(
        tester,
        () => find.byType(ExploreScreen).evaluate().isNotEmpty,
        describe: 'the Explore map',
      );
      final explore = tester.widget<ExploreScreen>(find.byType(ExploreScreen));
      expect(explore.initialLayers, const [MapLayerId.segments]);
      expect(explore.initialQuery, '');
      expect(explore.initialFacets, anyFacets);
      expect(explore.chrome, isNull);
      expect(
          ModalRoute.of(tester.element(find.byType(ExploreScreen)))!
              .settings
              .name,
          'explore/segments_map');
    });

    testWidgets('Map carries the surface filter into Explore, as web\'s link does',
        (tester) async {
      await pumpList(tester, _CatalogueApi(_catalogue),
          preferences: Preferences());
      await pickFilter(tester, 'Trail');
      await openMenu(tester);
      await tester.tap(find.byKey(const ValueKey('segments-map')));
      await pumpUntil(
        tester,
        () => find.byType(ExploreScreen).evaluate().isNotEmpty,
        describe: 'the Explore map',
      );
      final explore = tester.widget<ExploreScreen>(find.byType(ExploreScreen));
      expect(explore.initialFacets, const MapFacets(surface: 'trail'));
    });

    testWidgets('with no preferences to hand the map, there is no Map action',
        (tester) async {
      await pumpList(tester, _CatalogueApi(_catalogue));
      await openMenu(tester);
      expect(find.byKey(const ValueKey('segments-map')), findsNothing);
      expect(find.byKey(const ValueKey('segments-parks-link')), findsOneWidget);
    });

    testWidgets('a catalogue of 1,500 segments builds only the cards near the '
        'screen', (tester) async {
      await pumpList(
        tester,
        _SummaryApi([
          for (var i = 0; i < 1500; i++)
            GlobalSegmentSummary(
              id: 's$i',
              name: 'Segment ${i.toString().padLeft(4, '0')}',
              surface: 'road',
              distanceM: 1000,
              preview: {
                'line': [
                  [40.0 + i * 0.001, -73.0],
                  [40.001 + i * 0.001, -73.0],
                ],
              },
            ),
        ]),
      );
      expect(find.text('1500 segments'), findsOneWidget);
      expect(find.byType(TrackPreview).evaluate().length, lessThan(30));
    });

    testWidgets('the read in flight shows a skeleton, not an empty catalogue',
        (tester) async {
      final gate = Completer<List<GlobalSegmentSummary>>();
      await tester.pumpWidget(
          _host(GlobalSegmentsScreen(api: _GatedApi(gate.future))));
      await tester.pump();
      expect(find.byType(ListSkeleton), findsOneWidget);
      expect(find.byType(EmptyState), findsNothing);
      expect(find.byType(TextField), findsNothing);
      gate.complete([for (final s in _catalogue) _summaryOf(s)]);
      await settle(tester);
      expect(find.byType(ListSkeleton), findsNothing);
    });

    testWidgets('a failed catalogue load offers a retry, not an empty list',
        (tester) async {
      await tester.pumpWidget(_host(GlobalSegmentsScreen(api: _ThrowingCatalogueApi())));
      await pumpUntil(tester, () => find.text('Retry').evaluate().isNotEmpty,
          describe: 'the retry');
      expect(find.text('Couldn’t load the segment catalogue.'), findsOneWidget);
      expect(find.byType(EmptyState), findsNothing);
      expect(find.byType(TextField), findsNothing);
    });

    testWidgets('in the Routes tab the view chips head the list, and the menu '
        'is offered only while it shows', (tester) async {
      Widget list({required bool showing}) => _host(GlobalSegmentsScreen(
            api: _CatalogueApi(_catalogue),
            preferences: Preferences(),
            chrome: RoutesExploreChrome(
              views: ({required last}) =>
                  const FilterBar(chips: [Text('view chips')]),
              showing: showing,
            ),
          ));
      await tester.pumpWidget(list(showing: true));
      await settle(tester);
      expect(tester.getRect(find.text('view chips')).bottom,
          lessThanOrEqualTo(tester.getRect(find.byType(TextField)).top));
      expect(find.byKey(const Key('hub-menu')), findsOneWidget);

      await tester.pumpWidget(list(showing: false));
      await tester.pump();
      expect(find.byKey(const Key('hub-menu')), findsNothing);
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
      await openMenu(tester);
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
      await pumpList(tester, _CatalogueApi(_catalogue, viewer: null));
      expect(find.byKey(const ValueKey('segment-list-card-b')), findsOneWidget);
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

    worstCaseTestWidgets('the signed-out leaderboard and its Sign in',
        (tester, locale) async {
      final api = _CatalogueApi(
        [_segment(id: 'a', name: 'Harlem Hill')],
        viewer: null,
      );
      await tester.pumpWidget(worstCaseApp(
        locale: locale,
        home: GlobalSegmentDetailScreen(api: api, segmentId: 'a'),
      ));
      await tester.pumpAndSettle();
      // The board ends the page, below the fold at this text size, so it is
      // built once the walk has scrolled to the end.
      await walkScrollable(
          tester, primaryScrollable(), 'Signed-out leaderboard');
      final signIn = find.widgetWithText(
          FilledButton, l10nFor(locale).signInRequiredAction);
      expect(signIn, findsOneWidget);
      expect(
        find.ancestor(of: signIn, matching: find.byType(Scrollable)),
        findsOneWidget,
        reason: 'Sign in must scroll with the page, not in a box of its own',
      );
      final page = tester.getRect(primaryScrollable());
      final button = tester.getRect(signIn);
      expect(button.top, greaterThanOrEqualTo(page.top));
      expect(button.bottom, lessThanOrEqualTo(page.bottom),
          reason: 'Sign in is cut off at the end of the page');
      expect(button.left, greaterThanOrEqualTo(0));
      expect(button.right, lessThanOrEqualTo(kWorstCasePhone.width));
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
