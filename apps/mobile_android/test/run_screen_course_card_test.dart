import 'dart:io';

import 'package:core_models/core_models.dart' as cm;
import 'package:core_models/core_models.dart'
    show GlobalSegmentRow, ParkCourseListing, ParkCourseRow;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../lib/audio_cues.dart';
import '../lib/ble_heart_rate.dart';
import '../lib/ble_treadmill.dart';
import '../lib/l10n/gen/app_localizations.dart';
import '../lib/live_course_timing.dart';
import '../lib/local_route_store.dart';
import '../lib/local_run_store.dart';
import '../lib/preferences.dart';
import '../lib/race_controller.dart';
import '../lib/screens/run_screen.dart';
import '../lib/social_service.dart';
import '../lib/training_service.dart';
import 'pre_run_dialogs.dart';
import 'pump_until.dart';
import 'supabase_test_init.dart';
import 'worst_case_layout.dart';

// The Run tab's route card after Run this course (issue #1584): it says the
// course is loaded, gives the course page's start-box sentence, and offers
// the way to the start by the one directions rule (decisions § 2937). Read
// through the real RunScreen and the real reading of the course row
// (`followedCourseOf`), so the card and the course page cannot disagree.

const _routeId = 'park-course-route';
const _lat = 47.37;
const _lng = 8.54;

final _route = cm.Route(
  id: _routeId,
  userId: 'official',
  name: 'Cold Harbor 5K',
  distanceMetres: 5000,
  waypoints: const [
    cm.Waypoint(lat: _lat, lng: _lng),
    cm.Waypoint(lat: _lat, lng: _lng + 0.01),
    cm.Waypoint(lat: _lat, lng: _lng + 0.02),
  ],
);

const _carPark = (lat: 47.369, lng: 8.538);

/// A walk of 270 m from a car park to the start line, as stored.
const Map<String, Object?> _walkFromCarPark = {
  'line': [
    [8.538, 47.369],
    [8.539, 47.3695],
    [8.54, 47.37],
  ],
  'distance_m': 270,
  'car_park': {'lat': 47.369, 'lng': 8.538},
};

ParkCourseListing _listing({
  String status = 'open',
  Object? walkIn,
  String shape = 'point_to_point',
  int? laps,
}) =>
    ParkCourseListing(
      course: ParkCourseRow(
        id: 'c1',
        parkId: 'p1',
        globalSegmentId: 's-c1',
        routeId: _routeId,
        slug: 'cold-harbor-5k',
        courseShape: shape,
        status: status,
        geometrySource: 'osm',
        checkpoints: const [],
        seasonalClosures: const [],
        seasonOpenEnded: false,
        trailNames: const [],
        laps: laps,
        walkIn: walkIn,
        createdAt: DateTime.parse('2026-01-01T00:00:00Z'),
      ),
      segment: GlobalSegmentRow(
        id: 's-c1',
        name: 'Cold Harbor 5K',
        waypoints: const [
          {'lat': _lat, 'lng': _lng},
          {'lat': _lat, 'lng': _lng + 0.01},
          {'lat': _lat, 'lng': _lng + 0.02},
        ],
        distanceM: 1500,
        surface: 'trail',
        isActive: true,
        createdAt: DateTime.parse('2026-01-01T00:00:00Z'),
        startGateLat: _lat,
        startGateLng: _lng,
        startGateBearingDeg: 90,
        startGateHalfWidthM: 15,
        endGateLat: _lat,
        endGateLng: _lng + 0.02,
        endGateBearingDeg: 90,
        endGateHalfWidthM: 15,
      ),
    );

late Directory _runsDir;

Future<RunScreen> _screen(
  WidgetTester tester, {
  required Future<FollowedCourse?> Function(String routeId) lookup,
  List<Uri>? opened,
}) async {
  SharedPreferences.setMockInitialValues({});
  final prefs = Preferences();
  await tester.runAsync(() async {
    await prefs.init();
    await markPreRunDialogsSeen(prefs);
  });
  _runsDir = Directory.systemTemp.createTempSync('run_course_card_test_');
  final runStore = LocalRunStore();
  await tester.runAsync(() => runStore.init(overrideDirectory: _runsDir));
  final social = SocialService();
  return RunScreen(
    apiClient: null,
    runStore: runStore,
    routeStore: LocalRouteStore(),
    preferences: prefs,
    audioCues: AudioCues(),
    social: social,
    raceController: RaceController(social),
    training: TrainingService(),
    heartRate: BleHeartRate(),
    treadmill: BleTreadmill(),
    initialRoute: _route,
    liveCourseLookup: lookup,
    liveCourseNearbyLookup: (lat, lng) async => const [],
    courseDirectionsLaunch: (uri) async {
      opened?.add(uri);
      return true;
    },
  );
}

Widget _app(Widget home, {double textScale = 1, Locale? locale}) =>
    MaterialApp(
      locale: locale,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(textScale)),
        child: child!,
      ),
      home: home,
    );

/// The card's course part, once the course read has landed.
Future<void> _pumpCard(
  WidgetTester tester, {
  ParkCourseListing? listing,
  Future<FollowedCourse?> Function(String routeId)? lookup,
  List<Uri>? opened,
  double textScale = 1,
  Locale? locale,
  bool expectNote = true,
}) async {
  final screen = await _screen(
    tester,
    lookup: lookup ??
        (id) async => id == _routeId && listing != null
            ? followedCourseOf(listing)
            : null,
    opened: opened,
  );
  await tester.pumpWidget(_app(screen, textScale: textScale, locale: locale));
  if (expectNote) {
    await pumpUntil(
      tester,
      () => find.byKey(const Key('run-course-loaded')).evaluate().isNotEmpty,
      describe: 'the course card to say the course is loaded',
    );
  } else {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
  }
  await pumpUntil(
    tester,
    () => find.text(_route.name).evaluate().isNotEmpty,
    describe: 'the route card',
  );
}

Future<void> _tapDirections(WidgetTester tester) async {
  final button = find.byKey(const Key('run-course-directions'));
  await tester.ensureVisible(button);
  await tester.pump();
  await tester.tap(button);
  await tester.pump();
}

String _label(WidgetTester tester) {
  final button = find.byKey(const Key('run-course-directions'));
  return tester
      .widget<Text>(find.descendant(of: button, matching: find.byType(Text)))
      .data!;
}

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    await initializeTestSupabase();
  });

  tearDown(() {
    if (_runsDir.existsSync()) _runsDir.deleteSync(recursive: true);
  });

  testWidgets(
      'a loaded course says so, gives the start-box sentence and sends '
      'directions to the car park its walk begins at', (tester) async {
    final opened = <Uri>[];
    await _pumpCard(
      tester,
      listing: _listing(walkIn: _walkFromCarPark),
      opened: opened,
    );
    expect(find.text('Course loaded and ready to run.'), findsOneWidget);
    expect(
      tester.widget<Text>(find.byKey(const Key('run-course-boxes'))).data,
      'Start recording in the green box. Follow the arrows to the red box.',
    );
    expect(_label(tester), 'Get directions to the car park');
    await _tapDirections(tester);
    expect(opened, hasLength(1));
    expect(
      Uri.decodeFull('${opened.single}'),
      contains('${_carPark.lat.toStringAsFixed(5)},'
          '${_carPark.lng.toStringAsFixed(5)}'),
    );
  });

  testWidgets(
      'a course with no walk, or a walk the phone cannot read, sends '
      'directions to the start line', (tester) async {
    for (final walk in <Object?>[
      null,
      {'line': 'not a line', 'distance_m': 270},
    ]) {
      final opened = <Uri>[];
      await _pumpCard(tester, listing: _listing(walkIn: walk), opened: opened);
      expect(_label(tester), 'Get directions to the start', reason: '$walk');
      await _tapDirections(tester);
      expect(
        Uri.decodeFull('${opened.single}'),
        contains('${_lat.toStringAsFixed(5)},${_lng.toStringAsFixed(5)}'),
        reason: '$walk',
      );
      await tester.pumpWidget(const SizedBox());
      if (_runsDir.existsSync()) _runsDir.deleteSync(recursive: true);
    }
  });

  testWidgets(
      'a lapped loop says the shared-box sentence the course page says '
      '(laps and all)', (tester) async {
    final listing = _listing(shape: 'loop', laps: 3);
    // A loop: the finish line where the start is.
    final loop = ParkCourseListing(
      course: listing.course,
      segment: GlobalSegmentRow(
        id: 's-c1',
        name: 'Cold Harbor 5K',
        waypoints: const [
          {'lat': _lat, 'lng': _lng},
          {'lat': _lat + 0.005, 'lng': _lng + 0.005},
          {'lat': _lat, 'lng': _lng + 0.01},
          {'lat': _lat, 'lng': _lng},
        ],
        distanceM: 1500,
        surface: 'trail',
        isActive: true,
        createdAt: DateTime.parse('2026-01-01T00:00:00Z'),
        startGateLat: _lat,
        startGateLng: _lng,
        startGateBearingDeg: 90,
        startGateHalfWidthM: 15,
        endGateLat: _lat,
        endGateLng: _lng,
        endGateBearingDeg: 90,
        endGateHalfWidthM: 15,
      ),
    );
    await _pumpCard(tester, listing: loop);
    expect(
      tester.widget<Text>(find.byKey(const Key('run-course-boxes'))).data,
      'Start recording in the start box. Follow the arrows round the loop '
      '3 times and finish back in it.',
    );
  });

  testWidgets(
      'a closed course says it is loaded and offers no directions, as its '
      'page invites nobody to its start', (tester) async {
    await _pumpCard(
      tester,
      listing: _listing(status: 'closed', walkIn: _walkFromCarPark),
    );
    expect(find.byKey(const Key('run-course-loaded')), findsOneWidget);
    expect(find.byKey(const Key('run-course-boxes')), findsOneWidget);
    expect(find.byKey(const Key('run-course-directions')), findsNothing);
  });

  testWidgets(
      'a route that is no course, or a course read that fails, leaves the '
      'card as it was', (tester) async {
    for (final lookup in <Future<FollowedCourse?> Function(String)>[
      (id) async => null,
      (id) async => throw StateError('network down'),
    ]) {
      await _pumpCard(tester, lookup: lookup, expectNote: false);
      expect(find.byKey(const ValueKey('run-followed-route-name')),
          findsOneWidget);
      expect(find.byKey(const Key('run-course-loaded-note')), findsNothing);
      expect(find.byKey(const Key('run-idle-start')), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      if (_runsDir.existsSync()) _runsDir.deleteSync(recursive: true);
    }
  });

  testWidgets(
      'at 1.5x text on a 360 dp phone the card fits and its directions '
      'button can be pressed', (tester) async {
    tester.view.devicePixelRatio = 3;
    tester.view.physicalSize = const Size(360, 640) * 3;
    addTearDown(tester.view.reset);
    final opened = <Uri>[];
    await _pumpCard(
      tester,
      listing: _listing(walkIn: _walkFromCarPark),
      opened: opened,
      textScale: 1.5,
    );
    expect(tester.takeException(), isNull);
    await _tapDirections(tester);
    expect(
      find.byKey(const Key('run-course-directions')).hitTestable(),
      findsOneWidget,
    );
    expect(opened, hasLength(1));
  });

  worstCaseTestWidgets('The Run tab course card', (tester, locale) async {
    await _pumpCard(
      tester,
      listing: _listing(walkIn: _walkFromCarPark),
      textScale: kWorstCaseTextScale,
      locale: locale,
    );
    final button = find.byKey(const Key('run-course-directions'));
    await tester.ensureVisible(button);
    await tester.pump();
    expect(
      _label(tester),
      lookupAppLocalizations(locale).parksEndsGetDirectionsCarPark,
    );
  });
}
