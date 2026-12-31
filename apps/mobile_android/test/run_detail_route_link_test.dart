// After the run, on a saved route (issue #1636 § 11, decisions § 3011): an
// unlinked run that fits two saved routes asks which rather than being filed
// under the first, and "best on this route" ranks only the runs the route
// coverage measure says covered it.
//
// Set RUN_DETAIL_ROUTE_RENDER_DIR to write the screens as PNGs to look at.
// ignore_for_file: avoid_relative_lib_imports
import 'dart:io';

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart';
import 'package:flutter/material.dart' hide Route;
import 'package:flutter/services.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ui_kit/ui_kit.dart' show AppTheme;

import '../lib/course_timing_note.dart';
import '../lib/l10n/gen/app_localizations.dart';
import '../lib/local_route_store.dart';
import '../lib/local_run_store.dart';
import '../lib/preferences.dart';
import '../lib/screens/run_detail_screen.dart';
import '../lib/widgets/capture_png.dart';
import '../lib/widgets/run_race_section.dart';
import 'pump_until.dart';

const double _mPerDegLat = 111320.0;
const double _baseLat = -37.6;
const double _lng = 144.6;
final _shot = GlobalKey();
final _dirs = <Directory>[];

/// A run due north from the routes' start for [lengthM], one fix every 20 m.
List<Waypoint> _north(double lengthM) => [
      for (var d = 0.0; d <= lengthM + 1e-6; d += 20)
        Waypoint(
          lat: _baseLat + d / _mPerDegLat,
          lng: _lng,
          timestamp: DateTime.utc(2026, 4, 15, 7, 30)
              .add(Duration(seconds: (d / 2).round())),
        ),
    ];

List<Waypoint> _line(double lengthM) => [
      const Waypoint(lat: _baseLat, lng: _lng),
      Waypoint(lat: _baseLat + lengthM / _mPerDegLat, lng: _lng),
    ];

Run _run(String id,
        {required double metres,
        required int seconds,
        String? routeId,
        Map<String, dynamic>? metadata,
        List<Waypoint> track = const []}) =>
    Run(
      id: id,
      startedAt: DateTime.utc(2026, 4, 15, 7, 30),
      duration: Duration(seconds: seconds),
      distanceMetres: metres,
      source: RunSource.app,
      routeId: routeId,
      metadata: metadata,
      track: track,
    );

class _RouteApi extends ApiClient {
  _RouteApi({this.candidates = const [], this.attempts, this.attemptsFail = false});

  final List<RouteLinkCandidate> candidates;
  final Map<String, RouteAttempt>? attempts;
  final bool attemptsFail;
  final List<(String, String)> linked = [];
  int candidateReads = 0;
  int attemptReads = 0;

  @override
  String? get userId => 'user-1';

  @override
  Future<RunMatchInfo?> fetchRunMatchedTrack(String runId) async => null;

  @override
  Future<List<Waypoint>?> smoothedLocalTrack(Run run) async => null;

  @override
  Future<List<RouteLinkCandidate>> fetchRouteLinkCandidates(
    List<Waypoint> track, {
    int maxResults = 5,
  }) async {
    candidateReads++;
    return candidates;
  }

  @override
  Future<Map<String, RouteAttempt>> fetchRouteAttempts(String routeId) async {
    attemptReads++;
    if (attemptsFail) throw StateError('offline');
    return attempts ?? const {};
  }

  @override
  Future<void> linkRunToRoute(String runId, String routeId) async {
    linked.add((runId, routeId));
  }
}

/// A run with one time on a course it did not choose, which the server has
/// still to score again.
class _CourseTimeApi extends _RouteApi {
  _CourseTimeApi({super.candidates});

  @override
  Future<bool> fetchRunParkCoursesScored(String runId) async => false;

  @override
  Future<List<ParkCourseAttempt>> fetchParkCourseAttempts(String runId) async =>
      const [];

  @override
  Future<List<Map<String, dynamic>>> fetchRunParkCourseTimes(
          String runId) async =>
      const [
        {
          'effort_id': 'effort-1',
          'course_name': 'River Course',
          'course_slug': 'river-course',
          'park_name': 'River Park',
          'park_slug': 'river-park',
          'region_code': 'US-VA',
          'time_seconds': 600,
          'season': 2026,
          'season_rank': null,
          'month': 4,
          'month_rank': null,
          'state': 'unclaimed',
          'counts_on_boards': false,
        },
      ];
}

SegmentEffortWithSegment _segmentTime() => SegmentEffortWithSegment(
      effort: SegmentEffortRow(
        id: 'se-1',
        segmentId: 'seg-1',
        runId: 'run-1',
        userId: 'user-1',
        timeSeconds: 420,
        startedAt: DateTime.utc(2026, 4, 15, 7, 30),
        createdAt: DateTime.utc(2026, 4, 15, 7, 30),
      ),
      segment: SegmentRow(
        id: 'seg-1',
        routeId: 'route-whole',
        name: 'Canal Straight',
        startDistanceM: 0,
        endDistanceM: 1000,
        createdAt: DateTime.utc(2026),
      ),
      rank: 2,
    );

/// The pass the link queues, landing when [timed] is set.
class _SegmentTimesApi extends _CourseTimeApi {
  _SegmentTimesApi({super.candidates});

  bool timed = false;

  @override
  Future<Map<String, RouteAttempt>> fetchRouteAttempts(String routeId) async =>
      {'run-1': RouteAttempt(runId: 'run-1', scored: timed, isAttempt: timed)};

  @override
  Future<bool?> fetchRunTimingPassPending(String runId) async => !timed;

  @override
  Future<List<SegmentEffortWithSegment>> fetchEffortsForRunWithSegments(
          String runId) async =>
      timed ? [_segmentTime()] : const [];

  @override
  Future<List<GlobalSegmentEffortWithSegment>> fetchGlobalEffortsForRun(
          String runId) async =>
      const [];
}

/// The run's one time is on no board until it is claimed.
class _ClaimApi extends _CourseTimeApi {
  bool claimed = false;

  @override
  Future<String> claimParkCourseEffort(String effortId) async {
    claimed = true;
    return 'ok';
  }

  @override
  Future<List<Map<String, dynamic>>> fetchRunParkCourseTimes(
          String runId) async =>
      [
        for (final row in await super.fetchRunParkCourseTimes(runId))
          {...row, if (claimed) 'state': 'ok', 'counts_on_boards': claimed},
      ];

  @override
  Future<List<SegmentEffortWithSegment>> fetchEffortsForRunWithSegments(
          String runId) async =>
      const [];

  @override
  Future<List<GlobalSegmentEffortWithSegment>> fetchGlobalEffortsForRun(
          String runId) async =>
      [
        GlobalSegmentEffortWithSegment(
          effort: GlobalSegmentEffortRow(
            id: 'effort-1',
            globalSegmentId: 'gs-1',
            runId: 'run-1',
            userId: 'user-1',
            timeSeconds: 600,
            startedAt: DateTime.utc(2026, 4, 15, 7, 30),
            createdAt: DateTime.utc(2026, 4, 15, 7, 30),
            matchedBy: 'zone',
            state: claimed ? 'ok' : 'unclaimed',
          ),
          segment: GlobalSegmentRow(
            id: 'gs-1',
            name: 'River Course',
            waypoints: const [],
            distanceM: 1200,
            surface: 'trail',
            isActive: true,
            createdAt: DateTime.utc(2026),
          ),
          rank: claimed ? 4 : null,
        ),
      ];
}

Future<void> _pump(
  WidgetTester tester,
  Run run, {
  required ApiClient api,
  List<Run> history = const [],
  List<Route> routes = const [],
  double textScale = 1.0,
}) async {
  SharedPreferences.setMockInitialValues({});
  final prefs = Preferences();
  await prefs.init();
  final runsDir = Directory.systemTemp.createTempSync('run_detail_route_link_');
  final routesDir = Directory.systemTemp.createTempSync('run_detail_route_link_');
  _dirs.addAll([runsDir, routesDir]);
  final runStore = LocalRunStore();
  final routeStore = LocalRouteStore();
  await tester.runAsync(() async {
    await runStore.init(overrideDirectory: runsDir);
    await routeStore.init(overrideDirectory: routesDir);
    for (final r in history) {
      await runStore.save(r);
    }
    for (final r in routes) {
      await routeStore.save(r);
    }
  });

  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    RepaintBoundary(
      key: _shot,
      child: MaterialApp(
        theme: AppTheme.light,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
        home: RunDetailScreen(
          run: run,
          runStore: runStore,
          routeStore: routeStore,
          preferences: prefs,
          apiClient: api,
        ),
      ),
    ),
  );
  await tester.pump();
  await tester.pump(Duration.zero);
}

/// Writes the mounted screen to `$RUN_DETAIL_ROUTE_RENDER_DIR/<name>.png`
/// when that is set, for a person to look at; a no-op otherwise.
Future<void> _render(WidgetTester tester, String name) async {
  final dir = Platform.environment['RUN_DETAIL_ROUTE_RENDER_DIR'];
  if (dir == null || dir.isEmpty) return;
  await tester.runAsync(() async {
    final bytes = await capturePngBytes(_shot, pixelRatio: 2);
    File('$dir/$name.png').writeAsBytesSync(bytes);
  });
}

/// Waits for the verdicts, then walks the page down to its Segments heading,
/// which follows the route comparison, failing if the comparison is drawn
/// anywhere on the way.
Future<void> _expectNoComparison(WidgetTester tester, _RouteApi api) async {
  await pumpUntil(tester, () => api.attemptReads > 0, describe: 'the attempts read');
  await tester.pump();
  for (var step = 0; step < 40; step++) {
    expect(find.textContaining('behind PB'), findsNothing);
    expect(find.textContaining('Personal best'), findsNothing);
    expect(find.textContaining('Attempt'), findsNothing);
    if (find.text('Segments').evaluate().isNotEmpty) return;
    await tester.drag(find.byType(Scrollable).first, const Offset(0, -200));
    await tester.pump();
  }
  fail('never reached the Segments heading');
}

Future<void> _showComparison(WidgetTester tester, _RouteApi api) async {
  await pumpUntil(tester, () => api.attemptReads > 0, describe: 'the attempts read');
  await tester.pump();
  await tester.scrollUntilVisible(
    find.textContaining('behind PB'),
    300,
    scrollable: find.byType(Scrollable).first,
  );
  await tester.pump();
}

void main() {
  setUpAll(() async {
    dotenv.loadFromString(isOptional: true);
    for (final weight in ['Regular', 'Medium', 'SemiBold', 'Bold']) {
      for (final family in ['Manrope', 'packages/ui_kit/Manrope']) {
        await (FontLoader(family)
              ..addFont(rootBundle.load('packages/ui_kit/fonts/Manrope-$weight.ttf')))
            .load();
      }
    }
  });

  // pumpUntil pumps the real event loop, which surfaces the connectivity
  // EventChannel's MissingPluginException; stub the stream.
  const connectivityChannel =
      EventChannel('dev.fluttercommunity.plus/connectivity_status');
  setUp(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockStreamHandler(
      connectivityChannel,
      MockStreamHandler.inline(onListen: (arguments, events) {}),
    );
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockStreamHandler(connectivityChannel, null);
    for (final d in _dirs) {
      if (d.existsSync()) d.deleteSync(recursive: true);
    }
    _dirs.clear();
  });

  final whole = RouteLinkCandidate(
      id: 'route-whole', name: 'River loop', distanceM: 1200, waypoints: _line(1200));
  final shorter = RouteLinkCandidate(
      id: 'route-short', name: 'River loop, short cut', distanceM: 1050, waypoints: _line(1050));
  final elsewhere = RouteLinkCandidate(
      id: 'route-else', name: 'Hill reps', distanceM: 1200, waypoints: [
    const Waypoint(lat: _baseLat, lng: _lng),
    const Waypoint(lat: _baseLat, lng: _lng + 0.0137),
  ]);

  for (final scale in [1.0, 1.5]) {
    testWidgets(
        'a run that fits two saved routes asks which, and links the one '
        'picked (text x$scale)', (tester) async {
      final api = _RouteApi(candidates: [elsewhere, shorter, whole]);
      await _pump(tester, _run('run-1', metres: 1200, seconds: 600, track: _north(1200)),
          api: api, textScale: scale);
      await pumpUntil(tester,
          () => find.byKey(const ValueKey('run-route-choice')).evaluate().isNotEmpty,
          describe: 'the route choice card');

      expect(find.text('Which route was this?'), findsOneWidget);
      expect(find.byKey(const ValueKey('run-route-choice-route-whole')), findsOneWidget);
      expect(find.byKey(const ValueKey('run-route-choice-route-short')), findsOneWidget);
      expect(find.byKey(const ValueKey('run-route-choice-route-else')), findsNothing,
          reason: 'a route the run only starts on is not offered');
      expect(find.text('Looks like you ran '), findsNothing);
      expect(api.linked, isEmpty, reason: 'nothing is filed until the runner picks');
      expect(tester.takeException(), isNull);
      await tester.ensureVisible(find.byKey(const ValueKey('run-route-choice')));
      await tester.pump();
      await _render(tester, 'route-choice-x$scale');

      await tester.ensureVisible(
          find.byKey(const ValueKey('run-route-choice-route-whole')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('run-route-choice-route-whole')));
      await pumpUntil(tester, () => api.linked.isNotEmpty, describe: 'the link');
      await tester.pump();

      expect(api.linked, [('run-1', 'route-whole')]);
      expect(find.byKey(const ValueKey('run-route-choice')), findsNothing);
      // The banner's dismiss timer.
      await tester.pump(const Duration(seconds: 5));
    });
  }

  testWidgets(
      'a track held back is sent neither to the route match nor to the race '
      'match (decisions § 3626)', (tester) async {
    for (final heldBack in [false, true]) {
      final api = _RouteApi(candidates: [elsewhere, whole]);
      await _pump(
          tester,
          _run('run-$heldBack',
              metres: 1200,
              seconds: 600,
              track: _north(1200),
              metadata: {if (heldBack) MetadataKeys.trackHeldBack: true}),
          api: api);
      final race = find.byType(RunRaceSection);
      await tester.scrollUntilVisible(race, 300,
          scrollable: find.byType(Scrollable).first);
      expect(tester.widget<RunRaceSection>(race).track,
          heldBack ? isEmpty : hasLength(61));
      expect(api.candidateReads, heldBack ? 0 : 1);
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('a run that fits one saved route keeps the one-tap link',
      (tester) async {
    final api = _RouteApi(candidates: [elsewhere, whole]);
    await _pump(tester, _run('run-1', metres: 1200, seconds: 600, track: _north(1200)),
        api: api);
    await pumpUntil(tester, () => find.textContaining('River loop', findRichText: true).evaluate().isNotEmpty,
        describe: 'the suggestion');
    expect(find.byKey(const ValueKey('run-route-choice')), findsNothing);
  });

  testWidgets(
      'once linked, a time the server has still to score is not offered to the '
      'board', (tester) async {
    final api = _CourseTimeApi(candidates: [whole, shorter]);
    await _pump(tester, _run('run-1', metres: 1200, seconds: 600, track: _north(1200)),
        api: api);
    final pick = find.byKey(const ValueKey('run-route-choice-route-whole'));
    await pumpUntil(tester, () => pick.evaluate().isNotEmpty,
        describe: 'the route choice card');
    await tester.ensureVisible(pick);
    await tester.pump();
    await tester.tap(pick);
    await pumpUntil(tester, () => api.linked.isNotEmpty, describe: 'the link');
    await tester.pump();

    await tester.scrollUntilVisible(
      find.text('You also ran River Course in 10:00'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pump();
    expect(
      find.text('Your time is being checked for the board. This can take a few minutes.'),
      findsOneWidget,
    );
    expect(find.text('Add to board'), findsNothing);
    // The banner's dismiss timer.
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets(
      'once linked, the segment times appear when the server has timed the run',
      (tester) async {
    final api = _SegmentTimesApi(candidates: [whole, shorter]);
    await _pump(tester, _run('run-1', metres: 1200, seconds: 600, track: _north(1200)),
        api: api);
    final pick = find.byKey(const ValueKey('run-route-choice-route-whole'));
    await pumpUntil(tester, () => pick.evaluate().isNotEmpty,
        describe: 'the route choice card');
    await tester.ensureVisible(pick);
    await tester.pump();
    await tester.tap(pick);
    await pumpUntil(tester, () => api.linked.isNotEmpty, describe: 'the link');
    await tester.pump();

    await tester.scrollUntilVisible(
      find.text('Checking segments…'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pump();
    expect(find.text('No segment efforts on this run.'), findsNothing);

    api.timed = true;
    await tester.pump(kCourseTimeRecheckInterval);
    for (var i = 0; i < 6; i++) {
      await tester.pump();
    }
    expect(find.text('Canal Straight', skipOffstage: false), findsOneWidget);
    expect(find.text('Checking segments…', skipOffstage: false), findsNothing);
  });

  testWidgets('Add to board also moves the time in the Segments list',
      (tester) async {
    final api = _ClaimApi();
    await _pump(tester, _run('run-1', metres: 1200, seconds: 600, track: _north(1200)),
        api: api);
    final add = find.widgetWithText(OutlinedButton, 'Add to board');
    await tester.scrollUntilVisible(
      add,
      300,
      scrollable: find.byType(Scrollable).first,
    );
    // Bring the Segments list above the line back on screen beside it.
    await tester.drag(find.byType(Scrollable).first, const Offset(0, 300));
    for (var i = 0; i < 6; i++) {
      await tester.pump();
    }
    // Once in the list and once under the time's own line.
    expect(find.text('Not on the board', skipOffstage: false), findsNWidgets(2));

    await tester.tap(add);
    for (var i = 0; i < 6; i++) {
      await tester.pump();
    }
    expect(api.claimed, isTrue);
    expect(find.text('Not on the board', skipOffstage: false), findsNothing);
    expect(find.text('#4', skipOffstage: false), findsOneWidget);
    // The banner's dismiss timer.
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('a course time that lands later also moves in the Segments list',
      (tester) async {
    final api = _ClaimApi();
    await _pump(
      tester,
      Run(
        id: 'run-1',
        startedAt: DateTime.now().subtract(const Duration(minutes: 11)),
        duration: const Duration(minutes: 10),
        distanceMetres: 1200,
        source: RunSource.app,
        track: _north(1200),
        metadata: const {MetadataKeys.courseTiming: 'finished'},
      ),
      api: api,
    );
    await tester.scrollUntilVisible(
      find.widgetWithText(OutlinedButton, 'Add to board'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.drag(find.byType(Scrollable).first, const Offset(0, 300));
    for (var i = 0; i < 6; i++) {
      await tester.pump();
    }
    expect(find.text('Not on the board', skipOffstage: false), findsWidgets);
    expect(find.text('#4', skipOffstage: false), findsNothing);

    // The server's pass, not the runner's own press.
    api.claimed = true;
    await tester.pump(kCourseTimeRecheckInterval);
    for (var i = 0; i < 6; i++) {
      await tester.pump();
    }
    expect(find.text('#4', skipOffstage: false), findsOneWidget);
    expect(find.text('Not on the board', skipOffstage: false), findsNothing);
  });

  testWidgets('a run that stops a quarter of the way along is offered nothing',
      (tester) async {
    final api = _RouteApi(candidates: [whole, shorter]);
    await _pump(tester, _run('run-1', metres: 300, seconds: 150, track: _north(300)),
        api: api);
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.byKey(const ValueKey('run-route-choice')), findsNothing);
    expect(find.textContaining('River loop', findRichText: true), findsNothing);
  });

  group('best on this route', () {
    final route = Route(
        id: 'route-whole',
        name: 'River loop',
        waypoints: _line(1200),
        distanceMetres: 1200,
        userId: 'user-1');
    final current = _run('run-1',
        metres: 1200, seconds: 600, routeId: 'route-whole', track: _north(1200));
    final faster = _run('run-2', metres: 1200, seconds: 540, routeId: 'route-whole');
    final abandoned = _run('run-3', metres: 300, seconds: 100, routeId: 'route-whole');

    for (final scale in [1.0, 1.5]) {
      testWidgets('an abandoned run is not the best (text x$scale)', (tester) async {
        final api = _RouteApi(attempts: const {
          'run-1': RouteAttempt(runId: 'run-1', scored: true, isAttempt: true),
          'run-2': RouteAttempt(runId: 'run-2', scored: true, isAttempt: true),
          'run-3': RouteAttempt(runId: 'run-3', scored: true, isAttempt: false),
        });
        await _pump(tester, current,
            api: api,
            history: [current, faster, abandoned],
            routes: [route],
            textScale: scale);
        await _showComparison(tester, api);
        expect(find.text('+1:00 behind PB'), findsOneWidget);
        expect(find.textContaining('Attempt 2 of 2'), findsOneWidget);
        expect(find.textContaining('PB: 9:00'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await _render(tester, 'route-best-x$scale');
      });
    }

    testWidgets('a run the server has not scored yet is judged on the phone',
        (tester) async {
      final api = _RouteApi(attempts: const {
        'run-2': RouteAttempt(runId: 'run-2', scored: true, isAttempt: true),
        'run-3': RouteAttempt(runId: 'run-3', scored: true, isAttempt: false),
      });
      await _pump(tester, current,
          api: api, history: [current, faster, abandoned], routes: [route]);
      await _showComparison(tester, api);
      expect(find.text('+1:00 behind PB'), findsOneWidget);
      expect(find.textContaining('Attempt 2 of 2'), findsOneWidget);
    });

    testWidgets('an unscored run that did not cover the route does not rank',
        (tester) async {
      final stopped = _run('run-1',
          metres: 300, seconds: 100, routeId: 'route-whole', track: _north(300));
      final api = _RouteApi(attempts: const {
        'run-2': RouteAttempt(runId: 'run-2', scored: true, isAttempt: true),
        'run-4': RouteAttempt(runId: 'run-4', scored: true, isAttempt: true),
      });
      await _pump(tester, stopped,
          api: api,
          history: [stopped, faster, _run('run-4', metres: 1200, seconds: 560, routeId: 'route-whole')],
          routes: [route]);
      await _expectNoComparison(tester, api);
    });

    testWidgets('with the verdicts unread no comparison is drawn', (tester) async {
      final api = _RouteApi(attemptsFail: true);
      await _pump(tester, current,
          api: api, history: [current, faster, abandoned], routes: [route]);
      await _expectNoComparison(tester, api);
    });
  });
}
