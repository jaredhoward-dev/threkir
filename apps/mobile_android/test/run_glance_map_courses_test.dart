// The idle Run page's Look around map shows the park courses starting near
// the runner (issue #1630): Explore's Park courses pins at their starts, a
// sheet that peeks the count and opens to the list, a picked course's card
// whose Run this course loads it into the recorder, and a menu with Show
// course markers and Open in Explore. A failed read leaves the map as it was.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart';
import 'package:core_models/core_models.dart' as cm show Route;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show SupabaseClient;
import 'package:ui_kit/ui_kit.dart' show MapBrowseSheet;

import '../lib/glance_courses.dart';
import '../lib/l10n/gen/app_localizations.dart';
import '../lib/main.dart' show pendingArmRunWithRoute;
import '../lib/park_course_cache.dart';
import '../lib/preferences.dart';
import '../lib/screens/run_glance_map_screen.dart';
import '../lib/widgets/map_attribution.dart';
import 'map_page_actions.dart';
import 'supabase_test_init.dart';

const _lat = 37.5;
const _lng = -77.5;

ParkCourseListing _course(
  String id, {
  required double startLat,
  double startLng = _lng,
  String status = 'open',
  String? routeId,
  double distanceM = 5000,
}) => ParkCourseListing(
  course: ParkCourseRow.fromJson({
    'id': id,
    'park_id': 'p1',
    'global_segment_id': 's$id',
    'route_id': routeId,
    'slug': id,
    'course_shape': 'loop',
    'status': status,
    'geometry_source': 'osm',
    'seasonal_closures': const <dynamic>[],
    'checkpoints': const <dynamic>[],
    'created_at': '2026-11-20T00:00:00Z',
  }),
  segment: GlobalSegmentRow.fromJson({
    'id': 's$id',
    'name': 'Course $id',
    'waypoints': [
      {'lat': startLat, 'lng': startLng},
      {'lat': startLat + 0.004, 'lng': startLng},
    ],
    'distance_m': distanceM,
    'surface': 'trail',
    'is_active': true,
    'created_at': '2026-11-20T00:00:00Z',
    'start_gate_lat': startLat,
    'start_gate_lng': startLng,
    'start_gate_bearing_deg': 0,
    'start_gate_half_width_m': 15,
    'end_gate_lat': startLat + 0.004,
    'end_gate_lng': startLng,
    'end_gate_bearing_deg': 0,
    'end_gate_half_width_m': 15,
  }),
);

/// 1 km and 300 m north of the runner, a closed course beside them, and one
/// 20 km away.
final _listings = [
  _course('far', startLat: _lat + 0.009, routeId: 'route-far'),
  _course('near', startLat: _lat + 0.0027, routeId: 'route-near'),
  _course('shut', startLat: _lat + 0.001, status: 'closed'),
  _course('away', startLat: _lat + 0.18),
];

class _Api extends ApiClient {
  final List<String> routeReads = [];

  @override
  String? get userId => 'viewer-1';

  @override
  Future<({cm.Route? route, String? ownerId})> fetchRouteById(
    String routeId,
  ) async {
    routeReads.add(routeId);
    return (
      route: cm.Route(
        id: routeId,
        userId: 'official',
        name: 'Course line',
        waypoints: const [
          Waypoint(lat: _lat, lng: _lng),
          Waypoint(lat: _lat + 0.004, lng: _lng),
        ],
        distanceMetres: 5000,
      ),
      ownerId: 'official',
    );
  }

  @override
  Future<List<Waypoint>> clipRouteForViewer(String routeId) async => const [
    Waypoint(lat: _lat, lng: _lng),
    Waypoint(lat: _lat + 0.004, lng: _lng),
  ];

  @override
  Future<List<ParkCourseListing>> fetchParkCoursesStartingIn({
    required double minLat,
    required double minLng,
    required double maxLat,
    required double maxLng,
  }) async => _listings;

  @override
  Future<Map<String, double>> fetchMyCourseBests(
    List<String> segmentIds,
  ) async => const {};
}

class _MemoryCache extends ParkCourseCache {
  @override
  Future<void> saveRoute(
    cm.Route route,
    List<Waypoint> waypoints, {
    DateTime? now,
  }) async {}

  @override
  Future<({cm.Route route, List<Waypoint> waypoints})?> readRoute(
    String routeId,
  ) async => null;
}

void main() {
  late Preferences prefs;

  setUpAll(() async {
    dotenv.loadFromString(
      envString: 'TILE_URL_TEMPLATE=offline-no-network://tiles/{z}/{x}/{y}.png',
      isOptional: true,
    );
    SharedPreferences.setMockInitialValues({});
    await initializeTestSupabase();
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = Preferences();
    await prefs.init();
    ParkCourseCache.instance = _MemoryCache();
  });

  test('glanceCoursesNear keeps open courses within the radius, nearest '
      'first', () {
    final near = glanceCoursesNear(_listings, _lat, _lng);
    expect([for (final c in near) c.id], ['near', 'far']);
    expect(near.first.distanceM, closeTo(300, 2));
  });

  GlanceCourseSource source({
    Future<List<ParkCourseListing>> Function(double, double)? near,
    Map<String, double> bests = const {},
    List<ParkCourseListing>? ran,
    List<String>? explored,
  }) => GlanceCourseSource(
    preferences: prefs,
    near: near ?? (_, _) async => _listings,
    bests: (_) async => bests,
    run: (_, course) async => ran?.add(course),
    openCourse: (_, _) async {},
    openExplore: (_) => explored?.add('explore'),
  );

  Future<ValueNotifier<RunGlanceView?>> pump(
    WidgetTester tester,
    GlanceCourseSource? courses, {
    Size size = const Size(400, 800),
    FakeViewPadding bars = FakeViewPadding.zero,
    double textScale = 1,
    TextDirection direction = TextDirection.ltr,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    tester.view.padding = tester.view.viewPadding = bars;
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    addTearDown(tester.view.reset);
    final view = ValueNotifier<RunGlanceView?>((
      lat: _lat,
      lng: _lng,
      current: true,
      weak: false,
      keepInView: null,
    ));
    addTearDown(view.dispose);
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        builder: (_, child) =>
            Directionality(textDirection: direction, child: child!),
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) =>
                        RunGlanceMapScreen(view: view, courses: courses),
                  ),
                ),
                child: const Text('Look around'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Look around'));
    await settle(tester);
    return view;
  }

  testWidgets('the nearby courses start as pins, nearest first in the sheet, '
      'with the runner\'s best', (tester) async {
    await pump(tester, source(bests: const {'snear': 1500}));
    expect(find.byKey(const ValueKey('glance-course-pins')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('glance-course-pin-near')),
      findsOneWidget,
      reason: 'the map frames the nearest course\'s start with the runner',
    );
    expect(
      find.byKey(const ValueKey('glance-course-pin-done-near')),
      findsOneWidget,
      reason: 'a course the runner has a time on carries the done tick',
    );
    expect(find.byKey(const ValueKey('glance-course-pin-shut')), findsNothing);
    expect(find.byKey(const ValueKey('glance-course-pin-away')), findsNothing);
    expect(find.text('2 courses near you'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('glance-courses-peek')));
    await settle(tester);
    final near = tester.getRect(
      find.byKey(const ValueKey('glance-course-row-near')),
    );
    final far = tester.getRect(
      find.byKey(const ValueKey('glance-course-row-far')),
    );
    expect(near.top, lessThan(far.top), reason: 'nearest first');
    expect(find.textContaining('Your best 25:00'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('glance-course-row-far')));
    await settle(tester);
    expect(
      find.byKey(const ValueKey('glance-course-card-far')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('glance-course-pin-far')),
      findsOneWidget,
      reason: 'a picked course is framed with the runner',
    );
  });

  group('a phone on its side', () {
    Rect sheetRect(WidgetTester tester) => tester.getRect(
      find
          .descendant(
            of: find.byKey(const ValueKey('map-first-sheet')),
            matching: find.byType(Material),
          )
          .first,
    );

    /// The picked course's start, the runner and the stack are on the map
    /// beside the sheet, clear of the bars.
    void expectInSight(
      WidgetTester tester,
      String course,
      Size size,
      FakeViewPadding bars, {
      bool rtl = false,
    }) {
      final sheet = sheetRect(tester);
      final map = tester.getRect(find.byType(FlutterMap));
      final room = rtl
          ? Rect.fromLTRB(bars.left, map.top, sheet.left, map.bottom)
          : Rect.fromLTRB(
              sheet.right,
              map.top,
              size.width - bars.right,
              map.bottom,
            );
      final camera = MapCamera.of(
        tester.element(find.byType(MarkerLayer).first),
      );
      final runner =
          camera.latLngToScreenOffset(const LatLng(_lat, _lng)) + map.topLeft;
      expect(room.contains(runner), isTrue, reason: '$runner outside $room');
      expect(
        runner.dy,
        lessThan(
          tester
              .getRect(
                find
                    .descendant(
                      of: find.byType(MapAttribution),
                      matching: find.byType(GestureDetector),
                    )
                    .first,
              )
              .top,
        ),
        reason: 'the credit does not cover the runner',
      );
      for (final key in [
        'glance-course-pin-$course',
        'live-run-map-recentre',
        'live-run-map-zoom-in',
        'live-run-map-zoom-out',
      ]) {
        final at = tester.getRect(find.byKey(ValueKey(key)));
        expect(
          room.contains(at.topLeft) && room.contains(at.bottomRight),
          isTrue,
          reason: '$key $at outside $room',
        );
        expect(find.byKey(ValueKey(key)).hitTestable(), findsOneWidget);
      }
    }

    for (final (size, bars) in const [
      (Size(640, 360), FakeViewPadding(top: 24, right: 48)),
      (Size(800, 360), FakeViewPadding(top: 24, left: 48)),
      (
        Size(800, 360),
        FakeViewPadding(top: 24, left: 32, right: 32, bottom: 21),
      ),
    ]) {
      for (final textScale in const [1.0, 1.5]) {
        for (final rtl in const [false, true]) {
          testWidgets('${size.width.toInt()}x${size.height.toInt()} bars '
              '${bars.left.toInt()}/${bars.right.toInt()} at ${textScale}x'
              '${rtl ? ', right to left' : ''}: the sheet stands beside the '
              'map, the runner and a picked start framed in the rest', (
            tester,
          ) async {
            await pump(
              tester,
              source(),
              size: size,
              bars: bars,
              textScale: textScale,
              direction: rtl ? TextDirection.rtl : TextDirection.ltr,
            );
            final sheet = sheetRect(tester);
            expect(sheet.width, size.width / 2);
            expect(sheet.bottom, size.height);
            expect(rtl ? sheet.right : sheet.left, rtl ? size.width : 0);
            expectInSight(tester, 'near', size, bars, rtl: rtl);

            final row = find.byKey(const ValueKey('glance-course-row-far'));
            await tester.scrollUntilVisible(
              row,
              60,
              scrollable: find.descendant(
                of: find.byKey(const ValueKey('map-first-sheet')),
                matching: find.byType(Scrollable),
              ),
            );
            await tester.pump();
            await tester.tap(row);
            await settle(tester);
            expect(sheetRect(tester), sheet, reason: 'a pick moves nothing');
            expectInSight(tester, 'far', size, bars, rtl: rtl);
            final card = tester.getRect(
              find.byKey(const ValueKey('glance-course-card-far')),
            );
            expect(
              card.top,
              inInclusiveRange(sheet.top, sheet.top + 48),
              reason: 'the card opens at its name',
            );
            expect(
              card.left,
              greaterThanOrEqualTo(rtl ? sheet.left : bars.left),
            );
            expect(
              card.right,
              lessThanOrEqualTo(rtl ? size.width - bars.right : sheet.right),
            );
            final run = find.byKey(const ValueKey('glance-course-run'));
            await tester.ensureVisible(run);
            await tester.pump();
            expect(run.hitTestable(), findsOneWidget);
            expect(
              tester.getRect(run).bottom,
              lessThanOrEqualTo(size.height - bars.bottom),
            );
            expect(tester.takeException(), isNull);
          });
        }
      }
    }

    testWidgets('turning the phone with a course picked frames it again beside '
        'the card, and back above it', (tester) async {
      const upright = Size(360, 800);
      const turned = Size(800, 360);
      const bars = FakeViewPadding(top: 24, right: 48);
      await pump(tester, source(), size: upright);
      final peek = sheetRect(tester);
      await tester.tap(find.byKey(const ValueKey('glance-courses-peek')));
      await settle(tester);
      await tester.tap(find.byKey(const ValueKey('glance-course-row-far')));
      await settle(tester);
      final raised = sheetRect(tester);

      tester.view.physicalSize = turned;
      tester.view.padding = tester.view.viewPadding = bars;
      await settle(tester);
      expectInSight(tester, 'far', turned, bars);

      tester.view.physicalSize = upright;
      tester.view.padding = tester.view.viewPadding = FakeViewPadding.zero;
      await settle(tester);
      expect(sheetRect(tester), raised);
      expect(
        tester
            .getRect(find.byKey(const ValueKey('glance-course-pin-far')))
            .bottom,
        lessThan(raised.top),
      );
      await tester.tap(find.byTooltip('Close'));
      await settle(tester);
      expect(sheetRect(tester), peek);
    });
  });

  testWidgets('a ride or a DNF on a course is not shown as the runner\'s '
      'best', (tester) async {
    // The runner's catalogue efforts on Course near: a counted run at 20:00,
    // and a faster ride and a faster DNF, both state ok. The board rule
    // (`my_course_bests`) answers with the run alone; the effort table would
    // answer with the ride.
    final server = await tester.runAsync(_BestsServer.start);
    addTearDown(() => tester.runAsync(server!.close));
    final bests = await tester.runAsync(
      () => HttpOverrides.runWithHttpOverrides(() async {
        final client = SupabaseClient(server!.url, 'eyJ.local.test');
        await _signIn(client);
        try {
          return await GlanceCourseSource.api(
            ApiClient.withClient(client),
            prefs,
          ).bests!(['snear', 'sfar']);
        } finally {
          client.dispose();
        }
      }, _RealHttp()),
    );
    expect(bests, {'snear': 1200.0});
    expect(
      server!.paths,
      isNot(contains('/rest/v1/global_segment_efforts')),
      reason: 'the best comes through the board rule, never the raw efforts',
    );

    await pump(tester, source(bests: bests!));
    await tester.tap(find.byKey(const ValueKey('glance-courses-peek')));
    await settle(tester);
    expect(find.textContaining('Your best 20:00'), findsOneWidget);
    expect(
      find.textContaining('Your best'),
      findsOneWidget,
      reason: 'Course far, ridden only, shows no best',
    );
    expect(
      find.byKey(const ValueKey('glance-course-pin-done-far')),
      findsNothing,
      reason: 'a course with only a ride on it carries no done tick',
    );
  });

  testWidgets('a pin opens its card; Run this course hands the course over '
      'and back closes the card first', (tester) async {
    final ran = <ParkCourseListing>[];
    await pump(tester, source(ran: ran));
    await tester.tap(find.byKey(const ValueKey('glance-course-pin-near')));
    await settle(tester);
    expect(
      find.byKey(const ValueKey('glance-course-card-near')),
      findsOneWidget,
    );
    expect(find.text('Course near'), findsWidgets);

    await tester.tap(find.byKey(const ValueKey('glance-course-run')));
    await settle(tester);
    expect([for (final c in ran) c.course.id], ['near']);

    await tester.binding.handlePopRoute();
    await settle(tester);
    expect(find.byKey(const ValueKey('glance-course-card-near')), findsNothing);
    expect(
      find.byType(RunGlanceMapScreen),
      findsOneWidget,
      reason: 'the first back closes the card, not the map',
    );
  });

  testWidgets('Run this course through the backend loads the course\'s route '
      'as the planned route', (tester) async {
    addTearDown(() => pendingArmRunWithRoute.value = null);
    final api = _Api();
    await pump(tester, GlanceCourseSource.api(api, prefs));
    await tester.tap(find.byKey(const ValueKey('glance-courses-peek')));
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('glance-course-row-near')));
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('glance-course-run')));
    await settle(tester);
    expect(api.routeReads, ['route-near']);
    expect(pendingArmRunWithRoute.value?.id, 'route-near');
  });

  testWidgets('the menu turns the markers off and on, remembered, and opens '
      'Explore', (tester) async {
    final explored = <String>[];
    await pump(tester, source(explored: explored));
    await tester.tap(find.byKey(const ValueKey('glance-menu')));
    await settle(tester);
    expect(find.text('Show course markers'), findsOneWidget);
    expect(find.text('On: course starts show on this map'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('glance-menu-markers')));
    await settle(tester);
    expect(find.byKey(const ValueKey('glance-course-pins')), findsNothing);
    expect(prefs.glanceCourseMarkers, isFalse);
    expect(
      (await SharedPreferences.getInstance()).getBool('glance_course_markers'),
      isFalse,
    );
    expect(
      find.text('2 courses near you'),
      findsOneWidget,
      reason: 'the list stays; only the markers go',
    );

    await tester.tap(find.byKey(const ValueKey('glance-menu')));
    await settle(tester);
    expect(find.text('Off: only your place shows'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('glance-menu-markers')));
    await settle(tester);
    expect(find.byKey(const ValueKey('glance-course-pins')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('glance-menu')));
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('glance-menu-explore')));
    await settle(tester);
    expect(explored, ['explore']);
  });

  testWidgets('the courses landing keep the map, the sheet and the controls '
      'where they are, and glide the map out to the nearest', (tester) async {
    final read = Completer<List<ParkCourseListing>>();
    await pump(tester, source(near: (_, _) => read.future));
    final map = find.byType(FlutterMap);
    final opened = tester.state(map);
    final controller = tester.widget<FlutterMap>(map).mapController!;
    final stack = find.byKey(const ValueKey('live-run-map-control-stack'));
    final at = tester.getRect(stack);
    expect(find.text('Loading park courses…'), findsOneWidget);
    expect(controller.camera.zoom, 19);

    read.complete(_listings);
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    final midway = controller.camera.zoom;
    await settle(tester);
    expect(find.text('2 courses near you'), findsOneWidget);
    expect(tester.state(map), same(opened), reason: 'one map throughout');
    expect(tester.getRect(stack), at);
    final rested = controller.camera.zoom;
    expect(rested, lessThan(19));
    expect(midway, inExclusiveRange(rested, 19), reason: 'a glide, not a cut');
  });

  testWidgets('a picked course is framed above the raised sheet, and closing '
      'its card lowers the sheet again', (tester) async {
    await pump(tester, source());
    final count = find.byKey(const ValueKey('glance-courses-count'));
    final peek = tester.getRect(count).top;
    await tester.tap(find.byKey(const ValueKey('glance-course-pin-near')));
    await settle(tester);
    final card = tester.getRect(
      find.byKey(const ValueKey('glance-course-card-near')),
    );
    expect(
      tester
          .getRect(find.byKey(const ValueKey('glance-course-pin-near')))
          .bottom,
      lessThan(card.top),
    );
    await tester.binding.handlePopRoute();
    await settle(tester);
    expect(find.byType(RunGlanceMapScreen), findsOneWidget);
    expect(tester.getRect(count).top, closeTo(peek, 1));
  });

  testWidgets('a failed read leaves the map, the runner and its controls as '
      'they were, and the sheet offers Retry', (tester) async {
    var reads = 0;
    await pump(
      tester,
      source(
        near: (_, _) async {
          if (reads++ == 0) throw StateError('offline');
          return _listings;
        },
      ),
    );
    expect(find.byKey(const ValueKey('run-glance-full-map')), findsOneWidget);
    expect(find.byKey(const ValueKey('live-run-map-recentre')), findsOneWidget);
    expect(find.text("Couldn't load park courses."), findsOneWidget);
    expect(find.byKey(const ValueKey('glance-course-pins')), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.tap(find.byKey(const ValueKey('glance-courses-retry')));
    await settle(tester);
    expect(find.text('2 courses near you'), findsOneWidget);
  });

  testWidgets('at rest nothing is filled, a picked course\'s card has at most '
      'two buttons, Run this course the one filled, and the page\'s actions '
      'are the menu\'s rows', (
    tester,
  ) async {
    await pump(tester, source());
    expectMapPageActions(tester, filled: null);
    final bar = tester.widget<AppBar>(find.byType(AppBar));
    expect(bar.actions, hasLength(1));
    expect(
      find.descendant(
        of: find.byType(AppBar),
        matching: find.byKey(const ValueKey('glance-menu')),
      ),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const ValueKey('glance-course-pin-near')));
    await settle(tester);
    final card = find.byKey(const ValueKey('glance-course-card-near'));
    final run = find.byKey(const ValueKey('glance-course-run'));
    expectMapPageActions(tester, filled: run);
    final labelled = find.descendant(
      of: card,
      matching: find.byWidgetPredicate(
        (w) =>
            w is FilledButton ||
            w is OutlinedButton ||
            w is TextButton ||
            w is ElevatedButton,
      ),
    );
    expect(
      labelled.evaluate().length,
      inInclusiveRange(1, 2),
      reason: 'a picked card has at most two buttons',
    );
    expect(find.descendant(of: card, matching: run), findsOneWidget);
  });

  testWidgets('a failed read\'s Retry is a text button in the sheet, with '
      'nothing filled', (tester) async {
    await pump(tester, source(near: (_, _) async => throw StateError('off')));
    expect(find.byKey(const ValueKey('glance-courses-retry')), findsOneWidget);
    expectMapPageActions(tester, filled: null);
  });

  testWidgets('with no course source the map is as it was, with no menu', (
    tester,
  ) async {
    await pump(tester, null);
    expect(find.byKey(const ValueKey('run-glance-full-map')), findsOneWidget);
    expect(find.byKey(const ValueKey('glance-menu')), findsNothing);
    expect(find.byKey(const ValueKey('map-first-sheet')), findsNothing);
  });

  testWidgets('the control stack rides the sheet\'s top edge', (tester) async {
    await pump(tester, source());
    final sheetTop = tester
        .getRect(find.byKey(const ValueKey('glance-courses-count')))
        .top;
    final stack = tester.getRect(
      find.byKey(const ValueKey('live-run-map-control-stack')),
    );
    expect(
      stack.bottom,
      lessThan(sheetTop),
      reason: 'the stack stands above the peeking sheet, not under it',
    );
    expect(MapBrowseSheet.peekSize, greaterThan(0));
  });
}

/// A loopback PostgREST stand-in: `my_course_bests` answers with the counted
/// run, the effort table with the ride, the DNF and the run.
class _BestsServer {
  _BestsServer(this._server) {
    _server.listen((req) async {
      await req.drain<void>();
      paths.add(req.uri.path);
      final body = switch (req.uri.path) {
        '/rest/v1/rpc/my_course_bests' => [
          {'global_segment_id': 'snear', 'best_seconds': 1200},
        ],
        '/rest/v1/global_segment_efforts' => [
          {'id': 'e1', 'global_segment_id': 'snear', 'time_seconds': 500},
          {'id': 'e2', 'global_segment_id': 'snear', 'time_seconds': 400},
          {'id': 'e3', 'global_segment_id': 'snear', 'time_seconds': 1200},
          {'id': 'e4', 'global_segment_id': 'sfar', 'time_seconds': 450},
        ],
        _ => const <Object>[],
      };
      req.response
        ..headers.contentType = ContentType.json
        ..write(jsonEncode(body));
      await req.response.close();
    });
  }

  static Future<_BestsServer> start() async =>
      _BestsServer(await HttpServer.bind(InternetAddress.loopbackIPv4, 0));

  final HttpServer _server;
  final paths = <String>[];

  String get url => 'http://127.0.0.1:${_server.port}';

  Future<void> close() => _server.close(force: true);
}

/// The widget binding answers every HTTP request with a 400; the loopback
/// stand-in needs a real client.
class _RealHttp extends HttpOverrides {}

Future<void> _signIn(SupabaseClient client) => client.auth.recoverSession(
  jsonEncode({
    'access_token': 'eyJ.local.test',
    'token_type': 'bearer',
    'expires_in': 3600,
    'expires_at':
        DateTime.now().add(const Duration(hours: 1)).millisecondsSinceEpoch ~/
        1000,
    'refresh_token': 'local-refresh',
    'user': {
      'id': 'viewer-1',
      'aud': 'authenticated',
      'app_metadata': <String, dynamic>{},
      'user_metadata': <String, dynamic>{},
      'created_at': '2026-01-01T00:00:00Z',
    },
  }),
);

/// The fake reads resolve as microtasks; a few frames build what they bring.
/// No pumpAndSettle: the map's tile layer keeps timers alive.
Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}
