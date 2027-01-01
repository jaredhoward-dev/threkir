import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:api_client/api_client.dart';
import 'package:connectivity_plus/connectivity_plus.dart' show ConnectivityResult;
import 'package:core_models/core_models.dart';
import 'package:core_models/core_models.dart' as cm show Route;
import 'package:flutter/foundation.dart' show debugDefaultTargetPlatformOverride, listEquals;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/services.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_map/flutter_map.dart'
    show FlutterMap, PolygonLayer, TileLayer;
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart' show Position;
import 'package:latlong2/latlong.dart' show LatLng;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show FunctionException;
import 'package:ui_kit/ui_kit.dart'
    show
        AppTheme,
        DetailHero,
        DetailPage,
        MapControlSeat,
        MapRoundButton,
        PageBarTitle;

import '../lib/l10n/gen/app_localizations.dart';
import '../lib/main.dart' show pendingArmRunWithRoute;
import '../lib/park_course_cache.dart';
import '../lib/saved_copy_refresher.dart';
import '../lib/screens/run_screen.dart' show runRecordingActive;
import '../lib/park_courses.dart' show BoardPeriod;
import '../lib/screens/park_course_map_screen.dart';
import '../lib/quiet_location.dart' show LocationPermanentlyDeniedException;
import '../lib/screens/park_course_board_screen.dart';
import '../lib/screens/park_courses_screen.dart';
import '../lib/widgets/map_attribution.dart' show MapAttribution;
import '../lib/screens/parks_screen.dart';
import '../lib/watch_park_courses.dart' show WatchParkCourses;
import '../lib/widgets/elevation_chart.dart';
import '../lib/widgets/live_run_map.dart' show mapStartZoneColour;
import '../lib/widgets/park_course_lines_thumb.dart';
import '../lib/widgets/park_course_map.dart';
import 'app_font.dart';
import 'map_page_actions.dart';
import 'map_page_seat.dart';
import 'pump_until.dart';
import 'store_write_watch.dart' show pumpUntilStoreWritesSettle;
import 'shell_harness.dart';
import 'supabase_test_init.dart';
import 'worst_case_layout.dart';

class _TempPathProvider extends PathProviderPlatform
    with MockPlatformInterfaceMixin {
  _TempPathProvider(this._root);
  final Directory _root;

  @override
  Future<String?> getTemporaryPath() async => _root.path;
}

ParkListing _park({
  required String id,
  required String name,
  String region = 'US-VA',
  String agency = 'state',
  String kind = 'park',
  String? websiteUrl,
  double? lat,
  double? lng,
}) => ParkListing(
  park: ParkRow(
    id: id,
    slug: name.toLowerCase().replaceAll(' ', '-'),
    name: name,
    kind: kind,
    agency: agency,
    regionCode: region,
    countryCode: 'US',
    timezone: 'America/New_York',
    websiteUrl: websiteUrl,
    centroidLat: lat,
    centroidLng: lng,
    isActive: true,
    createdAt: DateTime.parse('2026-01-01T00:00:00Z'),
  ),
  season: 2026,
  month: 11,
  kind: kind,
);

/// A loop north out of the park and back to where it began, with an
/// elevation on every point.
List<Map<String, dynamic>> _loop({double ele = 100}) => [
  for (var i = 0; i <= 12; i++)
    {
      'lat': 37.0 + (i < 6 ? i : 12 - i) * 0.002,
      'lng': -77.0 + (i < 6 || i == 12 ? 0 : 0.002),
      'ele': ele + i,
    },
];

ParkCourseListing _course({
  String id = 'c1',
  String name = 'Lake Loop',
  String parkId = 'p1',
  String status = 'open',
  String shape = 'loop',
  double distanceM = 1100,
  int? laps,
  String? attribution,
  String? routeId,
  String? description,
  Object checkpoints = const [],
  List<Map<String, dynamic>>? waypoints,
  Object? routeGuide,
  DateTime? routeGuideCheckedAt,
  String? sharedUse,
  DateTime? seasonReopensOn,
  String? statusNote,
  String surface = 'trail',
  ({double lat, double lng, double bearing, double halfWidth})? startGate,
  ({double lat, double lng, double bearing, double halfWidth})? endGate,
  Object? walkIn,
}) => ParkCourseListing(
  course: ParkCourseRow(
    id: id,
    parkId: parkId,
    globalSegmentId: 's-$id',
    routeId: routeId,
    slug: name.toLowerCase().replaceAll(' ', '-'),
    courseShape: shape,
    status: status,
    statusNote: statusNote,
    geometrySource: 'osm',
    checkpoints: checkpoints,
    seasonalClosures: const [],
    seasonOpenEnded: false,
    trailNames: const [],
    seasonReopensOn: seasonReopensOn,
    laps: laps,
    attribution: attribution,
    routeGuide: routeGuide,
    routeGuideCheckedAt: routeGuideCheckedAt,
    sharedUse: sharedUse,
    walkIn: walkIn,
    createdAt: DateTime.parse('2026-01-01T00:00:00Z'),
  ),
  segment: GlobalSegmentRow(
    id: 's-$id',
    name: name,
    description: description,
    waypoints: waypoints ?? _loop(),
    distanceM: distanceM,
    elevationM: 45,
    surface: surface,
    isActive: true,
    createdAt: DateTime.parse('2026-01-01T00:00:00Z'),
    startGateLat: startGate?.lat,
    startGateLng: startGate?.lng,
    startGateBearingDeg: startGate?.bearing,
    startGateHalfWidthM: startGate?.halfWidth,
    endGateLat: endGate?.lat,
    endGateLng: endGate?.lng,
    endGateBearingDeg: endGate?.bearing,
    endGateHalfWidthM: endGate?.halfWidth,
  ),
);

GlobalSegmentLeaderboardEntry _fast(
  String userId,
  String name,
  int rank,
  double t, {
  bool verified = false,
}) => GlobalSegmentLeaderboardEntry(
  effort: GlobalSegmentEffortRow(
    id: 'e-$userId',
    globalSegmentId: 's-c1',
    runId: 'r-$userId',
    userId: userId,
    timeSeconds: t,
    startedAt: DateTime.parse('2026-02-01T00:00:00Z'),
    createdAt: DateTime.parse('2026-02-01T00:00:00Z'),
    matchedBy: 'zone',
    state: 'ok',
  ),
  athlete: PublicProfile(id: userId, displayName: name),
  rank: rank,
  verified: verified,
);

/// The park lists' row for [c] (`fetchAllParkCourses`), its preview built the
/// way the server stores it from the course's own line: `{line, box}`. A line
/// already within the 60-point budget is stored whole.
ParkCourseSummary _summary(ParkCourseListing c, {List<List<double>>? line}) {
  final points = line ??
      [
        for (final w in c.segment.waypoints)
          [(w['lat'] as num).toDouble(), (w['lng'] as num).toDouble()],
      ];
  // By index, so a counted line counts only the screen's own reads.
  final lats = [for (var i = 0; i < points.length; i++) points[i][0]];
  final lngs = [for (var i = 0; i < points.length; i++) points[i][1]];
  return ParkCourseSummary(
    id: c.course.id,
    parkId: c.course.parkId,
    slug: c.course.slug,
    status: c.course.status,
    laps: c.course.laps,
    courseShape: c.course.courseShape,
    segmentId: c.segment.id,
    name: c.segment.name,
    distanceM: c.segment.distanceM,
    preview: points.isEmpty
        ? null
        : {
            'line': points,
            'box': [
              lats.reduce(math.min),
              lngs.reduce(math.min),
              lats.reduce(math.max),
              lngs.reduce(math.max),
            ],
          },
  );
}

class _ParksApi extends ApiClient {
  _ParksApi({
    List<ParkCourseListing>? courses,
    this.viewer = 'viewer-1',
    this.failRecords = false,
    this.records = const {},
    this.emptyBoards = false,
    this.emptyThisSeasonOnly = false,
    this.emptyWhenFiltered = false,
    this.seasonBoard,
    this.monthRunners = const {},
    this.failMonthRunners = false,
    this.failRoute = false,
    this.clipFailsClosed = false,
    this.standing = const BoardStanding(),
    this.failStanding = false,
  }) : courses = courses ?? [_course()];

  /// Run this course's read of the course route fails.
  final bool failRoute;

  /// `clipRouteForViewer`'s outage answer: no line at all.
  final bool clipFailsClosed;
  final List<String> clippedRoutes = [];

  final List<ParkCourseListing> courses;
  final String? viewer;
  final bool failRecords;
  final Map<String, ParkCourseRecord> records;
  final bool emptyBoards;
  final bool emptyThisSeasonOnly;

  /// A gender or age filter leaves the fastest board empty.
  final bool emptyWhenFiltered;

  /// This season's fastest board, in place of the default two rows.
  final List<GlobalSegmentLeaderboardEntry>? seasonBoard;
  final List<int?> leaderboardSeasons = [];

  /// What the standing read answers: the course page's card and the board's
  /// own-place line.
  final BoardStanding standing;
  bool failStanding;
  final List<int?> standingSeasons = [];
  final List<int?> completionSeasons = [];
  final List<int?> leaderboardMonths = [];
  final List<int?> completionMonths = [];
  Map<String, int> monthRunners;
  bool failMonthRunners;
  int monthRunnerReads = 0;
  final List<Map<String, Object?>> reports = [];
  FunctionException? reportRefusal;

  @override
  String? get userId => viewer;

  /// Every course route read, in order.
  final List<String> routeReads = [];

  /// Every later course route read fails, as with no signal.
  bool offline = false;

  @override
  Future<({cm.Route? route, String? ownerId})> fetchRouteById(
    String routeId,
  ) async {
    routeReads.add(routeId);
    if (failRoute || offline) throw StateError('route network down');
    return (
      route: cm.Route(
        id: routeId,
        userId: 'official',
        name: 'Pocahontas 5K',
        // The owner's full line, which a non-owner must never be handed.
        waypoints: const [
          Waypoint(lat: 1, lng: 1),
          Waypoint(lat: 2, lng: 2),
          Waypoint(lat: 3, lng: 3),
        ],
        distanceMetres: 5000,
      ),
      ownerId: 'official',
    );
  }

  /// The Run tab's read of the course a followed route belongs to.
  @override
  Future<ParkCourseListing?> fetchParkCourseForRoute(String routeId) async {
    for (final c in courses) {
      if (c.course.routeId == routeId) return c;
    }
    return null;
  }

  @override
  Future<List<Waypoint>> clipRouteForViewer(String routeId) async {
    clippedRoutes.add(routeId);
    if (clipFailsClosed) return const [];
    return const [
      Waypoint(lat: 37.0, lng: -77.0),
      Waypoint(lat: 37.01, lng: -77.0),
    ];
  }

  @override
  Future<List<ParkListing>> fetchParks() async => const [];

  @override
  Future<List<ParkCourseListing>> fetchParkCourses(String parkId) async {
    if (offline) throw StateError('park courses network down');
    return courses;
  }

  /// Every id [fetchParkCourseById] was asked for, in order.
  final List<String> courseByIdReads = [];

  /// The next [fetchParkCourseById] fails.
  bool failCourseById = false;

  @override
  Future<({ParkListing park, ParkCourseListing course})?> fetchParkCourseById(
    String courseId,
  ) async {
    courseByIdReads.add(courseId);
    if (failCourseById || offline) throw StateError('course network down');
    for (final c in courses) {
      if (c.course.id == courseId) {
        return (park: _park(id: c.course.parkId, name: 'Deep Run Park'), course: c);
      }
    }
    return null;
  }

  @override
  Future<List<ParkCourseSummary>> fetchAllParkCourses() async =>
      [for (final c in courses) _summary(c)];

  @override
  Future<void> submitParkCourseReport({
    required String courseId,
    required String reason,
    required String notes,
    String? contactEmail,
  }) async {
    final refusal = reportRefusal;
    if (refusal != null) throw refusal;
    reports.add({
      'courseId': courseId,
      'reason': reason,
      'notes': notes,
      'contactEmail': contactEmail,
    });
  }

  @override
  Future<Map<String, int>> fetchParkCourseMonthRunners(String parkId) async {
    monthRunnerReads++;
    if (failMonthRunners) throw StateError('month runners network down');
    return monthRunners;
  }

  @override
  Future<Map<String, ParkCourseRecord>> fetchParkCourseRecords() async {
    if (failRecords) throw StateError('records network down');
    return records;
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
  }) async {
    leaderboardSeasons.add(season);
    leaderboardMonths.add(month);
    if (emptyBoards || (emptyThisSeasonOnly && season != null)) return [];
    if (emptyWhenFiltered && (gender != null || ageBand != null)) return [];
    final planted = seasonBoard;
    if (planted != null && season != null) return planted;
    return season == null
        ? [_fast('viewer-1', 'Me', 1, 400), _fast('u2', 'Bea', 2, 410)]
        : [_fast('u2', 'Bea', 1, 410), _fast('viewer-1', 'Me', 2, 430)];
  }

  @override
  Future<BoardStanding> fetchGlobalSegmentBoardStanding(
    String segmentId, {
    String? gender,
    String? ageBand,
    int? season,
    int? month,
  }) async {
    standingSeasons.add(season);
    if (failStanding) throw StateError('standing network down');
    return standing;
  }

  @override
  Future<List<GlobalSegmentCompletionsEntry>> fetchGlobalSegmentCompletions(
    String segmentId, {
    int? season,
    int? month,
    int limit = 50,
  }) async {
    completionSeasons.add(season);
    completionMonths.add(month);
    if (emptyBoards) return [];
    return [
      GlobalSegmentCompletionsEntry(
        athlete: const PublicProfile(id: 'viewer-1', displayName: 'Me'),
        completions: 3,
        lastCompletedAt: DateTime.parse('2026-03-01T00:00:00Z'),
        rank: 1,
      ),
    ];
  }
}

/// The all-time fastest board answers only once [allTime] completes.
class _SlowAllTimeApi extends _ParksApi {
  final allTime = Completer<void>();

  @override
  Future<List<GlobalSegmentLeaderboardEntry>> fetchGlobalSegmentLeaderboard(
    String segmentId, {
    String? gender,
    String? ageBand,
    String? clubId,
    int? season,
    int? month,
    int limit = 50,
  }) async {
    final board = super.fetchGlobalSegmentLeaderboard(
      segmentId,
      gender: gender,
      ageBand: ageBand,
      clubId: clubId,
      season: season,
      month: month,
      limit: limit,
    );
    if (season == null) await allTime.future;
    return board;
  }
}

/// The phone's copy of parks, courses and routes, kept in memory so a test
/// can fill it, read it and look at what the screens saved.
class _MemoryCache extends ParkCourseCache {
  final parks = <String, SavedCopy<List<ParkCourseListing>>>{};
  final courses = <String, SavedCopy<ParkCourseListing>>{};
  final routes = <String, ({cm.Route route, List<Waypoint> waypoints})>{};

  @override
  Future<void> saveParkCourses(
    String parkId,
    List<ParkCourseListing> list, {
    DateTime? now,
  }) async {
    parks[parkId] = (value: list, savedAt: now ?? DateTime(2026, 11, 2));
  }

  @override
  Future<SavedCopy<List<ParkCourseListing>>?> readParkCourses(
    String parkId,
  ) async => parks[parkId];

  @override
  Future<void> saveCourse(ParkCourseListing course, {DateTime? now}) async {
    courses[course.course.id] = (
      value: course,
      savedAt: now ?? DateTime(2026, 11, 2),
    );
  }

  @override
  Future<SavedCopy<ParkCourseListing>?> readCourse(String courseId) async =>
      courses[courseId];

  @override
  Future<void> saveRoute(
    cm.Route route,
    List<Waypoint> waypoints, {
    DateTime? now,
  }) async {
    routes[route.id] = (route: route, waypoints: waypoints);
  }

  @override
  Future<({cm.Route route, List<Waypoint> waypoints})?> readRoute(
    String routeId,
  ) async => routes[routeId];
}

Widget _host(Widget child, {double textScale = 1, ThemeData? theme}) =>
    MaterialApp(
  theme: theme,
  localizationsDelegates: AppLocalizations.localizationsDelegates,
  supportedLocales: AppLocalizations.supportedLocales,
  builder: (context, inner) => MediaQuery(
    data: MediaQuery.of(context).copyWith(
      textScaler: TextScaler.linear(textScale),
    ),
    child: inner!,
  ),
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

/// The fake reads resolve as microtasks; a few frames build what they bring.
/// No pumpAndSettle: the maps' tile layers keep timers alive.
Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 5; i++) {
    await tester.pump();
  }
}

/// Opens the course page's overflow menu and waits out its opening, so a
/// row takes a tap.
Future<void> _openCourseMenu(WidgetTester tester) async {
  await tester.tap(find.byKey(const Key('park-course-menu')));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
}

/// The tile layers' load and retry timers outlive the frame; unmount the maps
/// and let them run out so the test ends with none pending.
Future<void> _unmount(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 5));
}

/// Credits outside the course map: the basemap's own credit sits on the map,
/// and the course page must add exactly one line of its own.
int _creditsOffMap(WidgetTester tester, String needle) {
  final all = find.textContaining(needle).evaluate().length;
  final onMap = find
      .descendant(
        of: find.byType(ParkCourseMap),
        matching: find.textContaining(needle),
      )
      .evaluate()
      .length;
  return all - onMap;
}

Finder _inCard(String courseId, Finder f) =>
    find.descendant(of: find.byKey(ValueKey('park-course-$courseId')), matching: f);

/// The park page's course sheet, the one list on the page: the header above
/// the map scrolls only when the name outgrows its band.
Finder _parkSheet() => find
    .descendant(
      of: find.byKey(const ValueKey('map-first-sheet')),
      matching: find.byType(Scrollable),
    )
    .first;

/// The sheet's drawn surface, whose top edge is where the map ends.
Finder _sheetSurface() => find
    .descendant(
      of: find.byKey(const ValueKey('map-first-sheet')),
      matching: find.byType(Material),
    )
    .first;

/// Raises the sheet and scrolls its list until [finder] is built.
Future<void> _scrollSheetTo(WidgetTester tester, Finder finder) async {
  await tester.scrollUntilVisible(finder, 200, scrollable: _parkSheet());
  await tester.pump();
}

/// The park map's state, for the camera a frame or a drag left it with.
ParkCoursesOverviewMapState _parkMap(WidgetTester tester) =>
    tester.state(find.byType(ParkCoursesOverviewMap));

/// Drags the park map by [by] from [from] on it, resting before the lift so
/// the map does not fling on after the finger is gone.
Future<void> _dragMap(WidgetTester tester, Offset from, Offset by) async {
  final gesture = await tester.startGesture(
      tester.getTopLeft(find.byType(FlutterMap)) + from);
  await gesture.moveBy(by);
  await tester.pump(const Duration(milliseconds: 300));
  await gesture.up();
  await tester.pump();
}

/// Lets the map's eased frame and the sheet's rise run out: one frame starts
/// their tickers, the next lands them.
Future<void> _settleMotion(WidgetTester tester) async {
  await tester.pump(const Duration(milliseconds: 50));
  await tester.pump(const Duration(milliseconds: 500));
  await tester.pump();
}

Position _fix(double lat, double lng) => Position(
      latitude: lat,
      longitude: lng,
      timestamp: DateTime.utc(2026),
      accuracy: 12,
      altitude: 0,
      altitudeAccuracy: 0,
      heading: 0,
      headingAccuracy: 0,
      speed: 0,
      speedAccuracy: 0,
    );

/// A button with a label, as rule 3 and rule 4 count them (an `IconButton`
/// is a `ButtonStyleButton` too, and is not one).
bool _labelledButton(Widget w) =>
    w is FilledButton ||
    w is OutlinedButton ||
    w is TextButton ||
    w is ElevatedButton;

void main() {
  setUpAll(_ensureEnvironment);
  // Every screen here keeps what it loaded; in memory, so no test reads
  // another's copy or waits on the disk.
  setUp(() => ParkCourseCache.instance = _MemoryCache());
  // Connectivity is driven by hand; no test reaches the platform plugin.
  late StreamController<List<ConnectivityResult>> connectivity;
  setUp(() {
    connectivity = StreamController<List<ConnectivityResult>>.broadcast();
    SavedCopyRefresher.connectivity = () => connectivity.stream;
    // The radio says connected; the reads fail anyway (the server or a
    // captive portal), which is when a page lands on its saved copy.
    SavedCopyRefresher.checkConnectivity =
        () async => [ConnectivityResult.wifi];
  });
  tearDown(() => connectivity.close());

  group('ListCard surfaces at the worst case', () {
    worstCaseTestWidgets('the park cards', (tester, locale) async {
      final search = TextEditingController();
      addTearDown(search.dispose);
      await tester.pumpWidget(worstCaseApp(
        locale: locale,
        home: ParksListScreen(
          api: _ParksApi(),
          parks: [
            _park(id: 'p1', name: 'Pocahontas State Park'),
            _park(id: 'p2', name: 'Umstead State Park', region: 'US-NC'),
          ],
          coursesByPark: {
            'p1': [
              _summary(_course(id: 'a', distanceM: 5000)),
              _summary(_course(id: 'b', distanceM: 21100)),
            ],
          },
          search: search,
          onSearch: (_) {},
          // A done card at the worst case too: the check beside a long
          // name must not overflow (decisions § 2945).
          ticked: const {'p1'},
        ),
      ));
      await _settle(tester);
      await walkScrollable(tester, primaryScrollable(), 'Parks');
      // The list builds its cards as they near the screen, and at the worst
      // case the header alone can fill it, so they are looked for once the
      // walk has scrolled to the end.
      expect(find.byType(Card), findsWidgets);
      await _unmount(tester);
    }, layoutOnly: true);

    worstCaseTestWidgets('the course cards', (tester, locale) async {
      await tester.pumpWidget(worstCaseApp(
        locale: locale,
        home: ParkScreen(
          api: _ParksApi(monthRunners: const {'beaver': 12, 'k10': 1}, courses: [
            _course(id: 'beaver', name: 'Beaver Lake Trail', distanceM: 4000),
            _course(id: 'k10', name: '10K', distanceM: 10000, laps: 2),
            _course(id: 'shut', name: 'Closed loop', status: 'closed'),
          ]),
          listing: _park(id: 'p1', name: 'Pocahontas State Park'),
        ),
      ));
      await _settle(tester);
      await walkScrollable(tester, _parkSheet(), 'Park');
      await _unmount(tester);
    }, layoutOnly: true);

    worstCaseTestWidgets('the month board and its arrows',
        (tester, locale) async {
      await tester.pumpWidget(worstCaseApp(
        locale: locale,
        home: ParkCourseBoardScreen(
          api: _ParksApi(),
          listing: _park(id: 'p1', name: 'Pocahontas State Park'),
          course: _course(name: 'Beaver Lake Trail', distanceM: 3595),
          initialPeriod: const BoardPeriod.month(2026, 10),
        ),
      ));
      await _settle(tester);
      await walkScrollable(tester, primaryScrollable(), 'Park course');
      await _unmount(tester);
    }, layoutOnly: true);

    Future<void> signedOutBoardShowsSignIn(
      WidgetTester tester,
      Locale locale, {
      double? textScale,
    }) async {
      final Widget board = ParkCourseBoardScreen(
        api: _ParksApi(viewer: null),
        listing: _park(id: 'p1', name: 'Pocahontas State Park'),
        course: _course(name: 'Beaver Lake Trail', distanceM: 3595),
      );
      await tester.pumpWidget(worstCaseApp(
        locale: locale,
        home: textScale == null
            ? board
            : Builder(
                builder: (context) => MediaQuery(
                  data: MediaQuery.of(context)
                      .copyWith(textScaler: TextScaler.linear(textScale)),
                  child: board,
                ),
              ),
      ));
      await _settle(tester);
      final signIn = find.widgetWithText(
          FilledButton, l10nFor(locale).signInRequiredAction);
      expect(signIn, findsOneWidget);
      expect(
        find.ancestor(of: signIn, matching: find.byType(Scrollable)),
        findsOneWidget,
        reason: 'Sign in must scroll with the page, not in a box of its own',
      );
      await walkScrollable(tester, primaryScrollable(), 'Signed-out board');
      final page = tester.getRect(primaryScrollable());
      final button = tester.getRect(signIn);
      expect(button.top, greaterThanOrEqualTo(page.top));
      expect(button.bottom, lessThanOrEqualTo(page.bottom),
          reason: 'Sign in is cut off at the end of the page');
      expect(button.left, greaterThanOrEqualTo(0));
      expect(button.right, lessThanOrEqualTo(kWorstCasePhone.width));
      await _unmount(tester);
    }

    worstCaseTestWidgets('the signed-out board and its Sign in',
        signedOutBoardShowsSignIn);

    testWidgets('the signed-out board shows Sign in whole at 320 dp and 1.5x',
        (tester) async {
      useWorstCasePhone(tester);
      await signedOutBoardShowsSignIn(tester, const Locale('en'),
          textScale: 1.5);
      expectNoOverflow(tester, 'Signed-out board at 1.5x');
    });

    worstCaseTestWidgets('a closed course and its notices',
        (tester, locale) async {
      await tester.pumpWidget(worstCaseApp(
        locale: locale,
        home: ParkCourseScreen(
          api: _ParksApi(),
          listing: _park(id: 'p1', name: 'Pocahontas State Park'),
          course: _course(status: 'closed', distanceM: 50000),
        ),
      ));
      await _settle(tester);
      expect(find.byKey(const Key('park-course-closed')), findsOneWidget);
      await walkScrollable(tester, primaryScrollable(), 'Park course');
      await _unmount(tester);
    }, layoutOnly: true);
  });

  // Tall enough that the course page's boards, below the map, are built.
  void tallView(WidgetTester tester) {
    tester.view.physicalSize = const Size(800, 4000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
  }

  void phoneView(WidgetTester tester) {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
  }

  final pocahontasCourses = [
    _course(id: 'beaver', name: 'Beaver Lake Trail', distanceM: 4000),
    _course(id: 'k10', name: '10K', distanceM: 10000, laps: 2),
    _course(id: 'k50', name: '50K', distanceM: 50000),
    _course(id: 'k5', name: '5K', distanceM: 5000),
    _course(id: 'half', name: 'Half marathon', distanceM: 21100),
    _course(id: 'full', name: 'Marathon', distanceM: 42200),
    _course(
      id: 'shut',
      name: 'Aaa Closed',
      distanceM: 1000,
      status: 'closed',
    ),
  ];

  group('ParksListScreen', () {
    final twoParks = [
      _park(id: 'p1', name: 'Pocahontas State Park'),
      _park(id: 'p2', name: 'Umstead State Park', region: 'US-NC'),
    ];

    Future<TextEditingController> pumpList(
      WidgetTester tester,
      List<ParkListing> parks, {
      Map<String, List<ParkCourseSummary>> coursesByPark = const {},
      ValueChanged<String>? onSearch,
    }) async {
      phoneView(tester);
      final search = TextEditingController();
      addTearDown(search.dispose);
      await tester.pumpWidget(_host(ParksListScreen(
        api: _ParksApi(),
        parks: parks,
        coursesByPark: coursesByPark,
        search: search,
        onSearch: onSearch ?? (_) {},
      )));
      await _settle(tester);
      return search;
    }

    testWidgets('the list builds only the park cards near the screen, not '
        'every park at once (decisions § 2699)', (tester) async {
      // Every card carries a live tile map; mounting all of them at once is
      // what ran a phone out of memory on Races & courses (PR #1517).
      phoneView(tester);
      final search = TextEditingController();
      addTearDown(search.dispose);
      final parks = [
        for (var i = 0; i < 60; i++)
          _park(id: 'q$i', name: 'Park ${i.toString().padLeft(2, '0')}'),
      ];
      await tester.pumpWidget(_host(ParksListScreen(
        api: _ParksApi(),
        parks: parks,
        coursesByPark: {
          for (final p in parks)
            p.park.id: [_summary(_course(id: 'c-${p.park.id}', parkId: p.park.id))],
        },
        search: search,
        onSearch: (_) {},
      )));
      await _settle(tester);
      final built = find.byType(ParkCard).evaluate().length;
      expect(built, greaterThan(0));
      expect(built, lessThan(10), reason: 'of 60 parks');
      await tester.scrollUntilVisible(
        find.text('Park 59'),
        400,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('Park 59'), findsOneWidget);
      expect(find.byType(ParkCard).evaluate().length, lessThan(10));
      await _unmount(tester);
    });

    testWidgets('lists the parks grouped by region, each a card with its '
        'courses, count and distance range', (tester) async {
      await pumpList(tester, twoParks, coursesByPark: {
        'p1': [
          _summary(_course(id: 'a', distanceM: 5000)),
          _summary(_course(id: 'b', distanceM: 21100)),
        ],
      });
      expect(find.text('Virginia'), findsOneWidget);
      expect(find.text('Pocahontas State Park'), findsOneWidget);
      expect(find.text('State park'), findsNWidgets(2));
      expect(
        find.byKey(const ValueKey('parks-park-summary-p1')),
        findsOneWidget,
      );
      expect(find.text('2 courses · 5–21.1 km'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('park-course-lines-thumb')),
        findsOneWidget,
      );
      await tester.scrollUntilVisible(
        find.text('North Carolina'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('North Carolina'), findsOneWidget);
      // Umstead has no courses in the fixture, so no summary and no lines.
      expect(
        find.byKey(const ValueKey('parks-park-summary-p2')),
        findsNothing,
      );
      await _unmount(tester);
    });

    testWidgets("a search narrows the cards and is handed to the map's page",
        (tester) async {
      final searched = <String>[];
      await pumpList(tester, twoParks, onSearch: searched.add);
      await tester.enterText(
        find.byKey(const Key('parks-list-search')),
        'Umstead',
      );
      await tester.pump(const Duration(milliseconds: 300));
      await _settle(tester);
      expect(find.text('Pocahontas State Park'), findsNothing);
      expect(find.text('Umstead State Park'), findsOneWidget);
      expect(searched, ['Umstead']);
      await _unmount(tester);
    });

    testWidgets('opens on the search its controller already holds, and a '
        'search that finds nothing offers to clear it', (tester) async {
      phoneView(tester);
      final search = TextEditingController(text: 'zzz');
      addTearDown(search.dispose);
      final searched = <String>[];
      await tester.pumpWidget(_host(ParksListScreen(
        api: _ParksApi(),
        parks: twoParks,
        coursesByPark: const {},
        search: search,
        onSearch: searched.add,
      )));
      await _settle(tester);
      expect(find.byKey(const Key('parks-no-match')), findsOneWidget);
      expect(find.text('Pocahontas State Park'), findsNothing);
      await tester.tap(find.descendant(
        of: find.byKey(const Key('parks-no-match')),
        matching: find.text('Clear search'),
      ));
      await _settle(tester);
      expect(find.text('Pocahontas State Park'), findsOneWidget);
      expect(searched, ['']);
      await _unmount(tester);
    });

    testWidgets('a trail card reads Trail, whoever runs it', (tester) async {
      await pumpList(tester, [
        _park(
          id: 't1',
          name: 'Virginia Capital Trail',
          kind: 'trail',
          agency: 'other',
        ),
        _park(id: 'p1', name: 'Pocahontas State Park'),
        _park(id: 'f1', name: 'Jefferson National Forest', agency: 'usfs'),
        _park(id: 'r1', name: 'Back Bay Refuge', agency: 'usfws'),
      ]);
      // The list builds only the cards near the screen, so each label is
      // scrolled to before it is read.
      Future<void> seen(String label) async {
        await tester.scrollUntilVisible(
          find.text(label),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        expect(find.text(label), findsOneWidget);
      }

      await seen('Wildlife refuge');
      await seen('National forest');
      await seen('State park');
      await seen('Trail');
      expect(find.text('Park'), findsNothing);
      await _unmount(tester);
    });

    testWidgets('parks whose courses were not read still list, without lines '
        'or a summary', (tester) async {
      await pumpList(
          tester, [_park(id: 'p1', name: 'Pocahontas State Park')]);
      expect(find.text('Pocahontas State Park'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('park-course-lines-thumb')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('parks-park-summary-p1')),
        findsNothing,
      );
      await _unmount(tester);
    });
  });

  group('ParkCard', () {
    Widget card({
      List<ParkCourseListing>? courses,
      required VoidCallback onTap,
      bool done = false,
    }) =>
        _host(
          Scaffold(
            body: ListView(
              children: [
                ParkCard(
                  listing: _park(id: 'p1', name: 'Pocahontas State Park'),
                  courses: courses?.map(_summary).toList(),
                  onTap: onTap,
                  done: done,
                ),
              ],
            ),
          ),
        );

    testWidgets('draws the course lines without a map or a tile',
        (tester) async {
      phoneView(tester);
      await tester.pumpWidget(card(
        courses: [
          _course(id: 'a', distanceM: 5000),
          _course(id: 'b', distanceM: 21100),
        ],
        onTap: () {},
      ));
      await _settle(tester);
      expect(
        find.byKey(const ValueKey('park-course-lines-thumb')),
        findsOneWidget,
      );
      expect(find.byType(FlutterMap), findsNothing);
      expect(find.byType(TileLayer), findsNothing);
      // No tiles drawn, so no basemap credit is owed on the card.
      expect(find.textContaining('OpenStreetMap'), findsNothing);
      expect(find.textContaining('MapTiler'), findsNothing);
    });

    testWidgets('a tap on the picture opens the park', (tester) async {
      phoneView(tester);
      var opened = 0;
      await tester.pumpWidget(card(
        courses: [_course(id: 'a', distanceM: 5000)],
        onTap: () => opened++,
      ));
      await _settle(tester);
      await tester.tap(find.byType(ParkCourseLinesThumb));
      await tester.pump();
      expect(opened, 1);
      await tester.tap(find.text('Pocahontas State Park'));
      await tester.pump();
      expect(opened, 2);
    });

    testWidgets('is one button read as one label', (tester) async {
      phoneView(tester);
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(card(
        courses: [
          _course(id: 'a', distanceM: 5000),
          _course(id: 'b', distanceM: 21100),
        ],
        onTap: () {},
      ));
      await _settle(tester);
      const label =
          'Pocahontas State Park, State park, 2 courses · 5–21.1 km';
      expect(
        find.bySemanticsLabel(label),
        findsOneWidget,
      );
      expect(
        tester.getSemantics(find.bySemanticsLabel(label)),
        matchesSemantics(
          label: label,
          isButton: true,
          hasEnabledState: true,
          isEnabled: true,
          isFocusable: true,
          hasTapAction: true,
          hasFocusAction: true,
        ),
      );
      expect(find.bySemanticsLabel(RegExp('Map of')), findsNothing);
      handle.dispose();
    });

    // Decisions § 2945: a done park's card carries a check after its name
    // and is read as Done; never colour alone.
    testWidgets("a done park's card carries a check and reads Done after "
        'the name', (tester) async {
      phoneView(tester);
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(card(
        courses: [_course(id: 'a', distanceM: 5000)],
        onTap: () {},
        done: true,
      ));
      await _settle(tester);
      expect(find.byKey(const ValueKey('park-card-done-p1')), findsOneWidget);
      expect(
        find.bySemanticsLabel(
            'Pocahontas State Park, Done, State park, 1 course · 5 km'),
        findsOneWidget,
      );
      await tester.pumpWidget(card(
        courses: [_course(id: 'a', distanceM: 5000)],
        onTap: () {},
      ));
      await _settle(tester);
      expect(find.byKey(const ValueKey('park-card-done-p1')), findsNothing);
      expect(find.bySemanticsLabel(RegExp('Done')), findsNothing);
      handle.dispose();
    });

    testWidgets('shows the park glyph while there are no lines',
        (tester) async {
      phoneView(tester);
      var opened = 0;
      await tester.pumpWidget(card(courses: null, onTap: () => opened++));
      await _settle(tester);
      expect(
        find.byKey(const ValueKey('park-course-lines-thumb')),
        findsNothing,
      );
      expect(find.byIcon(Icons.park_outlined), findsOneWidget);
      await tester.tap(find.byIcon(Icons.park_outlined));
      await tester.pump();
      expect(opened, 1);
    });
  });

  group('ParkScreen', () {
    testWidgets('lists courses shortest first with readable distances, the '
        'laps chip and no Loop label', (tester) async {
      tallView(tester);
      await tester.pumpWidget(
        _host(
          ParkScreen(
            api: _ParksApi(courses: pocahontasCourses),
            listing: _park(
              id: 'p1',
              name: 'Pocahontas State Park',
              websiteUrl: 'https://www.dcr.virginia.gov/state-parks/pocahontas',
            ),
          ),
        ),
      );
      await _settle(tester);
      final order = [
        'Beaver Lake Trail',
        '5K',
        '10K',
        'Half marathon',
        'Marathon',
        '50K',
        'Aaa Closed',
      ];
      final ys = [for (final n in order) tester.getTopLeft(find.text(n)).dy];
      for (var i = 1; i < ys.length; i++) {
        expect(ys[i], greaterThan(ys[i - 1]), reason: order[i]);
      }
      expect(find.textContaining(RegExp(r'^5 km · ')), findsOneWidget);
      expect(find.textContaining(RegExp(r'^21\.1 km · ')), findsOneWidget);
      expect(find.textContaining(RegExp(r'^42\.2 km · ')), findsOneWidget);
      expect(find.textContaining(RegExp(r'^50 km · ')), findsOneWidget);
      expect(find.text('5 km · 45 m climb · Trail'), findsOneWidget);
      expect(find.textContaining('.00 km'), findsNothing);
      expect(find.text('Loop'), findsNothing);
      expect(
        find.byKey(const ValueKey('park-course-laps-k10')),
        findsOneWidget,
      );
      expect(_inCard('k10', find.text('2 laps')), findsOneWidget);
      expect(find.text('2 laps'), findsOneWidget);
      expect(_inCard('shut', find.text('Closed')), findsOneWidget);
      expect(find.text('7 courses'), findsOneWidget);
      expect(find.byKey(const Key('park-overview-map')), findsOneWidget);
      expect(find.text('Virginia · State park'), findsOneWidget);
      // The notices wait in About this park; the website is not there, it is
      // the bar's overflow (issue #1631 rule 5).
      await tester.tap(find.text('About this park'));
      await _settle(tester);
      expect(find.byKey(const Key('park-website')), findsNothing);
      expect(find.byKey(const Key('park-not-affiliated')), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const Key('park-group-permit')),
          matching: find.textContaining('may need a permit from the park'),
        ),
        findsOneWidget,
      );
      await _unmount(tester);
    });

    testWidgets('shows each course\'s season record', (tester) async {
      tallView(tester);
      await tester.pumpWidget(
        _host(
          ParkScreen(
            api: _ParksApi(
              courses: [_course(id: 'a'), _course(id: 'b', name: 'Bluff')],
              records: const {
                'a': ParkCourseRecord(
                  season: 2026,
                  timeSeconds: 1500,
                  displayName: 'Bea',
                ),
              },
            ),
            listing: _park(id: 'p1', name: 'Pocahontas State Park'),
          ),
        ),
      );
      await _settle(tester);
      expect(
        _inCard('a', find.text('Fastest in 2026: 25:00 by Bea')),
        findsOneWidget,
      );
      // A course with no time stays quiet, and so does the park once any
      // course has one.
      expect(_inCard('b', find.textContaining('No time')), findsNothing);
      expect(find.byKey(const Key('park-no-times-yet')), findsNothing);
      await _unmount(tester);
    });

    testWidgets('with no time on any course, the park says so once and no '
        'card repeats it', (tester) async {
      tallView(tester);
      await tester.pumpWidget(
        _host(
          ParkScreen(
            api: _ParksApi(
              courses: [_course(id: 'a'), _course(id: 'b', name: 'Bluff')],
            ),
            listing: _park(id: 'p1', name: 'Pocahontas State Park'),
          ),
        ),
      );
      await _settle(tester);
      expect(
        find.text('No times here yet this season. Yours could be the first.'),
        findsOneWidget,
      );
      expect(_inCard('a', find.textContaining('No time')), findsNothing);
      expect(_inCard('b', find.textContaining('No time')), findsNothing);
      await _unmount(tester);
    });

    testWidgets('shows how many ran each course this month, and nothing for '
        'a course nobody has', (tester) async {
      tallView(tester);
      final api = _ParksApi(
        courses: [
          _course(id: 'beaver', name: 'Beaver Lake Trail', distanceM: 4000),
          _course(id: 'k5', name: '5K', distanceM: 5000),
          _course(id: 'k10', name: '10K', distanceM: 10000),
        ],
        monthRunners: const {'beaver': 12, 'k10': 1},
      );
      await tester.pumpWidget(_host(ParkScreen(
        api: api,
        listing: _park(id: 'p1', name: 'Pocahontas State Park'),
      )));
      await _settle(tester);
      expect(
        tester.widget<Text>(find.byKey(const ValueKey('park-course-month-runners-beaver'))).data,
        '12 runners this month',
      );
      expect(
        tester.widget<Text>(find.byKey(const ValueKey('park-course-month-runners-k10'))).data,
        '1 runner this month',
      );
      expect(find.byKey(const ValueKey('park-course-month-runners-k5')), findsNothing);
      await _unmount(tester);
    });

    testWidgets('on a dark card over a light map each strip has the map ground '
        'for its edge', (tester) async {
      tallView(tester);
      await tester.pumpWidget(_host(Theme(
        data: ThemeData.dark(),
        child: ParkScreen(
          api: _ParksApi(courses: [
            _course(id: 'k5', name: '5K', distanceM: 5000),
            _course(id: 'k10', name: '10K', distanceM: 10000),
          ]),
          listing: _park(id: 'p1', name: 'Pocahontas State Park'),
        ),
      )));
      await _settle(tester);
      List<BoxDecoration> edged() => [
            for (final box in tester.widgetList<DecoratedBox>(find.descendant(
              of: find.byType(ParkScreen),
              matching: find.byType(DecoratedBox),
            )))
              if (box.decoration case final BoxDecoration d
                  when listEquals(
                      d.boxShadow, courseSwatchEdge(darkBasemap: false)))
                d,
          ];
      expect(edged().map((d) => d.color), [
        for (var i = 0; i < 2; i++) parkCourseLineColour(i, darkBasemap: false),
      ]);
      await tester.tap(find.text('5K'));
      await _settle(tester);
      expect(edged(), isNotEmpty, reason: 'the picked card keeps the edge');
      await _unmount(tester);
    });

    testWidgets('a failed runner count is said, with a retry, and the list '
        'stands', (tester) async {
      tallView(tester);
      final api = _ParksApi(
        courses: [_course(id: 'beaver', name: 'Beaver Lake Trail')],
        monthRunners: const {'beaver': 4},
        failMonthRunners: true,
      );
      await tester.pumpWidget(_host(ParkScreen(
        api: api,
        listing: _park(id: 'p1', name: 'Pocahontas State Park'),
      )));
      await _settle(tester);
      final failed = find.byKey(const Key('park-month-runners-failed'));
      expect(failed, findsOneWidget);
      expect(find.text('Beaver Lake Trail'), findsOneWidget);
      expect(find.byKey(const ValueKey('park-course-month-runners-beaver')), findsNothing);

      api.failMonthRunners = false;
      await tester.tap(find.descendant(of: failed, matching: find.text('Retry')));
      await _settle(tester);
      expect(api.monthRunnerReads, 2);
      expect(failed, findsNothing);
      expect(find.text('4 runners this month'), findsOneWidget);
      await _unmount(tester);
    });

    testWidgets('a signed-out reader is never asked for runner counts', (
      tester,
    ) async {
      tallView(tester);
      final api = _ParksApi(viewer: null, monthRunners: const {'c1': 3});
      await tester.pumpWidget(_host(ParkScreen(
        api: api,
        listing: _park(id: 'p1', name: 'Pocahontas State Park'),
      )));
      await _settle(tester);
      expect(api.monthRunnerReads, 0);
      expect(find.textContaining('this month'), findsNothing);
      await _unmount(tester);
    });

    testWidgets('a failed record read leaves the course list standing', (
      tester,
    ) async {
      tallView(tester);
      await tester.pumpWidget(
        _host(
          ParkScreen(
            api: _ParksApi(failRecords: true),
            listing: _park(id: 'p1', name: 'Pocahontas State Park'),
          ),
        ),
      );
      await _settle(tester);
      expect(find.text('Lake Loop'), findsOneWidget);
      expect(find.byKey(const Key('park-records-failed')), findsOneWidget);
      expect(find.textContaining('record:'), findsNothing);
      await _unmount(tester);
    });

    testWidgets('a signed-out reader gets the courses without records', (
      tester,
    ) async {
      tallView(tester);
      await tester.pumpWidget(
        _host(
          ParkScreen(
            api: _ParksApi(viewer: null),
            listing: _park(id: 'p1', name: 'Pocahontas State Park'),
          ),
        ),
      );
      await _settle(tester);
      expect(find.text('Lake Loop'), findsOneWidget);
      expect(find.byKey(const Key('park-records-failed')), findsNothing);
      expect(find.textContaining('this season'), findsNothing);
      await _unmount(tester);
    });

    testWidgets('opens on its map under the one title, then the course cards',
        (tester) async {
      phoneView(tester);
      final semantics = tester.ensureSemantics();
      await tester.pumpWidget(_host(ParkScreen(
        api: _ParksApi(courses: pocahontasCourses),
        listing: _park(id: 'p1', name: 'Pocahontas State Park'),
      )));
      await _settle(tester);
      // The name is the bar's title, and nothing stands between the bar and
      // the map (issue #1631 rule 2); the region and type open the sheet.
      expect(find.bySemanticsLabel('Pocahontas State Park'), findsOneWidget);
      final barTitle = find.byKey(const Key('park-bar-title'));
      expect(
        find.descendant(of: find.byType(AppBar), matching: barTitle),
        findsOneWidget,
      );
      expect(
        tester.getTopLeft(find.byKey(const Key('park-overview-map'))).dy,
        tester.getBottomLeft(find.byType(AppBar)).dy,
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('map-first-sheet')),
          matching: find.byKey(const Key('park-header-meta')),
        ),
        findsOneWidget,
      );
      final map = find.byKey(const Key('park-overview-map'));
      expect(map, findsOneWidget);
      expect(tester.getSize(map).height, greaterThanOrEqualTo(640 * 0.34));
      final firstCard = find.byKey(const ValueKey('park-course-beaver'));
      expect(
        tester.getTopLeft(map).dy,
        lessThan(tester.getTopLeft(firstCard).dy),
      );
      // The sheet peeks the count and the hint over the map's foot, under the
      // round stack: Where I am and the zoom pair, at the one seat (rule 7).
      // Whole course waits until the reader moves the map (rule 3).
      expect(find.byKey(const Key('park-sheet-title')), findsOneWidget);
      expect(find.text('7 courses'), findsOneWidget);
      expect(
        find.text('Pick a course to see where it goes and where to start.'),
        findsOneWidget,
      );
      expect(find.byKey(const Key('park-map-whole-course')), findsNothing);
      for (final key in const [
        'park-map-zoom-in',
        'park-map-zoom-out',
        'park-map-where-i-am',
      ]) {
        final control = find.byKey(Key(key)).hitTestable();
        expect(control, findsOneWidget, reason: key);
        expect(
          tester.getBottomLeft(control).dy,
          lessThanOrEqualTo(tester.getTopLeft(_sheetSurface()).dy),
          reason: '$key stands above the sheet',
        );
      }
      // The seat: the gutter in from the end edge, the small gap above the
      // resting sheet.
      final zoomOut = find.byKey(const Key('park-map-zoom-out'));
      expect(
        tester.getTopLeft(find.byType(MapAttribution)).dy -
            tester.getBottomLeft(zoomOut).dy,
        closeTo(MapControlSeat.gap, 0.5),
      );
      expect(
        tester.getBottomLeft(find.byType(MapAttribution)).dy,
        closeTo(tester.getTopLeft(_sheetSurface()).dy, 0.5),
      );
      expect(
        tester.getSize(find.byKey(const Key('park-overview-map'))).width -
            tester.getTopRight(zoomOut).dx,
        closeTo(MapControlSeat.end, 0.5),
      );
      // No labelled button over the map: the stack is round buttons alone.
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('map-first-controls')),
          matching: find.byWidgetPredicate(_labelledButton),
        ),
        findsNothing,
      );
      expect(find.byTooltip('Locate me'), findsOneWidget);
      semantics.dispose();
      await _unmount(tester);
    });

    testWidgets('the map takes a drag; Whole course brings every course back '
        'and the zoom buttons step one level', (tester) async {
      phoneView(tester);
      await tester.pumpWidget(_host(ParkScreen(
        api: _ParksApi(courses: [
          _course(id: 'a', name: 'Lake Loop'),
          _course(id: 'b', name: 'Bluff', distanceM: 4000),
        ]),
        listing: _park(id: 'p1', name: 'Deep Run Park'),
      )));
      await _settle(tester);
      final map = _parkMap(tester);
      final framed = map.camera;
      expect(map.readerMoved, isFalse);

      expect(find.byKey(const Key('park-map-whole-course')), findsNothing);
      // From the map's upper half, clear of the controls over its foot.
      await _dragMap(tester, const Offset(180, 80), const Offset(-120, 60));
      expect(map.readerMoved, isTrue);
      // Moved off its frame, the stack offers the way back, round, at its
      // top, so the buttons under it stay where they were.
      final zoomIn = tester.getTopLeft(find.byKey(const Key('park-map-zoom-in')));
      await tester.pump();
      final whole = find.byKey(const Key('park-map-whole-course'));
      expect(whole.hitTestable(), findsOneWidget);
      expect(tester.widget(whole), isA<MapRoundButton>());
      expect(
        tester.getBottomLeft(whole).dy,
        lessThan(tester.getTopLeft(find.byKey(const Key('park-map-where-i-am'))).dy),
      );
      expect(tester.getTopLeft(find.byKey(const Key('park-map-zoom-in'))), zoomIn);
      expect(map.camera.center.longitude,
          isNot(closeTo(framed.center.longitude, 1e-5)));

      await tester.tap(find.byKey(const Key('park-map-zoom-in')));
      await tester.pump();
      expect(map.camera.zoom, closeTo(framed.zoom + 1, 1e-9));
      await tester.tap(find.byKey(const Key('park-map-zoom-out')));
      await tester.pump();
      expect(map.camera.zoom, closeTo(framed.zoom, 1e-9));

      await tester.tap(find.byKey(const Key('park-map-whole-course')));
      await _settleMotion(tester);
      expect(map.camera.center.latitude, closeTo(framed.center.latitude, 1e-6));
      expect(map.camera.center.longitude, closeTo(framed.center.longitude, 1e-6));
      expect(map.camera.zoom, closeTo(framed.zoom, 0.01));
      await tester.pump();
      expect(find.byKey(const Key('park-map-whole-course')), findsNothing);
      await _unmount(tester);
    });

    testWidgets('Locate me marks the place on the map; a refused location is '
        'a note at the top of the sheet, never a toast', (tester) async {
      phoneView(tester);
      var refuse = true;
      await tester.pumpWidget(_host(ParkScreen(
        api: _ParksApi(),
        listing: _park(id: 'p1', name: 'Deep Run Park'),
        locate: () async {
          if (refuse) throw const LocationPermanentlyDeniedException();
          return _fix(37.02, -77.01);
        },
      )));
      await _settle(tester);
      await tester.tap(find.byKey(const Key('park-map-where-i-am')));
      await _settle(tester);
      final note = find.byKey(const Key('park-locate-note'));
      expect(note, findsOneWidget);
      expect(
        find.descendant(
          of: note,
          matching: find.textContaining('Location is off for this app'),
        ),
        findsOneWidget,
      );
      expect(find.byKey(const Key('locate-open-settings')), findsOneWidget);
      expect(find.byKey(const ValueKey('park-reader-place')), findsNothing);
      // Inside the sheet, not over the map.
      expect(
        find.descendant(of: find.byKey(const ValueKey('map-first-sheet')), matching: note),
        findsOneWidget,
      );
      expect(find.byKey(const Key('topBannerAction')), findsNothing);

      refuse = false;
      await tester.tap(find.byKey(const Key('park-map-where-i-am')));
      await _settle(tester);
      expect(note, findsNothing);
      expect(find.byKey(const ValueKey('park-reader-place')), findsOneWidget);
      final map = _parkMap(tester);
      expect(map.readerMoved, isTrue);
      expect(map.camera.zoom, greaterThanOrEqualTo(15));
      await _unmount(tester);
    });

    testWidgets('a long course name reads whole on its card at 1.3x text', (
      tester,
    ) async {
      phoneView(tester);
      const long = 'The Lakeside and Ridge Connector Loop Through the Old '
          'Hardwood Forest';
      await tester.pumpWidget(_host(
        ParkScreen(
          api: _ParksApi(courses: [_course(id: 'long', name: long)]),
          listing: _park(id: 'p1', name: 'Pocahontas State Park'),
        ),
        textScale: 1.3,
      ));
      await _settle(tester);
      final name = find.byKey(const ValueKey('park-course-name-long'));
      await _scrollSheetTo(tester, name);
      expect(tester.widget<Text>(name).data, long);
      final paragraph = tester.renderObject<RenderParagraph>(
        find.descendant(of: name, matching: find.byType(RichText)),
      );
      expect(paragraph.didExceedMaxLines, isFalse);
      expect(tester.takeException(), isNull);
      await _unmount(tester);
    });

    testWidgets('About this park holds the description, the website and both '
        'notices', (tester) async {
      tallView(tester);
      final listing = ParkListing(
        park: ParkRow(
          id: 'p1',
          slug: 'pocahontas',
          name: 'Pocahontas State Park',
          description: 'A lake park in the piedmont.',
          kind: 'park',
          agency: 'state',
          regionCode: 'US-VA',
          countryCode: 'US',
          timezone: 'America/New_York',
          websiteUrl: 'https://example.org/park',
          isActive: true,
          createdAt: DateTime.parse('2026-01-01T00:00:00Z'),
        ),
        season: 2026,
        month: 11,
      );
      await tester.pumpWidget(_host(ParkScreen(api: _ParksApi(), listing: listing)));
      await _settle(tester);
      expect(find.text('A lake park in the piedmont.'), findsNothing);
      expect(find.byKey(const Key('park-not-affiliated')), findsNothing);
      await tester.tap(find.byKey(const Key('park-about')));
      await _settle(tester);
      expect(find.text('A lake park in the piedmont.'), findsOneWidget);
      expect(find.byKey(const Key('park-not-affiliated')), findsOneWidget);
      expect(find.byKey(const Key('park-group-permit')), findsOneWidget);
      // The website is an action about the page: the bar's overflow, with
      // what the row does (issue #1631 rule 5).
      expect(find.byKey(const Key('park-website')), findsNothing);
      await tester.tap(find.byKey(const Key('park-menu')));
      await _settle(tester);
      expect(find.byKey(const Key('park-website')), findsOneWidget);
      expect(find.text("The park's own site, in your browser"), findsOneWidget);
      await _unmount(tester);
    });

    testWidgets('a card picks its course: the map draws it with Start here, '
        'and a card offers Run this course and Directions to the start, its '
        'name opening the course', (tester) async {
      tallView(tester);
      final opened = <Uri>[];
      final api = _ParksApi(
        courses: [
          _course(id: 'a', name: 'Lake Loop', routeId: 'route-1'),
          // Bluff lies north of Lake Loop, so a frame on one alone differs.
          _course(
            id: 'b',
            name: 'Bluff',
            distanceM: 4000,
            waypoints: [
              for (final w in _loop())
                {...w, 'lat': (w['lat'] as double) + 0.03},
            ],
          ),
        ],
        records: const {
          'a': ParkCourseRecord(season: 2026, timeSeconds: 1500),
        },
      );
      await tester.pumpWidget(_host(ParkScreen(
        api: api,
        listing: _park(id: 'p1', name: 'Pocahontas State Park'),
        launch: (uri) async {
          opened.add(uri);
          return true;
        },
      )));
      await _settle(tester);
      expect(find.byKey(const Key('park-picked-course')), findsNothing);
      final map = _parkMap(tester);
      final every = map.camera;
      await tester.tap(find.byKey(const ValueKey('park-course-a')));
      await _settle(tester);
      await _settleMotion(tester);
      final picked = find.byKey(const Key('park-picked-course'));
      expect(picked, findsOneWidget);
      // The map frames the picked course alone: the camera leaves the middle
      // of both courses for Lake Loop, the southern one.
      final onPick = map.camera.center.latitude;
      expect(onPick, lessThan(every.center.latitude - 0.005));
      // The sheet holds the card alone: no course list behind it.
      expect(find.byKey(const ValueKey('park-course-b')), findsNothing);
      expect(
        tester.widget<Text>(find.byKey(const Key('park-picked-name'))).data,
        'Lake Loop',
      );
      expect(
        find.descendant(of: picked, matching: find.text('Fastest in 2026: 25:00')),
        findsOneWidget,
      );
      expect(find.byKey(const Key('park-picked-run')), findsOneWidget);
      expect(find.bySemanticsLabel('Directions to the start'), findsOneWidget);
      // Two buttons at most, one of them filled; the name opens the course
      // (issue #1631 rules 4 and 6).
      expect(
        find.descendant(
            of: picked,
            matching: find.byWidgetPredicate(_labelledButton)),
        findsNWidgets(2),
      );
      expect(
        find.descendant(of: picked, matching: find.byType(FilledButton)),
        findsOneWidget,
      );
      expect(find.text('Course details'), findsNothing);
      await tester.tap(find.byKey(const Key('park-picked-directions')));
      await _settle(tester);
      // Straight to the maps app, at the course's own start.
      expect(opened, hasLength(1));
      expect(opened.single.host, anyOf('www.google.com', 'maps.apple.com'));
      final start = _loop().first;
      expect(
        Uri.decodeFull('${opened.single}'),
        contains(
          '${(start['lat'] as num).toStringAsFixed(5)},'
          '${(start['lng'] as num).toStringAsFixed(5)}',
        ),
      );
      expect(find.byType(ParkCourseScreen), findsNothing);
      expect(find.byKey(const Key('park-overview-start-here-label')), findsOneWidget);
      expect(
        tester.widget<ParkCoursesOverviewMap>(find.byType(ParkCoursesOverviewMap)).selected,
        0,
      );

      await tester.tap(find.byKey(const Key('park-picked-close')));
      await _settle(tester);
      await _settleMotion(tester);
      expect(picked, findsNothing);
      expect(find.byKey(const Key('park-overview-start-here-label')), findsNothing);
      // Back to every course: both in view, the camera north again (the
      // sheet stays where the pick raised it, so the frame pads for more).
      expect(map.camera.center.latitude, greaterThan(onPick + 0.005));
      final bounds = map.camera.visibleBounds;
      expect(bounds.contains(const LatLng(37.0, -77.0)), isTrue);
      expect(bounds.contains(const LatLng(37.04, -76.998)), isTrue);
      expect(find.byKey(const ValueKey('park-course-b')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('park-course-b')));
      await _settle(tester);
      // No official route on Bluff, so Directions is the filled action and
      // the name is still the way to its page.
      expect(find.byKey(const Key('park-picked-run')), findsNothing);
      expect(
        tester.widget(find.byKey(const Key('park-picked-directions'))),
        isA<FilledButton>(),
      );
      await tester.tap(find.byKey(const Key('park-picked-details')));
      await _settle(tester);
      expect(find.byType(ParkCourseScreen), findsOneWidget);
      await _unmount(tester);
    });

    testWidgets('over a 3-button bar the stack keeps its seat and the sheet '
        'ends above the bar, at rest and with a course picked; nothing is '
        'filled at rest and Run this course is the one filled button, in the '
        'sheet (issue #1631 rules 1 and 4 to 7)', (tester) async {
      simulateThreeButtonBar(tester);
      await tester.pumpWidget(_host(ParkScreen(
        api: _ParksApi(
          courses: [
            _course(id: 'a', name: 'Lake Loop', routeId: 'route-1'),
            _course(id: 'b', name: 'Bluff', distanceM: 4000),
          ],
        ),
        listing: _park(
          id: 'p1',
          name: 'Pocahontas State Park',
          websiteUrl: 'https://example.org/park',
        ),
      )));
      await _settle(tester);
      expectMapPageSeat(tester);
      expectMapPageActions(tester, filled: null);
      // The park's website is a row of the bar's menu, the bar's one action.
      expect(
        find.descendant(
          of: find.byType(AppBar),
          matching: find.byWidgetPredicate(_labelledButton),
        ),
        findsNothing,
      );
      expect(find.byKey(const Key('park-menu')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('park-course-a')));
      await _settle(tester);
      await _settleMotion(tester);
      final picked = find.byKey(const Key('park-picked-course'));
      expect(picked, findsOneWidget);
      expectMapPageSeat(tester);
      expectMapPageActions(
        tester,
        filled: find.byKey(const Key('park-picked-run')),
      );
      expect(
        find.descendant(
            of: picked, matching: find.byWidgetPredicate(_labelledButton)),
        findsNWidgets(2),
      );
      final barTop = kSeatScreen.height - kThreeButtonBar.bottom;
      expect(
        tester.getRect(find.byKey(const Key('park-picked-run'))).bottom,
        lessThanOrEqualTo(barTop),
      );

      await tester.tap(find.byKey(const Key('park-picked-close')));
      await _settle(tester);
      await _settleMotion(tester);
      expect(picked, findsNothing);
      expectMapPageSeat(tester);
      expectMapPageActions(tester, filled: null);
      await _unmount(tester);
    });

    testWidgets('a pick moves the screen reader to the picked course\'s '
        'heading, and closing it returns to the card picked from', (
      tester,
    ) async {
      tallView(tester);
      final handle = tester.ensureSemantics();
      final moved = <Object?>[];
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockDecodedMessageHandler<Object?>(
          SystemChannels.accessibility, (m) async {
        if (m is Map && m['type'] == 'focus') moved.add(m['nodeId']);
        return null;
      });
      addTearDown(() => messenger.setMockDecodedMessageHandler<Object?>(
          SystemChannels.accessibility, null));
      await tester.pumpWidget(_host(ParkScreen(
        api: _ParksApi(
          courses: [
            _course(id: 'a', name: 'Lake Loop'),
            _course(id: 'b', name: 'Bluff', distanceM: 4000),
          ],
        ),
        listing: _park(id: 'p1', name: 'Pocahontas State Park'),
      )));
      await _settle(tester);
      expect(moved, isEmpty);

      await tester.tap(find.byKey(const ValueKey('park-course-b')));
      await _settle(tester);
      await _settleMotion(tester);
      final heading =
          tester.getSemantics(find.byKey(const Key('park-picked-name')));
      expect(heading.flagsCollection.isHeader, isTrue);
      expect(moved, [heading.id]);

      moved.clear();
      await tester.tap(find.byKey(const Key('park-picked-close')));
      await _settle(tester);
      await _settleMotion(tester);
      final card = tester
          .getSemantics(find.byKey(const ValueKey('park-course-name-b')));
      expect(card.label, contains('Bluff'));
      expect(moved, [card.id]);
      expect(
        card.id,
        isNot(tester
            .getSemantics(find.byKey(const ValueKey('park-course-name-a')))
            .id),
      );
      handle.dispose();
      await _unmount(tester);
    });

    testWidgets('closing a course picked far down a long list brings its '
        'card back into view and sends the screen reader to it', (
      tester,
    ) async {
      phoneView(tester);
      final handle = tester.ensureSemantics();
      final moved = <Object?>[];
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockDecodedMessageHandler<Object?>(
          SystemChannels.accessibility, (m) async {
        if (m is Map && m['type'] == 'focus') moved.add(m['nodeId']);
        return null;
      });
      addTearDown(() => messenger.setMockDecodedMessageHandler<Object?>(
          SystemChannels.accessibility, null));
      await tester.pumpWidget(_host(ParkScreen(
        api: _ParksApi(
          courses: [
            for (var i = 0; i < 30; i++)
              _course(
                id: 'c$i',
                name: 'Course $i',
                distanceM: 1000.0 + 100 * i,
              ),
          ],
        ),
        listing: _park(id: 'p1', name: 'Pocahontas State Park'),
      )));
      await _settle(tester);
      final last = find.byKey(const ValueKey('park-course-c29'));
      expect(last, findsNothing, reason: 'the list builds cards lazily');

      final list = Scrollable.of(
        tester.element(find.byKey(const Key('park-sheet-title'))),
      ).position;
      for (var i = 0; i < 40 && last.evaluate().isEmpty; i++) {
        list.jumpTo(math.min(list.pixels + 200, list.maxScrollExtent));
        await tester.pump();
      }
      await tester.ensureVisible(last);
      await tester.pump();
      await tester.tap(last);
      await _settle(tester);
      await _settleMotion(tester);
      expect(
        tester.widget<Text>(find.byKey(const Key('park-picked-name'))).data,
        'Course 29',
      );
      // The picked card is short, so the list comes back at its top.
      expect(list.pixels, 0);

      moved.clear();
      await tester.tap(find.byKey(const Key('park-picked-close')));
      for (var i = 0; i < 40; i++) {
        await tester.pump();
      }
      await _settleMotion(tester);
      final name = find.byKey(const ValueKey('park-course-name-c29'));
      expect(name.hitTestable(), findsOneWidget);
      expect(moved, [tester.getSemantics(name).id]);
      handle.dispose();
      await _unmount(tester);
    });

    testWidgets('closing a course whose card is above where the list '
        'comes back steps up to it and sends the screen reader to it', (
      tester,
    ) async {
      phoneView(tester);
      final handle = tester.ensureSemantics();
      final moved = <Object?>[];
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockDecodedMessageHandler<Object?>(
          SystemChannels.accessibility, (m) async {
        if (m is Map && m['type'] == 'focus') moved.add(m['nodeId']);
        return null;
      });
      addTearDown(() => messenger.setMockDecodedMessageHandler<Object?>(
          SystemChannels.accessibility, null));
      await tester.pumpWidget(_host(ParkScreen(
        api: _ParksApi(
          courses: [
            for (var i = 0; i < 30; i++)
              _course(
                id: 'c$i',
                name: 'Course $i',
                distanceM: 1000.0 + 100 * i,
              ),
          ],
        ),
        listing: _park(id: 'p1', name: 'Pocahontas State Park'),
      )));
      await _settle(tester);
      final last = find.byKey(const ValueKey('park-course-c12'));
      expect(last, findsNothing, reason: 'the list builds cards lazily');

      final list = Scrollable.of(
        tester.element(find.byKey(const Key('park-sheet-title'))),
      ).position;
      for (var i = 0; i < 40 && last.evaluate().isEmpty; i++) {
        list.jumpTo(math.min(list.pixels + 200, list.maxScrollExtent));
        await tester.pump();
      }
      await tester.ensureVisible(last);
      await tester.pump();
      await tester.tap(last);
      await _settle(tester);
      await _settleMotion(tester);
      expect(
        tester.widget<Text>(find.byKey(const Key('park-picked-name'))).data,
        'Course 12',
      );
      // The picked card is short, so the list comes back at its top.
      expect(list.pixels, 0);

      moved.clear();
      // Registered before the close, so it runs first after the list is laid
      // out again: the list stands at its end when the card is looked for.
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => list.jumpTo(list.maxScrollExtent),
      );
      await tester.tap(find.byKey(const Key('park-picked-close')));
      for (var i = 0; i < 40; i++) {
        await tester.pump();
      }
      await _settleMotion(tester);
      final name = find.byKey(const ValueKey('park-course-name-c12'));
      expect(name.hitTestable(), findsOneWidget);
      expect(moved, [tester.getSemantics(name).id]);
      handle.dispose();
      await _unmount(tester);
    });

    testWidgets('a second tap on the picked card opens its course', (
      tester,
    ) async {
      tallView(tester);
      await tester.pumpWidget(_host(ParkScreen(
        api: _ParksApi(),
        listing: _park(id: 'p1', name: 'Deep Run Park'),
      )));
      await _settle(tester);
      await tester.tap(find.text('Lake Loop'));
      await _settle(tester);
      expect(find.byType(ParkCourseScreen), findsNothing);
      // The list card has given way to the picked card, which opens it.
      expect(find.byKey(const ValueKey('park-course-c1')), findsNothing);
      await tester.tap(find.byKey(const Key('park-picked-name')));
      await _settle(tester);
      await tester.pump(const Duration(seconds: 1));
      expect(
        tester.widget<ParkCourseScreen>(find.byType(ParkCourseScreen)).courseId,
        'c1',
      );
      await _unmount(tester);
    });

    testWidgets('a tap on another course\'s line picks that course instead of '
        'opening the picked one', (tester) async {
      phoneView(tester);
      await tester.pumpWidget(_host(ParkScreen(
        api: _ParksApi(courses: [
          _course(id: 'a', name: 'Lake Loop'),
          _course(id: 'b', name: 'Bluff', distanceM: 4000),
        ]),
        listing: _park(id: 'p1', name: 'Deep Run Park'),
      )));
      await _settle(tester);
      await tester.tap(find.byKey(const ValueKey('park-course-a')));
      await _settle(tester);
      await _settleMotion(tester);
      // Both courses run the same trail: a tap on it steps to the next.
      final map = _parkMap(tester);
      final north = _loop()[6];
      final at = tester.getTopLeft(find.byType(FlutterMap)) +
          map.camera.latLngToScreenOffset(
              LatLng(north['lat'] as double, north['lng'] as double));
      await tester.tapAt(at);
      await _settle(tester);
      expect(find.byType(ParkCourseScreen), findsNothing);
      expect(
        tester.widget<Text>(find.byKey(const Key('park-picked-name'))).data,
        'Bluff',
      );
      await _unmount(tester);
    });

    testWidgets('a closed course offers no directions and no run, only its '
        'page', (tester) async {
      tallView(tester);
      await tester.pumpWidget(_host(ParkScreen(
        api: _ParksApi(courses: [
          _course(id: 'shut', name: 'Closed loop', status: 'closed', routeId: 'route-1'),
        ]),
        listing: _park(id: 'p1', name: 'Deep Run Park'),
      )));
      await _settle(tester);
      await tester.tap(find.byKey(const ValueKey('park-course-shut')));
      await _settle(tester);
      expect(find.byKey(const Key('park-picked-course')), findsOneWidget);
      expect(find.byKey(const Key('park-picked-run')), findsNothing);
      expect(find.byKey(const Key('park-picked-directions')), findsNothing);
      // Its name is the one way on, to its page.
      expect(
        find.descendant(
            of: find.byKey(const Key('park-picked-course')),
            matching: find.byWidgetPredicate(_labelledButton)),
        findsNothing,
      );
      await tester.tap(find.byKey(const Key('park-picked-details')));
      await _settle(tester);
      expect(find.byType(ParkCourseScreen), findsOneWidget);
      await _unmount(tester);
    });

    testWidgets('on iOS a picked course never blocks the pop, so the edge '
        'swipe keeps working', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      try {
        tallView(tester);
        await tester.pumpWidget(_host(ParkScreen(
          api: _ParksApi(),
          listing: _park(id: 'p1', name: 'Deep Run Park'),
        )));
        await _settle(tester);
        await tester.tap(find.text('Lake Loop'));
        await _settle(tester);
        expect(find.byKey(const Key('park-picked-course')), findsOneWidget);
        expect(
          tester
              .widget<PopScope>(find.byKey(const Key('park-back-scope')))
              .canPop,
          isTrue,
        );
        await _unmount(tester);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });

    testWidgets('with no course picked the back leaves the park', (
      tester,
    ) async {
      tallView(tester);
      await tester.pumpWidget(_host(Builder(
        builder: (context) => TextButton(
          onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(
            builder: (_) => ParkScreen(
              api: _ParksApi(),
              listing: _park(id: 'p1', name: 'Deep Run Park'),
            ),
          )),
          child: const Text('open'),
        ),
      )));
      await tester.tap(find.text('open'));
      await _settle(tester);
      await tester.pump(const Duration(seconds: 1));
      expect(find.byType(ParkScreen), findsOneWidget);
      await tester.binding.handlePopRoute();
      await _settle(tester);
      await tester.pump(const Duration(seconds: 1));
      expect(find.byType(ParkScreen), findsNothing);
      await _unmount(tester);
    });

    testWidgets("the phone's back closes the picked card before the park", (
      tester,
    ) async {
      tallView(tester);
      await tester.pumpWidget(_host(ParkScreen(
        api: _ParksApi(),
        listing: _park(id: 'p1', name: 'Deep Run Park'),
      )));
      await _settle(tester);
      await tester.tap(find.text('Lake Loop'));
      await _settle(tester);
      expect(find.byKey(const Key('park-picked-course')), findsOneWidget);
      await tester.binding.handlePopRoute();
      await _settle(tester);
      expect(find.byKey(const Key('park-picked-course')), findsNothing);
      expect(find.byType(ParkScreen), findsOneWidget);
      await _unmount(tester);
    });

    // The whole trip on a phone-sized screen, so a redesign of either page
    // cannot drop the way to the start with every other test still green
    // (issue #1584: it sat behind a button named Board).
    // 1.5x is the owner's reading size: the picked card's three actions have
    // to fit there too, without scrolling inside the card.
    for (final textScale in [1.0, 1.5])
    testWidgets('the trip at ${textScale}x text: pick a course, get '
        'directions to ITS start, open its page, find the way there again, '
        'and load it to run', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      addTearDown(() => pendingArmRunWithRoute.value = null);
      final opened = <Uri>[];
      // Two courses on one trail with different start lines, as at Cold
      // Harbor: the directions must be the picked course's.
      final api = _ParksApi(
        courses: [
          _course(
            id: 'k5',
            name: 'Cold Harbor, 5 km',
            distanceM: 5000,
            routeId: 'route-5',
            startGate: (lat: 37.001, lng: -77.0, bearing: 0, halfWidth: 15),
            endGate: (lat: 37.001, lng: -77.0, bearing: 0, halfWidth: 15),
          ),
          _course(
            id: 'k10',
            name: 'Cold Harbor, 10 km',
            distanceM: 10000,
            routeId: 'route-10',
            startGate: (lat: 37.002, lng: -77.0, bearing: 0, halfWidth: 15),
            endGate: (lat: 37.002, lng: -77.0, bearing: 0, halfWidth: 15),
            routeGuide: {
              'version': 1,
              'lang': 'en',
              'getting_there': 'Park at the visitor center.',
              'steps': [
                {'kind': 'start', 'at_m': 0, 'name': 'Main Trail'},
                {'kind': 'finish', 'at_m': 10000},
              ],
            },
          ),
        ],
      );
      await tester.pumpWidget(_host(ParkScreen(
        api: api,
        listing: _park(
          id: 'p1',
          name: 'Cold Harbor, Richmond National Battlefield Park',
        ),
        launch: (uri) async {
          opened.add(uri);
          return true;
        },
      ), textScale: textScale));
      await _settle(tester);

      final card = find.byKey(const ValueKey('park-course-k10'));
      await _scrollSheetTo(tester, card);
      await tester.tap(card);
      await tester.pumpAndSettle(const Duration(milliseconds: 100),
          EnginePhase.sendSemanticsUpdate, const Duration(seconds: 3));
      expect(
        tester.widget<Text>(find.byKey(const Key('park-picked-name'))).data,
        'Cold Harbor, 10 km',
      );

      // On the card, without scrolling: run it, get there, open it.
      for (final key in const [
        'park-picked-run',
        'park-picked-directions',
        'park-picked-details',
      ]) {
        expect(find.byKey(Key(key)).hitTestable(), findsOneWidget, reason: key);
      }
      await tester.tap(find.byKey(const Key('park-picked-directions')));
      await _settle(tester);
      expect(opened, hasLength(1));
      expect(Uri.decodeFull('${opened.single}'), contains('37.00200,-77.00000'));

      await tester.tap(find.byKey(const Key('park-picked-details')));
      await _settle(tester);
      await tester.pump(const Duration(seconds: 1));
      expect(find.byType(ParkCourseScreen), findsOneWidget);
      // Run this course is in reach before any scrolling.
      expect(
        find.byKey(const Key('park-course-run')).hitTestable(),
        findsOneWidget,
      );
      final page = find.descendant(
        of: find.byType(ParkCourseScreen),
        matching: find.byType(Scrollable),
      ).first;
      final directions = find.byKey(const Key('course-ends-get-directions'));
      await tester.scrollUntilVisible(directions, 200, scrollable: page);
      expect(find.text('Park at the visitor center.'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.byKey(const Key('course-ends-start-finish-coords')),
        200,
        scrollable: page,
      );
      expect(
        tester
            .widget<SelectableText>(
                find.byKey(const Key('course-ends-start-finish-coords')))
            .data,
        '37.00200, -77.00000',
      );
      await tester.ensureVisible(directions);
      await tester.pump();
      await tester.tap(directions);
      await _settle(tester);
      expect(opened, hasLength(2));
      expect(Uri.decodeFull('${opened.last}'), contains('37.00200,-77.00000'));

      await tester.tap(find.byKey(const Key('park-course-run')));
      await _settle(tester);
      expect(pendingArmRunWithRoute.value?.id, 'route-10');
      await _unmount(tester);
    });

    Future<void> pumpEventRun(WidgetTester tester, _ParksApi api) async {
      await tester.pumpWidget(_host(Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => loadEventParkCourseIntoRecorder(
              context,
              api: api,
              courseId: 'c1',
              busy: (_) {},
            ),
            child: const Text('go'),
          ),
        ),
      )));
      await tester.tap(find.text('go'));
      await _settle(tester);
    }

    testWidgets("a group run's Run this course reads the course by id and "
        'loads its clipped line into the recorder', (tester) async {
      addTearDown(() => pendingArmRunWithRoute.value = null);
      final api = _ParksApi(courses: [_course(routeId: 'route-1')]);
      await pumpEventRun(tester, api);
      expect(api.courseByIdReads, ['c1']);
      expect(pendingArmRunWithRoute.value?.id, 'route-1');
      expect(api.clippedRoutes, ['route-1']);
      await _unmount(tester);
    });

    for (final (status, line) in [
      (
        'closed',
        'This course is closed right now. Check the course page before you go.',
      ),
      ('seasonal', 'This course is in a seasonal closure right now.'),
    ])
      testWidgets("a group run's course that is $status by the time it is "
          'pressed is not loaded, and says so', (tester) async {
        addTearDown(() => pendingArmRunWithRoute.value = null);
        final api = _ParksApi(
          courses: [_course(routeId: 'route-1', status: status)],
        );
        await pumpEventRun(tester, api);
        expect(pendingArmRunWithRoute.value, isNull);
        expect(api.routeReads, isEmpty);
        expect(find.text(line), findsOneWidget);
        await _unmount(tester);
      });

    testWidgets("a group run's course that cannot be read loads nothing and "
        'offers Retry', (tester) async {
      addTearDown(() => pendingArmRunWithRoute.value = null);
      final api = _ParksApi(courses: [_course(routeId: 'route-1')])
        ..failCourseById = true;
      await pumpEventRun(tester, api);
      expect(pendingArmRunWithRoute.value, isNull);
      expect(
        find.text(
          "Couldn't load this course. Check your connection and try again.",
        ),
        findsOneWidget,
      );
      api.failCourseById = false;
      await tester.tap(find.text('Retry'));
      await _settle(tester);
      expect(pendingArmRunWithRoute.value?.id, 'route-1');
      await _unmount(tester);
    });

    testWidgets('Run this course on the picked card loads the clipped course '
        'line into the recorder', (tester) async {
      tallView(tester);
      addTearDown(() => pendingArmRunWithRoute.value = null);
      final api = _ParksApi(courses: [_course(routeId: 'route-1')]);
      await tester.pumpWidget(_host(ParkScreen(
        api: api,
        listing: _park(id: 'p1', name: 'Pocahontas State Park'),
      )));
      await _settle(tester);
      await tester.tap(find.byKey(const ValueKey('park-course-c1')));
      await _settle(tester);
      await tester.tap(find.byKey(const Key('park-picked-run')));
      await _settle(tester);
      expect(pendingArmRunWithRoute.value?.id, 'route-1');
      expect(api.clippedRoutes, ['route-1']);
      await _unmount(tester);
    });

    testWidgets('Run this course on the picked card lands on the recorder '
        'with the course loaded and nothing left over the shell',
        (tester) async {
      tallView(tester);
      addTearDown(() => pendingArmRunWithRoute.value = null);
      final routes = captureRouteRequests();
      final starts = captureStartRequests();
      final api = _ParksApi(courses: [_course(routeId: 'route-1')]);
      await pumpShell(tester, await makeShellStores());
      await pushOverShell(
        tester,
        ParkScreen(
          api: api,
          listing: _park(id: 'p1', name: 'Pocahontas State Park'),
        ),
      );
      await _settle(tester);
      await tester.tap(find.byKey(const ValueKey('park-course-c1')));
      await _settle(tester);
      await tester.tap(find.byKey(const Key('park-picked-run')));
      await settleShell(tester);
      expect(find.byType(ParkScreen), findsNothing);
      expect(shellNavigator(tester).canPop(), isFalse);
      expect(shellPage(tester), shellRunPage);
      expect(routes, ['route-1']);
      expect(pendingArmRunWithRoute.value, isNull);
      expect(starts, isEmpty, reason: 'loaded, not started');
      await _unmount(tester);
    });

    testWidgets("Run this course on the course's page lands on the recorder "
        'with the course loaded and nothing left over the shell',
        (tester) async {
      tallView(tester);
      addTearDown(() => pendingArmRunWithRoute.value = null);
      final routes = captureRouteRequests();
      final starts = captureStartRequests();
      await pumpShell(tester, await makeShellStores());
      await pushOverShell(
        tester,
        ParkCourseScreen(
          api: _ParksApi(),
          listing: _park(id: 'p1', name: 'Pocahontas State Park'),
          course: _course(routeId: 'route-1'),
        ),
      );
      await _settle(tester);
      await tester.tap(find.byKey(const Key('park-course-run')));
      await settleShell(tester);
      expect(find.byType(ParkCourseScreen), findsNothing);
      expect(shellNavigator(tester).canPop(), isFalse);
      expect(shellPage(tester), shellRunPage);
      expect(routes, ['route-1']);
      expect(pendingArmRunWithRoute.value, isNull);
      expect(starts, isEmpty, reason: 'loaded, not started');
      await _unmount(tester);
    });

    testWidgets(
        "after Run this course the Run tab's card says the course is loaded, "
        "with the course page's own start-box sentence and directions",
        (tester) async {
      tallView(tester);
      addTearDown(() => pendingArmRunWithRoute.value = null);
      final course = _course(
        routeId: 'route-1',
        startGate: (lat: 37.0, lng: -77.0, bearing: 0, halfWidth: 15),
        endGate: (lat: 37.0, lng: -77.0, bearing: 180, halfWidth: 15),
        walkIn: const {
          'line': [
            [-77.003, 37.0],
            [-77.0, 37.0],
          ],
          'distance_m': 270,
          'car_park': {'lat': 37.0003, 'lng': -77.0033},
        },
      );
      final api = _ParksApi(courses: [course]);
      await pumpShell(tester, await makeShellStores(), api: api);
      await pushOverShell(
        tester,
        ParkCourseScreen(
          api: api,
          listing: _park(id: 'p1', name: 'Pocahontas State Park'),
          course: course,
        ),
      );
      await _settle(tester);
      final pageSentence =
          tester.widget<Text>(find.byKey(const Key('course-ends-instruction')));
      final pageDirections = find.descendant(
        of: find.byKey(const Key('course-ends-get-directions')),
        matching: find.byType(Text),
      );
      final pageLabel = tester.widget<Text>(pageDirections).data;
      expect(pageLabel, 'Get directions to the car park');

      await tester.tap(find.byKey(const Key('park-course-run')));
      await settleShell(tester);
      expect(shellPage(tester), shellRunPage);
      await pumpUntil(
        tester,
        () => find.byKey(const Key('run-course-loaded')).evaluate().isNotEmpty,
        describe: "the Run tab's card to read the course",
      );
      expect(find.text('Course loaded and ready to run.'), findsOneWidget);
      expect(
        tester.widget<Text>(find.byKey(const Key('run-course-boxes'))).data,
        pageSentence.data,
      );
      expect(
        find.descendant(
          of: find.byKey(const Key('run-course-directions')),
          matching: find.text(pageLabel!),
        ),
        findsOneWidget,
      );
      // A shell with an api hydrates Today's caches from it on mount.
      await pumpUntilStoreWritesSettle(tester);
      await _unmount(tester);
    });

    group('the picked card on a small or turned phone (#1631)', () {
      setUpAll(loadAppFont);

      void view(WidgetTester tester, Size size, EdgeInsets bars) {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        final insets = FakeViewPadding(
          left: bars.left,
          top: bars.top,
          right: bars.right,
          bottom: bars.bottom,
        );
        tester.view.padding = insets;
        tester.view.viewPadding = insets;
        addTearDown(tester.view.reset);
      }

      Widget page(double textScale) => _host(
        ParkScreen(
          api: _ParksApi(
            courses: [
              _course(
                id: 'a',
                name: 'Footbridge and Lake Shore Loop',
                distanceM: 10000,
                routeId: 'route-1',
              ),
              _course(id: 'b', name: 'Bluff', distanceM: 14000),
            ],
            records: const {
              'a': ParkCourseRecord(season: 2026, timeSeconds: 2500),
            },
          ),
          listing: _park(id: 'p1', name: 'Pocahontas State Park'),
        ),
        textScale: textScale,
        theme: AppTheme.light,
      );

      Future<void> pick(WidgetTester tester) async {
        final card = find.byKey(const ValueKey('park-course-a'));
        // Reaching the card raises the sheet over most of the map first.
        await _scrollSheetTo(tester, card);
        await tester.ensureVisible(card);
        await tester.pump();
        await tester.tap(card);
        await _settle(tester);
        await _settleMotion(tester);
        await _settleMotion(tester);
      }

      /// The map the sheet leaves, holding the picked line and the stack.
      Rect expectCourseInSight(WidgetTester tester) {
        final map = tester.getRect(find.byType(FlutterMap));
        final sheet = tester.getRect(_sheetSurface());
        final covered = sheet.intersect(map);
        expect(
          covered.width * covered.height,
          lessThanOrEqualTo(map.width * map.height * 0.505),
          reason: 'the card hides at most half of the map',
        );
        final free = sheet.width < map.width
            ? Rect.fromLTRB(sheet.right, map.top, map.right, map.bottom)
            : Rect.fromLTRB(map.left, map.top, map.right, sheet.top);
        final camera = _parkMap(tester).camera;
        for (final w in _loop()) {
          final at = camera.latLngToScreenOffset(
                LatLng(w['lat'] as double, w['lng'] as double),
              ) +
              map.topLeft;
          expect(free.contains(at), isTrue, reason: '$at outside $free');
        }
        for (final key in const [
          'park-map-where-i-am',
          'park-map-zoom-in',
          'park-map-zoom-out',
        ]) {
          final button = find.byKey(Key(key));
          expect(button.hitTestable(), findsOneWidget, reason: key);
          final at = tester.getRect(button);
          expect(free.contains(at.topLeft), isTrue, reason: '$key $at $free');
          expect(
            free.contains(at.bottomRight),
            isTrue,
            reason: '$key $at $free',
          );
        }
        return free;
      }

      for (final (size, bars) in const [
        (Size(360, 640), EdgeInsets.fromLTRB(0, 24, 0, 48)),
        (Size(390, 844), EdgeInsets.fromLTRB(0, 47, 0, 34)),
        (Size(320, 568), EdgeInsets.fromLTRB(0, 20, 0, 48)),
        (Size(640, 360), EdgeInsets.fromLTRB(0, 24, 48, 0)),
        (Size(844, 390), EdgeInsets.fromLTRB(47, 0, 47, 21)),
      ]) {
        for (final textScale in const [1.0, 1.5, 2.0]) {
          testWidgets('${size.width.toInt()}x${size.height.toInt()} at '
              '${textScale}x text: half the map at most, the line and the '
              'stack in sight, the card at its name and both buttons reached '
              'inside the card', (tester) async {
            view(tester, size, bars);
            await tester.pumpWidget(page(textScale));
            await _settle(tester);
            await pick(tester);

            expectCourseInSight(tester);
            if (bars.bottom > 0) expectMapPageSeat(tester);
            final sheet = tester.getRect(_sheetSurface());
            final name = tester.getRect(
              find.byKey(const Key('park-picked-name')),
            );
            expect(name.top, inInclusiveRange(sheet.top, sheet.top + 48));

            // A swipe up scrolls the card; it does not raise it over the map.
            await tester.drag(
              find.byKey(const Key('park-picked-name')),
              const Offset(0, -300),
            );
            await _settle(tester);
            await _settleMotion(tester);
            expectCourseInSight(tester);

            for (final key in const [
              'park-picked-run',
              'park-picked-directions',
            ]) {
              final button = find.byKey(Key(key));
              await tester.scrollUntilVisible(
                button,
                40,
                scrollable: _parkSheet(),
              );
              await tester.pump();
              expect(button.hitTestable(), findsOneWidget, reason: key);
              expect(
                tester.getRect(button).bottom,
                lessThanOrEqualTo(size.height - bars.bottom + 0.5),
                reason: key,
              );
            }
            expectCourseInSight(tester);
            expect(tester.takeException(), isNull);
            await _unmount(tester);
          });
        }
      }

      testWidgets('at large text the buttons come before the facts, at '
          'ordinary text after them', (tester) async {
        for (final (textScale, first) in const [(1.0, false), (1.5, true)]) {
          view(
            tester,
            const Size(390, 844),
            const EdgeInsets.fromLTRB(0, 47, 0, 34),
          );
          await tester.pumpWidget(page(textScale));
          await _settle(tester);
          await pick(tester);
          expect(
            tester.getRect(find.byKey(const Key('park-picked-run'))).top <
                tester.getRect(find.byKey(const Key('park-picked-stats'))).top,
            first,
            reason: '${textScale}x',
          );
          await _unmount(tester);
        }
      });

      testWidgets('turning the phone with a course picked frames it again '
          'beside the card, and back above it', (tester) async {
        const upright = EdgeInsets.fromLTRB(0, 47, 0, 34);
        const onItsSide = EdgeInsets.fromLTRB(47, 0, 47, 21);
        view(tester, const Size(390, 844), upright);
        await tester.pumpWidget(page(1));
        await _settle(tester);
        await pick(tester);
        final before = expectCourseInSight(tester);

        view(tester, const Size(844, 390), onItsSide);
        await _settle(tester);
        await _settleMotion(tester);
        expect(tester.getRect(_sheetSurface()).width, 422);
        expectCourseInSight(tester);
        expectMapPageSeat(tester);

        view(tester, const Size(390, 844), upright);
        await _settle(tester);
        await _settleMotion(tester);
        expect(expectCourseInSight(tester), before);
        expectMapPageSeat(tester);
        await _unmount(tester);
      });
    });

    testWidgets('fits a 320x640 phone at 2x text with a course picked', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(_host(
        ParkScreen(
          api: _ParksApi(courses: pocahontasCourses),
          listing: _park(id: 'p1', name: 'Pocahontas State Park'),
        ),
        textScale: 2,
      ));
      await _settle(tester);
      await _scrollSheetTo(tester, find.byKey(const ValueKey('park-course-shut')));
      await _settle(tester);
      await tester.tap(find.byKey(const ValueKey('park-course-shut')));
      await _settle(tester);
      expect(find.byKey(const Key('park-picked-course')), findsOneWidget);
      expect(tester.takeException(), isNull);
      await _unmount(tester);
    });

    testWidgets('fits a 360x640 phone at 2x text', (tester) async {
      phoneView(tester);
      await tester.pumpWidget(
        _host(
          ParkScreen(
            api: _ParksApi(courses: pocahontasCourses),
            listing: _park(
              id: 'p1',
              name: 'Pocahontas State Park',
              websiteUrl: 'https://example.org/park',
            ),
          ),
          textScale: 2,
        ),
      );
      await _settle(tester);
      expect(tester.takeException(), isNull);
      await _unmount(tester);
    });
  });

  group('saved copies with no signal (#1584)', () {
    testWidgets(
      'a course viewed before opens from the saved copy, says so, and '
      'Refresh reads it again once there is signal',
      (tester) async {
        tallView(tester);
        final cache = _MemoryCache();
        final course = _course(id: 'c1', name: 'Lake Loop');
        await cache.saveCourse(course, now: DateTime(2026, 11, 2, 9));
        final api = _ParksApi(courses: [course])..offline = true;
        await tester.pumpWidget(
          _host(
            ParkCourseScreen.byId(
              api: api,
              listing: _park(id: 'p1', name: 'Deep Run Park'),
              courseId: 'c1',
              cache: cache,
            ),
          ),
        );
        await _settle(tester);
        expect(find.byKey(const Key('park-course-read-failed')), findsNothing);
        expect(find.byKey(const Key('course-ends')), findsOneWidget);
        expect(find.byKey(const Key('park-saved-copy')), findsOneWidget);
        expect(
          find.text(
            'Saved copy from Nov 2, 2026. No connection, so it may be '
            'out of date.',
          ),
          findsOneWidget,
        );
        api.offline = false;
        await tester.tap(find.byKey(const Key('park-saved-copy-refresh')));
        await _settle(tester);
        expect(api.courseByIdReads, ['c1', 'c1']);
        expect(find.byKey(const Key('park-saved-copy')), findsNothing);
        await _unmount(tester);
      },
    );

    testWidgets('a course never viewed still says it could not load', (
      tester,
    ) async {
      tallView(tester);
      final api = _ParksApi(courses: [_course(id: 'c1')])..offline = true;
      await tester.pumpWidget(
        _host(
          ParkCourseScreen.byId(
            api: api,
            listing: _park(id: 'p1', name: 'Deep Run Park'),
            courseId: 'c1',
            cache: _MemoryCache(),
          ),
        ),
      );
      await _settle(tester);
      expect(find.byKey(const Key('park-course-read-failed')), findsOneWidget);
      expect(find.byKey(const Key('park-saved-copy')), findsNothing);
      await _unmount(tester);
    });

    testWidgets(
      'a course page keeps its course and its route, and Run this course '
      'loads the route already here with no signal',
      (tester) async {
        tallView(tester);
        addTearDown(() => pendingArmRunWithRoute.value = null);
        final cache = _MemoryCache();
        final course = _course(id: 'c1', routeId: 'route-1');
        final api = _ParksApi(courses: [course]);
        await tester.pumpWidget(
          _host(
            ParkCourseScreen(
              api: api,
              listing: _park(id: 'p1', name: 'Pocahontas State Park'),
              course: course,
              cache: cache,
            ),
          ),
        );
        await _settle(tester);
        expect(api.routeReads, ['route-1']);
        expect(cache.courses.keys, ['c1']);
        expect(cache.routes.keys, ['route-1']);
        // The signal goes; the route read when the page opened still runs.
        api.offline = true;
        await tester.tap(find.byKey(const Key('park-course-run')));
        await _settle(tester);
        expect(api.routeReads, ['route-1']);
        expect(pendingArmRunWithRoute.value?.id, 'route-1');
        expect(pendingArmRunWithRoute.value?.waypoints.map((w) => w.lat), [
          37.0,
          37.01,
        ]);
        expect(
          find.text(
            "Couldn't load this course. Check your connection and try again.",
          ),
          findsNothing,
        );
        await _unmount(tester);
      },
    );

    testWidgets('a course opened from its saved copy runs on its saved route', (
      tester,
    ) async {
      tallView(tester);
      addTearDown(() => pendingArmRunWithRoute.value = null);
      final cache = _MemoryCache();
      final course = _course(id: 'c1', routeId: 'route-1');
      await cache.saveCourse(course);
      await cache.saveRoute(
        cm.Route(
          id: 'route-1',
          name: 'Lake Loop',
          waypoints: const [
            Waypoint(lat: 37.0, lng: -77.0),
            Waypoint(lat: 37.02, lng: -77.0),
          ],
          distanceMetres: 1100,
        ),
        const [
          Waypoint(lat: 37.0, lng: -77.0),
          Waypoint(lat: 37.02, lng: -77.0),
        ],
      );
      final api = _ParksApi(courses: [course])..offline = true;
      await tester.pumpWidget(
        _host(
          ParkCourseScreen.byId(
            api: api,
            listing: _park(id: 'p1', name: 'Pocahontas State Park'),
            courseId: 'c1',
            cache: cache,
          ),
        ),
      );
      await _settle(tester);
      expect(find.byKey(const Key('park-saved-copy')), findsOneWidget);
      await tester.tap(find.byKey(const Key('park-course-run')));
      await _settle(tester);
      expect(pendingArmRunWithRoute.value?.id, 'route-1');
      expect(pendingArmRunWithRoute.value?.waypoints.map((w) => w.lat), [
        37.0,
        37.02,
      ]);
      await _unmount(tester);
    });

    testWidgets('a park viewed before opens from the saved copy and says so', (
      tester,
    ) async {
      tallView(tester);
      final cache = _MemoryCache();
      await cache.saveParkCourses('p1', [
        _course(id: 'c1', name: 'Lake Loop'),
      ], now: DateTime(2026, 11, 2, 9));
      final api = _ParksApi(
        courses: [_course(id: 'c1', name: 'Lake Loop')],
      )..offline = true;
      await tester.pumpWidget(
        _host(
          ParkScreen(
            api: api,
            listing: _park(id: 'p1', name: 'Deep Run Park'),
            cache: cache,
          ),
        ),
      );
      await _settle(tester);
      expect(find.text("Couldn't load park courses."), findsNothing);
      expect(find.byKey(const Key('park-saved-copy')), findsOneWidget);
      expect(find.byKey(const ValueKey('park-course-c1')), findsOneWidget);
      // Refresh with signal back: the server's list, and no note.
      api.offline = false;
      await tester.tap(find.byKey(const Key('park-saved-copy-refresh')));
      await _settle(tester);
      expect(find.byKey(const Key('park-saved-copy')), findsNothing);
      await _unmount(tester);
    });

    testWidgets(
        'a course opened from a park\'s saved copy says its date and is not '
        'saved again as today\'s', (tester) async {
      tallView(tester);
      final cache = _MemoryCache();
      final course = _course(id: 'c1', name: 'Lake Loop');
      final api = _ParksApi(courses: [course])..offline = true;
      await tester.pumpWidget(
        _host(
          ParkCourseScreen(
            api: api,
            listing: _park(id: 'p1', name: 'Deep Run Park'),
            course: course,
            savedAt: DateTime(2026, 11, 2, 9),
            fromPark: true,
            cache: cache,
          ),
        ),
      );
      await _settle(tester);
      expect(cache.courses, isEmpty);
      expect(
        find.text(
          'Saved copy from Nov 2, 2026. No connection, so it may be '
          'out of date.',
        ),
        findsOneWidget,
      );
      await _unmount(tester);
    });

    testWidgets('a park\'s saved copy hands its date to the course it opens',
        (tester) async {
      tallView(tester);
      final cache = _MemoryCache();
      await cache.saveParkCourses('p1', [
        _course(id: 'c1', name: 'Lake Loop'),
      ], now: DateTime(2026, 11, 2, 9));
      final api = _ParksApi(
        courses: [_course(id: 'c1', name: 'Lake Loop')],
      )..offline = true;
      await tester.pumpWidget(
        _host(
          ParkScreen(
            api: api,
            listing: _park(id: 'p1', name: 'Deep Run Park'),
            cache: cache,
          ),
        ),
      );
      await _settle(tester);
      await tester.tap(find.byKey(const ValueKey('park-course-c1')));
      await _settle(tester);
      await tester.tap(find.byKey(const Key('park-picked-details')));
      await _settle(tester);
      expect(
        tester.widget<ParkCourseScreen>(find.byType(ParkCourseScreen)).savedAt,
        DateTime(2026, 11, 2, 9),
      );
      expect(cache.courses, isEmpty);
      await _unmount(tester);
    });

    testWidgets('a course handed over fresh is kept for next time', (
      tester,
    ) async {
      tallView(tester);
      final cache = _MemoryCache();
      final course = _course(id: 'c1', name: 'Lake Loop');
      await tester.pumpWidget(
        _host(
          ParkCourseScreen(
            api: _ParksApi(courses: [course]),
            listing: _park(id: 'p1', name: 'Deep Run Park'),
            course: course,
            fromPark: true,
            cache: cache,
          ),
        ),
      );
      await _settle(tester);
      expect(cache.courses.keys, ['c1']);
      expect(find.byKey(const Key('park-saved-copy')), findsNothing);
      await _unmount(tester);
    });

    testWidgets(
        'a park page on its saved copy reads again by itself when signal '
        'comes back, and the fresh courses replace the copy', (tester) async {
      tallView(tester);
      final cache = _MemoryCache();
      await cache.saveParkCourses('p1', [
        _course(id: 'c1', name: 'Lake Loop'),
      ], now: DateTime(2026, 11, 2, 9));
      final api = _ParksApi(
        courses: [
          _course(id: 'c1', name: 'Lake Loop'),
          _course(id: 'c2', name: 'River Trail'),
        ],
      )..offline = true;
      await tester.pumpWidget(
        _host(
          ParkScreen(
            api: api,
            listing: _park(id: 'p1', name: 'Deep Run Park'),
            cache: cache,
          ),
        ),
      );
      await _settle(tester);
      expect(find.byKey(const Key('park-saved-copy')), findsOneWidget);
      expect(find.byKey(const ValueKey('park-course-c2')), findsNothing);
      connectivity.add([ConnectivityResult.none]);
      await _settle(tester);
      api.offline = false;
      connectivity.add([ConnectivityResult.mobile]);
      await _settle(tester);
      expect(find.byKey(const Key('park-saved-copy')), findsNothing);
      expect(find.byKey(const ValueKey('park-course-c2')), findsOneWidget);
      expect(
        find.text('Still no connection. Showing the saved copy.'),
        findsNothing,
      );
      // Fresh data: the page stops listening.
      expect(connectivity.hasListener, isFalse);
      await _unmount(tester);
    });

    Future<_ParksApi> pickOnSavedCopy(WidgetTester tester) async {
      tallView(tester);
      final cache = _MemoryCache();
      await cache.saveParkCourses('p1', [
        _course(id: 'c1', name: 'Lake Loop'),
        _course(id: 'c2', name: 'River Trail', distanceM: 3000),
      ], now: DateTime(2026, 11, 2, 9));
      final api = _ParksApi(courses: [])..offline = true;
      await tester.pumpWidget(
        _host(
          ParkScreen(
            api: api,
            listing: _park(id: 'p1', name: 'Deep Run Park'),
            cache: cache,
          ),
        ),
      );
      await _settle(tester);
      expect(find.byKey(const Key('park-saved-copy')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('park-course-c2')));
      await _settle(tester);
      await _settleMotion(tester);
      expect(
        tester.widget<Text>(find.byKey(const Key('park-picked-name'))).data,
        'River Trail',
      );
      return api;
    }

    testWidgets(
        'a course picked on the saved copy stays picked when fresh courses '
        'replace it, though a new course now sorts ahead of it', (tester) async {
      final api = await pickOnSavedCopy(tester);
      api.courses.addAll([
        _course(id: 'c0', name: 'Short Spur', distanceM: 400),
        _course(id: 'c1', name: 'Lake Loop'),
        _course(id: 'c2', name: 'River Trail', distanceM: 3000),
      ]);
      api.offline = false;
      connectivity.add([ConnectivityResult.none]);
      await _settle(tester);
      connectivity.add([ConnectivityResult.wifi]);
      await _settle(tester);
      expect(find.byKey(const Key('park-saved-copy')), findsNothing);
      expect(
        tester.widget<Text>(find.byKey(const Key('park-picked-name'))).data,
        'River Trail',
      );
      await _unmount(tester);
    });

    testWidgets(
        'closing a course whose card moved when fresh courses replaced the '
        'saved copy returns the screen reader to that course\'s own card', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      final moved = <Object?>[];
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockDecodedMessageHandler<Object?>(
          SystemChannels.accessibility, (m) async {
        if (m is Map && m['type'] == 'focus') moved.add(m['nodeId']);
        return null;
      });
      addTearDown(() => messenger.setMockDecodedMessageHandler<Object?>(
          SystemChannels.accessibility, null));
      final api = await pickOnSavedCopy(tester);
      api.courses.addAll([
        _course(id: 'c0', name: 'Short Spur', distanceM: 400),
        _course(id: 'c1', name: 'Lake Loop'),
        _course(id: 'c2', name: 'River Trail', distanceM: 3000),
      ]);
      api.offline = false;
      connectivity.add([ConnectivityResult.none]);
      await _settle(tester);
      connectivity.add([ConnectivityResult.wifi]);
      await _settle(tester);
      expect(find.byKey(const Key('park-saved-copy')), findsNothing);

      moved.clear();
      await tester.tap(find.byKey(const Key('park-picked-close')));
      await _settle(tester);
      await _settleMotion(tester);
      final card = tester
          .getSemantics(find.byKey(const ValueKey('park-course-name-c2')));
      expect(card.label, contains('River Trail'));
      expect(moved, [card.id]);
      handle.dispose();
      await _unmount(tester);
    });

    testWidgets(
        'a course picked on the saved copy is let go when the fresh courses '
        'no longer have it', (tester) async {
      final api = await pickOnSavedCopy(tester);
      api.courses.addAll([
        _course(id: 'c0', name: 'Short Spur', distanceM: 400),
        _course(id: 'c1', name: 'Lake Loop'),
      ]);
      api.offline = false;
      connectivity.add([ConnectivityResult.none]);
      await _settle(tester);
      connectivity.add([ConnectivityResult.wifi]);
      await _settle(tester);
      expect(find.byKey(const Key('park-saved-copy')), findsNothing);
      expect(find.byKey(const Key('park-picked-course')), findsNothing);
      expect(find.byKey(const ValueKey('park-course-c0')), findsOneWidget);
      await _unmount(tester);
    });

    testWidgets(
        'a course page on its saved copy keeps it, with no banner, when signal '
        'comes back but the read still fails', (tester) async {
      tallView(tester);
      final cache = _MemoryCache();
      final course = _course(id: 'c1', name: 'Lake Loop');
      await cache.saveCourse(course, now: DateTime(2026, 11, 2, 9));
      final api = _ParksApi(courses: [course])..offline = true;
      await tester.pumpWidget(
        _host(
          ParkCourseScreen.byId(
            api: api,
            listing: _park(id: 'p1', name: 'Deep Run Park'),
            courseId: 'c1',
            cache: cache,
          ),
        ),
      );
      await _settle(tester);
      expect(api.courseByIdReads, ['c1']);
      // Online at start, so the same state again is not a return.
      connectivity.add([ConnectivityResult.wifi]);
      await _settle(tester);
      expect(api.courseByIdReads, ['c1']);
      for (var i = 0; i < 2; i++) {
        connectivity.add([ConnectivityResult.none]);
        await _settle(tester);
        connectivity.add([ConnectivityResult.wifi]);
        await _settle(tester);
      }
      expect(api.courseByIdReads, ['c1', 'c1', 'c1']);
      expect(find.byKey(const Key('park-saved-copy')), findsOneWidget);
      expect(find.byKey(const Key('course-ends')), findsOneWidget);
      expect(
        find.text('Still no connection. Showing the saved copy.'),
        findsNothing,
      );
      // Refresh pressed by hand still says so.
      await tester.tap(find.byKey(const Key('park-saved-copy-refresh')));
      await _settle(tester);
      expect(
        find.text('Still no connection. Showing the saved copy.'),
        findsOneWidget,
      );
      await _unmount(tester);
    });

    testWidgets(
        'a course page on its saved copy reads again when the app comes back '
        'to the foreground', (tester) async {
      tallView(tester);
      final cache = _MemoryCache();
      final course = _course(id: 'c1', name: 'Lake Loop');
      final api = _ParksApi(courses: [course])..offline = true;
      await tester.pumpWidget(
        _host(
          ParkCourseScreen(
            api: api,
            listing: _park(id: 'p1', name: 'Deep Run Park'),
            course: course,
            savedAt: DateTime(2026, 11, 2, 9),
            fromPark: true,
            cache: cache,
          ),
        ),
      );
      await _settle(tester);
      expect(find.byKey(const Key('park-saved-copy')), findsOneWidget);
      api.offline = false;
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await _settle(tester);
      expect(api.courseByIdReads, ['c1']);
      expect(find.byKey(const Key('park-saved-copy')), findsNothing);
      await _unmount(tester);
      // Resuming starts supabase_flutter's token refresh ticker; pausing
      // stops it, so the test does not end with a timer pending.
      await tester.pump(const Duration(milliseconds: 1));
      for (final s in [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(s);
      }
    });

    testWidgets('leaving a page on its saved copy stops listening', (
      tester,
    ) async {
      tallView(tester);
      final cache = _MemoryCache();
      final course = _course(id: 'c1', name: 'Lake Loop');
      await cache.saveCourse(course);
      final api = _ParksApi(courses: [course])..offline = true;
      await tester.pumpWidget(
        _host(
          ParkCourseScreen.byId(
            api: api,
            listing: _park(id: 'p1', name: 'Deep Run Park'),
            courseId: 'c1',
            cache: cache,
          ),
        ),
      );
      await _settle(tester);
      expect(connectivity.hasListener, isTrue);
      await _unmount(tester);
      expect(connectivity.hasListener, isFalse);
      connectivity.add([ConnectivityResult.none]);
      connectivity.add([ConnectivityResult.wifi]);
      await tester.pump();
      expect(api.courseByIdReads, ['c1']);
    });

    testWidgets('a park page keeps the courses it loaded', (tester) async {
      tallView(tester);
      final cache = _MemoryCache();
      final api = _ParksApi(courses: [_course(id: 'c1')]);
      await tester.pumpWidget(
        _host(
          ParkScreen(
            api: api,
            listing: _park(id: 'p1', name: 'Deep Run Park'),
            cache: cache,
          ),
        ),
      );
      await _settle(tester);
      expect(cache.parks['p1']?.value.map((c) => c.course.id), ['c1']);
      expect(find.byKey(const Key('park-saved-copy')), findsNothing);
      await _unmount(tester);
    });
  });

  group('ParkCourseScreen', () {
    testWidgets(
        'opened by id from a list row, it reads its own course whole before '
        'drawing it (decisions § 2706)', (tester) async {
      tallView(tester);
      final api = _ParksApi(courses: [_course(id: 'c1', name: 'Lake Loop')]);
      await tester.pumpWidget(
        _host(
          ParkCourseScreen.byId(
            api: api,
            listing: _park(id: 'p1', name: 'Deep Run Park'),
            courseId: 'c1',
            name: 'Lake Loop',
          ),
        ),
      );
      expect(find.byKey(const Key('park-course-reading')), findsOneWidget);
      expect(find.text('Lake Loop'), findsOneWidget);
      await _settle(tester);
      expect(api.courseByIdReads, ['c1']);
      expect(find.byKey(const Key('park-course-reading')), findsNothing);
      // The whole line: its start-and-finish point comes from the course's
      // own geometry, which a list row no longer carries.
      expect(
        tester
            .widget<SelectableText>(
                find.byKey(const Key('course-ends-start-finish-coords')))
            .data,
        '37.00000, -77.00000',
      );
      expect(find.byType(ParkCourseMap), findsOneWidget);
      await _unmount(tester);
    });

    testWidgets('a failed course read offers a retry that reads it again',
        (tester) async {
      tallView(tester);
      final api = _ParksApi(courses: [_course(id: 'c1')])..failCourseById = true;
      await tester.pumpWidget(
        _host(
          ParkCourseScreen.byId(
            api: api,
            listing: _park(id: 'p1', name: 'Deep Run Park'),
            courseId: 'c1',
          ),
        ),
      );
      await _settle(tester);
      expect(find.byKey(const Key('park-course-read-failed')), findsOneWidget);
      expect(find.text("Couldn't load this course."), findsOneWidget);
      api.failCourseById = false;
      await tester.tap(find.text('Retry'));
      await _settle(tester);
      expect(api.courseByIdReads, ['c1', 'c1']);
      expect(find.byKey(const Key('course-ends')), findsOneWidget);
      await _unmount(tester);
    });

    testWidgets('a course that is gone says so rather than loading forever',
        (tester) async {
      tallView(tester);
      final api = _ParksApi(courses: [_course(id: 'c1')]);
      await tester.pumpWidget(
        _host(
          ParkCourseScreen.byId(
            api: api,
            listing: _park(id: 'p1', name: 'Deep Run Park'),
            courseId: 'pulled',
          ),
        ),
      );
      await _settle(tester);
      expect(find.byKey(const Key('park-course-gone')), findsOneWidget);
      // Not listed is not a failure: no "Couldn't", and no retry to offer.
      expect(find.text('Course not found'), findsOneWidget);
      expect(
        find.text("This course isn't listed, or isn't listed any more."),
        findsOneWidget,
      );
      expect(find.text("Couldn't open this course."), findsNothing);
      await _unmount(tester);
    });

    testWidgets(
        'a loop gives one start-and-finish point to copy, read by its name', (
      tester,
    ) async {
      tallView(tester);
      String? copied;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            copied = (call.arguments as Map)['text'] as String?;
          }
          return null;
        },
      );
      addTearDown(() => tester.binding.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null));
      await tester.pumpWidget(
        _host(
          ParkCourseScreen(
            api: _ParksApi(),
            listing: _park(id: 'p1', name: 'Deep Run Park'),
            course: _course(),
          ),
        ),
      );
      await _settle(tester);
      expect(find.byKey(const Key('course-ends')), findsOneWidget);
      expect(find.byKey(const Key('course-ends-start')), findsNothing);
      expect(find.byKey(const Key('course-ends-finish')), findsNothing);
      expect(
        tester
            .widget<SelectableText>(
                find.byKey(const Key('course-ends-start-finish-coords')))
            .data,
        '37.00000, -77.00000',
      );
      final copy = find.byKey(const Key('course-ends-start-finish-copy'));
      expect(
        tester.getSemantics(copy),
        matchesSemantics(
          label: 'Copy start and finish coordinates',
          isButton: true,
          hasTapAction: true,
        ),
      );
      await tester.ensureVisible(copy);
      await tester.tap(copy);
      await _settle(tester);
      expect(copied, '37.00000, -77.00000');
      expect(find.text('Coordinates copied'), findsOneWidget);
      await tester.pump(const Duration(seconds: 4));
      await _unmount(tester);
    });

    testWidgets(
        'a course that ends elsewhere gives a start and a finish, each with '
        'directions in the maps app', (tester) async {
      tallView(tester);
      final opened = <Uri>[];
      await tester.pumpWidget(
        _host(
          ParkCourseScreen(
            api: _ParksApi(),
            listing: _park(id: 'p1', name: 'Deep Run Park'),
            course: _course(
              shape: 'point_to_point',
              waypoints: [
                {'lat': 37.0, 'lng': -77.0, 'ele': 100},
                {'lat': 37.005, 'lng': -77.0, 'ele': 101},
                {'lat': 37.01, 'lng': -77.001, 'ele': 102},
              ],
            ),
            launch: (uri) async {
              opened.add(uri);
              return true;
            },
          ),
        ),
      );
      await _settle(tester);
      expect(
        tester
            .widget<SelectableText>(
                find.byKey(const Key('course-ends-start-coords')))
            .data,
        '37.00000, -77.00000',
      );
      expect(
        tester
            .widget<SelectableText>(
                find.byKey(const Key('course-ends-finish-coords')))
            .data,
        '37.01000, -77.00100',
      );
      final directions =
          find.byKey(const Key('course-ends-finish-directions'));
      expect(
        tester.getSemantics(directions),
        matchesSemantics(
          label: 'Directions to the finish',
          isButton: true,
          hasTapAction: true,
        ),
      );
      await tester.ensureVisible(directions);
      await tester.tap(directions);
      await _settle(tester);
      expect(opened, hasLength(1));
      expect(opened.single.toString(), contains('37.01000%2C-77.00100'));
      await _unmount(tester);
    });

    testWidgets('the park name is a link to the park screen', (tester) async {
      tallView(tester);
      await tester.pumpWidget(
        _host(
          ParkCourseScreen(
            api: _ParksApi(),
            listing: _park(id: 'p1', name: 'Deep Run Park'),
            course: _course(),
          ),
        ),
      );
      await _settle(tester);
      final link = find.byKey(const Key('park-course-park-link'));
      expect(
        tester.getSemantics(link),
        matchesSemantics(
          label: 'Deep Run Park · Virginia: park page',
          isLink: true,
          hasTapAction: true,
        ),
      );
      await tester.tap(link);
      await _settle(tester);
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byType(ParkScreen), findsOneWidget);
      await _unmount(tester);
    });

    testWidgets('opened from its park, the park link goes back to it', (
      tester,
    ) async {
      tallView(tester);
      await tester.pumpWidget(
        _host(
          ParkScreen(
            api: _ParksApi(),
            listing: _park(id: 'p1', name: 'Deep Run Park'),
          ),
        ),
      );
      await _settle(tester);
      await tester.tap(find.text('Lake Loop'));
      await _settle(tester);
      await tester.pump(const Duration(seconds: 1));
      // The card picks the course; Course details opens it.
      expect(find.byType(ParkCourseScreen), findsNothing);
      await tester.tap(find.byKey(const Key('park-picked-details')));
      await _settle(tester);
      await tester.pump(const Duration(seconds: 1));
      expect(find.byType(ParkCourseScreen), findsOneWidget);
      await tester.tap(find.byKey(const Key('park-course-park-link')));
      await _settle(tester);
      await tester.pump(const Duration(seconds: 1));
      // Back from the course lands on the picked course it was opened from.
      expect(find.byType(ParkCourseScreen), findsNothing);
      expect(find.byKey(const Key('park-picked-course')), findsOneWidget);
      expect(find.byType(ParkScreen), findsOneWidget);
      await _unmount(tester);
    });

    testWidgets(
      'a course an organised group shares gets the give-way note, naming no one',
      (tester) async {
        tallView(tester);
        await tester.pumpWidget(
          _host(
            ParkCourseScreen(
              api: _ParksApi(),
              listing: _park(id: 'p1', name: 'Deep Run Park'),
              course: _course(
                name: 'Deep Run Park, 5 km',
                distanceM: 5000,
                sharedUse: 'saturday_morning_group',
              ),
            ),
          ),
        );
        await _settle(tester);
        final notices = find.byKey(const Key('park-course-notices'));
        final note = find.descendant(
          of: notices,
          matching: find.byKey(const Key('park-course-shared-use')),
        );
        expect(note, findsOneWidget);
        expect(
          find.descendant(
            of: note,
            matching: find.text(
              'Organised groups use these paths on Saturday mornings. '
              'Give way, and avoid timing an effort through them.',
            ),
          ),
          findsOneWidget,
        );
        expect(
          find.textContaining(
            'Times here are Threkir times on these paths. '
            'They are not results of any event held on them.',
            findRichText: true,
          ),
          findsOneWidget,
        );
        final y = (String k) => tester.getTopLeft(find.byKey(Key(k))).dy;
        expect(y('park-course-safety'), lessThan(y('park-course-shared-use')));
        expect(
          y('park-course-shared-use'),
          lessThan(y('park-course-group-permit')),
        );
        expect(y('park-course-group-permit'), lessThan(y('park-course-hours')));
        expect(y('park-course-hours'), lessThan(y('park-course-fine-print')));
        await _unmount(tester);
      },
    );

    testWidgets(
      'loads this season first, then all time, then completions',
      (tester) async {
        tallView(tester);
        final api = _ParksApi();
        await tester.pumpWidget(
          _host(
            ParkCourseBoardScreen(
              api: api,
              listing: _park(id: 'p1', name: 'Pocahontas State Park'),
              course: _course(),
            ),
          ),
        );
        await _settle(tester);
        expect(api.leaderboardSeasons, [2026]);
        expect(find.byKey(const Key('park-board-controls')), findsOneWidget);
        expect(find.text('This year (2026)'), findsOneWidget);
        expect(find.text('Bea'), findsOneWidget);

        await tester.tap(find.text('All time'));
        await _settle(tester);
        expect(api.leaderboardSeasons, [2026, null]);

        await tester.tap(find.text('Most completions'));
        await _settle(tester);
        expect(api.completionSeasons, [null]);
        expect(find.text('3 days'), findsOneWidget);
        await _unmount(tester);
      },
    );

    testWidgets(
      'a board the runner changes says how many it shows once it loads; the '
      'first board says nothing',
      (tester) async {
        tallView(tester);
        final api = _ParksApi();
        await tester.pumpWidget(
          _host(
            ParkCourseBoardScreen(
              api: api,
              listing: _park(id: 'p1', name: 'Pocahontas State Park'),
              course: _course(),
            ),
          ),
        );
        await _settle(tester);
        expect(find.text('Bea'), findsOneWidget);
        expect(tester.takeAnnouncements(), isEmpty);

        await tester.tap(find.text('All time'));
        await _settle(tester);
        expect(
          tester.takeAnnouncements().map((a) => a.message),
          ['2 runners on this board.'],
        );

        await tester.tap(find.text('Most completions'));
        await _settle(tester);
        expect(
          tester.takeAnnouncements().map((a) => a.message),
          ['1 runner on this board.'],
        );
        await _unmount(tester);
      },
    );

    testWidgets(
      'a board read that lands after a newer pick is dropped, not shown '
      'under the newer chip',
      (tester) async {
        tallView(tester);
        final api = _SlowAllTimeApi();
        await tester.pumpWidget(
          _host(
            ParkCourseBoardScreen(
              api: api,
              listing: _park(id: 'p1', name: 'Pocahontas State Park'),
              course: _course(),
            ),
          ),
        );
        await _settle(tester);
        expect(find.text('7:10'), findsOneWidget);

        // All time is slow; the runner goes back to this year before it lands.
        await tester.tap(find.text('All time'));
        await _settle(tester);
        await tester.tap(find.text('This year (2026)'));
        await _settle(tester);
        expect(find.text('7:10'), findsOneWidget);

        api.allTime.complete();
        await _settle(tester);
        expect(api.leaderboardSeasons, [2026, null, 2026]);
        // This year's board stays: Me's 7:10, not the all-time 6:40.
        expect(find.text('7:10'), findsOneWidget);
        expect(find.text('6:40'), findsNothing);
        await _unmount(tester);
      },
    );

    testWidgets(
      'This month narrows both boards to the park\'s month, and the arrows '
      'step back and forward but never past it',
      (tester) async {
        tallView(tester);
        final api = _ParksApi();
        await tester.pumpWidget(
          _host(
            ParkCourseBoardScreen(
              api: api,
              listing: _park(id: 'p1', name: 'Pocahontas State Park'),
              course: _course(),
            ),
          ),
        );
        await _settle(tester);
        expect(find.byKey(const Key('park-board-month-nav')), findsNothing);

        await tester.tap(find.text('This month'));
        await _settle(tester);
        expect(api.leaderboardSeasons.last, 2026);
        expect(api.leaderboardMonths.last, 11);
        expect(find.text('November 2026'), findsOneWidget);
        final next = find.byKey(const Key('park-board-month-next'));
        expect(tester.widget<IconButton>(next).onPressed, isNull);

        await tester.tap(find.byKey(const Key('park-board-month-prev')));
        await _settle(tester);
        expect(api.leaderboardMonths.last, 10);
        expect(find.text('October 2026'), findsOneWidget);
        expect(tester.widget<IconButton>(next).onPressed, isNotNull);

        await tester.tap(find.text('Most completions'));
        await _settle(tester);
        expect(api.completionSeasons.last, 2026);
        expect(api.completionMonths.last, 10);

        await tester.tap(find.text('All time'));
        await _settle(tester);
        expect(api.completionSeasons.last, isNull);
        expect(api.completionMonths.last, isNull);
        expect(find.byKey(const Key('park-board-month-nav')), findsNothing);
        await _unmount(tester);
      },
    );

    testWidgets('opens on the month a month-close notice names', (tester) async {
      tallView(tester);
      final api = _ParksApi();
      await tester.pumpWidget(
        _host(
          ParkCourseBoardScreen(
            api: api,
            listing: _park(id: 'p1', name: 'Pocahontas State Park'),
            course: _course(),
            initialPeriod: const BoardPeriod.month(2026, 10),
          ),
        ),
      );
      await _settle(tester);
      expect(api.leaderboardSeasons, [2026]);
      expect(api.leaderboardMonths, [10]);
      expect(find.text('October 2026'), findsOneWidget);
      await _unmount(tester);
    });

    testWidgets(
        'a board row shows the time the server gave a real Beaver Lake run', (
      tester,
    ) async {
      tallView(tester);
      // The effort segment-match writes for the clean Beaver Lake run of
      // fixtures/park_course_runs.json (issue #1342 step 5c); the board RPC
      // hands its time back in whole seconds.
      final fixture = jsonDecode(
        File('../../fixtures/park_course_runs.json').readAsStringSync(),
      ) as Map<String, dynamic>;
      final clean = (fixture['cases'] as List)
          .cast<Map<String, dynamic>>()
          .firstWhere((c) => c['key'] == 'beaver_clean');
      final matched = (clean['matched'] as Map<String, dynamic>)[
          'beaver-lake-trail'] as Map<String, dynamic>;
      final seconds = (matched['time_seconds'] as num).roundToDouble();
      final api = _ParksApi(
        seasonBoard: [_fast('u9', 'Beaver Runner', 1, seconds)],
      );
      await tester.pumpWidget(
        _host(
          ParkCourseBoardScreen(
            api: api,
            listing: _park(id: 'p1', name: 'Pocahontas State Park'),
            course: _course(
              id: 'beaver',
              name: 'Beaver Lake Trail',
              distanceM: 3595,
            ),
          ),
        ),
      );
      await _settle(tester);
      expect(api.leaderboardSeasons, [2026]);
      expect(find.text('Beaver Runner'), findsOneWidget);
      final whole = seconds.toInt();
      final shown = '${whole ~/ 60}:${(whole % 60).toString().padLeft(2, '0')}';
      expect(find.text(shown), findsOneWidget);
      await _unmount(tester);
    });

    testWidgets('a verified time carries the badge, an unverified one none', (
      tester,
    ) async {
      tallView(tester);
      final api = _ParksApi(
        seasonBoard: [
          _fast('u2', 'Bea', 1, 410, verified: true),
          _fast('u3', 'Cy', 2, 430),
        ],
      );
      await tester.pumpWidget(
        _host(
          ParkCourseBoardScreen(
            api: api,
            listing: _park(id: 'p1', name: 'Pocahontas State Park'),
            course: _course(distanceM: 3595),
          ),
        ),
      );
      await _settle(tester);
      final semantics = tester.ensureSemantics();
      final badge = find.byKey(const Key('board-verified-badge'));
      expect(badge, findsOneWidget);
      final beaRow = find.ancestor(
        of: find.text('Bea'),
        matching: find.byType(Row),
      ).last;
      expect(find.descendant(of: beaRow, matching: badge), findsOneWidget);
      expect(
        find.bySemanticsLabel(
          RegExp(r'Verified\. Recorded live on the app or a watch'),
        ),
        findsOneWidget,
      );
      semantics.dispose();
      await _unmount(tester);
    });

    group('the leaderboard card', () {
      Future<_ParksApi> pump(WidgetTester tester, _ParksApi api) async {
        tallView(tester);
        await tester.pumpWidget(
          _host(
            ParkCourseScreen(
              api: api,
              listing: _park(id: 'p1', name: 'Pocahontas State Park'),
              course: _course(),
            ),
          ),
        );
        await _settle(tester);
        return api;
      }

      final card = find.byKey(const Key('park-course-board-card'));
      Finder inCard(String text) =>
          find.descendant(of: card, matching: find.text(text));

      testWidgets('sits above the map and reads this year\'s standing, not a '
          'board', (tester) async {
        final api = await pump(
          tester,
          _ParksApi(
            standing: const BoardStanding(
              leaderSeconds: 1448,
              mine: (rank: 73, seconds: 2057, verified: true),
            ),
          ),
        );
        expect(
          inCard("You're #73 this year · 34:17\nFastest this year: 24:08"),
          findsOneWidget,
        );
        final semantics = tester.ensureSemantics();
        expect(
          find.bySemanticsLabel(
            'Leaderboard\n'
            "You're #73 this year · 34:17\nFastest this year: 24:08",
          ),
          findsOneWidget,
        );
        semantics.dispose();
        expect(
          tester.getBottomLeft(card).dy,
          lessThan(tester.getTopLeft(find.byKey(const Key('park-course-map'))).dy),
        );
        expect(api.standingSeasons, [2026]);
        expect(api.leaderboardSeasons, isEmpty);
        await _unmount(tester);
      });

      testWidgets('the leader reads one line; a reader with no time reads the '
          'fastest; an empty year invites', (tester) async {
        await pump(
          tester,
          _ParksApi(
            standing: const BoardStanding(
              leaderSeconds: 2057,
              mine: (rank: 1, seconds: 2057, verified: false),
            ),
          ),
        );
        expect(inCard("You're #1 this year · 34:17"), findsOneWidget);
        await _unmount(tester);

        await pump(
          tester,
          _ParksApi(standing: const BoardStanding(leaderSeconds: 1448)),
        );
        expect(inCard('Fastest this year: 24:08'), findsOneWidget);
        await _unmount(tester);

        await pump(tester, _ParksApi(standing: const BoardStanding()));
        expect(
          inCard('No times yet this year. Run it and yours is the first.'),
          findsOneWidget,
        );
        await _unmount(tester);
      });

      testWidgets('a closed course nobody has run this year invites nobody', (
        tester,
      ) async {
        tallView(tester);
        await tester.pumpWidget(
          _host(
            ParkCourseScreen(
              api: _ParksApi(),
              listing: _park(id: 'p1', name: 'Pocahontas State Park'),
              course: _course(status: 'closed'),
            ),
          ),
        );
        await _settle(tester);
        expect(inCard("See who's fastest on this course."), findsOneWidget);
        await _unmount(tester);
      });

      testWidgets('a failed read still opens the board, and coming back reads '
          'the standing again', (tester) async {
        final api = await pump(tester, _ParksApi(failStanding: true));
        expect(inCard("See who's fastest on this course."), findsOneWidget);

        await tester.tap(card);
        await tester.pumpAndSettle();
        expect(find.byType(ParkCourseBoardScreen), findsOneWidget);
        expect(find.text('Bea'), findsOneWidget);

        api.failStanding = false;
        // The course link goes back to the page underneath, not to a copy.
        await tester.tap(find.byKey(const Key('park-board-course-link')));
        await tester.pumpAndSettle();
        expect(find.byType(ParkCourseBoardScreen), findsNothing);
        expect(
          find.byType(ParkCourseScreen, skipOffstage: false),
          findsOneWidget,
        );
        expect(api.standingSeasons, [2026, 2026]);
        expect(inCard("See who's fastest on this course."), findsNothing);
        await _unmount(tester);
      });

      testWidgets('signed out it asks for a sign-in and reads nothing', (
        tester,
      ) async {
        final api = await pump(tester, _ParksApi(viewer: null));
        expect(
          inCard("Sign in to see this course's boards."),
          findsOneWidget,
        );
        expect(api.standingSeasons, isEmpty);
        await _unmount(tester);
      });
    });

    testWidgets('a runner past the listed rows gets their place under them, '
        'for the filters on the board', (tester) async {
      tallView(tester);
      final api = _ParksApi(
        seasonBoard: [
          for (var i = 1; i <= 50; i++)
            _fast('other-$i', 'Runner $i', i, 1000.0 + i),
        ],
        standing: const BoardStanding(
          leaderSeconds: 1001,
          mine: (rank: 73, seconds: 2057, verified: true),
        ),
      );
      await tester.pumpWidget(
        _host(
          ParkCourseBoardScreen(
            api: api,
            listing: _park(id: 'p1', name: 'Pocahontas State Park'),
            course: _course(),
          ),
        ),
      );
      await _settle(tester);
      expect(find.text("You're #73 · 34:17"), findsOneWidget);
      expect(api.standingSeasons, [2026]);

      // All time lists me, so there is no second line for me.
      await tester.tap(find.text('All time'));
      await _settle(tester);
      expect(find.byKey(const Key('park-board-my-place')), findsNothing);
      expect(api.standingSeasons, [2026]);
      await _unmount(tester);
    });

    testWidgets('the most-completions board takes no gender or age filter', (
      tester,
    ) async {
      tallView(tester);
      await tester.pumpWidget(
        _host(
          ParkCourseBoardScreen(
            api: _ParksApi(),
            listing: _park(id: 'p1', name: 'Pocahontas State Park'),
            course: _course(),
          ),
        ),
      );
      await _settle(tester);
      expect(find.byKey(const Key('filter-bar-filters')), findsOneWidget);
      expect(find.byKey(const Key('park-board-compare')), findsOneWidget);
      await tester.tap(find.text('Most completions'));
      await _settle(tester);
      expect(find.byKey(const Key('filter-bar-filters')), findsNothing);
      expect(find.byKey(const Key('park-board-compare')), findsOneWidget);
      await _unmount(tester);
    });

    testWidgets(
        'the notices lead with two plain lines, safety first, the required '
        'notices one smaller line under them', (
      tester,
    ) async {
      tallView(tester);
      await tester.pumpWidget(
        _host(
          ParkCourseScreen(
            api: _ParksApi(),
            listing: _park(id: 'p1', name: 'Pocahontas State Park'),
            course: _course(distanceM: 21100),
          ),
        ),
      );
      await _settle(tester);
      final notices = find.byKey(const Key('park-course-notices'));
      for (final k in [
        'park-course-safety',
        'park-course-group-permit',
        'park-course-long',
        'park-course-fine-print',
      ]) {
        expect(
          find.descendant(of: notices, matching: find.byKey(Key(k))),
          findsOneWidget,
          reason: k,
        );
      }
      final y = (String k) => tester.getTopLeft(find.byKey(Key(k))).dy;
      expect(y('park-course-safety'), lessThan(y('park-course-group-permit')));
      expect(y('park-course-group-permit'), lessThan(y('park-course-long')));
      expect(y('park-course-long'), lessThan(y('park-course-fine-print')));
      expect(
        tester
            .widget<Text>(find.descendant(
                of: find.byKey(const Key('park-course-group-permit')),
                matching: find.byType(Text)))
            .data,
        'Park rules apply. A group run or an event here may need a permit '
        'from the park, so check with the park first.',
      );
      expect(find.byKey(const Key('park-course-hours')), findsNothing,
          reason: 'the long-course notice already says it');
      expect(
        tester
            .widget<Text>(find.descendant(
                of: find.byKey(const Key('park-course-safety')),
                matching: find.byType(Text)))
            .data,
        "Follow the course line on the map and pass every checkpoint in "
        "order, or your time won't count.",
      );
      expect(
        find.textContaining('Threkir publishes these courses.',
            findRichText: true),
        findsOneWidget,
      );
      expect(find.byKey(const Key('park-course-shared-use')), findsNothing);
      expect(
        find.textContaining(
          'Long course: start early enough to finish before the park closes.',
        ),
        findsOneWidget,
      );
      expect(find.text('21.1 km'), findsOneWidget);
      await _unmount(tester);
    });

    testWidgets('the route guide sits above the notices under its draft note', (
      tester,
    ) async {
      tallView(tester);
      await tester.pumpWidget(
        _host(
          ParkCourseScreen(
            api: _ParksApi(),
            listing: _park(id: 'p1', name: 'Pocahontas State Park'),
            course: _course(
              routeGuide: {
                'version': 1,
                'lang': 'en',
                'getting_there': 'Park by the boathouse.',
                'steps': [
                  {'kind': 'start', 'at_m': 0, 'name': 'Lake Trail'},
                  {
                    'kind': 'junction',
                    'at_m': 400,
                    'turn': 'left',
                    'name': 'Ridge Trail',
                  },
                  {'kind': 'finish', 'at_m': 1990},
                ],
              },
            ),
          ),
        ),
      );
      await _settle(tester);
      final guide = find.byKey(const Key('park-course-guide'));
      expect(guide, findsOneWidget);
      expect(find.text('Route guide'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const Key('park-course-guide-pending')),
          matching: find.text(
            'Drafted from map data, not yet checked on the ground.',
          ),
        ),
        findsOneWidget,
      );
      // The way in is said once, with the directions, not again in the guide.
      expect(find.text('Park by the boathouse.'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const Key('course-ends')),
          matching: find.text('Park by the boathouse.'),
        ),
        findsOneWidget,
      );
      final steps = find.byKey(const Key('park-course-guide-steps'));
      expect(
        find.descendant(of: steps, matching: find.text('Start on Lake Trail.')),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: steps,
          matching: find.textContaining('turn left onto Ridge Trail.'),
        ),
        findsOneWidget,
      );
      expect(
        tester.getTopLeft(guide).dy,
        lessThan(
          tester.getTopLeft(find.byKey(const Key('park-course-notices'))).dy,
        ),
      );
      await _unmount(tester);
    });

    testWidgets(
        'a lapped guide is short: the laps and the turns, no checkpoints, '
        'and every step folded away by lap', (tester) async {
      tallView(tester);
      await tester.pumpWidget(
        _host(
          ParkCourseScreen(
            api: _ParksApi(),
            listing: _park(id: 'p1', name: 'Pocahontas State Park'),
            course: _course(
              laps: 2,
              routeGuide: {
                'version': 1,
                'lang': 'en',
                'steps': [
                  {'kind': 'start', 'at_m': 0, 'way': 'road'},
                  {'kind': 'direction', 'at_m': 0, 'rotation': 'clockwise'},
                  {
                    'kind': 'junction',
                    'at_m': 300,
                    'turn': 'right',
                    'name': 'Trail B',
                  },
                  {'kind': 'crossing', 'at_m': 400, 'crossing': 'bridge'},
                  {'kind': 'checkpoint', 'at_m': 450, 'order': 1, 'of': 1},
                  {'kind': 'lap', 'at_m': 1000, 'lap': 2, 'of': 2},
                  {'kind': 'finish', 'at_m': 2000},
                ],
              },
            ),
          ),
        ),
      );
      await _settle(tester);
      final steps = find.byKey(const Key('park-course-guide-steps'));
      expect(
        find.descendant(of: steps, matching: find.text('2 laps of the loop.')),
        findsOneWidget,
      );
      expect(
        find.descendant(
            of: steps, matching: find.textContaining('onto Trail B.')),
        findsOneWidget,
      );
      final guide = find.byKey(const Key('park-course-guide'));
      Finder inGuide(String text) =>
          find.descendant(of: guide, matching: find.textContaining(text));
      expect(inGuide('checkpoint'), findsNothing);
      expect(inGuide('cross the bridge'), findsNothing,
          reason: 'folded away until asked for');
      final all = find.text('Show all steps');
      await tester.ensureVisible(all);
      await tester.tap(all);
      await _settle(tester);
      expect(find.text('Lap 1'), findsOneWidget);
      expect(find.text('Lap 2'), findsOneWidget);
      expect(find.text('Repeat the loop.'), findsOneWidget);
      expect(inGuide('cross the bridge'), findsOneWidget);
      expect(inGuide('checkpoint'), findsNothing);
      await _unmount(tester);
    });

    testWidgets(
        'the short guide counts the road crossings; the full guide names '
        'each road, at the traffic light when it has one, and each stretch '
        'along a road', (tester) async {
      tallView(tester);
      await tester.pumpWidget(
        _host(
          ParkCourseScreen(
            api: _ParksApi(),
            listing: _park(id: 'p1', name: 'Pocahontas State Park'),
            course: _course(
              routeGuide: {
                'version': 1,
                'lang': 'en',
                'steps': [
                  {'kind': 'start', 'at_m': 0, 'name': 'Rail Trail'},
                  {
                    'kind': 'crossing',
                    'at_m': 820,
                    'crossing': 'road',
                    'name': 'Hunter Mill Road',
                    'signal': true,
                  },
                  {
                    'kind': 'road',
                    'at_m': 1500,
                    'length_m': 120,
                    'name': 'Park Road',
                  },
                  {'kind': 'crossing', 'at_m': 2400, 'crossing': 'road'},
                  {'kind': 'finish', 'at_m': 3000},
                ],
              },
            ),
          ),
        ),
      );
      await _settle(tester);
      final guide = find.byKey(const Key('park-course-guide'));
      Finder inGuide(String text) =>
          find.descendant(of: guide, matching: find.textContaining(text));
      final steps = find.byKey(const Key('park-course-guide-steps'));
      expect(
        find.descendant(
          of: steps,
          matching: find.text('2 road crossings on this course. Watch for cars.'),
        ),
        findsOneWidget,
      );
      expect(inGuide('cross Hunter Mill Road'), findsNothing,
          reason: 'folded away until asked for');
      final all = find.text('Show all steps');
      await tester.ensureVisible(all);
      await tester.tap(all);
      await _settle(tester);
      expect(inGuide('cross Hunter Mill Road at the traffic light.'),
          findsOneWidget);
      expect(inGuide('follow the road, Park Road,'), findsOneWidget);
      expect(inGuide('cross the road. Watch for cars.'), findsOneWidget);
      await _unmount(tester);
    });

    testWidgets('a guide checked on the ground says when, not the draft note', (
      tester,
    ) async {
      tallView(tester);
      await tester.pumpWidget(
        _host(
          ParkCourseScreen(
            api: _ParksApi(),
            listing: _park(id: 'p1', name: 'Pocahontas State Park'),
            course: _course(
              routeGuide: {
                'version': 1,
                'lang': 'en',
                'steps': [
                  {'kind': 'start', 'at_m': 0, 'way': 'path'},
                  {'kind': 'finish', 'at_m': 1100},
                ],
              },
              routeGuideCheckedAt: DateTime(2026, 12, 1),
            ),
          ),
        ),
      );
      await _settle(tester);
      expect(find.byKey(const Key('park-course-guide-pending')), findsNothing);
      expect(
        find.text('Checked on the ground on Dec 1, 2026.'),
        findsOneWidget,
      );
      await _unmount(tester);
    });

    testWidgets('no route guide, or an unreadable one, shows no guide section', (
      tester,
    ) async {
      tallView(tester);
      for (final raw in <Object?>[
        null,
        {'version': 1, 'lang': 'en', 'steps': []},
      ]) {
        await tester.pumpWidget(
          _host(
            ParkCourseScreen(
              api: _ParksApi(),
              listing: _park(id: 'p1', name: 'Pocahontas State Park'),
              course: _course(routeGuide: raw),
            ),
          ),
        );
        await _settle(tester);
        expect(find.byKey(const Key('park-course-guide')), findsNothing);
        expect(find.byKey(const Key('park-course-notices')), findsOneWidget);
        await _unmount(tester);
      }
    });

    testWidgets('the map carries a legend for every mark it draws', (
      tester,
    ) async {
      tallView(tester);
      await tester.pumpWidget(
        _host(
          ParkCourseScreen(
            api: _ParksApi(),
            listing: _park(id: 'p1', name: 'Pocahontas State Park'),
            course: _course(
              checkpoints: const [
                {'lat': 37.004, 'lng': -77.0},
                {'lat': 37.008, 'lng': -77.0},
              ],
            ),
          ),
        ),
      );
      await _settle(tester);
      expect(find.byKey(const Key('park-course-map')), findsOneWidget);
      expect(find.byKey(const Key('park-course-legend')), findsOneWidget);
      // The fixture loop starts and finishes in one place.
      expect(
        find.byKey(const Key('park-course-legend-start-finish')),
        findsOneWidget,
      );
      expect(find.byKey(const Key('park-course-legend-start')), findsNothing);
      expect(
        find.byKey(const Key('park-course-legend-checkpoints')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('park-course-legend-direction')),
        findsOneWidget,
      );
      expect(find.text('Checkpoint: your run must pass it'), findsOneWidget);
      expect(
        find.bySemanticsLabel(RegExp('Course map with 2 checkpoints')),
        findsOneWidget,
      );
      expect(find.byType(ElevationChart), findsOneWidget);
      expect(find.text('Elevation profile'), findsOneWidget);
      await _unmount(tester);
    });

    // A loop and an out-and-back alike: never a start half and a finish half.
    for (final (shape, finishBearing) in [('out_and_back', 180.0), ('loop', 0.0)]) {
      testWidgets(
          'a $shape at one spot is one start box, flagged, with one sentence '
          'under the map and the coordinates in sight', (tester) async {
      tallView(tester);
      await tester.pumpWidget(
        _host(
          ParkCourseScreen(
            api: _ParksApi(),
            listing: _park(id: 'p1', name: 'Pocahontas State Park'),
            course: _course(
              shape: shape,
              startGate: (lat: 37.0, lng: -77.0, bearing: 0, halfWidth: 15),
              endGate: (
                lat: 37.0,
                lng: -77.0,
                bearing: finishBearing,
                halfWidth: 15,
              ),
            ),
          ),
        ),
      );
      await _settle(tester);
      final boxes = tester.widget<PolygonLayer>(
          find.byKey(const ValueKey('park-course-boxes')));
      expect(boxes.polygons, hasLength(1));
      expect(
        boxes.polygons.single.borderColor,
        isIn([
          for (final dark in [false, true])
            mapStartZoneColour(darkBasemap: dark),
        ]),
        reason: "one colour, the start's",
      );
      expect(find.byKey(const ValueKey('park-course-box-both')), findsOneWidget);
      expect(find.byKey(const ValueKey('park-course-box-start')), findsNothing);
      // The boxes take the pins' place, on the map and in its key.
      expect(find.byKey(const ValueKey('park-course-ends')), findsNothing);
      expect(
        find.byKey(const Key('park-course-legend-start-finish-box')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('park-course-legend-start-finish')),
        findsNothing,
      );
      expect(
        tester
            .widget<Text>(find.byKey(const Key('course-ends-instruction')))
            .data,
        'Start recording in the start box. Follow the arrows and '
        'finish back in it.',
      );
      // In trip order: the map, the sentence about its box, then the way there.
      final map = tester.getBottomLeft(find.byKey(const Key('park-course-map')));
      final sentence =
          tester.getTopLeft(find.byKey(const Key('course-ends-instruction')));
      final directions =
          tester.getTopLeft(find.byKey(const Key('course-ends-get-directions')));
      expect(sentence.dy, greaterThan(map.dy));
      expect(directions.dy, greaterThan(sentence.dy));
      expect(find.text('Getting there'), findsOneWidget);
      expect(find.byKey(const Key('course-ends-start-finish-coords')),
          findsOneWidget);
      expect(find.byKey(const Key('course-ends-start-finish-copy')),
          findsOneWidget);
      // The button above is the way to the start; the row does not repeat it.
      expect(find.byKey(const Key('course-ends-start-finish-directions')),
          findsNothing);
      await _unmount(tester);
    });
    }

    testWidgets(
        'lines apart are a Start box and a Finish box, and the main button '
        'opens directions to the start', (tester) async {
      tallView(tester);
      final opened = <Uri>[];
      await tester.pumpWidget(
        _host(
          ParkCourseScreen(
            api: _ParksApi(),
            listing: _park(id: 'p1', name: 'Pocahontas State Park'),
            course: _course(
              shape: 'point_to_point',
              waypoints: [
                for (var i = 0; i < 6; i++)
                  {'lat': 37.0 + i * 0.002, 'lng': -77.0},
              ],
              startGate: (lat: 37.0, lng: -77.0, bearing: 0, halfWidth: 15),
              endGate: (lat: 37.01, lng: -77.0, bearing: 0, halfWidth: 15),
            ),
            launch: (uri) async {
              opened.add(uri);
              return true;
            },
          ),
        ),
      );
      await _settle(tester);
      expect(find.byKey(const ValueKey('park-course-box-start')), findsOneWidget);
      expect(find.byKey(const ValueKey('park-course-box-finish')), findsOneWidget);
      expect(find.byKey(const Key('park-course-legend-start-box')), findsOneWidget);
      expect(find.byKey(const Key('park-course-legend-finish-box')), findsOneWidget);
      expect(find.byKey(const Key('park-course-legend-start')), findsNothing);
      expect(
        tester
            .widget<Text>(find.byKey(const Key('course-ends-instruction')))
            .data,
        'Start recording in the green box. Follow the arrows to the red box.',
      );
      final go = find.byKey(const Key('course-ends-get-directions'));
      expect(find.descendant(of: go, matching: find.text('Get directions to the start')),
          findsOneWidget);
      await tester.ensureVisible(go);
      await tester.tap(go);
      await _settle(tester);
      expect(opened, hasLength(1));
      expect(opened.single.toString(), contains('37.00000%2C-77.00000'));
      await _unmount(tester);
    });

    testWidgets(
        'a stored walk to the start is dashed on the map and in its key, said '
        'in one sentence, and directions go to the car park (issue #1584)',
        (tester) async {
      tallView(tester);
      final opened = <Uri>[];
      Widget page({required String status, Object? walkIn}) => _host(
            ParkCourseScreen(
              api: _ParksApi(),
              listing: _park(id: 'p1', name: 'Pocahontas State Park'),
              course: _course(status: status, walkIn: walkIn),
              launch: (uri) async {
                opened.add(uri);
                return true;
              },
            ),
          );
      const walkIn = {
        'line': [
          [-77.003, 37.0],
          [-77.0, 37.0],
        ],
        'distance_m': 270,
        'car_park': {'lat': 37.0003, 'lng': -77.0033},
      };
      final layer = find.byKey(const ValueKey('park-course-walk-in'));
      final keyEntry = find.byKey(const Key('park-course-legend-walk-in'));
      final sentence = find.byKey(const Key('course-ends-walk-in'));
      final go = find.byKey(const Key('course-ends-get-directions'));

      await tester.pumpWidget(page(status: 'open', walkIn: walkIn));
      await _settle(tester);
      expect(layer, findsOneWidget);
      expect(keyEntry, findsOneWidget);
      expect(
        tester.widget<Text>(sentence).data,
        'Park in the car park, then walk 270 m along the trail from where it '
        'begins to the start.',
      );
      expect(
        find.descendant(
            of: go, matching: find.text('Get directions to the car park')),
        findsOneWidget,
      );
      await tester.ensureVisible(go);
      await tester.tap(go);
      await _settle(tester);
      expect(Uri.decodeFull('${opened.single}'), contains('37.00030,-77.00330'));
      // The full-screen map draws it too, and its Directions go the same way.
      await tester.ensureVisible(
          find.byKey(const ValueKey('park-course-look-around')));
      await tester.tap(find.byKey(const ValueKey('park-course-look-around')));
      await _settle(tester);
      expect(
        find.descendant(of: find.byType(ParkCourseMapScreen), matching: layer),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const Key('park-course-map-directions')));
      await _settle(tester);
      expect(opened, hasLength(2));
      expect(opened.last, opened.first);
      await _unmount(tester);

      // No walk stored, or one this app cannot read: the page as it was.
      for (final none in <Object?>[null, {'line': 'x'}]) {
        await tester.pumpWidget(page(status: 'open', walkIn: none));
        await _settle(tester);
        expect(layer, findsNothing);
        expect(keyEntry, findsNothing);
        expect(sentence, findsNothing);
        expect(
          find.descendant(
              of: go, matching: find.text('Get directions to the start')),
          findsOneWidget,
        );
        await _unmount(tester);
      }

      // A closed course invites nobody to its start, by any way in.
      await tester.pumpWidget(page(status: 'closed', walkIn: walkIn));
      await _settle(tester);
      expect(layer, findsNothing);
      expect(keyEntry, findsNothing);
      expect(sentence, findsNothing);
      await _unmount(tester);
    });

    testWidgets(
        'Look around opens the course on a full-screen map with Directions, '
        'and back returns to the page (issue #1601)', (tester) async {
      tallView(tester);
      await tester.pumpWidget(
        _host(
          ParkCourseScreen(
            api: _ParksApi(),
            listing: _park(id: 'p1', name: 'Pocahontas State Park'),
            course: _course(name: 'Beaver Lake Trail', distanceM: 1100),
          ),
        ),
      );
      await _settle(tester);
      expect(find.byKey(const ValueKey('park-course-line')), findsOneWidget);
      // No tag crowds the line on opening: the course has no checkpoints.
      expect(find.byKey(const ValueKey('park-course-checkpoints')),
          findsNothing);
      await tester.tap(find.byKey(const ValueKey('park-course-look-around')));
      await _settle(tester);
      expect(find.byType(ParkCourseMapScreen), findsOneWidget);
      expect(find.byKey(const ValueKey('park-course-full-map')),
          findsOneWidget);
      expect(find.byKey(const ValueKey('park-course-full-line')),
          findsOneWidget);
      expect(find.byKey(const Key('park-course-map-directions')),
          findsOneWidget);
      // No route to load, so no Run this course.
      expect(find.byKey(const Key('park-course-map-run')), findsNothing);
      expect(
        find.descendant(
          of: find.byType(ParkCourseMapScreen),
          matching: find.text('Beaver Lake Trail'),
        ),
        findsOneWidget,
      );
      await tester.pageBack();
      await _settle(tester);
      expect(find.byType(ParkCourseMapScreen), findsNothing);
      expect(find.byKey(const Key('park-course-map')), findsOneWidget);
      await _unmount(tester);
    });

    testWidgets(
        'an out-and-back marks its last checkpoint as Turn around, says so in '
        'its one sentence, and two close checkpoints share a marker',
        (tester) async {
      tallView(tester);
      await tester.pumpWidget(
        _host(
          ParkCourseScreen(
            api: _ParksApi(),
            listing: _park(id: 'p1', name: 'Pocahontas State Park'),
            course: _course(
              shape: 'out_and_back',
              waypoints: [
                {'lat': 37.0, 'lng': -77.0},
                {'lat': 37.01, 'lng': -77.0},
                {'lat': 37.0, 'lng': -77.0},
              ],
              checkpoints: const [
                {'lat': 37.003, 'lng': -77.0},
                {'lat': 37.00334, 'lng': -77.0},
                {'lat': 37.01, 'lng': -77.0},
              ],
              startGate: (lat: 37.0, lng: -77.0, bearing: 0, halfWidth: 15),
              endGate: (lat: 37.0, lng: -77.0, bearing: 180, halfWidth: 15),
            ),
          ),
        ),
      );
      await _settle(tester);
      expect(find.byKey(const ValueKey('park-course-turnaround')),
          findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('park-course-turnaround')),
          matching: find.text('Turn around'),
        ),
        findsOneWidget,
      );
      // 38 m apart on a 1.1 km line: one marker carrying both numbers.
      expect(find.byKey(const ValueKey('park-course-checkpoint-1-2')),
          findsOneWidget);
      expect(find.byKey(const ValueKey('park-course-checkpoint-3')),
          findsNothing);
      expect(find.byKey(const Key('park-course-legend-turnaround')),
          findsOneWidget);
      expect(
        tester
            .widget<Text>(find.byKey(const Key('course-ends-instruction')))
            .data,
        'Start recording in the start box. Follow the arrows to the '
        'Turn around mark, then back to the box.',
      );
      await _unmount(tester);
    });

    testWidgets(
        'a paved trail: Paved under surface, the shared-path notice and no '
        'closing time, and Run this course the one filled action', (tester) async {
      tallView(tester);
      await tester.pumpWidget(
        _host(
          ParkCourseScreen(
            api: _ParksApi(),
            listing:
                _park(id: 'p1', name: 'Capital Trail', kind: 'trail'),
            course: _course(
              shape: 'out_and_back',
              distanceM: 50000,
              routeId: 'r1',
              startGate: (lat: 37.0, lng: -77.0, bearing: 0, halfWidth: 15),
              endGate: (lat: 37.0, lng: -77.0, bearing: 180, halfWidth: 15),
              surface: 'road',
            ),
          ),
        ),
      );
      await _settle(tester);
      expect(find.text('Paved'), findsOneWidget);
      expect(find.text('Road'), findsNothing);
      expect(find.byKey(const Key('park-course-paved-trail')), findsOneWidget);
      expect(find.byKey(const Key('park-course-hours')), findsNothing);
      expect(find.byKey(const Key('park-course-long')), findsNothing);
      expect(
        find.descendant(
          of: find.byKey(const Key('course-ends')),
          matching: find.byType(OutlinedButton),
        ),
        findsWidgets,
      );
      expect(
        find.ancestor(
          of: find.text('Get directions to the start'),
          matching: find.byType(FilledButton),
        ),
        findsNothing,
      );
      await _unmount(tester);
    });

    testWidgets('a course with no official route has no Run this course: '
        'directions is the filled action and the GPX is still offered', (
      tester,
    ) async {
      tallView(tester);
      await tester.pumpWidget(
        _host(
          ParkCourseScreen(
            api: _ParksApi(),
            listing: _park(id: 'p1', name: 'Pocahontas State Park'),
            course: _course(),
          ),
        ),
      );
      await _settle(tester);
      expect(find.byKey(const Key('park-course-run')), findsNothing);
      expect(
        tester.widget(find.byKey(const Key('course-ends-get-directions'))),
        isA<FilledButton>(),
      );
      expect(find.byKey(const Key('park-course-share-gpx')), findsNothing);
      await _openCourseMenu(tester);
      expect(find.byKey(const Key('park-course-share-gpx')), findsOneWidget);
      await _unmount(tester);
    });

    testWidgets('with Run this course pinned, directions is the outlined '
        'action', (tester) async {
      tallView(tester);
      await tester.pumpWidget(
        _host(
          ParkCourseScreen(
            api: _ParksApi(),
            listing: _park(id: 'p1', name: 'Pocahontas State Park'),
            course: _course(routeId: 'route-1'),
          ),
        ),
      );
      await _settle(tester);
      expect(
        tester.widget(find.byKey(const Key('park-course-run'))),
        isA<FilledButton>(),
      );
      expect(
        tester.widget(find.byKey(const Key('course-ends-get-directions'))),
        isA<OutlinedButton>(),
      );
      await _unmount(tester);
    });

    testWidgets('a course with a guide and no line keeps the way in, in the '
        'guide', (tester) async {
      tallView(tester);
      await tester.pumpWidget(
        _host(
          ParkCourseScreen(
            api: _ParksApi(),
            listing: _park(id: 'p1', name: 'Pocahontas State Park'),
            course: _course(
              waypoints: const [],
              routeGuide: {
                'version': 1,
                'lang': 'en',
                'getting_there': 'Park by the boathouse.',
                'steps': [
                  {'kind': 'start', 'at_m': 0, 'name': 'Lake Trail'},
                  {'kind': 'finish', 'at_m': 1990},
                ],
              },
            ),
          ),
        ),
      );
      await _settle(tester);
      expect(find.byKey(const Key('course-ends')), findsNothing);
      expect(
        find.descendant(
          of: find.byKey(const Key('park-course-guide')),
          matching: find.text('Park by the boathouse.'),
        ),
        findsOneWidget,
      );
      await _unmount(tester);
    });

    testWidgets('a course missing a stored line keeps its pins and no boxes', (
      tester,
    ) async {
      tallView(tester);
      await tester.pumpWidget(
        _host(
          ParkCourseScreen(
            api: _ParksApi(),
            listing: _park(id: 'p1', name: 'Pocahontas State Park'),
            course: _course(
              startGate: (lat: 37.0, lng: -77.0, bearing: 0, halfWidth: 15),
            ),
          ),
        ),
      );
      await _settle(tester);
      expect(find.byKey(const Key('park-course-map')), findsOneWidget);
      expect(find.byKey(const ValueKey('park-course-boxes')), findsNothing);
      expect(find.byKey(const ValueKey('park-course-ends')), findsOneWidget);
      expect(find.byKey(const Key('course-ends-instruction')), findsNothing);
      expect(find.byKey(const Key('course-ends-get-directions')), findsOneWidget);
      expect(
        find.byKey(const Key('park-course-legend-start-finish')),
        findsOneWidget,
      );
      await _unmount(tester);
    });

    testWidgets(
        'a loop whose lines meet at an angle is two boxes, two key entries '
        'and two rows, never one of one and two of another', (
      tester,
    ) async {
      tallView(tester);
      await tester.pumpWidget(
        _host(
          ParkCourseScreen(
            api: _ParksApi(),
            listing: _park(id: 'p1', name: 'Pocahontas State Park'),
            course: _course(
              startGate: (lat: 37.0, lng: -77.0, bearing: 153, halfWidth: 15),
              endGate: (lat: 37.0, lng: -77.0, bearing: 191, halfWidth: 15),
            ),
          ),
        ),
      );
      await _settle(tester);
      expect(find.byKey(const ValueKey('park-course-boxes')), findsOneWidget);
      expect(
        find.byKey(const Key('park-course-legend-start-box')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('park-course-legend-finish-box')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('park-course-legend-start-finish-box')),
        findsNothing,
      );
      expect(find.byKey(const Key('course-ends-start')), findsOneWidget);
      expect(find.byKey(const Key('course-ends-finish')), findsOneWidget);
      expect(find.byKey(const Key('course-ends-start-finish')), findsNothing);
      await _unmount(tester);
    });

    testWidgets('a point-to-point course names its start and its finish', (
      tester,
    ) async {
      tallView(tester);
      await tester.pumpWidget(
        _host(
          ParkCourseScreen(
            api: _ParksApi(),
            listing: _park(id: 'p1', name: 'Pocahontas State Park'),
            course: _course(
              shape: 'point_to_point',
              waypoints: [
                for (var i = 0; i < 6; i++)
                  {'lat': 37.0 + i * 0.002, 'lng': -77.0},
              ],
            ),
          ),
        ),
      );
      await _settle(tester);
      expect(find.byKey(const Key('park-course-legend-start')), findsOneWidget);
      expect(
        find.byKey(const Key('park-course-legend-finish')),
        findsOneWidget,
      );
      expect(find.byKey(const Key('park-course-legend-checkpoints')), findsNothing);
      expect(find.text('Point to point'), findsOneWidget);
      // No elevation on these points, so no profile.
      expect(find.byType(ElevationChart), findsNothing);
      await _unmount(tester);
    });

    testWidgets('one credit line, from the attribution column', (
      tester,
    ) async {
      tallView(tester);
      const credit = '© OpenStreetMap contributors (ODbL); elevation: USGS 3DEP';
      await tester.pumpWidget(
        _host(
          ParkCourseScreen(
            api: _ParksApi(),
            listing: _park(id: 'p1', name: 'Pocahontas State Park'),
            course: _course(
              attribution: credit,
              description: 'Run it clockwise.',
            ),
          ),
        ),
      );
      await _settle(tester);
      expect(find.text(credit), findsOneWidget);
      expect(_creditsOffMap(tester, 'OpenStreetMap'), 1);
      expect(find.text('Run it clockwise.'), findsOneWidget);
      expect(
        tester.widget<Text>(find.byKey(const Key('park-course-attribution'))).data,
        credit,
      );
      await _unmount(tester);
    });

    testWidgets('the credit falls back to the geometry source label', (
      tester,
    ) async {
      tallView(tester);
      await tester.pumpWidget(
        _host(
          ParkCourseScreen(
            api: _ParksApi(),
            listing: _park(id: 'p1', name: 'Pocahontas State Park'),
            course: _course(),
          ),
        ),
      );
      await _settle(tester);
      expect(
        tester.widget<Text>(find.byKey(const Key('park-course-attribution'))).data,
        'Course line © OpenStreetMap contributors',
      );
      expect(_creditsOffMap(tester, 'OpenStreetMap'), 1);
      await _unmount(tester);
    });

    testWidgets('Run this course puts the course on the Wear OS watch', (
      tester,
    ) async {
      tallView(tester);
      SharedPreferences.setMockInitialValues({});
      WatchParkCourses().resetForTest();
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      final pushes = <String>[];
      const wear = MethodChannel(WatchParkCourses.wearChannelName);
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(wear, (call) async {
        pushes.add((call.arguments as Map)['courses_json'] as String);
        return null;
      });
      try {
        await tester.pumpWidget(
          _host(
            ParkCourseScreen(
              api: _ParksApi(),
              listing: _park(id: 'p1', name: 'Pocahontas State Park'),
              course: _course(
                routeId: 'route-1',
                startGate: (lat: 37.0, lng: -77.0, bearing: 0, halfWidth: 15),
                endGate: (lat: 37.0, lng: -77.0, bearing: 180, halfWidth: 15),
              ),
            ),
          ),
        );
        await _settle(tester);
        await tester.tap(find.byKey(const Key('park-course-run')));
        await _settle(tester);
        expect(pushes, hasLength(1));
        final sent = jsonDecode(pushes.single) as List;
        expect((sent.single as Map)['id'], 'c1');
        await _unmount(tester);
      } finally {
        messenger.setMockMethodCallHandler(wear, null);
        debugDefaultTargetPlatformOverride = null;
      }
    });

    testWidgets('Run this course loads the clipped course line into the '
        'recorder without starting it', (tester) async {
      tallView(tester);
      addTearDown(() => pendingArmRunWithRoute.value = null);
      final api = _ParksApi();
      await tester.pumpWidget(
        _host(
          ParkCourseScreen(
            api: api,
            listing: _park(id: 'p1', name: 'Pocahontas State Park'),
            course: _course(routeId: 'route-1'),
          ),
        ),
      );
      await _settle(tester);
      await tester.tap(find.byKey(const Key('park-course-run')));
      await _settle(tester);
      final armed = pendingArmRunWithRoute.value;
      expect(armed?.id, 'route-1');
      expect(api.clippedRoutes, ['route-1']);
      expect(armed?.waypoints.map((w) => w.lat), [37.0, 37.01]);
      await _unmount(tester);
    });

    testWidgets("Run this course says so when the course can't load, and "
        'loads nothing, on the phone or the watch', (tester) async {
      tallView(tester);
      addTearDown(() => pendingArmRunWithRoute.value = null);
      SharedPreferences.setMockInitialValues({});
      WatchParkCourses().resetForTest();
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      final pushes = <Object?>[];
      const wear = MethodChannel(WatchParkCourses.wearChannelName);
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(wear, (call) async {
        pushes.add(call.arguments);
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(wear, null));
      await tester.pumpWidget(
        _host(
          ParkCourseScreen(
            api: _ParksApi(failRoute: true),
            listing: _park(id: 'p1', name: 'Pocahontas State Park'),
            course: _course(routeId: 'route-1'),
          ),
        ),
      );
      await _settle(tester);
      await tester.tap(find.byKey(const Key('park-course-run')));
      await _settle(tester);
      expect(pendingArmRunWithRoute.value, isNull);
      expect(
        find.text(
            "Couldn't load this course. Check your connection and try again."),
        findsOneWidget,
      );
      expect(find.text('Retry'), findsOneWidget);
      expect(pushes, isEmpty);
      await _unmount(tester);
      await tester.pump(const Duration(seconds: 10));
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('Run this course loads nothing when the clip fails closed', (
      tester,
    ) async {
      tallView(tester);
      addTearDown(() => pendingArmRunWithRoute.value = null);
      await tester.pumpWidget(
        _host(
          ParkCourseScreen(
            api: _ParksApi(clipFailsClosed: true),
            listing: _park(id: 'p1', name: 'Pocahontas State Park'),
            course: _course(routeId: 'route-1'),
          ),
        ),
      );
      await _settle(tester);
      await tester.tap(find.byKey(const Key('park-course-run')));
      await _settle(tester);
      // Never the owner's unclipped line in its place.
      expect(pendingArmRunWithRoute.value, isNull);
      expect(
        find.text(
            "Couldn't load this course. Check your connection and try again."),
        findsOneWidget,
      );
      await _unmount(tester);
      await tester.pump(const Duration(seconds: 10));
    });

    testWidgets('Run this course mid-recording says to finish first and '
        'reads nothing', (tester) async {
      tallView(tester);
      runRecordingActive.value = true;
      addTearDown(() {
        runRecordingActive.value = false;
        pendingArmRunWithRoute.value = null;
      });
      final api = _ParksApi();
      await tester.pumpWidget(
        _host(
          ParkCourseScreen(
            api: api,
            listing: _park(id: 'p1', name: 'Pocahontas State Park'),
            course: _course(routeId: 'route-1'),
          ),
        ),
      );
      await _settle(tester);
      // The page reads the route once on opening (#1584); the press reads
      // nothing more.
      final readsBefore = api.routeReads.length;
      await tester.tap(find.byKey(const Key('park-course-run')));
      await _settle(tester);
      expect(pendingArmRunWithRoute.value, isNull);
      expect(api.routeReads, hasLength(readsBefore));
      expect(
        find.text(
            "Finish the run you're recording first, then load this course."),
        findsOneWidget,
      );
      await _unmount(tester);
      await tester.pump(const Duration(seconds: 10));
    });

    testWidgets('Run this course is the one filled action when the course has a '
        'route, with GPX in the overflow menu', (tester) async {
      tallView(tester);
      await tester.pumpWidget(
        _host(
          ParkCourseScreen(
            api: _ParksApi(),
            listing: _park(id: 'p1', name: 'Pocahontas State Park'),
            course: _course(routeId: 'route-1'),
          ),
        ),
      );
      await _settle(tester);
      expect(
        find.descendant(
          of: find.byKey(const Key('park-course-run')),
          matching: find.text('Run this course'),
        ),
        findsOneWidget,
      );
      expect(find.byWidgetPredicate((w) => w is FilledButton), findsOneWidget);
      expect(find.text('Share GPX'), findsNothing);
      await _openCourseMenu(tester);
      expect(
        find.descendant(
          of: find.byKey(const Key('park-course-share-gpx')),
          matching: find.text('Share GPX'),
        ),
        findsOneWidget,
      );
      await _unmount(tester);
    });

    testWidgets('a second tap on Share GPX while the share sheet is up shares '
        'nothing more', (tester) async {
      tallView(tester);
      final tmp = Directory.systemTemp.createTempSync('park_course_gpx_');
      addTearDown(() => tmp.deleteSync(recursive: true));
      final previous = PathProviderPlatform.instance;
      PathProviderPlatform.instance = _TempPathProvider(tmp);
      addTearDown(() => PathProviderPlatform.instance = previous);
      const share = MethodChannel('dev.fluttercommunity.plus/share');
      final sheetUp = Completer<void>();
      var shares = 0;
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(share, (call) async {
        shares++;
        await sheetUp.future;
        return 'dev.fluttercommunity.plus/share/success';
      });
      addTearDown(() => messenger.setMockMethodCallHandler(share, null));

      await tester.pumpWidget(
        _host(
          ParkCourseScreen(
            api: _ParksApi(),
            listing: _park(id: 'p1', name: 'Pocahontas State Park'),
            course: _course(),
          ),
        ),
      );
      await _settle(tester);
      final row = find.byKey(const Key('park-course-share-gpx'));
      await _openCourseMenu(tester);
      // The file is written for real, so the tap runs where I/O completes.
      await tester.runAsync(() async => tester.tap(row));
      await pumpUntil(
        tester,
        () => shares == 1,
        describe: 'the first Share GPX tap to open the share sheet',
      );
      await tester.pump(const Duration(milliseconds: 400));
      await _openCourseMenu(tester);
      expect(tester.widget<PopupMenuItem<int>>(row).enabled, isFalse);
      // A disabled row starts nothing, so one frame is the whole answer.
      await tester.tap(row, warnIfMissed: false);
      await tester.pump();
      expect(shares, 1);
      await tester.tapAt(const Offset(4, 4));
      await tester.pump(const Duration(milliseconds: 400));

      sheetUp.complete();
      await pumpUntil(
        tester,
        () => tester
            .widget<DetailPage>(find.byType(DetailPage))
            .actions
            .any((a) =>
                a.key == const Key('park-course-share-gpx') &&
                a.onPressed != null),
        describe: 'Share GPX to come back once the share sheet closes',
      );
      await _openCourseMenu(tester);
      expect(tester.widget<PopupMenuItem<int>>(row).enabled, isTrue);
      await _unmount(tester);
    });

    testWidgets('Share GPX names the file after the course, keeping its '
        'letters and dropping what a file name cannot hold', (tester) async {
      tallView(tester);
      final tmp = Directory.systemTemp.createTempSync('park_course_gpx_');
      addTearDown(() => tmp.deleteSync(recursive: true));
      final previous = PathProviderPlatform.instance;
      PathProviderPlatform.instance = _TempPathProvider(tmp);
      addTearDown(() => PathProviderPlatform.instance = previous);
      const share = MethodChannel('dev.fluttercommunity.plus/share');
      final shared = <String>[];
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(share, (call) async {
        final args = call.arguments as Map;
        shared.addAll((args['paths'] as List).cast<String>());
        return 'dev.fluttercommunity.plus/share/success';
      });
      addTearDown(() => messenger.setMockMethodCallHandler(share, null));

      await tester.pumpWidget(
        _host(
          ParkCourseScreen(
            api: _ParksApi(),
            listing: _park(id: 'p1', name: 'Pocahontas State Park'),
            course: _course(name: 'Sentier du Lac: Été / 東山'),
          ),
        ),
      );
      await _settle(tester);
      final row = find.byKey(const Key('park-course-share-gpx'));
      await _openCourseMenu(tester);
      await tester.runAsync(() async => tester.tap(row));
      await pumpUntil(
        tester,
        () => shared.isNotEmpty,
        describe: 'Share GPX to hand its file to the share sheet',
      );
      expect(shared, ['${tmp.path}/Sentier_du_Lac_Été_東山.gpx']);
      expect(File(shared.single).existsSync(), isTrue);
      await pumpUntil(
        tester,
        () => tester
            .widget<DetailPage>(find.byType(DetailPage))
            .actions
            .any((a) =>
                a.key == const Key('park-course-share-gpx') &&
                a.onPressed != null),
        describe: 'Share GPX to come back once the share sheet closes',
      );
      await _unmount(tester);
    });

    testWidgets('an empty board is an invitation, with its filters hidden', (
      tester,
    ) async {
      tallView(tester);
      final api = _ParksApi(emptyBoards: true);
      await tester.pumpWidget(
        _host(
          ParkCourseBoardScreen(
            api: api,
            listing: _park(id: 'p1', name: 'Pocahontas State Park'),
            course: _course(),
          ),
        ),
      );
      await _settle(tester);
      expect(find.byKey(const Key('park-board-invitation')), findsOneWidget);
      expect(
        find.text('No times yet. Run it with Threkir and yours shows up here.'),
        findsOneWidget,
      );
      expect(find.byKey(const Key('park-board-controls')), findsNothing);
      expect(find.byKey(const Key('park-board-kind')), findsNothing);
      expect(find.byKey(const Key('park-board-season')), findsNothing);
      expect(find.text('Compare with a friend'), findsNothing);
      expect(find.text('All genders'), findsNothing);
      // The all-time completions board is what said nobody has run it.
      expect(api.completionSeasons, [null]);
      await _unmount(tester);
    });

    testWidgets('filters that leave the board empty say so, and taking '
        'the filter off brings the times back', (tester) async {
      tallView(tester);
      await tester.pumpWidget(
        _host(
          ParkCourseBoardScreen(
            api: _ParksApi(emptyWhenFiltered: true),
            listing: _park(id: 'p1', name: 'Pocahontas State Park'),
            course: _course(),
          ),
        ),
      );
      await _settle(tester);
      expect(find.text('Bea'), findsOneWidget);
      await tester.tap(find.byKey(const Key('filter-bar-filters')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Women'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('filter-sheet-done')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('park-board-empty-filtered')), findsOneWidget);
      expect(
        find.text('No efforts match this filter — try widening it.'),
        findsOneWidget,
      );
      expect(find.text('No times on this board yet. Run the course and yours '
          'is the first.'), findsNothing);
      await tester.tap(find.byKey(const Key('park-board-clear-filters')));
      await _settle(tester);
      expect(find.text('Bea'), findsOneWidget);
      await _unmount(tester);
    });

    testWidgets('an empty season with older times keeps the filters', (
      tester,
    ) async {
      tallView(tester);
      await tester.pumpWidget(
        _host(
          ParkCourseBoardScreen(
            api: _ParksApi(emptyThisSeasonOnly: true),
            listing: _park(id: 'p1', name: 'Pocahontas State Park'),
            course: _course(),
          ),
        ),
      );
      await _settle(tester);
      expect(find.byKey(const Key('park-board-invitation')), findsNothing);
      expect(find.byKey(const Key('park-board-controls')), findsOneWidget);
      expect(
        find.textContaining('No times on this board yet'),
        findsOneWidget,
      );
      await _unmount(tester);
    });

    testWidgets('shows the closed banner on a closed course', (tester) async {
      tallView(tester);
      await tester.pumpWidget(
        _host(
          ParkCourseScreen(
            api: _ParksApi(),
            listing: _park(id: 'p1', name: 'Pocahontas State Park'),
            course: _course(
              status: 'closed',
              statusNote:
                  'Closed: bridge out. Source: County Parks, https://parks.example/x',
              routeId: 'route-1',
              routeGuide: {
                'version': 1,
                'lang': 'en',
                'steps': [
                  {'kind': 'start', 'at_m': 0, 'name': 'Lake Trail'},
                  {'kind': 'finish', 'at_m': 1990},
                ],
              },
            ),
          ),
        ),
      );
      await _settle(tester);
      expect(find.byKey(const Key('park-course-closed')), findsOneWidget);
      expect(find.text('Closed: bridge out.'), findsOneWidget);
      expect(find.text('Source: County Parks'), findsOneWidget);
      expect(find.textContaining('https://'), findsNothing);
      // A closed course offers nothing to follow: the GPX and the guide
      // included.
      await _openCourseMenu(tester);
      expect(find.byKey(const Key('park-course-report')), findsOneWidget);
      expect(find.byKey(const Key('park-course-share-gpx')), findsNothing);
      await tester.tapAt(const Offset(4, 4));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byKey(const Key('park-course-run')), findsNothing);
      expect(find.byKey(const Key('course-ends')), findsNothing);
      expect(find.byKey(const Key('course-ends-get-directions')), findsNothing);
      expect(find.byKey(const Key('park-course-guide')), findsNothing);
      expect(find.byKey(const Key('park-course-safety')), findsOneWidget);
      await _unmount(tester);
    });

    testWidgets('a seasonal course shows the day it reopens; an open one '
        'shows none', (tester) async {
      tallView(tester);
      await tester.pumpWidget(
        _host(
          ParkCourseScreen(
            api: _ParksApi(),
            listing: _park(id: 'p1', name: 'Pocahontas State Park'),
            course: _course(
              status: 'seasonal',
              seasonReopensOn: DateTime.utc(2027, 5, 15),
            ),
          ),
        ),
      );
      await _settle(tester);
      expect(
        tester
            .widget<Text>(find.byKey(const Key('park-course-season-reopens')))
            .data,
        'Seasonal closure. Reopens May 15, 2027.',
      );
      expect(find.byKey(const Key('park-course-closed')), findsNothing);
      await _unmount(tester);

      await tester.pumpWidget(
        _host(
          ParkCourseScreen(
            api: _ParksApi(),
            listing: _park(id: 'p1', name: 'Pocahontas State Park'),
            course: _course(seasonReopensOn: DateTime.utc(2027, 5, 15)),
          ),
        ),
      );
      await _settle(tester);
      expect(find.byKey(const Key('park-course-season-reopens')), findsNothing);
      await _unmount(tester);
    });

    testWidgets('asks a signed-out reader to sign in for boards', (
      tester,
    ) async {
      tallView(tester);
      final api = _ParksApi(viewer: null);
      await tester.pumpWidget(
        _host(
          ParkCourseBoardScreen(
            api: api,
            listing: _park(id: 'p1', name: 'Pocahontas State Park'),
            course: _course(),
          ),
        ),
      );
      await _settle(tester);
      expect(api.leaderboardSeasons, isEmpty);
      expect(find.text("Sign in to see this course's boards."), findsOneWidget);
      await _unmount(tester);
    });

    testWidgets('over a 3-button bar Run this course is pinned above the bar '
        'and the page ends above it; the name is the bar\'s title and heads '
        'the page (issue #1631 rules 1 and 2)', (tester) async {
      simulateThreeButtonBar(tester);
      await tester.pumpWidget(
        _host(
          ParkCourseScreen(
            api: _ParksApi(),
            listing: _park(id: 'p1', name: 'Pocahontas State Park'),
            course: _course(name: 'Lake Loop', routeId: 'route-1'),
          ),
        ),
      );
      await _settle(tester);
      final barTop = kSeatScreen.height - kThreeButtonBar.bottom;
      final run = tester.getRect(find.byKey(const Key('park-course-run')));
      expect(run.bottom, lessThanOrEqualTo(barTop));
      final page = find.ancestor(
          of: find.byType(DetailHero), matching: find.byType(ListView));
      expect(tester.getRect(page).bottom, lessThanOrEqualTo(run.top));
      // One title: the bar's, which the hero under it says in full until it
      // scrolls away. Nothing but the bar is above the page.
      final bar = find.byType(AppBar);
      expect(tester.getRect(bar).top, 0);
      expect(
        tester
            .widget<PageBarTitle>(
                find.descendant(of: bar, matching: find.byType(PageBarTitle)))
            .text,
        'Lake Loop',
      );
      expect(tester.getRect(page).top, tester.getRect(bar).bottom);
      final hero = find.descendant(
          of: find.byType(DetailHero), matching: find.text('Lake Loop'));
      expect(hero, findsOneWidget);
      expect(
        find.descendant(
          of: bar,
          matching: find.byWidgetPredicate(_labelledButton),
        ),
        findsNothing,
      );
      await _unmount(tester);
    });

    testWidgets('with nothing pinned the page itself ends above a 3-button '
        'bar, scrolled to its last line (issue #1631 rule 1)', (tester) async {
      simulateThreeButtonBar(tester);
      await tester.pumpWidget(
        _host(
          ParkCourseScreen(
            api: _ParksApi(),
            listing: _park(id: 'p1', name: 'Pocahontas State Park'),
            course: _course(name: 'Lake Loop'),
          ),
        ),
      );
      await _settle(tester);
      expect(find.byKey(const Key('park-course-run')), findsNothing);
      final barTop = kSeatScreen.height - kThreeButtonBar.bottom;
      final page = find.ancestor(
          of: find.byType(DetailHero), matching: find.byType(ListView));
      expect(tester.getRect(page).bottom, closeTo(barTop, 0.5));
      await tester.drag(page, const Offset(0, -6000));
      await _settle(tester);
      for (final e in find
          .descendant(of: page, matching: find.byType(Text))
          .hitTestable()
          .evaluate()) {
        expect(
          tester.getRect(find.byWidget(e.widget)).bottom,
          lessThanOrEqualTo(barTop + 0.5),
        );
      }
      await _unmount(tester);
    });

    testWidgets('fits a 360x640 phone at 2x text', (tester) async {
      phoneView(tester);
      await tester.pumpWidget(
        _host(
          ParkCourseScreen(
            api: _ParksApi(),
            listing: _park(id: 'p1', name: 'Pocahontas State Park'),
            course: _course(
              laps: 2,
              routeId: 'route-1',
              distanceM: 21100,
              checkpoints: const [
                {'lat': 37.004, 'lng': -77.0},
              ],
            ),
          ),
          textScale: 2,
        ),
      );
      await _settle(tester);
      expect(tester.takeException(), isNull);
      await _unmount(tester);
    });
  });

  group('report a problem with this course', () {
    Future<void> openSheet(WidgetTester tester, _ParksApi api) async {
      tester.view.physicalSize = const Size(800, 4000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        _host(
          ParkCourseScreen(
            api: api,
            listing: _park(id: 'p1', name: 'Pocahontas State Park'),
            course: _course(routeId: 'route-1'),
          ),
        ),
      );
      await _settle(tester);
      await _openCourseMenu(tester);
      await tester.tap(find.byKey(const Key('park-course-report')));
      await _settle(tester);
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byKey(const Key('park-course-report-sheet')), findsOneWidget);
    }

    testWidgets('is a row in the bar\'s overflow menu beside Share GPX, not a '
        'button on the page; Run this course, pinned under the page, is the '
        'one filled button (rules 5 and 6)', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(800, 4000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        _host(
          ParkCourseScreen(
            api: _ParksApi(),
            listing: _park(id: 'p1', name: 'Pocahontas State Park'),
            course: _course(routeId: 'route-1'),
          ),
        ),
      );
      await _settle(tester);
      expect(find.byKey(const Key('park-course-report')), findsNothing);
      expect(find.byKey(const Key('park-course-share-gpx')), findsNothing);
      expect(find.byType(FloatingActionButton), findsNothing);
      final filled = find.byWidgetPredicate((w) => w is FilledButton);
      expect(filled, findsOneWidget);
      expect(tester.widget(filled).key, const Key('park-course-run'));
      expect(
        find.ancestor(
          of: find.byKey(const Key('park-course-run')),
          matching: find.byType(ListView),
        ),
        findsNothing,
      );
      await _openCourseMenu(tester);
      for (final key in const ['park-course-share-gpx', 'park-course-report']) {
        expect(tester.widget(find.byKey(Key(key))), isA<PopupMenuItem<int>>());
      }
      expect(find.text('Report a problem with this course'), findsOneWidget);
      await _unmount(tester);
    });

    testWidgets('with no route to run, the way to the start is the one filled '
        'button (rule 6)', (tester) async {
      tester.view.physicalSize = const Size(800, 4000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        _host(
          ParkCourseScreen(
            api: _ParksApi(),
            listing: _park(id: 'p1', name: 'Pocahontas State Park'),
            course: _course(),
          ),
        ),
      );
      await _settle(tester);
      final filled = find.byWidgetPredicate((w) => w is FilledButton);
      expect(filled, findsOneWidget);
      expect(
          tester.widget(filled).key, const Key('course-ends-get-directions'));
      await _unmount(tester);
    });

    testWidgets('files a land-manager request with its note and email', (
      tester,
    ) async {
      final api = _ParksApi();
      await openSheet(tester, api);
      final submit = find.byKey(const Key('park-course-report-submit'));
      expect(tester.widget<FilledButton>(submit).onPressed, isNull);

      await tester.tap(
        find.byKey(const Key('park-course-report-reason-land_manager_request')),
      );
      await tester.enterText(
        find.byKey(const Key('park-course-report-notes')),
        'Please take this course down for restoration.',
      );
      await tester.enterText(
        find.byKey(const Key('park-course-report-email')),
        'not an email',
      );
      await tester.pump();
      expect(find.text("That email address doesn't look right."), findsOneWidget);
      expect(tester.widget<FilledButton>(submit).onPressed, isNull);

      await tester.enterText(
        find.byKey(const Key('park-course-report-email')),
        'ranger@park.example',
      );
      await tester.pump();
      await tester.tap(submit);
      await _settle(tester);
      await tester.pump(const Duration(milliseconds: 400));

      expect(api.reports, [
        {
          'courseId': 'c1',
          'reason': 'land_manager_request',
          'notes': 'Please take this course down for restoration.',
          'contactEmail': 'ranger@park.example',
        },
      ]);
      expect(find.byKey(const Key('park-course-report-sheet')), findsNothing);
      await _unmount(tester);
    });

    testWidgets('a rights-holder request is not sent without an address', (
      tester,
    ) async {
      final api = _ParksApi();
      await openSheet(tester, api);
      final submit = find.byKey(const Key('park-course-report-submit'));
      final reason =
          find.byKey(const Key('park-course-report-reason-rights_holder_request'));
      await tester.ensureVisible(reason);
      await tester.tap(reason);
      await tester.enterText(
        find.byKey(const Key('park-course-report-notes')),
        'This course description uses our event name.',
      );
      await tester.pump();
      expect(
        find.textContaining(
          'We acknowledge your request within two business days.',
        ),
        findsOneWidget,
      );
      expect(
        find.text(
          'Needed for a rights-holder request so we can answer it. '
          'We delete it 30 days after we resolve the request.',
        ),
        findsOneWidget,
      );
      expect(tester.widget<FilledButton>(submit).onPressed, isNull);

      await tester.enterText(
        find.byKey(const Key('park-course-report-email')),
        'legal@brand.example',
      );
      await tester.pump();
      await tester.ensureVisible(submit);
      await tester.tap(submit);
      await _settle(tester);
      await tester.pump(const Duration(milliseconds: 400));

      expect(api.reports, [
        {
          'courseId': 'c1',
          'reason': 'rights_holder_request',
          'notes': 'This course description uses our event name.',
          'contactEmail': 'legal@brand.example',
        },
      ]);
      await _unmount(tester);
    });

    testWidgets('the function refusing a request with no address is worded', (
      tester,
    ) async {
      final api = _ParksApi()
        ..reportRefusal = const FunctionException(
          status: 400,
          details: {'error': 'email_required'},
        );
      await openSheet(tester, api);
      await tester.enterText(
        find.byKey(const Key('park-course-report-notes')),
        'A tree is down.',
      );
      await tester.pump();
      await tester.tap(find.byKey(const Key('park-course-report-submit')));
      await _settle(tester);
      expect(
        find.text(
          'A rights-holder request needs an email address so we can answer it.',
        ),
        findsOneWidget,
      );
      await _unmount(tester);
    });

    testWidgets('a refusal is worded in the sheet and nothing is filed', (
      tester,
    ) async {
      final api = _ParksApi()
        ..reportRefusal = const FunctionException(
          status: 409,
          details: {'error': 'already_reported'},
        );
      await openSheet(tester, api);
      await tester.enterText(
        find.byKey(const Key('park-course-report-notes')),
        'A tree is down.',
      );
      await tester.pump();
      await tester.tap(find.byKey(const Key('park-course-report-submit')));
      await _settle(tester);
      expect(
        find.text(
          "You've already reported this course, and that report is still open.",
        ),
        findsOneWidget,
      );
      expect(api.reports, isEmpty);
      expect(find.byKey(const Key('park-course-report-sheet')), findsOneWidget);
      await _unmount(tester);
    });
  });
}
