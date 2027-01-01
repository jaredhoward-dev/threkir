import 'dart:async';
import 'dart:io';

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart' as cm;
import 'package:core_models/core_models.dart' show DistanceUnit;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:run_recorder/run_recorder.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wakelock_plus_platform_interface/wakelock_plus_platform_interface.dart';

import '../lib/audio_cues.dart';
import '../lib/ble_heart_rate.dart';
import '../lib/ble_treadmill.dart';
import '../lib/gate_crossing.dart';
import '../lib/l10n/gen/app_localizations.dart';
import '../lib/backend_timeout.dart' show kBackendLoadTimeout;
import '../lib/widgets/finished_course_claims.dart';
import '../lib/event_course_run_offer.dart'
    show eventCourseRunAfter, eventCourseRunIdleLead;
import '../lib/event_park_course.dart' show EventParkCourse;
import '../lib/live_course_timing.dart';
import '../lib/long_course_rate.dart';
import '../lib/nearby_courses.dart' show GroupRunCourse;
import '../lib/local_route_store.dart';
import '../lib/local_run_store.dart';
import '../lib/preferences.dart';
import '../lib/race_controller.dart';
import '../lib/run_haptics_bridge.dart';
import '../lib/screens/run_screen.dart';
import '../lib/segments.dart';
import '../lib/social_service.dart';
import '../lib/training_service.dart';
import '../lib/widgets/course_timing_cue.dart';
import '../lib/widgets/pre_run_status.dart' show PreRunStatusSliver;
import 'pre_run_dialogs.dart';
import 'pump_until.dart';
import 'supabase_test_init.dart';

/// Drives the REAL RunScreen and the REAL recorder over a park course the
/// runner follows (#1446): "Timing started" on leaving the start box,
/// "Finished! 0:50" at the finish, each with a buzz and a voice cue, and the
/// stopped-short line on the summary. Every cue is an L4 effect, so a TTS
/// engine and a vibrator that both throw must leave the recording intact.

/// Signed out, so the screen reaches only the reads a followed course makes:
/// the route's markers (none) and the course's line spread, which answers
/// [spread] or, when [spreadThrows], fails.
class _SpreadApi extends ApiClient {
  _SpreadApi({this.spread = const [], this.spreadThrows = false});

  final List<({int stationM, double iqrM})> spread;
  final bool spreadThrows;
  final List<String> spreadReads = [];

  @override
  String? get userId => null;

  @override
  Future<List<cm.RouteMarkerRow>> fetchRouteMarkers(String routeId) async =>
      const [];

  @override
  Future<List<({int stationM, double iqrM})>> fetchParkCourseLineSpread(
      String courseId) async {
    spreadReads.add(courseId);
    if (spreadThrows) throw StateError('no signal');
    return spread;
  }
}

/// Signed in, with no backend behind it: the upload after Stop fails.
class _SignedInApi extends _SpreadApi {
  @override
  String? get userId => 'u1';
}

/// Answers the one course a group run names.
class _GroupRunApi extends _SpreadApi {
  final courseReads = <String>[];
  bool gone = false;

  @override
  Future<({cm.ParkListing park, cm.ParkCourseListing course})?> fetchParkCourseById(
      String courseId) async {
    courseReads.add(courseId);
    if (gone) return null;
    return (
      park: cm.ParkListing(
        park: cm.ParkRow(
          id: 'p1',
          slug: 'deep-run',
          name: 'Deep Run Park',
          kind: 'park',
          agency: 'county',
          regionCode: 'US-VA',
          countryCode: 'US',
          timezone: 'America/New_York',
          isActive: true,
          createdAt: DateTime.utc(2026),
        ),
        season: 2026,
        month: 12,
        kind: 'park',
      ),
      course: cm.ParkCourseListing(
        course: cm.ParkCourseRow.fromJson({
          'id': courseId,
          'park_id': 'p1',
          'global_segment_id': 's1',
          'route_id': 'r1',
          'slug': 'deep-run-10k',
          'laps': 2,
          'course_shape': 'loop',
          'status': 'open',
          'geometry_source': 'osm',
          'seasonal_closures': const <dynamic>[],
          'checkpoints': const <dynamic>[],
          'created_at': '2026-11-20T00:00:00Z',
        }),
        segment: cm.GlobalSegmentRow.fromJson({
          'id': 's1',
          'name': 'Deep Run Park, 10 km (2 laps)',
          'waypoints': const <dynamic>[],
          'distance_m': 10000,
          'surface': 'trail',
          'is_active': true,
          'created_at': '2026-11-20T00:00:00Z',
        }),
      ),
    );
  }
}

/// The occurrences the runner is going to, as [going] gives them.
class _GoingSocial extends SocialService {
  _GoingSocial(this.going);

  final List<EventView> Function() going;
  final asked = <({Duration window, Duration startedWithin})>[];

  @override
  Future<List<EventView>> fetchGoingOccurrences({
    required Duration window,
    Duration startedWithin = Duration.zero,
  }) async {
    asked.add((window: window, startedWithin: startedWithin));
    return going();
  }
}

EventView _goingTo(String title, DateTime start,
        {String? courseId, String status = 'open'}) =>
    EventView(
      row: cm.EventRow(
        raceStartMode: 'host_go',
        id: 'e-$title',
        clubId: 'club-1',
        title: title,
        meetLabel: 'Car park',
        startsAt: start,
        durationMin: 60,
        authorId: 'host',
        category: 'run',
        timezone: 'UTC',
        isPublic: true,
      ),
      byday: null,
      attendeeCount: 0,
      viewerRsvp: 'going',
      nextInstanceStart: start,
      parkCourse: courseId == null
          ? null
          : EventParkCourse(
              id: courseId,
              slug: courseId,
              name: 'Deep Run 10K',
              status: status,
              seasonReopensOn: null,
              distanceM: 10000,
              parkName: 'Deep Run Park',
              parkSlug: 'deep-run',
              regionCode: 'US-VA',
            ),
    );

class _FakeGeolocatorPlatform extends GeolocatorPlatform {
  StreamController<Position>? _positions;

  @override
  Future<bool> isLocationServiceEnabled() async => true;

  @override
  Future<LocationPermission> checkPermission() async =>
      LocationPermission.always;

  @override
  Future<LocationPermission> requestPermission() async =>
      LocationPermission.always;

  @override
  Stream<Position> getPositionStream({LocationSettings? locationSettings}) {
    _positions ??= StreamController<Position>.broadcast();
    return _positions!.stream;
  }

  void emit(Position p) {
    _positions ??= StreamController<Position>.broadcast();
    _positions!.add(p);
  }

  Future<void> dispose() async {
    await _positions?.close();
    _positions = null;
  }
}

class _NoOpWakelock extends WakelockPlusPlatformInterface {
  bool _on = false;

  @override
  bool get isMock => true;

  @override
  Future<void> toggle({required bool enable}) async => _on = enable;

  @override
  Future<bool> get enabled async => _on;
}

class _SpyAudioCues extends AudioCues {
  _SpyAudioCues({this.throwOnCue = false});

  final bool throwOnCue;
  final List<String> spoken = [];
  int offRouteCues = 0;

  /// The route's own off-route sentences, as the queue would speak them.
  final List<String> routeCues = [];

  @override
  Future<void> announceRouteCue(
    String? Function() compose, {
    Duration keepFor = const Duration(seconds: 20),
  }) async {
    final text = compose();
    if (text == null) return;
    if (text.startsWith('Off route.')) {
      offRouteCues++;
      routeCues.add(text);
      return;
    }
    spoken.add(text);
    if (throwOnCue) throw StateError('TTS engine is gone');
  }

  @override
  Future<void> announceGuidedCue(String text) async {
    spoken.add(text);
    if (throwOnCue) throw StateError('TTS engine is gone');
  }

  @override
  Future<void> announceStart() async {}

  @override
  Future<void> announceFinish({
    required double distanceMetres,
    required Duration elapsed,
    required DistanceUnit unit,
  }) async {}
}

class _CapturingRunStore extends LocalRunStore {
  final List<cm.Run> captured = [];

  @override
  Future<cm.Run> save(run) async {
    captured.add(run);
    return run;
  }

  @override
  Future<void> saveInProgress(run) async {}

  @override
  Future<void> clearInProgress() async {}
}

/// The real recorder, with a receiver stream that never delivers (so the run
/// records on the fake platform stream), noting every receiver interval the
/// screen asks for (#1446 long-course mode).
class _FixRateSpyRecorder extends RunRecorder {
  _FixRateSpyRecorder({bool receiver = true, this.beforeStop})
      : super(
          gnssPositions:
              receiver ? (_) => const Stream<Position>.empty() : null,
        );

  final List<Duration> intervals = [];
  final List<bool> foreground = [];

  @override
  void setAppForeground(bool foreground) {
    this.foreground.add(foreground);
    super.setAppForeground(foreground);
  }

  /// Runs at the top of [stop], while the run is still recording.
  final Future<void> Function()? beforeStop;

  /// Makes [hasReceiverStream] throw, as a failure inside the screen's
  /// long-course wiring.
  bool throwOnReceiverCheck = false;

  @override
  bool get hasReceiverStream {
    if (throwOnReceiverCheck) throw StateError('receiver check failed');
    return super.hasReceiverStream;
  }

  @override
  void setReceiverFixInterval(Duration interval) {
    intervals.add(interval);
    super.setReceiverFixInterval(interval);
  }

  @override
  Future<cm.Run> stop() async {
    await beforeStop?.call();
    return super.stop();
  }
}

const _lat = 47.37;
const _lng = 8.54;
const _metrePerDegLng = 111320 * 0.6773;

Position _pos(double metresEast, int secondsFromStart) => Position(
      longitude: _lng + metresEast / _metrePerDegLng,
      latitude: _lat,
      timestamp: DateTime(2026, 4, 10, 10, 0, secondsFromStart),
      accuracy: 5,
      altitude: 400,
      altitudeAccuracy: 2,
      heading: 90,
      headingAccuracy: 5,
      speed: 4,
      speedAccuracy: 1,
    );

/// [metresEast] along the course, [metresNorth] off it.
Position _posAt(double metresEast, double metresNorth, int secondsFromStart) {
  final p = _pos(metresEast, secondsFromStart);
  return Position(
    longitude: p.longitude,
    latitude: _lat + metresNorth / 111320,
    timestamp: p.timestamp,
    accuracy: 5,
    altitude: 400,
    altitudeAccuracy: 2,
    heading: 90,
    headingAccuracy: 5,
    speed: 4,
    speedAccuracy: 1,
  );
}

/// 200 m due east: the start line at 0 m, the finish line at 200 m.
final _course = GlobalSegmentGeometry(
  points: [
    cm.Waypoint(lat: _lat, lng: _lng),
    cm.Waypoint(lat: _lat, lng: _lng + 200 / _metrePerDegLng),
  ],
  distanceM: 200,
  startGate: const Gate(lat: _lat, lng: _lng, bearingDeg: 90, halfWidthM: 15),
  endGate: const Gate(
      lat: _lat,
      lng: _lng + 200 / _metrePerDegLng,
      bearingDeg: 90,
      halfWidthM: 15),
);

/// The same course with checkpoints 100 m and 160 m along it.
final _courseWithCheckpoints = GlobalSegmentGeometry(
  points: _course.points,
  distanceM: 200,
  checkpoints: [
    cm.Waypoint(lat: _lat, lng: _lng + 100 / _metrePerDegLng),
    cm.Waypoint(lat: _lat, lng: _lng + 160 / _metrePerDegLng),
  ],
  startGate: _course.startGate,
  endGate: _course.endGate,
);

/// 2 km due east with a checkpoint halfway: long enough for sparse fixes
/// between the start, the checkpoint and the finish. Full rate within about
/// 320 m of a gate and 335 m of the checkpoint, sparse beyond about 370 m and
/// 385 m (`long_course_rate.dart`).
final _longCourse = GlobalSegmentGeometry(
  points: [
    cm.Waypoint(lat: _lat, lng: _lng),
    cm.Waypoint(lat: _lat, lng: _lng + 1000 / _metrePerDegLng),
    cm.Waypoint(lat: _lat, lng: _lng + 2000 / _metrePerDegLng),
  ],
  distanceM: 2000,
  checkpoints: [cm.Waypoint(lat: _lat, lng: _lng + 1000 / _metrePerDegLng)],
  startGate: const Gate(lat: _lat, lng: _lng, bearingDeg: 90, halfWidthM: 15),
  endGate: const Gate(
      lat: _lat,
      lng: _lng + 2000 / _metrePerDegLng,
      bearingDeg: 90,
      halfWidthM: 15),
);

const _routeId = 'park-course-route';

final _route = cm.Route(
  id: _routeId,
  userId: 'u1',
  name: 'Lake loop',
  distanceMetres: 200,
  isPublic: true,
  waypoints: _course.points,
);

/// The course's route with a 300 m walk-in from the car park and a 300 m
/// walk on past the finish.
final _longRoute = cm.Route(
  id: _routeId,
  userId: 'u1',
  name: 'Long lake loop',
  distanceMetres: 2000,
  isPublic: true,
  waypoints: _longCourse.points,
);

final _routeWithWalkIn = cm.Route(
  id: _routeId,
  userId: 'u1',
  name: 'Lake loop',
  distanceMetres: 800,
  isPublic: true,
  waypoints: [
    cm.Waypoint(lat: _lat, lng: _lng - 300 / _metrePerDegLng),
    ..._course.points,
    cm.Waypoint(lat: _lat, lng: _lng + 500 / _metrePerDegLng),
  ],
);

void main() {
  late _FakeGeolocatorPlatform geolocator;
  late Directory runsDir;
  late List<String> haptics;
  var hapticsThrow = false;
  bool supabaseReady = false;

  final mockedMethodChannels = <String>[];
  final mockedEventChannels = <String>[];

  void mockMethodChannel(
      String name, Future<Object?> Function(MethodCall) handler) {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(MethodChannel(name), handler);
    mockedMethodChannels.add(name);
  }

  void mockEventChannelAsSilent(String name) {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      MethodChannel(name, const StandardMethodCodec()),
      (call) async => null,
    );
    mockedEventChannels.add(name);
  }

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    dotenv.loadFromString(
      envString: 'TILE_URL_TEMPLATE=offline-no-network://tiles/{z}/{x}/{y}.png',
      isOptional: true,
    );
    if (!supabaseReady) {
      await initializeTestSupabase();
      supabaseReady = true;
    }
  });

  setUp(() async {
    geolocator = _FakeGeolocatorPlatform();
    GeolocatorPlatform.instance = geolocator;
    WakelockPlusPlatformInterface.instance = _NoOpWakelock();
    haptics = [];
    hapticsThrow = false;

    mockMethodChannel('flutter.baseflow.com/permissions/methods', (call) async {
      if (call.arguments is List) {
        return {for (final p in (call.arguments as List)) p: 1};
      }
      return 1;
    });
    mockMethodChannel('flutter_tts', (call) async => 1);
    mockMethodChannel('run_app/run_notification', (call) async => null);
    mockMethodChannel(RunHapticsBridge.channelName, (call) async {
      haptics.add(call.arguments as String);
      if (hapticsThrow) {
        throw PlatformException(code: 'no_vibrator', message: 'gone');
      }
      return null;
    });
    mockEventChannelAsSilent('step_count');
    mockEventChannelAsSilent('step_detection');

    runsDir = Directory.systemTemp.createTempSync('run_screen_live_course_');
  });

  tearDown(() async {
    for (final name in mockedMethodChannels) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(MethodChannel(name), null);
    }
    for (final name in mockedEventChannels) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
        MethodChannel(name, const StandardMethodCodec()),
        null,
      );
    }
    mockedMethodChannels.clear();
    mockedEventChannels.clear();
    await geolocator.dispose();
    if (runsDir.existsSync()) runsDir.deleteSync(recursive: true);
  });

  Future<({_SpyAudioCues cues, _CapturingRunStore runStore})> pumpRunScreen(
    WidgetTester tester, {
    bool throwOnCue = false,
    GlobalSegmentGeometry? course,
    List<({double lat, double lng})>? walkIn,
    bool followRoute = true,
    Future<List<LiveCourseCandidate>> Function(double lat, double lng)? nearby,
    Future<FollowedCourse?> Function(String routeId)? lookup,
    cm.Route? route,
    bool miles = false,
    Map<String, bool> voiceCues = const {},
    bool sparseFixes = false,
    RunRecorder Function()? recorderFactory,
    cm.Run? resumable,
    ApiClient? api,
    SocialService? going,
    String? courseId,
    String? courseName,
  }) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = Preferences();
    await prefs.init();
    await markPreRunDialogsSeen(prefs);
    if (miles) await prefs.setUseMiles(true);
    if (sparseFixes) await prefs.setLongCourseSparseFixes(true);
    for (final e in voiceCues.entries) {
      await prefs.setVoiceCueEnabled(e.key, e.value);
    }

    final runStore = _CapturingRunStore();
    await runStore.init(overrideDirectory: runsDir);
    final social = going ?? SocialService();
    final cues = _SpyAudioCues(throwOnCue: throwOnCue);
    final looked = <String>[];
    final routeStore = LocalRouteStore();
    if (resumable != null) routeStore.debugSeed([route ?? _route]);

    await tester.pumpWidget(MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: RunScreen(
        apiClient: api,
        runStore: runStore,
        routeStore: routeStore,
        preferences: prefs,
        audioCues: cues,
        social: social,
        raceController: RaceController(social),
        training: TrainingService(),
        heartRate: BleHeartRate(),
        treadmill: BleTreadmill(),
        initialRoute: followRoute ? (route ?? _route) : null,
        liveCourseLookup: lookup ??
            (id) async {
              looked.add(id);
              return id == _routeId && course != null
                  ? FollowedCourse(
                      geometry: course,
                      walkIn: walkIn,
                      courseId: courseId,
                      name: courseName)
                  : null;
            },
        liveCourseNearbyLookup: nearby ?? (lat, lng) async => const [],
        recorderFactory: recorderFactory,
        initialResumablePartial: resumable,
      ),
    ));
    await tester.pump();
    return (cues: cues, runStore: runStore);
  }

  /// A recording the process was killed in after leaving the start box:
  /// -20 m to 100 m east at 4 m/s, its fixes timed as [runEast] times them.
  cm.Run killedMidCourse({String? routeId}) {
    final track = [
      for (var m = -20.0, s = 0; m <= 100; m += 4, s++)
        cm.Waypoint(
          lat: _lat,
          lng: _lng + m / _metrePerDegLng,
          timestamp: DateTime(2026, 4, 10, 10, 0, s),
        ),
    ];
    return cm.Run(
      id: 'resume-course-1',
      startedAt: DateTime(2026, 4, 10, 10),
      duration: Duration(seconds: track.length - 1),
      distanceMetres: 120,
      track: track,
      routeId: routeId,
      source: cm.RunSource.app,
      metadata: {
        'activity_type': 'run',
        'in_progress_saved_at':
            DateTime(2026, 4, 10, 10, 1).toIso8601String(),
      },
    );
  }

  Future<void> resume(WidgetTester tester) async {
    await tester.pump();
    await tester.tap(find.text('Resume'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    tester.takeException();
    expect(find.text('Resume your run?'), findsNothing);
  }

  Future<void> startRecording(WidgetTester tester) async {
    await tester.tap(find.byKey(const ValueKey('run-idle-start')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    for (var i = 0; i < 3; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    tester.takeException();
  }

  /// One fix every second, 4 m apart, from [fromM] to [toM] east.
  var clock = 0;
  Future<void> runEast(WidgetTester tester, double fromM, double toM) async {
    for (var m = fromM; m <= toM; m += 4) {
      geolocator.emit(_pos(m, clock++));
      await tester.pump(const Duration(milliseconds: 50));
    }
    tester.takeException();
  }

  /// One fix every second, 4 m apart, through each (east, north) point.
  Future<void> runThrough(
      WidgetTester tester, List<(double, double)> points) async {
    for (var k = 0; k + 1 < points.length; k++) {
      final (e0, n0) = points[k];
      final (e1, n1) = points[k + 1];
      final d = Offset(e1 - e0, n1 - n0).distance;
      final steps = (d / 4).ceil().clamp(1, 1000);
      for (var j = k == 0 ? 0 : 1; j <= steps; j++) {
        final f = j / steps;
        geolocator.emit(_posAt(e0 + (e1 - e0) * f, n0 + (n1 - n0) * f, clock++));
        await tester.pump(const Duration(milliseconds: 50));
      }
    }
    tester.takeException();
  }

  Future<void> unmount(WidgetTester tester) async {
    tester.takeException();
    await tester.pumpWidget(const SizedBox());
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    tester.takeException();
  }

  setUp(() => clock = 0);

  testWidgets(
      'leaving the start box says "Timing started" and the finish says the '
      'course time, each with a buzz and a voice cue', (tester) async {
    final s = await pumpRunScreen(tester, course: _course);
    await startRecording(tester);

    await runEast(tester, -20, 60);
    expect(find.text('Timing started'), findsOneWidget);
    expect(s.cues.spoken, contains('Timing started'));
    expect(haptics, contains('step_work'));
    expect(find.textContaining('Finished!'), findsNothing);

    await runEast(tester, 64, 240);
    final finished = s.cues.spoken.where((t) => t.startsWith('Finished! '));
    expect(finished, hasLength(1), reason: 'the finish is said once');
    expect(find.text(finished.single), findsOneWidget,
        reason: 'the same words, big, on the screen');
    expect(finished.single, matches(RegExp(r'^Finished! 0:\d\d$')));
    expect(haptics, contains('workout_complete'));

    await holdFinish(tester);
    expect(s.runStore.captured, hasLength(1));
    expect(find.byKey(const ValueKey('course-stopped-short')), findsNothing,
        reason: 'a finished course is not stopped short');
    expect(s.runStore.captured.single.metadata?['course_timing'], 'finished');
    await unmount(tester);
  });

  testWidgets(
      'a run on a followed course that never left the start box is saved '
      'as timing not started', (tester) async {
    final s = await pumpRunScreen(tester, course: _course);
    await startRecording(tester);
    await runEast(tester, 300, 380);
    expect(find.text('Timing started'), findsNothing);

    await holdFinish(tester);
    expect(s.runStore.captured.single.metadata?['course_timing'],
        'not_started');
    await unmount(tester);
  });

  testWidgets(
      'stopping after the start and before the finish says it will not '
      'count, and the run is still saved', (tester) async {
    final s = await pumpRunScreen(tester, course: _course);
    await startRecording(tester);
    await runEast(tester, -20, 100);
    expect(find.text('Timing started'), findsOneWidget);

    await holdFinish(tester);
    expect(s.runStore.captured, hasLength(1),
        reason: 'stopping is never held up by the course');
    expect(
        find.text("This won't count as a course time. Your run is still saved."),
        findsOneWidget);
    expect(s.runStore.captured.single.metadata?['course_timing'], 'started');
    await unmount(tester);
  });

  testWidgets(
      'a run resumed after a crash on a followed course is still timed, '
      'without saying "Timing started" again', (tester) async {
    final partial = killedMidCourse(routeId: _routeId);
    final s =
        await pumpRunScreen(tester, course: _course, resumable: partial);
    await resume(tester);

    clock = partial.track.length;
    await runEast(tester, 104, 240);
    expect(s.cues.spoken, isNot(contains('Timing started')),
        reason: 'the killed process said it; the course was fed silently');
    final finished = s.cues.spoken.where((t) => t.startsWith('Finished! '));
    expect(finished, hasLength(1),
        reason: 'the course started before the crash still finishes live');
    expect(finished.single, matches(RegExp(r'^Finished! 0:\d\d$')));

    await holdFinish(tester);
    expect(s.runStore.captured.single.id, 'resume-course-1');
    await unmount(tester);
  });

  testWidgets(
      'a run resumed after a crash near a course it did not choose stays '
      'silent through the finish', (tester) async {
    final partial = killedMidCourse();
    final s = await pumpRunScreen(
      tester,
      followRoute: false,
      resumable: partial,
      nearby: (lat, lng) async =>
          [LiveCourseCandidate(name: 'Lake loop', segment: _course)],
    );
    await resume(tester);

    clock = partial.track.length;
    await runEast(tester, 104, 240);
    expect(s.cues.spoken, isEmpty);
    expect(find.byKey(const ValueKey('course-timing-cue')), findsNothing);
    expect(find.byKey(const ValueKey('run-top-chip')), findsNothing);

    await holdFinish(tester);
    await unmount(tester);
  });

  testWidgets(
      'a plain run that covered a nearby course says so on the summary, '
      'with its time', (tester) async {
    final s = await pumpRunScreen(
      tester,
      followRoute: false,
      nearby: (lat, lng) async =>
          [LiveCourseCandidate(name: 'Lake loop', segment: _course)],
    );
    await startRecording(tester);
    await runEast(tester, -20, 240);
    expect(s.cues.spoken, isEmpty);

    await holdFinish(tester);
    expect(s.runStore.captured, hasLength(1));
    expect(find.byKey(const Key('finished-course-claims')), findsOneWidget);
    // Start line at 0 m, finish at 200 m, 4 m/s: fifty seconds on the board.
    expect(find.text('You also ran Lake loop in 0:50'), findsOneWidget);
    expect(find.textContaining('Finished! '), findsNothing);
    await unmount(tester);
  });

  for (final (name, courseId, groupRun) in [
    ('of the group run the runner is going to', 'c10', true),
    ('no group run names', 'c-other', null),
  ]) {
    testWidgets(
        'a course $name is not said to be off the board before the server '
        'answers', (tester) async {
      await pumpRunScreen(
        tester,
        followRoute: false,
        api: _SignedInApi(),
        going: _GoingSocial(() => [
              _goingTo('Tuesday tempo', DateTime(2026, 4, 10, 10, 10),
                  courseId: 'c10'),
            ]),
        nearby: (lat, lng) async => [
          LiveCourseCandidate(
              name: 'Lake loop', segment: _course, courseId: courseId),
        ],
      );
      await tester.pump();
      await startRecording(tester);
      await runEast(tester, -20, 240);
      await holdFinish(tester);

      final claims = tester
          .widget<FinishedCourseClaims>(find.byType(FinishedCourseClaims));
      expect(claims.covered.single.groupRun, groupRun);
      expect(find.text('Not on the board'), findsNothing);
      expect(find.textContaining('checked for the board'), findsOneWidget);
      expect(find.text('Add to board'),
          groupRun == true ? findsNothing : findsOneWidget);
      await unmount(tester);
    });
  }

  testWidgets(
      'a group run read that fails leaves the run recorded and its time '
      'being checked', (tester) async {
    final s = await pumpRunScreen(
      tester,
      followRoute: false,
      api: _SignedInApi(),
      going: _GoingSocial(() => throw const SocketException('offline')),
      nearby: (lat, lng) async => [
        LiveCourseCandidate(name: 'Lake loop', segment: _course, courseId: 'c10'),
      ],
    );
    await tester.pump();
    await startRecording(tester);
    await runEast(tester, -20, 240);
    await holdFinish(tester);
    expect(s.runStore.captured, hasLength(1));
    expect(find.text('Not on the board'), findsNothing);
    expect(find.textContaining('checked for the board'), findsOneWidget);
    await unmount(tester);
  });

  testWidgets(
      'a plain run that stopped short of a nearby course says nothing about '
      'it on the summary', (tester) async {
    final s = await pumpRunScreen(
      tester,
      followRoute: false,
      nearby: (lat, lng) async =>
          [LiveCourseCandidate(name: 'Lake loop', segment: _course)],
    );
    await startRecording(tester);
    await runEast(tester, -20, 100);

    await holdFinish(tester);
    expect(s.runStore.captured, hasLength(1));
    expect(find.byKey(const Key('finished-course-claims')), findsNothing);
    expect(find.textContaining('You also ran'), findsNothing);
    expect(find.byKey(const ValueKey('course-stopped-short')), findsNothing);
    await unmount(tester);
  });

  testWidgets(
      'a plain run stopped just short of a nearby course\'s finish line gets '
      'its time on the summary, settled at Stop', (tester) async {
    final s = await pumpRunScreen(
      tester,
      followRoute: false,
      nearby: (lat, lng) async =>
          [LiveCourseCandidate(name: 'Lake loop', segment: _course)],
    );
    await startRecording(tester);
    // The last fix is 2 m short of the line: no live fix finishes it, since
    // the runner may yet cross; only the stop can.
    await runEast(tester, -18, 198);
    expect(s.cues.spoken, isEmpty);

    await holdFinish(tester);
    expect(s.runStore.captured, hasLength(1));
    expect(find.byKey(const Key('finished-course-claims')), findsOneWidget);
    // The start line is crossed halfway between the fixes at 4 s and 5 s and
    // the last fix is at 54 s: 49.5 s, which a float's breadth either side of
    // the half rounds to 0:49 or 0:50.
    expect(
        find.textContaining(
            RegExp(r'^You also ran Lake loop in 0:(49|50)$')),
        findsOneWidget);
    await unmount(tester);
  });

  testWidgets(
      'a run that followed a course\'s route, its course unread, is not '
      'offered a time the server already counts', (tester) async {
    final s = await pumpRunScreen(
      tester,
      nearby: (lat, lng) async => [
        LiveCourseCandidate(
            name: 'Lake loop', segment: _course, routeId: _routeId),
        LiveCourseCandidate(
            name: 'Pond loop', segment: _course, routeId: 'another-route'),
      ],
    );
    await startRecording(tester);
    await runEast(tester, -20, 240);

    await holdFinish(tester);
    expect(s.runStore.captured, hasLength(1));
    expect(find.textContaining('You also ran Lake loop'), findsNothing);
    expect(find.text('You also ran Pond loop in 0:50'), findsOneWidget);
    await unmount(tester);
  });

  testWidgets(
      'a chosen course keeps its own summary and gets no "You also ran" line',
      (tester) async {
    final s = await pumpRunScreen(tester, course: _course);
    await startRecording(tester);
    await runEast(tester, -20, 240);

    await holdFinish(tester);
    expect(s.runStore.captured, hasLength(1));
    expect(find.byKey(const Key('finished-course-claims')), findsNothing);
    expect(find.textContaining('You also ran'), findsNothing);
    await unmount(tester);
  });

  testWidgets('a voice engine and a vibrator that both throw cost nothing',
      (tester) async {
    hapticsThrow = true;
    final s = await pumpRunScreen(tester, throwOnCue: true, course: _course);
    await startRecording(tester);
    await runEast(tester, -20, 240);

    expect(s.cues.spoken, contains('Timing started'));
    expect(haptics, containsAll(['step_work', 'workout_complete']));
    expect(find.textContaining('Finished! '), findsOneWidget,
        reason: 'the card still shows when the other cues throw');

    await holdFinish(tester);
    expect(s.runStore.captured, hasLength(1));
    final saved = s.runStore.captured.single;
    expect(saved.track.length, greaterThan(40),
        reason: 'every fix after the throwing cues was still recorded');
    expect(saved.distanceMetres, greaterThan(200));
    await unmount(tester);
  });

  testWidgets('a route that is no park course says nothing', (tester) async {
    final s = await pumpRunScreen(tester, course: null);
    await startRecording(tester);
    await runEast(tester, -20, 240);
    expect(find.byKey(const ValueKey('course-timing-cue')), findsNothing);
    expect(s.cues.spoken, ['Route complete'],
        reason: 'the route says its own end and nothing about a course');

    await holdFinish(tester);
    expect(find.byKey(const ValueKey('course-stopped-short')), findsNothing);
    expect(s.runStore.captured.single.metadata?.containsKey('course_timing'),
        isNot(true));
    await unmount(tester);
  });

  testWidgets(
      'the idle page is handed the soonest group run on an open course the '
      'runner is going to, inside its window (#1627)', (tester) async {
    final now = DateTime.now();
    var going = <EventView>[
      _goingTo('No course', now.add(const Duration(minutes: 5))),
      _goingTo('Closed', now.add(const Duration(minutes: 10)),
          courseId: 'c-closed', status: 'closed'),
      _goingTo('Tuesday tempo', now.add(const Duration(minutes: 30)),
          courseId: 'c10'),
      _goingTo('Later', now.add(const Duration(minutes: 90)), courseId: 'c5'),
    ];
    final api = _GroupRunApi();
    final social = _GoingSocial(() => going);
    await pumpRunScreen(tester, followRoute: false, api: api, going: social);
    await tester.pump();
    Future<GroupRunCourse?> read() async =>
        await tester.runAsync<GroupRunCourse?>(tester
            .widget<PreRunStatusSliver>(find.byType(PreRunStatusSliver))
            .groupRunCourse!);

    final offered = await read();
    expect(offered?.eventTitle, 'Tuesday tempo');
    expect(offered?.listing.course.id, 'c10');
    expect(offered?.startsAt, going[2].nextInstanceStart);
    expect(api.courseReads.toSet(), {'c10'});
    expect(social.asked.last,
        (window: eventCourseRunIdleLead, startedWithin: eventCourseRunAfter));

    api.gone = true;
    expect(await read(), isNull, reason: 'a course that cannot be read');
    going = [];
    expect(await read(), isNull);
    await unmount(tester);
  });

  const boxes = ValueKey('park-course-boxes');

  testWidgets(
      "a followed park course's start and finish boxes are on the map before "
      'Start and while recording', (tester) async {
    await pumpRunScreen(tester, course: _course);
    await tester.pump();
    // The pre-run map itself waits for a fix this test never gives it.
    final preRun =
        tester.widget<PreRunStatusSliver>(find.byType(PreRunStatusSliver));
    expect(preRun.courseBoxes?.start, _course.startGate,
        reason: 'the runner finds the green box before pressing Start');
    expect(preRun.courseBoxes?.finish, _course.endGate);

    await startRecording(tester);
    await runEast(tester, -20, 20);
    expect(find.byKey(boxes), findsOneWidget);

    await holdFinish(tester);
    await unmount(tester);
  });

  testWidgets(
      'a course read as the route was chosen is still timed when the start '
      'has no signal', (tester) async {
    var reads = 0;
    await pumpRunScreen(
      tester,
      lookup: (id) async {
        if (reads++ > 0) throw const SocketException('offline');
        return FollowedCourse(geometry: _course);
      },
    );
    await tester.pump();
    await startRecording(tester);
    await runEast(tester, -20, 60);
    expect(find.text('Timing started'), findsOneWidget);
    expect(reads, 1, reason: 'Start reuses the course read with the route');

    await holdFinish(tester);
    await unmount(tester);
  });

  String chipText(WidgetTester tester) => tester
      .widget<Text>(find.byKey(const ValueKey('run-top-chip-label')))
      .data!;

  const hint = 'Timing starts when you leave the start box.';
  const chipHint = ValueKey('run-top-chip-hint');

  testWidgets(
      'the top chip counts down to the start, says the start box, then counts '
      'the course down rather than the walk-in', (tester) async {
    await pumpRunScreen(tester, course: _course, route: _routeWithWalkIn);
    await tester.pump();
    await startRecording(tester);

    await runEast(tester, -100, -60);
    expect(chipText(tester), '60 m to the start');

    await runEast(tester, -56, -4);
    expect(chipText(tester), 'In the start box');

    await runEast(tester, 0, 100);
    expect(find.text('Timing started'), findsOneWidget);
    final left = RegExp(r'^(\d+) m to go$').firstMatch(chipText(tester));
    expect(left, isNotNull, reason: chipText(tester));
    expect(int.parse(left!.group(1)!), inInclusiveRange(96, 108),
        reason: 'the 200 m course less about 100 m run, not the route end');

    await runEast(tester, 104, 240);
    expect(find.textContaining('Finished!'), findsOneWidget);
    expect(find.byKey(const ValueKey('run-top-chip')), findsNothing,
        reason: 'not the walk on past the finish counted as to go');

    await holdFinish(tester);
    await unmount(tester);
  });

  testWidgets(
      "a followed course's stored walk is on the map before Start and while "
      'recording, and the run is timed and warned as it is without one',
      (tester) async {
    const walk = [
      (lat: _lat + 0.002, lng: _lng - 0.001),
      (lat: _lat, lng: _lng),
    ];
    final walkLayer = find.byKey(const ValueKey('park-course-walk-in'));
    final s = await pumpRunScreen(tester,
        course: _course, route: _routeWithWalkIn, walkIn: walk);
    await tester.pump();
    expect(
        tester
            .widget<PreRunStatusSliver>(find.byType(PreRunStatusSliver))
            .courseWalkIn,
        walk);

    await startRecording(tester);
    await runEast(tester, -100, -60);
    expect(walkLayer, findsOneWidget);
    expect(chipText(tester), '60 m to the start');
    expect(find.byKey(const ValueKey('next-turn-pill-off-route')), findsNothing);
    expect(find.byKey(const ValueKey('course-off-course')), findsNothing);
    expect(s.cues.offRouteCues, 0);

    await runEast(tester, -56, 100);
    expect(find.text('Timing started'), findsOneWidget);
    expect(walkLayer, findsOneWidget);
    final left = RegExp(r'^(\d+) m to go$').firstMatch(chipText(tester));
    expect(left, isNotNull, reason: chipText(tester));
    expect(int.parse(left!.group(1)!), inInclusiveRange(96, 108),
        reason: 'the 200 m course less about 100 m run: the walk adds none');

    await runEast(tester, 104, 240);
    expect(find.textContaining('Finished!'), findsOneWidget);
    expect(find.byKey(const ValueKey('course-off-course')), findsNothing);

    await holdFinish(tester);
    await unmount(tester);
  });

  testWidgets(
      'pressing Start where the stored walk begins and walking in along it, '
      'off the route and off the course line, the distance left is counted '
      'along it and the run is warned and timed as it is without one', (tester) async {
    // 237 m of trail from the north-west, joining the course line 20 m
    // short of the start line: up to 220 m from the route and the course.
    const legs = [(-90.0, 220.0), (-20.0, 0.0), (100.0, 0.0)];
    final walk = [
      for (final (e, n) in legs.take(2))
        (lat: _lat + n / 111320, lng: _lng + e / _metrePerDegLng),
      (lat: _lat, lng: _lng),
    ];

    Future<
        ({
          List<String> steps,
          List<String> spoken,
          int offRouteCues,
          List<String> haptics,
        })> walkInAndRun(List<({double lat, double lng})>? walkIn) async {
      clock = 0;
      haptics.clear();
      final s = await pumpRunScreen(tester,
          course: _course, route: _routeWithWalkIn, walkIn: walkIn);
      await tester.pump();
      await startRecording(tester);
      expect(find.byKey(const ValueKey('park-course-walk-in')),
          walkIn == null ? findsNothing : findsOneWidget);
      final steps = <String>[];
      for (var k = 0; k + 1 < legs.length; k++) {
        final (e0, n0) = legs[k];
        final (e1, n1) = legs[k + 1];
        final count = (Offset(e1 - e0, n1 - n0).distance / 4).ceil();
        for (var j = k == 0 ? 0 : 1; j <= count; j++) {
          final f = j / count;
          geolocator
              .emit(_posAt(e0 + (e1 - e0) * f, n0 + (n1 - n0) * f, clock++));
          await tester.pump(const Duration(milliseconds: 50));
          final chip = find.byKey(const ValueKey('run-top-chip-label'));
          steps.add([
            chip.evaluate().isEmpty ? 'no chip' : chipText(tester),
            if (find
                .byKey(const ValueKey('next-turn-pill-off-route'))
                .evaluate()
                .isNotEmpty)
              'off route',
            if (find
                .byKey(const ValueKey('course-off-course'))
                .evaluate()
                .isNotEmpty)
              'off course',
            if (find.text('Timing started').evaluate().isNotEmpty)
              'timing started',
          ].join(' | '));
        }
      }
      tester.takeException();
      final seen = (
        steps: steps,
        spoken: [...s.cues.spoken],
        offRouteCues: s.cues.offRouteCues,
        haptics: [...haptics],
      );
      await holdFinish(tester);
      await unmount(tester);
      return seen;
    }

    final withWalk = await walkInAndRun(walk);
    final without = await walkInAndRun(null);

    String unmeasured(String step) =>
        step.replaceFirst(RegExp(r'^\d+ m to the start'), 'to the start');
    expect(withWalk.steps.map(unmeasured), without.steps.map(unmeasured),
        reason: 'only the metres to the start read the walk');
    expect(withWalk.spoken, without.spoken);
    expect(withWalk.offRouteCues, without.offRouteCues);
    expect(withWalk.haptics, without.haptics);

    expect(without.steps.first, '237 m to the start');
    expect(withWalk.steps.first, '251 m to the start',
        reason: 'the walk bends, so it is longer than the straight line');
    final toStart = [
      for (final s in withWalk.steps)
        if (RegExp(r'^(\d+) m to the start').firstMatch(s) case final m?)
          int.parse(m.group(1)!),
    ];
    for (var i = 1; i < toStart.length; i++) {
      expect(toStart[i], lessThan(toStart[i - 1]), reason: '$toStart');
    }
    expect(withWalk.steps, contains('In the start box'));
    expect(withWalk.steps.last, '100 m to go | timing started');
    expect(withWalk.steps.where((s) => s.contains('off ')), isEmpty,
        reason: 'heading to the start, neither warning shows on the way in');
    expect(withWalk.offRouteCues, 0);
    expect(withWalk.spoken, [hint, 'Timing started']);
  });

  group('a walk that comes back beside itself', () {
    // Up one leg and back down the other, 24 m apart, to the start line.
    final walk = [
      for (final (e, n) in const [
        (-24.0, 20.0),
        (-24.0, 120.0),
        (0.0, 120.0),
        (0.0, 0.0),
      ])
        (lat: _lat + n / 111320, lng: _lng + e / _metrePerDegLng),
    ];

    int toStart(String text) =>
        int.parse(RegExp(r'^(\d+) m to the start$').firstMatch(text)!.group(1)!);

    testWidgets('pressing Start keeps the place the page before it had',
        (tester) async {
      await pumpRunScreen(tester,
          course: _course, route: _routeWithWalkIn, walkIn: walk);
      await tester.pump();
      final chip = find.descendant(
          of: find.byKey(const ValueKey('pre-run-course-chip')),
          matching: find.textContaining('to the start'));
      int shown() => toStart(tester.widget<Text>(chip).data!);

      await runThrough(
          tester, const [(-24, 20), (-24, 120), (0, 120), (0, 40)]);
      expect(shown(), closeTo(40, 2));
      await runThrough(tester, const [(0, 40), (-12, 40)]);
      expect(shown(), closeTo(52, 2), reason: '12 m off and 40 m to go');

      await startRecording(tester);
      geolocator.emit(_posAt(-12, 40, clock++));
      await tester.pump(const Duration(milliseconds: 50));
      expect(toStart(chipText(tester)), closeTo(52, 2),
          reason: 'midway between the legs, only the way in tells them apart');

      await holdFinish(tester);
      await unmount(tester);
    });

    // Both end midway between the legs, where the last fix alone is on neither.
    for (final (leg, way, left) in const [
      ('way back', [(-24.0, 20.0), (-24.0, 120.0), (0.0, 120.0), (-12.0, 40.0)], 52),
      ('way out', [(-24.0, 20.0), (-24.0, 60.0), (-12.0, 62.0)], 214),
    ]) {
      testWidgets('a run killed on the $leg resumes on it', (tester) async {
        final points = <cm.Waypoint>[];
        for (var k = 0; k + 1 < way.length; k++) {
          final (e0, n0) = way[k];
          final (e1, n1) = way[k + 1];
          final steps = (Offset(e1 - e0, n1 - n0).distance / 4).ceil();
          for (var j = k == 0 ? 0 : 1; j <= steps; j++) {
            final f = j / steps;
            points.add(cm.Waypoint(
              lat: _lat + (n0 + (n1 - n0) * f) / 111320,
              lng: _lng + (e0 + (e1 - e0) * f) / _metrePerDegLng,
              timestamp: DateTime(2026, 4, 10, 10, 0, points.length),
            ));
          }
        }
        final killed = killedMidCourse(routeId: _routeId);
        await pumpRunScreen(tester,
            course: _course,
            route: _routeWithWalkIn,
            walkIn: walk,
            resumable: cm.Run(
              id: killed.id,
              startedAt: killed.startedAt,
              duration: Duration(seconds: points.length - 1),
              distanceMetres: 4.0 * (points.length - 1),
              track: points,
              routeId: killed.routeId,
              source: killed.source,
              metadata: killed.metadata,
            ));
        await resume(tester);
        clock = points.length + 60;
        final (e, n) = way.last;
        geolocator.emit(_posAt(e, n, clock++));
        await tester.pump(const Duration(milliseconds: 50));
        expect(toStart(chipText(tester)), closeTo(left, 2));

        await holdFinish(tester);
        await unmount(tester);
      });
    }
  });

  testWidgets('a followed course with no stored walk draws none',
      (tester) async {
    await pumpRunScreen(tester, course: _course, route: _routeWithWalkIn);
    await tester.pump();
    expect(
        tester
            .widget<PreRunStatusSliver>(find.byType(PreRunStatusSliver))
            .courseWalkIn,
        isNull);

    await startRecording(tester);
    await runEast(tester, -100, -60);
    expect(find.byKey(const ValueKey('park-course-walk-in')), findsNothing);

    await holdFinish(tester);
    await unmount(tester);
  });

  testWidgets(
      'starting on a followed course says once that timing starts on leaving '
      'the start box, and the chip keeps saying it until timing starts',
      (tester) async {
    final s = await pumpRunScreen(tester,
        course: _course, route: _routeWithWalkIn);
    await tester.pump();
    await startRecording(tester);
    expect(s.cues.spoken.where((t) => t == hint), hasLength(1));
    expect(find.byKey(const ValueKey('course-timing-cue')), findsNothing,
        reason: 'the big card is for Timing started and Finished only');

    await runEast(tester, -100, -60);
    expect(chipText(tester), '60 m to the start');
    expect(tester.widget<Text>(find.byKey(chipHint)).data, hint);
    expect(find.byKey(const ValueKey('course-timing-cue')), findsNothing);

    await tester.pump(const Duration(seconds: 10));
    await runEast(tester, -56, -4);
    expect(chipText(tester), 'In the start box');
    expect(tester.widget<Text>(find.byKey(chipHint)).data, hint,
        reason: 'still there when the runner reaches the box');

    await runEast(tester, 0, 60);
    expect(find.text('Timing started'), findsOneWidget);
    expect(find.byKey(chipHint), findsNothing);
    expect(find.text(hint), findsNothing);
    expect(s.cues.spoken.where((t) => t == hint), hasLength(1));

    await holdFinish(tester);
    await unmount(tester);
  });

  testWidgets(
      'heading to the start of a followed course far from the route line '
      'shows and says no off-route warning', (tester) async {
    final s = await pumpRunScreen(tester, course: _course);
    await tester.pump();
    await startRecording(tester);
    await runThrough(tester, [(-20, 300), (-20, 200)]);

    expect(chipText(tester), endsWith('to the start'));
    expect(find.textContaining('Off route'), findsNothing);
    expect(find.byKey(const ValueKey('next-turn-pill-off-route')), findsNothing);
    expect(s.cues.offRouteCues, 0);

    await holdFinish(tester);
    await unmount(tester);
  });

  testWidgets(
      'having joined the route line on the way to the start, straying off it '
      'shows and says the off-route warning', (tester) async {
    final s = await pumpRunScreen(tester,
        course: _course, route: _routeWithWalkIn);
    await tester.pump();
    await startRecording(tester);
    await runThrough(tester, [(-200, 300), (-200, 60)]);
    expect(find.byKey(const ValueKey('next-turn-pill-off-route')), findsNothing);
    expect(s.cues.offRouteCues, 0);

    // Crossing the line is not joining it: 60 m along it is.
    await runThrough(tester, [(-200, 60), (-200, 0), (-140, 0), (-140, 200)]);
    expect(chipText(tester), endsWith('to the start'),
        reason: 'still waiting: the start box is never reached');
    expect(find.byKey(const ValueKey('next-turn-pill-off-route')), findsOneWidget);
    expect(s.cues.offRouteCues, 1);
    expect(s.cues.routeCues.single,
        matches(RegExp(r'^Off route\. The route is \d+ metres behind you\.$')));

    await holdFinish(tester);
    await unmount(tester);
  });

  testWidgets(
      'following a route that is no park course, the off-route warning shows '
      'and is said, in the runner\'s unit', (tester) async {
    final s = await pumpRunScreen(tester, course: null, miles: true);
    await tester.pump();
    await startRecording(tester);
    await runThrough(tester, [(0, 0), (80, 0), (80, 200)]);

    final banner = tester
        .widget<Text>(find.descendant(
            of: find.byKey(const ValueKey('next-turn-pill-off-route')),
            matching: find.byType(Text)))
        .data!;
    expect(banner, matches(RegExp(r'^[\d,]+ yd back$')),
        reason: 'about 200 m is yards to a miles runner, not metres');
    expect(s.cues.offRouteCues, 1);
    expect(s.cues.routeCues.single,
        matches(RegExp(r'^Off route\. The route is \d+ yards behind you\.$')),
        reason: 'the voice gives the same distance, in spoken yards, and '
            'which way the route is');
    expect(
        find.descendant(
            of: find.byKey(const ValueKey('next-turn-pill-off-route')),
            matching: find.byKey(const ValueKey('next-turn-way-back'))),
        findsOneWidget);

    await holdFinish(tester);
    await unmount(tester);
  });

  testWidgets(
      'a route that is no park course waits until it is joined: on the way '
      'to it the chip says how far the route is and nothing warns '
      '(issue #1636 § 7)', (tester) async {
    final s = await pumpRunScreen(tester, course: null);
    await tester.pump();
    await startRecording(tester);
    await runThrough(tester, [(-20, 300), (-20, 200)]);
    expect(chipText(tester), matches(RegExp(r'^\d+ m to the route$')));
    expect(find.byKey(const ValueKey('next-turn-pill-off-route')), findsNothing);
    expect(s.cues.offRouteCues, 0);

    await holdFinish(tester);
    await unmount(tester);
  });

  testWidgets('the off-route warning reads metres to a km runner',
      (tester) async {
    await pumpRunScreen(tester, course: null);
    await tester.pump();
    await startRecording(tester);
    await runThrough(tester, [(0, 0), (80, 0), (80, 200)]);
    expect(
        find.descendant(
            of: find.byKey(const ValueKey('next-turn-pill-off-route')),
            matching: find.textContaining(RegExp(r'^\d+ m back$'))),
        findsOneWidget);

    await holdFinish(tester);
    await unmount(tester);
  });

  testWidgets('a route that is no park course draws no boxes', (tester) async {
    await pumpRunScreen(tester, course: null);
    await tester.pump();
    expect(find.byKey(boxes), findsNothing);
    await unmount(tester);
  });

  testWidgets('a park course the runner did not choose never draws its boxes',
      (tester) async {
    await pumpRunScreen(
      tester,
      followRoute: false,
      nearby: (lat, lng) async =>
          [LiveCourseCandidate(name: 'Lake loop', segment: _course)],
    );
    await startRecording(tester);
    expect(find.byKey(boxes), findsNothing);
    await runEast(tester, -20, 60);
    expect(find.byKey(boxes), findsNothing);

    await holdFinish(tester);
    await unmount(tester);
  });

  const offCheckpoint1 = "You're off the course. Head back to checkpoint 1.";

  testWidgets(
      'straying off a timed course says which checkpoint to head back to, '
      'once, with a buzz, and clears back on the line', (tester) async {
    final s = await pumpRunScreen(tester, course: _courseWithCheckpoints);
    await startRecording(tester);
    await runEast(tester, -20, 40);
    expect(find.text('Timing started'), findsOneWidget);

    await runThrough(tester, [(40, 0), (60, 60), (80, 60)]);
    expect(find.text(offCheckpoint1), findsOneWidget);
    expect(find.byKey(const ValueKey('course-off-course')), findsOneWidget);
    expect(s.cues.spoken.where((t) => t == offCheckpoint1), hasLength(1),
        reason: 'said once while the runner stays off');
    expect(haptics, contains('pace_speed_up'));
    expect(find.textContaining('Off route'), findsNothing,
        reason: "the course's warning stands in for the route's");

    await runThrough(tester, [(80, 60), (90, 0), (120, 0)]);
    expect(find.byKey(const ValueKey('course-off-course')), findsNothing);
    expect(s.cues.spoken.where((t) => t == offCheckpoint1), hasLength(1));

    await holdFinish(tester);
    expect(s.runStore.captured, hasLength(1));
    await unmount(tester);
  });

  testWidgets('the live map numbers each checkpoint and ticks it once passed',
      (tester) async {
    // A tall view, so both checkpoints are inside the followed camera at
    // its recording zoom and the map does not cull their markers.
    tester.view.physicalSize = const Size(2400, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await pumpRunScreen(tester, course: _courseWithCheckpoints);
    await startRecording(tester);
    await runEast(tester, -20, 60);
    expect(find.byKey(const ValueKey('live-checkpoint-1-ahead')), findsOneWidget);
    expect(find.byKey(const ValueKey('live-checkpoint-2-ahead')), findsOneWidget);
    expect(find.byIcon(Icons.check), findsNothing);

    await runEast(tester, 64, 120);
    expect(
        find.byKey(const ValueKey('live-checkpoint-1-passed')), findsOneWidget);
    expect(find.byKey(const ValueKey('live-checkpoint-2-ahead')), findsOneWidget);
    expect(
        find.descendant(
            of: find.byKey(const ValueKey('live-checkpoint-1-passed')),
            matching: find.byIcon(Icons.check)),
        findsOneWidget,
        reason: 'a tick, not colour alone');

    await holdFinish(tester);
    await unmount(tester);
  });

  // #1438: the checkpoint cues.
  testWidgets('each checkpoint is said once as it is passed, with a buzz',
      (tester) async {
    final s = await pumpRunScreen(tester, course: _courseWithCheckpoints);
    await startRecording(tester);
    await runEast(tester, -20, 120);
    final buzzesBefore = haptics.length;
    // GPS jitter back over checkpoint 1 does not say it again.
    await runThrough(tester, [(120, 0), (108, 0), (124, 0)]);
    expect(haptics.length, buzzesBefore, reason: 'no second buzz either');
    await runEast(tester, 128, 240);

    expect(s.cues.spoken.where((t) => t == 'Checkpoint 1 of 2'), hasLength(1));
    expect(s.cues.spoken.where((t) => t == 'Checkpoint 2 of 2'), hasLength(1));
    expect(s.cues.spoken.indexOf('Checkpoint 1 of 2'),
        lessThan(s.cues.spoken.indexOf('Checkpoint 2 of 2')));
    expect(s.cues.spoken.where((t) => t.startsWith('Finished! ')),
        hasLength(1));

    await holdFinish(tester);
    expect(s.runStore.captured, hasLength(1));
    await unmount(tester);
  });

  const missed1 = "Missed checkpoint 1. Go back to it, or this run won't count.";

  testWidgets(
      'getting past a checkpoint without passing it warns once: spoken, a '
      'card and a buzz, and the recording carries on', (tester) async {
    final s = await pumpRunScreen(tester, course: _courseWithCheckpoints);
    await startRecording(tester);
    await runEast(tester, -20, 40);
    expect(find.text('Timing started'), findsOneWidget);
    // Round checkpoint 1 (100 m) 50 m to the north, back on the line at
    // 150 m, and on up it with some jitter.
    await runThrough(tester, [(40, 0), (70, 50), (140, 50), (150, 0)]);
    await runThrough(tester, [(150, 0), (140, 0), (156, 0)]);

    expect(s.cues.spoken.where((t) => t == missed1), hasLength(1));
    expect(find.text(missed1), findsOneWidget);
    expect(haptics, contains('pace_speed_up'));
    expect(s.cues.spoken.where((t) => t.startsWith('Checkpoint ')), isEmpty);

    await holdFinish(tester);
    expect(s.runStore.captured, hasLength(1));
    await unmount(tester);
  });

  testWidgets(
      'with the park course cue off, the missed-checkpoint warning is shown '
      'and buzzed, not spoken', (tester) async {
    final s = await pumpRunScreen(tester,
        course: _courseWithCheckpoints,
        voiceCues: const {VoiceCue.parkCourse: false});
    await startRecording(tester);
    await runEast(tester, -20, 40);
    await runThrough(tester, [(40, 0), (70, 50), (140, 50), (150, 0)]);

    expect(s.cues.spoken, isNot(contains(missed1)));
    expect(find.text(missed1), findsOneWidget);
    expect(haptics, contains('pace_speed_up'));

    await holdFinish(tester);
    await unmount(tester);
  });

  testWidgets(
      'with the park course cue off, nothing about the course is spoken; the '
      'card and the buzz stay', (tester) async {
    final s = await pumpRunScreen(tester,
        course: _courseWithCheckpoints,
        voiceCues: const {VoiceCue.parkCourse: false});
    await startRecording(tester);
    await runEast(tester, -20, 60);
    expect(find.text('Timing started'), findsOneWidget);
    await runEast(tester, 64, 240);

    expect(
        s.cues.spoken.where((t) =>
            t.startsWith('Timing started') ||
            t.startsWith('Checkpoint ') ||
            t.startsWith('Finished! ') ||
            t.startsWith('Timing starts')),
        isEmpty);
    expect(find.textContaining('Finished! '), findsOneWidget);
    expect(haptics, containsAll(['step_work', 'workout_complete']));

    await holdFinish(tester);
    expect(s.runStore.captured, hasLength(1));
    await unmount(tester);
  });

  // #1661: being near a start line is not choosing a course.
  const courseHaptics = ['step_work', 'workout_complete', 'pace_speed_up'];

  testWidgets(
      'a run that chose no course and runs a whole course line shows no '
      'chip, says nothing, buzzes nothing and is never told "Finished!"',
      (tester) async {
    final looks = <(double, double)>[];
    final s = await pumpRunScreen(
      tester,
      followRoute: false,
      nearby: (lat, lng) async {
        looks.add((lat, lng));
        return [
          LiveCourseCandidate(name: 'Lake loop', segment: _courseWithCheckpoints)
        ];
      },
    );
    await startRecording(tester);
    haptics.clear();

    void expectSilent(String when) {
      expect(find.byKey(const ValueKey('run-top-chip')), findsNothing,
          reason: when);
      expect(find.byKey(const ValueKey('course-timing-cue')), findsNothing,
          reason: when);
      expect(find.textContaining('Timing started'), findsNothing,
          reason: when);
      expect(find.textContaining('Finished!'), findsNothing, reason: when);
      expect(find.textContaining('off the course'), findsNothing,
          reason: when);
      expect(find.byKey(boxes), findsNothing, reason: when);
      expect(s.cues.spoken, isEmpty, reason: when);
      expect(haptics.where(courseHaptics.contains), isEmpty, reason: when);
    }

    await runEast(tester, -20, 60);
    expect(looks, hasLength(1), reason: 'the course is followed, in silence');
    expectSilent('out of the start box');
    await runEast(tester, 64, 240);
    expectSilent('over the finish line');

    await holdFinish(tester);
    expect(s.runStore.captured, hasLength(1));
    expect(find.byKey(const ValueKey('course-stopped-short')), findsNothing);
    expect(s.runStore.captured.single.metadata?.containsKey('course_timing'),
        isFalse,
        reason: 'the recorder timed no course the runner chose');
    await unmount(tester);
  });

  testWidgets(
      'a run that chose no course and leaves a nearby course line gets no '
      'off-course or missed-checkpoint warning', (tester) async {
    final s = await pumpRunScreen(
      tester,
      followRoute: false,
      nearby: (lat, lng) async => [
        LiveCourseCandidate(name: 'Lake loop', segment: _courseWithCheckpoints)
      ],
    );
    await startRecording(tester);
    haptics.clear();
    await runThrough(tester, [(-20, 0), (40, 0), (40, 120), (240, 120)]);
    expect(find.textContaining('off the course'), findsNothing);
    expect(find.textContaining('checkpoint'), findsNothing);
    expect(find.byKey(const ValueKey('course-timing-cue')), findsNothing);
    expect(s.cues.spoken, isEmpty);
    expect(haptics.where(courseHaptics.contains), isEmpty);

    await holdFinish(tester);
    await unmount(tester);
  });

  testWidgets(
      'the same line on the course the runner chose gets the full guidance, '
      'and the chip and "Timing started" name the course', (tester) async {
    final s = await pumpRunScreen(tester,
        course: _course, courseName: 'Lake loop');
    await startRecording(tester);

    await runEast(tester, -20, 60);
    expect(find.text('Timing started: Lake loop'), findsOneWidget);
    expect(s.cues.spoken, contains('Timing started: Lake loop'));
    expect(haptics, contains('step_work'));
    expect(
        tester
            .widget<Text>(find.byKey(const ValueKey('run-top-chip-name')))
            .data,
        'Lake loop \u00b7');
    expect(chipText(tester), matches(RegExp(r'^\d+ m to go$')));

    await runEast(tester, 64, 240);
    expect(s.cues.spoken.where((t) => t.startsWith('Finished! ')),
        hasLength(1));
    expect(haptics, contains('workout_complete'));

    await holdFinish(tester);
    expect(s.runStore.captured.single.metadata?['course_timing'], 'finished');
    await unmount(tester);
  });

  testWidgets(
      'a long course name gives way on the chip and wraps on the card at '
      'twice the text size', (tester) async {
    const name = 'Deep Run Park, 10 km (2 laps)';
    const screen = Size(360, 720);
    tester.view.physicalSize = screen;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: MediaQuery(
        data: const MediaQueryData(
            size: screen, textScaler: TextScaler.linear(2)),
        child: Scaffold(
          // Each as the recording page seats it.
          body: Stack(
            children: [
              Align(
                alignment: Alignment.topRight,
                child:
                    RunTopChip(label: '6.17 mi to go', name: name, onTap: () {}),
              ),
              const Positioned.fill(
                child: Align(
                  alignment: Alignment(0, -0.45),
                  child: Padding(
                    padding: EdgeInsets.symmetric(horizontal: 16),
                    child: CourseTimingCue(message: 'Timing started: $name'),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    ));
    expect(tester.takeException(), isNull);
    final chip = tester.getRect(find.byKey(const ValueKey('run-top-chip')));
    expect(chip.left, greaterThanOrEqualTo(0));
    expect(chip.right, lessThanOrEqualTo(screen.width));
    final card = tester.getRect(find.byKey(const ValueKey('course-timing-cue')));
    expect(card.top, greaterThanOrEqualTo(0));
    expect(card.bottom, lessThanOrEqualTo(screen.height),
        reason: 'the whole card, name included, is on the screen');
    final nameLine =
        tester.getSize(find.byKey(const ValueKey('run-top-chip-name')));
    final figure =
        tester.getRect(find.byKey(const ValueKey('run-top-chip-label')));
    expect(nameLine.height, lessThan(figure.height * 1.5),
        reason: 'the name keeps to one line');
    final context = tester.element(find.byKey(const ValueKey('run-top-chip')));
    expect(
        tester
            .widget<Text>(find.byKey(const ValueKey('run-top-chip-name')))
            .data,
        AppLocalizations.of(context).runCourseChipName(name));
    expect(find.text('$name \u00b7'), findsOneWidget);
    expect(find.text('6.17 mi to go'), findsOneWidget);
    expect(figure.right, lessThanOrEqualTo(chip.right),
        reason: 'the figure is whole inside the chip');
  });

  testWidgets(
      'offline, the nearby-course read fails silently, looks once more after '
      '200 m, and the run records as before', (tester) async {
    var looks = 0;
    final s = await pumpRunScreen(
      tester,
      followRoute: false,
      nearby: (lat, lng) async {
        looks++;
        throw const SocketException('offline');
      },
    );
    await startRecording(tester);
    await runEast(tester, -20, 320);
    expect(find.byKey(const ValueKey('course-timing-cue')), findsNothing);
    expect(s.cues.spoken, isEmpty);
    expect(looks, 2, reason: 'once at the start, once more 200 m in');

    await holdFinish(tester);
    expect(s.runStore.captured, hasLength(1));
    expect(s.runStore.captured.single.distanceMetres, greaterThan(300));
    await unmount(tester);
  });

  testWidgets(
      'a run whose nearby-course reads failed asks once more as it stops, '
      'and its summary says which course it ran', (tester) async {
    var looks = 0;
    final s = await pumpRunScreen(
      tester,
      followRoute: false,
      nearby: (lat, lng) async {
        looks++;
        if (looks <= 2) throw const SocketException('offline');
        return [LiveCourseCandidate(name: 'Lake loop', segment: _course)];
      },
    );
    await startRecording(tester);
    await runEast(tester, -20, 240);
    expect(looks, 2);

    await holdFinish(tester);
    await tester.pump();
    expect(looks, 3, reason: 'the stop asked again');
    expect(s.runStore.captured, hasLength(1));
    expect(find.byKey(const Key('finished-course-claims')), findsOneWidget);
    expect(find.text('You also ran Lake loop in 0:50'), findsOneWidget);
    await unmount(tester);
  });

  testWidgets(
      'a nearby-course read that still fails as the run stops leaves the '
      'run saved and the summary without a course', (tester) async {
    var looks = 0;
    final s = await pumpRunScreen(
      tester,
      followRoute: false,
      nearby: (lat, lng) async {
        looks++;
        throw const SocketException('offline');
      },
    );
    await startRecording(tester);
    await runEast(tester, -20, 240);

    await holdFinish(tester);
    await tester.pump();
    expect(looks, 3);
    expect(s.runStore.captured, hasLength(1));
    expect(find.textContaining('You also ran'), findsNothing);
    await unmount(tester);
  });

  testWidgets(
      'a nearby-course read that never answers as the run stops does not '
      'hold the save', (tester) async {
    var looks = 0;
    final s = await pumpRunScreen(
      tester,
      followRoute: false,
      nearby: (lat, lng) {
        looks++;
        return looks <= 2
            ? Future.error(const SocketException('offline'))
            : Completer<List<LiveCourseCandidate>>().future;
      },
    );
    await startRecording(tester);
    await runEast(tester, -20, 240);

    await holdFinish(tester);
    expect(looks, 3);
    expect(s.runStore.captured, hasLength(1));
    await tester.pump(kBackendLoadTimeout);
    expect(find.textContaining('You also ran'), findsNothing);
    await unmount(tester);
  });

  testWidgets(
      'a nearby-course read still out when the run stops is asked again, and '
      'its late answer changes nothing', (tester) async {
    var looks = 0;
    final late = Completer<List<LiveCourseCandidate>>();
    await pumpRunScreen(
      tester,
      followRoute: false,
      nearby: (lat, lng) {
        looks++;
        return looks == 1
            ? late.future
            : Future.value(
                [LiveCourseCandidate(name: 'Lake loop', segment: _course)]);
      },
    );
    await startRecording(tester);
    await runEast(tester, -20, 240);
    expect(looks, 1);

    await holdFinish(tester);
    await tester.pump();
    expect(looks, 2);
    expect(find.text('You also ran Lake loop in 0:50'), findsOneWidget);

    late.complete(
        [LiveCourseCandidate(name: 'Pond loop', segment: _course)]);
    await tester.pump();
    expect(find.text('You also ran Lake loop in 0:50'), findsOneWidget);
    expect(find.textContaining('Pond loop'), findsNothing);
    await unmount(tester);
  });

  testWidgets(
      'a nearby-course read that answers after Stop, before the stop\'s own '
      'read, does not take that read\'s place', (tester) async {
    var looks = 0;
    final late = Completer<List<LiveCourseCandidate>>();
    final atStop = Completer<List<LiveCourseCandidate>>();
    await pumpRunScreen(
      tester,
      followRoute: false,
      nearby: (lat, lng) {
        looks++;
        return looks == 1 ? late.future : atStop.future;
      },
    );
    await startRecording(tester);
    await runEast(tester, -20, 240);
    expect(looks, 1);

    await holdFinish(tester);
    await tester.pump();
    expect(looks, 2);

    late.complete([LiveCourseCandidate(name: 'Lake loop', segment: _course)]);
    await tester.pump();
    atStop.complete([LiveCourseCandidate(name: 'Lake loop', segment: _course)]);
    await tester.pump();
    await tester.pump();
    expect(find.text('You also ran Lake loop in 0:50'), findsOneWidget,
        reason: 'the stop\'s read replays the whole line; the late one does '
            'not, and would have left the summary with no course');
    await unmount(tester);
  });

  testWidgets(
      'a run whose nearby-course read found no course does not ask again as '
      'it stops', (tester) async {
    var looks = 0;
    await pumpRunScreen(
      tester,
      followRoute: false,
      nearby: (lat, lng) async {
        looks++;
        return const [];
      },
    );
    await startRecording(tester);
    await runEast(tester, -20, 240);
    await holdFinish(tester);
    await tester.pump();
    expect(looks, 2);
    await unmount(tester);
  });

  testWidgets(
      'a nearby-course read that never answers is given up on, silently, and '
      'the second look is still made', (tester) async {
    var looks = 0;
    final s = await pumpRunScreen(
      tester,
      followRoute: false,
      nearby: (lat, lng) {
        looks++;
        return looks == 1
            ? Completer<List<LiveCourseCandidate>>().future
            : Future.value(const <LiveCourseCandidate>[]);
      },
    );
    await startRecording(tester);
    await runEast(tester, -20, 100);
    expect(looks, 1);
    await tester.pump(kBackendLoadTimeout);
    await runEast(tester, 104, 320);
    expect(looks, 2);
    expect(find.byKey(const ValueKey('course-timing-cue')), findsNothing);
    expect(s.cues.spoken, isEmpty);

    await holdFinish(tester);
    expect(s.runStore.captured, hasLength(1));
    await unmount(tester);
  });

  // #1588: a surveyed course's line spread widens the off-course allowance
  // where runners' GPS wanders; no survey, or a failed read, leaves it at
  // kLiveCourseOffCourseM and the recording as it was.
  group('line spread', () {
    // 42 m north of the line: past the 35 m base, inside 35 + 15.
    const wide = 42.0;
    final surveyed = [
      for (var m = 0; m <= 200; m += 10) (stationM: m, iqrM: 15.0),
    ];

    Future<({bool warned, _SpreadApi api, int fixes})> strayFrom(
        WidgetTester tester, _SpreadApi api) async {
      final s = await pumpRunScreen(tester,
          course: _course, api: api, courseId: 'course-1');
      await startRecording(tester);
      await runEast(tester, -20, 60);
      expect(find.text('Timing started'), findsOneWidget);
      await runThrough(tester, [(60, 0), (80, wide), (120, wide)]);
      final warned =
          find.byKey(const ValueKey('course-off-course')).evaluate().isNotEmpty;
      await runThrough(tester, [(120, wide), (130, 0), (240, 0)]);
      await holdFinish(tester);
      expect(s.runStore.captured, hasLength(1));
      final fixes = s.runStore.captured.single.track.length;
      await unmount(tester);
      return (warned: warned, api: api, fixes: fixes);
    }

    testWidgets('a surveyed spread keeps a 42 m stray inside the allowance',
        (tester) async {
      final r = await strayFrom(tester, _SpreadApi(spread: surveyed));
      expect(r.api.spreadReads, ['course-1']);
      expect(r.warned, isFalse);
    });

    testWidgets('no survey leaves the warning at its base', (tester) async {
      final r = await strayFrom(tester, _SpreadApi());
      expect(r.api.spreadReads, ['course-1']);
      expect(r.warned, isTrue);
    });

    testWidgets(
        'a failed spread read leaves the warning at its base and the '
        'recording whole', (tester) async {
      final failed = await strayFrom(tester, _SpreadApi(spreadThrows: true));
      expect(failed.api.spreadReads, ['course-1']);
      expect(failed.warned, isTrue);
      clock = 0;
      final ok = await strayFrom(tester, _SpreadApi(spread: surveyed));
      expect(failed.fixes, ok.fixes,
          reason: 'the failed read cost the recording no fix');
    });
  });

  testWidgets(
      'off course with a voice engine and a vibrator that both throw, the '
      'warning still shows and every fix is recorded', (tester) async {
    hapticsThrow = true;
    final s = await pumpRunScreen(tester,
        throwOnCue: true, course: _courseWithCheckpoints);
    await startRecording(tester);
    await runEast(tester, -20, 40);
    await runThrough(
        tester, [(40, 0), (60, 60), (140, 60), (150, 0), (240, 0)]);

    expect(s.cues.spoken, contains(offCheckpoint1));
    expect(haptics, contains('pace_speed_up'));
    expect(find.textContaining('Finished! '), findsNothing,
        reason: 'checkpoint 1 was missed, so the board would not time it');

    await holdFinish(tester);
    expect(s.runStore.captured, hasLength(1));
    expect(s.runStore.captured.single.track.length, greaterThan(60));
    await unmount(tester);
  });

  // #1493: the screen's long-course wiring, over the real recorder.
  const full = kLongCourseFullInterval;
  const sparse = kLongCourseSparseInterval;

  testWidgets(
      'long-course mode off: the receiver is never asked for another rate',
      (tester) async {
    final recorder = _FixRateSpyRecorder();
    await pumpRunScreen(tester,
        course: _longCourse,
        route: _longRoute,
        recorderFactory: () => recorder);
    await startRecording(tester);
    await runEast(tester, -20, 60);
    expect(find.text('Timing started'), findsOneWidget);
    await runEast(tester, 64, 800);
    expect(recorder.intervals, isEmpty);

    await holdFinish(tester);
    expect(recorder.intervals, isEmpty);
    await unmount(tester);
  });

  testWidgets(
      'long-course mode on without a receiver stream asks for nothing',
      (tester) async {
    final recorder = _FixRateSpyRecorder(receiver: false);
    await pumpRunScreen(tester,
        course: _longCourse,
        route: _longRoute,
        sparseFixes: true,
        recorderFactory: () => recorder);
    await startRecording(tester);
    await runEast(tester, -20, 60);
    expect(find.text('Timing started'), findsOneWidget);
    await runEast(tester, 64, 800);
    expect(recorder.intervals, isEmpty);

    await holdFinish(tester);
    await unmount(tester);
  });

  testWidgets(
      'long-course mode on: sparse fixes mid-course, full rate near the '
      'checkpoint and the finish', (tester) async {
    final recorder = _FixRateSpyRecorder();
    final s = await pumpRunScreen(tester,
        course: _longCourse,
        route: _longRoute,
        sparseFixes: true,
        recorderFactory: () => recorder);
    await startRecording(tester);

    await runEast(tester, -20, 340);
    expect(find.text('Timing started'), findsOneWidget);
    expect(recorder.intervals, isEmpty, reason: 'still near the start');

    await runEast(tester, 344, 600);
    expect(recorder.intervals, [sparse], reason: 'mid-course');

    await runEast(tester, 604, 1300);
    expect(recorder.intervals, [sparse, full],
        reason: 'full rate approaching the checkpoint');

    await runEast(tester, 1304, 1600);
    expect(recorder.intervals, [sparse, full, sparse]);

    await runEast(tester, 1604, 2040);
    expect(recorder.intervals, [sparse, full, sparse, full],
        reason: 'full rate approaching the finish');
    expect(s.cues.spoken.where((t) => t.startsWith('Finished! ')),
        hasLength(1));

    await holdFinish(tester);
    expect(s.runStore.captured, hasLength(1));
    await unmount(tester);
  });

  testWidgets(
      'the recorder hears when the app leaves the foreground and returns',
      (tester) async {
    final recorder = _FixRateSpyRecorder();
    await pumpRunScreen(tester,
        course: _longCourse,
        route: _longRoute,
        recorderFactory: () => recorder);
    await startRecording(tester);
    await runEast(tester, -20, 60);
    expect(recorder.foreground, isEmpty);
    // Straight to the screen's own observer: through the binding, `resumed`
    // also starts the auth client's refresh timer, which outlives the test.
    final screen =
        tester.state(find.byType(RunScreen)) as WidgetsBindingObserver;
    void lifecycle(AppLifecycleState state) =>
        screen.didChangeAppLifecycleState(state);

    // The notification shade or the app switcher: still in front.
    lifecycle(AppLifecycleState.inactive);
    expect(recorder.foreground, isEmpty);
    lifecycle(AppLifecycleState.hidden);
    lifecycle(AppLifecycleState.paused);
    expect(recorder.foreground, [false, false]);
    lifecycle(AppLifecycleState.hidden);
    lifecycle(AppLifecycleState.inactive);
    lifecycle(AppLifecycleState.resumed);
    expect(recorder.foreground, [false, false, false, true]);
    // Coming back reloads the plan overview (after a debounce, under the
    // backend load timeout) and can raise the background-location banner;
    // let their timers lapse before the tree is torn down.
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 20));

    await holdFinish(tester);
    await unmount(tester);
  });

  testWidgets('stopping a run on sparse fixes puts the receiver back to full',
      (tester) async {
    late _FixRateSpyRecorder recorder;
    recorder = _FixRateSpyRecorder(beforeStop: () async {
      // A fix that lands once Finish is held but before the recorder stops.
      geolocator.emit(_pos(504, clock++));
      for (var i = 0; i < 5; i++) {
        await Future<void>.delayed(Duration.zero);
      }
    });
    final s = await pumpRunScreen(tester,
        course: _longCourse,
        route: _longRoute,
        sparseFixes: true,
        recorderFactory: () => recorder);
    await startRecording(tester);
    await runEast(tester, -20, 500);
    expect(recorder.intervals, [sparse]);

    await holdFinish(tester);
    expect(recorder.intervals, [sparse, full]);
    expect(s.runStore.captured, hasLength(1));
    await unmount(tester);
  });

  testWidgets(
      'a failure in the long-course wiring puts the receiver back to full '
      'and the run records on', (tester) async {
    final recorder = _FixRateSpyRecorder();
    final s = await pumpRunScreen(tester,
        course: _longCourse,
        route: _longRoute,
        sparseFixes: true,
        recorderFactory: () => recorder);
    await startRecording(tester);
    await runEast(tester, -20, 500);
    expect(recorder.intervals, [sparse]);

    recorder.throwOnReceiverCheck = true;
    await runEast(tester, 504, 520);
    expect(recorder.intervals.first, sparse);
    expect(recorder.intervals.skip(1), isNotEmpty,
        reason: 'the failing fixes put the receiver back to full');
    expect(recorder.intervals.skip(1), everyElement(full));

    await holdFinish(tester);
    expect(s.runStore.captured, hasLength(1));
    expect(s.runStore.captured.single.track.length, greaterThan(100));
    await unmount(tester);
  });
}
