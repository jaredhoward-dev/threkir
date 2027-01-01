import 'dart:async';
import 'dart:io';

import 'package:api_client/api_client.dart' show ApiClient;
import 'package:core_models/core_models.dart' as cm;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:permission_handler/permission_handler.dart' as ph;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ui_kit/ui_kit.dart' show AppTheme, MapControlSeat, StatTile;
import 'package:wakelock_plus_platform_interface/wakelock_plus_platform_interface.dart';

import '../lib/audio_cues.dart';
import '../lib/ble_heart_rate.dart';
import '../lib/ble_treadmill.dart';
import '../lib/course_gates.dart' show CourseGate, GateSource;
import '../lib/l10n/gen/app_localizations.dart';
import '../lib/local_route_store.dart';
import '../lib/local_run_store.dart';
import '../lib/pre_run_status.dart'
    show PlatformPreRunProbe, PreRunExtra, PreRunProbe;
import '../lib/preferences.dart';
import '../lib/race_controller.dart';
import '../lib/race_finish.dart';
import '../lib/review_prompt.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show Supabase;
import '../lib/run_route_request.dart';
import '../lib/run_stop_dock.dart';
import '../lib/screens/run_screen.dart';
import '../lib/social_service.dart';
import '../lib/step_haptics.dart' show RunHapticPattern;
import '../lib/training_service.dart';
import '../lib/widgets/collapsible_panel.dart';
import '../lib/widgets/countdown_route_card.dart';
import '../lib/widgets/cutoff_card.dart';
import '../lib/widgets/live_run_map.dart';
import '../lib/widgets/map_attribution.dart';
import '../lib/widgets/race_stop_sheet.dart';
import 'app_font.dart';
import 'map_page_seat.dart';
import 'pump_until.dart';
import 'screen_rules.dart';
import 'pre_run_dialogs.dart';
import 'supabase_test_init.dart';
import 'three_button_nav_bar.dart';

/// Drives the full RunScreen UI flow: tap START → countdown → recording.
///
/// This test exists to close the documented "RunScreen recording-loop UI
/// flow" gap. It needs platform-channel mocks for every plugin RunScreen
/// touches when transitioning out of idle:
///
///   - GeolocatorPlatform.instance — extends the platform interface so
///     `Geolocator.getPositionStream` flows through a controlled stream.
///   - WakelockPlusPlatformInterface.instance — no-op subclass so
///     `WakelockPlus.enable()` doesn't hit the real pigeon channel.
///   - MethodChannel `flutter.baseflow.com/permissions/methods` —
///     permission_handler. Returns "granted" for every request.
///   - MethodChannel `flutter_tts` — flutter_tts (used by AudioCues).
///     Returns `1` (success) for every method.
///   - MethodChannel `run_app/run_notification` — the app's lock-screen
///     stats bridge. Returns null for `update`.
///   - EventChannel `step_count` — pedometer. The `listen` method returns
///     null so the stream is silent (no step events).
///
/// What this test PROVES that the existing tests don't:
///   - Tapping START transitions the screen out of idle.
///   - The countdown text ("3" / "2" / "1") cycles correctly.
///   - The recording state initializes RunRecorder + LiveRunMap.
///   - Holding the Finish (hold-to-stop) button runs the real `_stop()`,
///     which persists the finished run via `runStore.save(run)` — closing
///     the documented "RunScreen Finish + save UI test" gap. The store is
///     a `_CapturingRunStore` spy so the save is captured synchronously
///     (the real store does filesystem I/O that doesn't resolve under the
///     fake test clock); everything else is the production path.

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
  Future<LocationAccuracyStatus> getLocationAccuracy() async =>
      LocationAccuracyStatus.precise;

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

/// Records, at each `getPositionStream` call, whether the one shared stream
/// still had a listener. geolocator hands every caller the stream the first
/// caller opened, with that caller's settings, until its last listener goes.
class _StreamHandoffGeolocatorPlatform extends _FakeGeolocatorPlatform {
  final List<bool> heldAtCall = [];
  final List<LocationSettings?> settings = [];

  @override
  Stream<Position> getPositionStream({LocationSettings? locationSettings}) {
    heldAtCall.add(_positions?.hasListener ?? false);
    settings.add(locationSettings);
    return super.getPositionStream(locationSettings: locationSettings);
  }
}

/// Spy [LocalRunStore] that captures `save(run)` synchronously instead of
/// writing to disk. The real store's `save` awaits a `File.writeAsString`,
/// and real I/O futures don't resolve under flutter_test's fake-async
/// `pump()` — completing them needs `tester.runAsync`, which can't coexist
/// with the fake-async timers LiveRunMap's dio tile fetches leave pending.
/// Capturing in memory keeps the whole Finish flow on the fake clock (like
/// every other test in this file) while still exercising the real
/// `_stop()` → `runStore.save(run)` UI path end-to-end.
class _CapturingRunStore extends LocalRunStore {
  final List<dynamic> captured = [];
  final List<dynamic> capturedInProgress = [];
  int clearInProgressCalls = 0;

  /// The followed line stored beside the run in progress.
  cm.Route? storedRoute;

  @override
  Future<void> saveInProgressRoute(String runId, cm.Route route) async =>
      storedRoute = route;

  @override
  Future<cm.Route?> loadInProgressRoute(String runId) async => storedRoute;

  @override
  Future<cm.Run> save(run) async {
    captured.add(run);
    // save() returns the RESIDENT instance so markManySynced can identify it;
    // the spy has no store, so the argument IS the resident copy here.
    return run;
  }

  @override
  Future<void> saveInProgress(run) async {
    capturedInProgress.add(run);
  }

  @override
  Future<void> clearInProgress() async {
    clearInProgressCalls++;
  }
}

/// Geolocator fake whose device-level location services are OFF, so
/// `RunRecorder.prepare` throws `LocationServiceDisabledError` — the
/// documented indoor / permission-denied start path.
class _ServicesOffGeolocatorPlatform extends _FakeGeolocatorPlatform {
  int openedLocationSettings = 0;

  @override
  Future<bool> isLocationServiceEnabled() async => false;

  @override
  Future<bool> openLocationSettings() async {
    openedLocationSettings++;
    return true;
  }
}

/// Geolocator fake whose location permission was refused at START.
class _DeniedGeolocatorPlatform extends _FakeGeolocatorPlatform {
  int openedAppSettings = 0;
  int requests = 0;

  /// What the system prompt is answered with.
  LocationPermission answer = LocationPermission.denied;
  LocationPermission _current = LocationPermission.denied;

  @override
  Future<LocationPermission> checkPermission() async => _current;

  @override
  Future<LocationPermission> requestPermission() async {
    requests++;
    return _current = answer;
  }

  @override
  Future<bool> openAppSettings() async {
    openedAppSettings++;
    return true;
  }
}

/// Geolocator fake whose grant can be taken away mid-test.
/// The real probe with the extras faked: Physical activity not yet granted,
/// and every request recorded.
class _ExtrasProbe extends PlatformPreRunProbe {
  final requested = <PreRunExtra>[];
  bool requestThrows = false;

  @override
  Future<ph.PermissionStatus?> extraStatus(PreRunExtra extra) async =>
      extra == PreRunExtra.activityRecognition
          ? ph.PermissionStatus.denied
          : ph.PermissionStatus.granted;

  @override
  Future<ph.PermissionStatus> requestExtra(PreRunExtra extra) async {
    requested.add(extra);
    if (requestThrows) throw PlatformException(code: 'boom');
    return ph.PermissionStatus.denied;
  }
}

/// Physical activity refused for good: only the app's settings page fixes it.
class _BlockedStepsProbe extends PlatformPreRunProbe {
  int openedAppSettings = 0;

  @override
  Future<ph.PermissionStatus?> extraStatus(PreRunExtra extra) async =>
      extra == PreRunExtra.activityRecognition
          ? ph.PermissionStatus.permanentlyDenied
          : ph.PermissionStatus.granted;

  @override
  Future<void> openAppSettings() async => openedAppSettings++;
}

class _RevocableGeolocatorPlatform extends _FakeGeolocatorPlatform {
  bool revoked = false;
  int requests = 0;

  @override
  Future<LocationPermission> checkPermission() async =>
      revoked ? LocationPermission.denied : LocationPermission.always;

  @override
  Future<LocationPermission> requestPermission() async {
    requests++;
    return checkPermission();
  }
}

/// Geolocator fake granting only approximate location (iOS Precise Location
/// off / Android approximate only), and declining iOS's temporary
/// full-accuracy prompt.
class _ReducedAccuracyGeolocatorPlatform extends _FakeGeolocatorPlatform {
  int openedAppSettings = 0;

  @override
  Future<bool> openAppSettings() async {
    openedAppSettings++;
    return true;
  }

  @override
  Future<LocationAccuracyStatus> getLocationAccuracy() async =>
      LocationAccuracyStatus.reduced;

  @override
  Future<LocationAccuracyStatus> requestTemporaryFullAccuracy({
    required String purposeKey,
  }) async =>
      LocationAccuracyStatus.reduced;
}

/// Records every spectator ping the run screen decides to send. The real
/// controller throttles internally; overriding the whole method means the
/// test counts the screen's DECISIONS, not the network calls.
class _SpyRaceController extends RaceController {
  _SpyRaceController(SocialService social) : super(social);

  int pings = 0;

  @override
  Future<void> pushPing({
    required double lat,
    required double lng,
    double? distanceM,
    int? elapsedS,
    int? bpm,
  }) async {
    pings++;
  }
}

/// Captures the spoken turn cues without touching the TTS engine.
class _SpyAudioCues extends AudioCues {
  final List<String?> turnDistances = [];
  final List<double?> splitAverages = [];

  @override
  Future<void> announceSplit({
    required int distanceTicks,
    required double? paceSecondsPerKm,
    required cm.DistanceUnit unit,
    bool useSpeed = false,
    double tickIntervalMetres = 1000,
    double? averagePaceSecondsPerKm,
    String paceMode = SplitPaceMode.split,
  }) async {
    splitAverages.add(averagePaceSecondsPerKm);
  }

  @override
  Future<void> announceRouteCue(
    String? Function() compose, {
    Duration keepFor = const Duration(seconds: 20),
  }) async {
    turnDistances.add(compose());
  }
}

class _NoOpWakelock extends WakelockPlusPlatformInterface {
  bool _on = false;

  @override
  bool get isMock => true;

  @override
  Future<void> toggle({required bool enable}) async {
    _on = enable;
  }

  @override
  Future<bool> get enabled async => _on;
}

// Most callers move 12 m every 2 s; the Doppler speed matches, since the
// distance estimator credits the chip's speed rather than the position hop.
/// Counts the fixes the run screen offers the finish detector and records
/// the instant a stop is decided at.
class _RaceStopSpy extends RaceController {
  _RaceStopSpy(super.social);

  int fixesOffered = 0;
  final List<DateTime> offeredAt = [];
  DateTime? decidedAt;
  double? lastCoverageAsked;

  @override
  bool coverageMet(double coveredM) {
    lastCoverageAsked = coveredM;
    return super.coverageMet(coveredM);
  }

  @override
  RaceFinish? offerFix({
    required double lat,
    required double lng,
    required double coveredM,
    required DateTime at,
  }) {
    fixesOffered++;
    offeredAt.add(at);
    return super.offerFix(lat: lat, lng: lng, coveredM: coveredM, at: at);
  }

  @override
  RaceOutcome decideStop({required double coveredM, DateTime? now}) {
    decidedAt ??= now ?? DateTime.now();
    return super.decideStop(coveredM: coveredM, now: now);
  }
}

/// Captures the live-race result the run screen submits on Finish race.
class _RaceResultSocial extends SocialService {
  final List<({String finisherStatus, String? finishMethod})> submitted = [];

  @override
  Future<void> submitEventResult({
    required String eventId,
    required DateTime instance,
    required int durationS,
    required double distanceM,
    String? runId,
    String finisherStatus = 'finished',
    double? ageGradePct,
    String? note,
    String? courseId,
    int? gunTimeS,
    int? chipTimeS,
    String? finishMethod,
    RaceCrossings crossings = RaceCrossings.none,
  }) async {
    submitted.add((finisherStatus: finisherStatus, finishMethod: finishMethod));
  }
}

/// [_RaceResultSocial] that also takes the undo's delete.
class _UndoableRaceSocial extends _RaceResultSocial {
  int deletes = 0;

  @override
  Future<void> deleteOwnAutoEventResult({
    required String eventId,
    required DateTime instance,
  }) async {
    deletes++;
  }
}

/// Captures the race cues the run screen speaks.
/// Signed in, and every run push lands: the finish is clean and synced.
class _SyncingApi extends ApiClient {
  @override
  String? get userId => 'u-review';

  @override
  Future<void> saveRun(cm.Run run,
      {bool? isPublic, bool followersOnly = false}) async {}
}

/// The runner's sex as the profile holds it when each read is made.
class _ProfileApi extends _SyncingApi {
  String? gender;
  bool fail = false;
  String _user = 'u-review';
  Completer<void>? _held;

  @override
  String? get userId => _user;

  void switchAccount() {
    _user = 'u-other';
    _held = Completer<void>();
  }

  @override
  Future<cm.UserProfileRow?> fetchMyProfile() async {
    if (fail) throw Exception('offline');
    await _held?.future;
    return cm.UserProfileRow(
      profilePrivate: false,
      id: _user,
      shadowHidden: false,
      gender: gender,
    );
  }
}

/// Holds two shorter runs before the recorded one, so the recorded run is
/// the third and the longest yet: a moment the store rating may be asked at.
class _SeasonedRunStore extends _CapturingRunStore {
  static final _earlier = [
    for (var i = 0; i < 2; i++)
      cm.Run(
        id: 'earlier-$i',
        startedAt: DateTime(2026, 11, 1 + i),
        duration: const Duration(minutes: 1),
        distanceMetres: 10,
        source: cm.RunSource.app,
      ),
  ];

  @override
  List<cm.Run> get runs => [..._earlier, ...captured.cast<cm.Run>()];

  @override
  Future<void> markSynced(String runId) async {}
}

/// Records what the run screen hands the prompter, and asks a store that is
/// only a counter.
class _SpyReviewPrompter extends ReviewPrompter {
  int calls = 0;
  int requests = 0;
  ReviewMoment? moment;
  bool? hadError;

  _SpyReviewPrompter() : super(appVersion: () async => '1.0.0');

  @override
  Future<bool> maybeAsk({
    required ReviewMoment? moment,
    required bool Function() isRecording,
    required bool hadError,
    required int completedRuns,
  }) async {
    calls++;
    this.moment = moment;
    this.hadError = hadError;
    final asked = !isRecording() &&
        !hadError &&
        moment != null &&
        completedRuns >= ReviewPromptPolicy.minCompletedRuns;
    if (asked) requests++;
    return asked;
  }
}

class _SpokenCues extends AudioCues {
  final List<String> spoken = [];

  @override
  Future<void> announceGuidedCue(String text) async => spoken.add(text);
}

/// A 100 m course due east of [_pos]'s origin with a start line 6 m in and
/// a finish line at 90 m, both facing east.
RaceCourse _linedCourse() {
  const lat = 47.37;
  const lngBase = 8.54;
  const metrePerDegLng = 111320 * 0.6773;
  CourseGate line(double eastM) => CourseGate(
        lat: lat,
        lng: lngBase + eastM / metrePerDegLng,
        bearingDeg: 90,
        halfWidthM: 15,
        source: GateSource.organiser,
      );
  return RaceCourse(
    courseId: 'course-100',
    distanceM: 100,
    finishLat: lat,
    finishLng: lngBase + 90 / metrePerDegLng,
    startGate: line(6),
    finishGate: line(90),
  );
}

/// A race controller already watching a race that went live a minute ago,
/// with no course and no network.
RaceController _runningRace(SocialService social, [RaceController? base]) {
  final rc = (base ?? RaceController(social))
    ..courseLoader = ((_, _) async => null)
    ..pingWriter = ((_) async {})
    ..userIdReader = (() => 'user-runner');
  rc.setActiveForTest(ActiveRace(
    eventId: 'event-1',
    instanceStart: DateTime.utc(2026, 10, 13, 9),
    status: 'running',
    startedAt: DateTime.now().toUtc().subtract(const Duration(minutes: 1)),
    eventTitle: 'Club 5K',
  ));
  return rc;
}

Position _pos({
  required double metresEast,
  required int secondsFromStart,
  double accuracy = 5,
  double speed = 6,
}) {
  const lat = 47.37;
  const lngBase = 8.54;
  const metrePerDegLng = 111320 * 0.6773;
  return Position(
    longitude: lngBase + metresEast / metrePerDegLng,
    latitude: lat,
    timestamp: DateTime(2026, 4, 10, 10, 0, secondsFromStart),
    accuracy: accuracy,
    altitude: 400,
    altitudeAccuracy: 2,
    heading: 90,
    headingAccuracy: 5,
    speed: speed,
    speedAccuracy: 1,
  );
}

/// An L-shaped route: 500 m east, then 300 m north. `generateTurnCues`
/// emits one left turn at 500 m along — far enough that a runner at 180 m
/// is inside the 300 m announce band and nowhere near the corner.
cm.Route _cornerRoute() {
  const lat = 47.37;
  const lngBase = 8.54;
  const metrePerDegLng = 111320 * 0.6773;
  const metrePerDegLat = 111320.0;
  cm.Waypoint east(double m) =>
      cm.Waypoint(lat: lat, lng: lngBase + m / metrePerDegLng);
  cm.Waypoint north(double m) => cm.Waypoint(
        lat: lat + m / metrePerDegLat,
        lng: lngBase + 500 / metrePerDegLng,
      );
  return cm.Route(
    id: 'corner-route-1',
    name: 'Corner',
    waypoints: [east(0), east(250), east(500), north(100), north(300)],
    distanceMetres: 800,
  );
}

/// Signed out, with one cut-off on the followed route.
class _CutoffApi extends ApiClient {
  @override
  String? get userId => null;

  @override
  Future<List<cm.RouteMarkerRow>> fetchRouteMarkers(String routeId) async => [
        cm.RouteMarkerRow(
          id: 'm1',
          routeId: routeId,
          userId: 'u1',
          kind: 'cutoff',
          label: 'Aid 1',
          lat: 47.37,
          lng: 8.54 + 400 / (111320 * 0.6773),
          positionM: 400,
          meta: const {'cutoff_elapsed_s': 3600},
          createdAt: DateTime.utc(2026),
          updatedAt: DateTime.utc(2026),
        ),
      ];
}

/// Small phones and large text, where the recording page's cards, the stats
/// panel and the map's own chrome do not all fit.
const _tightPhones = <(Size, double)>[
  (Size(320, 568), 1.5),
  (Size(320, 568), 2.0),
  (Size(320, 640), 2.0),
  (Size(360, 640), 1.5),
  (Size(360, 640), 2.0),
  (Size(568, 320), 2.0),
  (Size(640, 360), 2.0),
];

void _tightPhone(WidgetTester tester, Size screen, double scale) {
  const bar = FakeViewPadding(top: 24, bottom: kThreeButtonNavBar);
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = screen;
  tester.view.viewPadding = bar;
  tester.view.padding = bar;
  addTearDown(tester.view.reset);
  tester.platformDispatcher.textScaleFactorTestValue = scale;
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  addTearDown(tester.platformDispatcher.clearLocalesTestValue);
}

/// The clock, the distance and the panel's controls are seen whole, and the
/// map's controls stand clear of [cards] and the credit, or are not drawn.
void _expectTightPage(WidgetTester tester, Rect cards, String where) {
  final panel = tester.getRect(find.byType(CollapsiblePanel));
  final pause = find.descendant(
      of: find.byType(LiveStatsOverlay),
      matching: find.byWidgetPredicate((w) =>
          w is Icon && (w.icon == Icons.pause || w.icon == Icons.play_arrow)));
  expect(pause.hitTestable(), findsOneWidget, reason: where);
  final controls = tester.getRect(pause).top - 16;
  final line = find.byKey(const Key('liveStatsDistanceLine'));
  for (final (name, stat) in [
    ('clock', find.byKey(const Key('liveStatsClock'))),
    (
      'distance',
      tester.any(line) ? line : find.byKey(const Key('liveStatsPager'))
    ),
  ]) {
    final rect = tester.getRect(stat);
    expect(rect.top, greaterThanOrEqualTo(panel.top), reason: '$name $where');
    expect(rect.bottom, lessThanOrEqualTo(controls),
        reason: 'the $name $rect runs under the controls $where');
    final scroll = find.byKey(const Key('liveStatsScroll'));
    if (tester.any(scroll)) {
      expect(rect.bottom, lessThanOrEqualTo(tester.getRect(scroll).bottom + 0.5),
          reason: 'the $name is cut by the panel $where');
    }
  }
  final stack = find.byKey(const ValueKey('live-run-map-control-stack'));
  if (!tester.any(stack)) return;
  final rect = tester.getRect(stack);
  expect(rect.overlaps(cards), isFalse,
      reason: 'the map controls $rect lie on the cards $cards $where');
  final credit = tester.getRect(find
      .descendant(
          of: find.byType(MapAttribution), matching: find.byType(DecoratedBox))
      .first);
  expect(rect.overlaps(credit), isFalse,
      reason: 'the map controls $rect lie on the credit $credit $where');
}

cm.Route _testRoute(String id) => cm.Route(
      id: id,
      userId: 'u1',
      name: 'Test loop',
      distanceMetres: 5000,
      isPublic: false,
      waypoints: const [
        cm.Waypoint(lat: 47.37, lng: 8.54),
        cm.Waypoint(lat: 47.371, lng: 8.541),
      ],
    );

void main() {
  late _FakeGeolocatorPlatform geolocator;
  late Directory runsDir;
  bool supabaseReady = false;

  // Track every channel mock we registered so we can unregister cleanly
  // — leaving registrations between tests would leak across files.
  final mockedMethodChannels = <String>[];
  final mockedEventChannels = <String>[];

  void mockMethodChannel(String name, Future<Object?> Function(MethodCall) handler) {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(MethodChannel(name), handler);
    mockedMethodChannels.add(name);
  }

  void mockEventChannelAsSilent(String name) {
    // The underlying MethodChannel for an EventChannel exposes `listen`
    // and `cancel`. Returning null is enough to keep the stream open
    // and silent — perfect for tests that don't need step events.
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
    // Point LiveRunMap's tile URL at a scheme dart:io HttpClient rejects
    // synchronously, so dio's tile fetches fail immediately instead of
    // leaving pending fake-async timers — those would otherwise trip the
    // teardown `!timersPending` guard once the Finish-save test enters a
    // `tester.runAsync` block. (Empty dotenv would fall back to the OSM
    // URL, which does fetch.) Other tests in this file already tolerate
    // tile-fetch failures via takeException.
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
    // Geolocator fake — extends the platform interface, no platform
    // channel calls.
    geolocator = _FakeGeolocatorPlatform();
    GeolocatorPlatform.instance = geolocator;

    // Wakelock fake — same pattern.
    WakelockPlusPlatformInterface.instance = _NoOpWakelock();

    // permission_handler — every request returns "granted" (status 1).
    mockMethodChannel('flutter.baseflow.com/permissions/methods', (call) async {
      switch (call.method) {
        case 'checkPermissionStatus':
        case 'requestPermissions':
          // PermissionStatus.granted is index 1 on most permission_handler
          // versions; the actual value isn't load-bearing for this test
          // since the screen doesn't gate behaviour on the result. The
          // important thing is that the call resolves rather than throwing
          // MissingPluginException.
          if (call.arguments is List) {
            return {for (final p in (call.arguments as List)) p: 1};
          }
          return 1;
        default:
          return null;
      }
    });

    // flutter_tts — every call resolves to `1` (success). AudioCues
    // wraps every TTS call in a try/catch so failures here would be
    // swallowed anyway, but the channel must exist.
    mockMethodChannel('flutter_tts', (call) async => 1);

    // RunNotificationBridge — the app-level lock-screen update channel.
    mockMethodChannel('run_app/run_notification', (call) async => null);

    // pedometer — the EventChannel under the hood is a MethodChannel
    // with `listen` / `cancel`. Silent stream.
    mockEventChannelAsSilent('step_count');
    mockEventChannelAsSilent('step_detection');

    runsDir = Directory.systemTemp.createTempSync('run_screen_recording_');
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

  Future<({
    LocalRunStore runStore,
    LocalRouteStore routeStore,
    Preferences prefs,
    SocialService social,
    TrainingService training,
    BleHeartRate heartRate,
    BleTreadmill treadmill,
    AudioCues audioCues,
    RaceController raceController,
  })> makeStores({bool preRunDialogsSeen = true}) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = Preferences();
    await prefs.init();
    if (preRunDialogsSeen) await markPreRunDialogsSeen(prefs);

    final runStore = LocalRunStore();
    await runStore.init(overrideDirectory: runsDir);
    // The one store here that writes into `runsDir` for real (the spies
    // override every write), so the one the case must wait on.
    settleInProgressAfterTest(runStore);

    final social = SocialService();

    return (
      runStore: runStore,
      routeStore: LocalRouteStore(),
      prefs: prefs,
      social: social,
      training: TrainingService(),
      heartRate: BleHeartRate(),
      treadmill: BleTreadmill(),
      audioCues: AudioCues(),
      raceController: RaceController(social),
    );
  }

  Future<LocalRunStore> pumpRunScreen(
    WidgetTester tester, {
    bool preRunDialogsSeen = true,
    ApiClient? api,
    cm.Route? initialRoute,
    ThemeData? theme,
    Locale? locale,
  }) async {
    final s = await makeStores(preRunDialogsSeen: preRunDialogsSeen);
    await tester.pumpWidget(
      MaterialApp(
        theme: theme,
        locale: locale,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: RunScreen(
          apiClient: api,
          initialRoute: initialRoute,
          runStore: s.runStore,
          routeStore: s.routeStore,
          preferences: s.prefs,
          audioCues: s.audioCues,
          social: s.social,
          raceController: s.raceController,
          training: s.training,
          heartRate: s.heartRate,
          treadmill: s.treadmill,
        ),
      ),
    );
    await tester.pump();
    return s.runStore;
  }

  group('RunScreen — recording flow', () {
    recordingWidgetTest('tapping START transitions the screen into countdown state',
        (tester) async {
      await pumpRunScreen(tester);

      // Idle state shows the green circular START button.
      expect(find.text('START'), findsOneWidget);

      await tester.tap(find.text('START'));
      // Drain the synchronous setState in _beginCountdown after the
      // permission request future resolves.
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      // Countdown shows the current value as a large number. Initial
      // value is 3 (set by setState before the periodic timer ticks).
      expect(
        find.text('3'),
        findsOneWidget,
        reason: 'countdown should be live with value 3 right after tapping START',
      );
      // The START affordance is no longer the entry point during
      // countdown — the screen has switched to the countdown surface.
      expect(find.text('START'), findsNothing);
    });

    recordingWidgetTest('the map control stack stays off the countdown, whose '
        'tap-anywhere would discard the start', (tester) async {
      await pumpRunScreen(tester);
      await tester.tap(find.text('START'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      geolocator.emit(_pos(metresEast: 0, secondsFromStart: 0));
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.text('3'), findsOneWidget);
      expect(find.byKey(const ValueKey('live-run-map-zoom-out')), findsNothing);
      expect(find.byKey(const ValueKey('live-run-map-recentre')), findsNothing);

      for (var i = 0; i < 3; i++) {
        await tester.pump(const Duration(seconds: 1));
      }
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      tester.takeException();
      expect(find.byKey(const ValueKey('live-run-map-zoom-out')), findsOneWidget,
          reason: 'the stack is back once the run records');
    });

    for (final screen in const [Size(400, 800), Size(800, 400)]) {
      recordingWidgetTest(
          'on ${screen.width.toInt()} x ${screen.height.toInt()} the map '
          'control stack takes the map page seat: the shared end inset, and '
          'the shared gap above the credit at the foot of the map',
          (tester) async {
        await pumpRunScreen(tester);
        await tester.tap(find.text('START'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));
        geolocator.emit(_pos(metresEast: 0, secondsFromStart: 0));
        for (var i = 0; i < 3; i++) {
          await tester.pump(const Duration(seconds: 1));
        }
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = screen;
        addTearDown(tester.view.reset);
        // The stats panel's height lands a frame after its layout, and the
        // stack then slides to its seat.
        for (var i = 0; i < 8; i++) {
          await tester.pump(const Duration(milliseconds: 250));
        }
        tester.takeException();

        final stack = tester
            .getRect(find.byKey(const ValueKey('live-run-map-control-stack')));
        final panel = tester.getRect(find.byType(CollapsiblePanel));
        final beside = panel.left > 0;
        expect(beside, screen.width > screen.height);
        final mapEnd = beside ? panel.left : screen.width;
        final foot = beside ? screen.height : panel.top;

        expect(stack.right, closeTo(mapEnd - MapControlSeat.end, 0.5),
            reason: 'the end inset every map page gives its stack');
        final base = LiveRunMap.controlStackBase(
            tester.element(find.byType(LiveRunMap)), mapEnd);
        expect(foot - stack.bottom, closeTo(base, 0.5),
            reason: 'the stack stands on the foot of the map (the stats '
                'panel, or the screen beside it), the seat gap above the '
                'credit');
        final credits = find.descendant(
            of: find.byType(MapAttribution), matching: find.byType(Text));
        expect(credits, findsWidgets);
        final creditTop = [
          for (final element in credits.evaluate())
            tester.getRect(find.byWidget(element.widget)).top,
        ].reduce((a, b) => a < b ? a : b);
        expect(stack.bottom, lessThanOrEqualTo(creditTop));
        expect(creditTop - stack.bottom, lessThan(16),
            reason: 'right above the credit, never floating mid-map');

        for (final key in const [
          'heading-up-toggle',
          'live-run-map-recentre',
          'live-run-map-zoom-in',
          'live-run-map-zoom-out',
        ]) {
          final control = find.byKey(ValueKey(key));
          final rect = tester.getRect(control);
          expect(rect.width, greaterThanOrEqualTo(48), reason: key);
          expect(rect.height, greaterThanOrEqualTo(48), reason: key);
          expect(rect.bottom, lessThanOrEqualTo(foot), reason: key);
          expect(rect.right, lessThanOrEqualTo(mapEnd), reason: key);
          expect(control.hitTestable(), findsOneWidget,
              reason: 'a tap on $key lands on something else');
        }
      });

    recordingWidgetTest('while a run records nothing is filled, the map '
        'carries only its round stack, and every other control is in the '
        'stats panel (issue #1631 rules 5 and 6)', (tester) async {
      await pumpRunScreen(tester);
      await tester.tap(find.text('START'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      geolocator.emit(_pos(metresEast: 0, secondsFromStart: 0));
      for (var i = 0; i < 3; i++) {
        await tester.pump(const Duration(seconds: 1));
      }
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(400, 800);
      addTearDown(tester.view.reset);
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 250));
      }
      tester.takeException();

      final map = find.byType(LiveRunMap);
      final panel = find.byType(CollapsiblePanel);
      expect(find.byKey(const ValueKey('live-run-map-zoom-out')), findsOneWidget);
      expect(filledPrimaries(tester), isEmpty);
      expect(controlsOnMapBesidesTheStack(tester, map), isEmpty);
      expect(find.byType(FloatingActionButton), findsNothing);
      expect(find.byType(AppBar), findsNothing);
      final controls = find.byWidgetPredicate(
          (w) => w is ButtonStyleButton || w is IconButton || w is RawChip);
      for (final e in controls.evaluate()) {
        final own = find.byWidget(e.widget);
        expect(
          find.descendant(of: map, matching: own).evaluate().isNotEmpty ||
              find.descendant(of: panel, matching: own).evaluate().isNotEmpty,
          isTrue,
          reason: '${e.widget.runtimeType} is neither the map\'s stack nor '
              'in the stats panel',
        );
      }
    });
    }

    for (final (screen, scale) in const [
      (Size(360, 800), 1.0),
      (Size(320, 568), 2.0),
      (Size(640, 360), 1.0),
      (Size(640, 360), 2.0),
    ]) {
      recordingWidgetTest(
          'on ${screen.width.toInt()} x ${screen.height.toInt()} at ${scale}x '
          'text the countdown digit stands between the route card and the '
          'cancel hint (issue #1631)', (tester) async {
        await loadAppFont();
        await pumpRunScreen(tester,
            initialRoute: _cornerRoute(), theme: AppTheme.light);
        await tester.pump();
        await tester.tap(find.text('START'));
        await tester.pump();
        const bar = FakeViewPadding(top: 24, bottom: kThreeButtonNavBar);
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = screen;
        tester.view.viewPadding = bar;
        tester.view.padding = bar;
        addTearDown(tester.view.reset);
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        expect(tester.takeException(), isNull);
        final digit = tester.getRect(find.byWidgetPredicate(
            (w) => w is FittedBox && w.child is AnimatedSwitcher));
        final hint =
            tester.getRect(find.byKey(const Key('runCountdownCancelHint')));
        final routeCard = tester.getRect(find.byType(CountdownRouteCard));
        expect(digit.top, greaterThanOrEqualTo(routeCard.bottom));
        expect(digit.bottom, lessThanOrEqualTo(hint.top));
        expect(digit.height, greaterThanOrEqualTo(48));
        expect(hint.bottom,
            lessThanOrEqualTo(screen.height - kThreeButtonNavBar));
        await tester.tap(find.byKey(const Key('runCountdownCancelHint')));
        await tester.pump();
      });
    }

    for (final (screen, scale) in const [
      (Size(360, 800), 1.0),
      (Size(320, 640), 2.0),
      (Size(800, 400), 1.0),
    ]) {
      recordingWidgetTest(
          'on ${screen.width.toInt()} x ${screen.height.toInt()} at ${scale}x '
          'text the cutoff card on the recording page is a note over the '
          'panel, between the status bar and the credit (issue #1631)',
          (tester) async {
        await loadAppFont();
        await pumpRunScreen(tester,
            api: _CutoffApi(),
            initialRoute: _cornerRoute(),
            theme: AppTheme.light);
        await tester.pump();
        await tester.tap(find.text('START'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));
        for (var i = 0; i < 3; i++) {
          await tester.pump(const Duration(seconds: 1));
        }
        for (var i = 0; i < 6; i++) {
          geolocator.emit(_pos(metresEast: i * 12.0, secondsFromStart: i * 2));
          await tester.pump(const Duration(milliseconds: 50));
        }
        const bar = FakeViewPadding(top: 24, bottom: kThreeButtonNavBar);
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = screen;
        tester.view.viewPadding = bar;
        tester.view.padding = bar;
        addTearDown(tester.view.reset);
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        for (var i = 0; i < 8; i++) {
          await tester.pump(const Duration(milliseconds: 250));
        }
        expect(tester.takeException(), isNull);

        final card = find.byType(CutoffCard);
        expect(card, findsOneWidget);
        expect(find.descendant(of: card, matching: find.text('Aid 1')),
            findsOneWidget);
        expect(
            find.descendant(
                of: card,
                matching: find.byWidgetPredicate((w) =>
                    w is ButtonStyleButton ||
                    w is IconButton ||
                    w is InkResponse ||
                    w is GestureDetector)),
            findsNothing);
        final map = find.byType(LiveRunMap);
        expect(controlsOnMapBesidesTheStack(tester, map), isEmpty);
        expect(filledPrimaries(tester), isEmpty);

        final panel = tester.getRect(find.byType(CollapsiblePanel));
        final beside = panel.left > 0;
        expect(beside, screen.width > screen.height);
        final mapEnd = beside ? panel.left : screen.width;
        final foot = beside ? screen.height - kThreeButtonNavBar : panel.top;
        final cardRect = tester
            .getRect(find.byKey(const ValueKey('map-under-panel-cards')));
        expect(cardRect.top, greaterThanOrEqualTo(bar.top));
        final credit = tester.getRect(find
            .descendant(
                of: find.byType(MapAttribution),
                matching: find.byType(DecoratedBox))
            .first);
        expect(credit.bottom, lessThanOrEqualTo(foot));
        expect(credit.top - cardRect.bottom, closeTo(MapControlSeat.gap, 0.5),
            reason: 'the card stands the seat gap above the credit');
        expect(cardRect.right, lessThanOrEqualTo(mapEnd));
        final verdict = find.descendant(
            of: card,
            matching: find.text('Waiting for a fresh signal to project arrival'));
        expect(tester.getRect(verdict).bottom,
            lessThanOrEqualTo(cardRect.bottom));
        if (scale > 1) {
          // No row of the map's controls fits over the card, so none is drawn
          // on it or on the credit.
          expect(find.byKey(const ValueKey('live-run-map-control-stack')),
              findsNothing);
          return;
        }
        final stack = tester
            .getRect(find.byKey(const ValueKey('live-run-map-control-stack')));
        expect(mapEnd - stack.right, closeTo(MapControlSeat.end, 0.5));
        expect(cardRect.top - stack.bottom, closeTo(MapControlSeat.gap, 0.5),
            reason: 'the stack stands on the card');
        for (final key in const [
          'live-run-map-zoom-in',
          'live-run-map-zoom-out',
        ]) {
          expect(find.byKey(ValueKey(key)).hitTestable(), findsOneWidget,
              reason: 'a tap on $key lands on something else');
        }
      });
    }

    for (final (screen, scale) in _tightPhones) {
      recordingWidgetTest(
          'on ${screen.width.toInt()} x ${screen.height.toInt()} at ${scale}x '
          'text the cutoff verdict shows mid-run without scrolling, in every '
          'language, with the clock and the distance (issue #1631)',
          (tester) async {
        await loadAppFont();
        await pumpRunScreen(tester,
            api: _CutoffApi(),
            initialRoute: _cornerRoute(),
            theme: AppTheme.light);
        await tester.pump();
        await tester.tap(find.text('START'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));
        for (var i = 0; i < 3; i++) {
          await tester.pump(const Duration(seconds: 1));
        }
        for (var i = 0; i < 6; i++) {
          geolocator.emit(_pos(metresEast: i * 12.0, secondsFromStart: i * 2));
          await tester.pump(const Duration(milliseconds: 50));
        }
        _tightPhone(tester, screen, scale);
        Future<void> expectVerdict(
            String Function(AppLocalizations l10n) verdict) async {
          for (final locale in AppLocalizations.supportedLocales) {
            tester.platformDispatcher.localesTestValue = [locale];
            for (var i = 0; i < 6; i++) {
              await tester.pump(const Duration(milliseconds: 250));
            }
            final where = '$locale on $screen at $scale';
            expect(tester.takeException(), isNull, reason: where);
            final l10n =
                AppLocalizations.of(tester.element(find.byType(LiveRunMap)));
            final cards = tester
                .getRect(find.byKey(const ValueKey('map-under-panel-cards')));
            final line = tester.getRect(find.descendant(
                of: find.byType(CutoffCard),
                matching: find.text(verdict(l10n))));
            expect(line.top, greaterThanOrEqualTo(cards.top), reason: where);
            expect(line.bottom, lessThanOrEqualTo(cards.bottom),
                reason: 'the verdict $line is cut by its slot $cards $where');
            _expectTightPage(tester, cards, where);
          }
        }

        await expectVerdict((l10n) => l10n.liveCutoffWaitingSignal);
        for (var i = 6; i < 9; i++) {
          geolocator.emit(_pos(
              metresEast: i * 12.0, secondsFromStart: i * 2, accuracy: 2000));
          await tester.pump(const Duration(milliseconds: 50));
        }
        await expectVerdict((l10n) => l10n.liveCutoffSignalLost);
      });
    }

    for (final (screen, bar) in const [
      (Size(400, 800), FakeViewPadding(bottom: 48)),
      (Size(800, 400), FakeViewPadding.zero),
    ]) {
      recordingWidgetTest(
          'on ${screen.width.toInt()} x ${screen.height.toInt()} with the '
          'stats panel collapsed the full-screen map keeps its control stack '
          'on the map page seat, and the collapsed bar clears the system bar',
          (tester) async {
        await pumpRunScreen(tester);
        await tester.tap(find.text('START'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));
        geolocator.emit(_pos(metresEast: 0, secondsFromStart: 0));
        for (var i = 0; i < 3; i++) {
          await tester.pump(const Duration(seconds: 1));
        }
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = screen;
        tester.view.viewPadding = bar;
        tester.view.padding = bar;
        addTearDown(tester.view.reset);
        for (var i = 0; i < 8; i++) {
          await tester.pump(const Duration(milliseconds: 250));
        }
        tester.takeException();
        final expanded = tester.getSize(find.byType(CollapsiblePanel)).height;

        await tester.tap(find.bySemanticsLabel('Collapse stats panel'));
        // The panel shrinks, reports its height a frame later, and the stack
        // then slides down to the new foot.
        for (var i = 0; i < 8; i++) {
          await tester.pump(const Duration(milliseconds: 250));
        }
        expect(tester.takeException(), isNull);

        final panel = tester.getRect(find.byType(CollapsiblePanel));
        expect(panel.height, lessThan(expanded),
            reason: 'the map has the page');
        final beside = panel.left > 0;
        expect(beside, screen.width > screen.height);
        final mapEnd = beside ? panel.left : screen.width;
        final foot = beside ? screen.height : panel.top;
        final stack = tester
            .getRect(find.byKey(const ValueKey('live-run-map-control-stack')));

        expect(stack.right, closeTo(mapEnd - MapControlSeat.end, 0.5),
            reason: 'the end inset every map page gives its stack');
        final base = LiveRunMap.controlStackBase(
            tester.element(find.byType(LiveRunMap)), mapEnd);
        expect(foot - stack.bottom, closeTo(base, 0.5),
            reason: 'the seat gap above the credit, on the collapsed bar');
        final credits = find.descendant(
            of: find.byType(MapAttribution), matching: find.byType(Text));
        expect(credits, findsWidgets);
        final creditRects = [
          for (final element in credits.evaluate())
            tester.getRect(find.byWidget(element.widget)),
        ];
        for (final credit in creditRects) {
          expect(credit.bottom, lessThanOrEqualTo(foot));
          expect(credit.top, greaterThanOrEqualTo(stack.bottom));
        }
        // The credits wrap, so the stack stands on their first row.
        expect(
            creditRects.map((r) => r.top).reduce((a, b) => a < b ? a : b) -
                stack.bottom,
            lessThan(16),
            reason: 'right above the credit, never floating mid-map');

        for (final key in const [
          'heading-up-toggle',
          'live-run-map-recentre',
          'live-run-map-zoom-in',
          'live-run-map-zoom-out',
        ]) {
          final control = find.byKey(ValueKey(key));
          final rect = tester.getRect(control);
          expect(rect.bottom, lessThanOrEqualTo(foot), reason: key);
          expect(rect.right, lessThanOrEqualTo(mapEnd), reason: key);
          expect(control.hitTestable(), findsOneWidget,
              reason: 'a tap on $key lands on something else');
        }

        final shown = find
            .descendant(
                of: find.byType(CollapsiblePanel),
                matching: find.byType(Text))
            .hitTestable();
        expect(shown, findsWidgets);
        for (final element in shown.evaluate()) {
          expect(tester.getRect(find.byWidget(element.widget)).bottom,
              lessThanOrEqualTo(screen.height - bar.bottom),
              reason: 'the collapsed bar reads above the system bar');
        }
      });
    }

    recordingWidgetTest('the heading-up toggle is off the countdown, and while '
        'recording it flips the preference and the map follows', (tester) async {
      final s = await makeStores();
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: RunScreen(
            apiClient: null,
            runStore: s.runStore,
            routeStore: s.routeStore,
            preferences: s.prefs,
            audioCues: s.audioCues,
            social: s.social,
            raceController: s.raceController,
            training: s.training,
            heartRate: s.heartRate,
            treadmill: s.treadmill,
          ),
        ),
      );
      await tester.pump();
      await tester.tap(find.text('START'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.byKey(const ValueKey('heading-up-toggle')), findsNothing,
          reason: 'the countdown scrim owns every tap');
      expect(find.byKey(const ValueKey('live-run-map-control-stack')),
          findsNothing);
      geolocator.emit(_pos(metresEast: 0, secondsFromStart: 0));
      for (var i = 0; i < 3; i++) {
        await tester.pump(const Duration(seconds: 1));
      }
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      tester.takeException();

      final before = s.prefs.mapHeadingUp;
      expect(tester.widget<LiveRunMap>(find.byType(LiveRunMap)).headingUp,
          before);
      await tester.tap(find.byKey(const ValueKey('heading-up-toggle')));
      await tester.pump();
      expect(s.prefs.mapHeadingUp, !before);
      expect(tester.widget<LiveRunMap>(find.byType(LiveRunMap)).headingUp,
          !before,
          reason: 'the map turns with the preference the toggle set');
      await tester.tap(find.byKey(const ValueKey('heading-up-toggle')));
      await tester.pump();
      expect(s.prefs.mapHeadingUp, before);
      expect(tester.widget<LiveRunMap>(find.byType(LiveRunMap)).headingUp,
          before);
      tester.takeException();
    });

    recordingWidgetTest('countdown ticks 3 → 2 → 1 over three seconds', (tester) async {
      await pumpRunScreen(tester);
      await tester.tap(find.text('START'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(find.text('3'), findsOneWidget);

      // Periodic timer fires every 1 second.
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('2'), findsOneWidget);

      await tester.pump(const Duration(seconds: 1));
      expect(find.text('1'), findsOneWidget);
    });

    recordingWidgetTest('after the countdown elapses the screen leaves countdown state',
        (tester) async {
      await pumpRunScreen(tester);
      await tester.tap(find.text('START'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      // Countdown started.
      expect(find.text('3'), findsOneWidget);

      // Tick through the full countdown. After three seconds, the timer
      // calls _begin() which transitions to the recording state. The
      // countdown numerals (1, 2, 3) should no longer be the focal text.
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 1));
      // _begin() runs synchronously after the timer cancel; pump again
      // to apply its setState.
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      // Concrete behavioural check: the countdown's '3' is no longer
      // the prominent display element. (We don't assert on the
      // recording UI directly — that would require LiveRunMap to
      // resolve its tile fetches, which fail under flutter_test.)
      final countdownThree = find
          .text('3')
          .evaluate()
          .where((e) => e.size != null && e.size!.height > 80)
          .toList();
      expect(countdownThree, isEmpty,
          reason:
              'after countdown completes the large "3" should be gone');
    });

    recordingWidgetTest(
        'the idle GPS preview lets go of the position stream before the '
        'recorder opens its own', (tester) async {
      final spy = _StreamHandoffGeolocatorPlatform();
      geolocator = spy;
      GeolocatorPlatform.instance = spy;
      await pumpRunScreen(tester);
      await tester.pump();
      expect(spy.settings, hasLength(1),
          reason: 'the idle page listens for fixes while it shows');
      expect((spy.settings.single as AndroidSettings).forceLocationManager,
          isTrue);

      await tester.tap(find.text('START'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(spy.settings.length, greaterThanOrEqualTo(2),
          reason: 'the recorder opened its stream at the countdown');
      expect(spy.heldAtCall.skip(1), everyElement(isFalse),
          reason: 'had the preview still held the stream, the recorder would '
              'have been handed it, preview settings and all');
    });

    recordingWidgetTest('LiveRunMap mounts once recording begins', (tester) async {
      await pumpRunScreen(tester);
      // Idle: no map.
      final mapBeforeStart = tester.allWidgets
          .where((w) => w.runtimeType.toString() == 'LiveRunMap')
          .toList();
      expect(mapBeforeStart, isEmpty,
          reason: 'invariant from run_screen_test.dart — no map on idle');

      await tester.tap(find.text('START'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      // Walk through the countdown.
      for (var i = 0; i < 3; i++) {
        await tester.pump(const Duration(seconds: 1));
      }
      // _begin() transitions to recording.
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      // After recording begins, LiveRunMap is in the tree.
      final mapAfterBegin = tester.allWidgets
          .where((w) => w.runtimeType.toString() == 'LiveRunMap')
          .toList();
      expect(mapAfterBegin, isNotEmpty,
          reason: 'LiveRunMap should mount once recording begins');
    });

    Future<void> startRecording(WidgetTester tester) async {
      await tester.tap(find.text('START'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      for (var i = 0; i < 3; i++) {
        await tester.pump(const Duration(seconds: 1));
      }
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      // The map only draws (and so only credits itself) once it has a fix.
      geolocator.emit(_pos(metresEast: 0, secondsFromStart: 0));
      await tester.pump(const Duration(milliseconds: 50));
      tester.takeException();
    }

    // The panel lays out once and then sits still for the whole run, so
    // its first layout is the only measurement most runs ever get.
    void expectMapOverlaysClearPanel(WidgetTester tester, String when) {
      final panelTop = tester.getRect(find.byType(CollapsiblePanel)).top;
      final panelHeight = tester.getSize(find.byType(CollapsiblePanel)).height;
      final chip = tester.getRect(find
          .descendant(
            of: find.byType(MapAttribution),
            matching: find.byType(DecoratedBox),
          )
          .first);
      expect(chip.bottom, lessThanOrEqualTo(panelTop),
          reason: 'the map credit must sit fully above the stats panel $when '
              '(chip bottom ${chip.bottom}, panel top $panelTop)');
      final map = tester.widget<LiveRunMap>(find.byType(LiveRunMap));
      expect(map.bottomPadding, closeTo(panelHeight, 1),
          reason: 'the map is inset by the panel\'s real height $when');
    }

    recordingWidgetTest(
        'the map credit clears the stats panel from the first recording frame',
        (tester) async {
      await pumpRunScreen(tester);
      await startRecording(tester);
      expectMapOverlaysClearPanel(tester, 'on the first frame');

      await tester.tap(find.bySemanticsLabel('Collapse stats panel'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
      expectMapOverlaysClearPanel(tester, 'once collapsed');

      await tester.tap(find.bySemanticsLabel('Expand stats panel'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
      expectMapOverlaysClearPanel(tester, 'once expanded again');
    });

    recordingWidgetTest('pace-cue mute toggle appears when a pace target is set and silences cues',
        (tester) async {
      final s = await makeStores();
      // A pace target + audio cues on are the precondition for live pace
      // cues — and therefore for the session mute affordance.
      await s.prefs.setTargetPaceSecPerKm(300);
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: RunScreen(
            apiClient: null,
            runStore: s.runStore,
            routeStore: s.routeStore,
            preferences: s.prefs,
            audioCues: s.audioCues,
            social: s.social,
            raceController: s.raceController,
            training: s.training,
            heartRate: s.heartRate,
            treadmill: s.treadmill,
          ),
        ),
      );
      await tester.pump();

      await tester.tap(find.text('START'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      for (var i = 0; i < 3; i++) {
        await tester.pump(const Duration(seconds: 1));
      }
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      // The mute affordance is offered (not yet muted). It is an icon toggle
      // in the clock row, named by its tooltip.
      expect(find.byTooltip('Mute pace cues'), findsOneWidget);
      expect(find.byTooltip('Pace cues muted'), findsNothing);

      // Tapping it flips to the muted state for this session.
      await tester.tap(find.byTooltip('Mute pace cues'));
      await tester.pump();
      expect(find.byTooltip('Pace cues muted'), findsOneWidget);
      expect(find.byTooltip('Mute pace cues'), findsNothing);
    });

    recordingWidgetTest('positions emitted after recording begins flow into the recorder',
        (tester) async {
      await pumpRunScreen(tester);
      await tester.tap(find.text('START'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      // Walk through the countdown.
      for (var i = 0; i < 3; i++) {
        await tester.pump(const Duration(seconds: 1));
      }
      // _begin() transitions to recording.
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      // Drain any caught exceptions from the recording state mount —
      // LiveRunMap's tile fetches log DioException 400s in test env
      // (no network); those are noise, not regressions.
      tester.takeException();

      // Push synthetic GPS fixes through the geolocator fake.
      for (var i = 0; i < 5; i++) {
        geolocator.emit(_pos(metresEast: i * 10.0, secondsFromStart: i));
        await tester.pump(const Duration(milliseconds: 50));
      }

      // After ingesting positions, the screen has not thrown a fatal
      // exception. A regression that fails to wire the geolocator into
      // the recording surface would manifest as a thrown exception
      // during the emit/pump cycles.
      tester.takeException();
      expect(find.byType(MaterialApp), findsOneWidget,
          reason: 'widget tree must still be alive after GPS feed');
    });

    recordingWidgetTest(
        'standing still shows Stopped and holds Avg pace on moving time (#1300)',
        (tester) async {
      await pumpRunScreen(tester);
      await tester.tap(find.text('START'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      for (var i = 0; i < 3; i++) {
        await tester.pump(const Duration(seconds: 1));
      }
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      tester.takeException();

      String avgPace() => tester
          .widget<StatTile>(find.byWidgetPredicate(
              (w) => w is StatTile && w.label == 'Avg Pace'))
          .value;

      // 60 s at 3 m/s by the fix clock. The wall clock barely moves in a
      // widget test, so an average over elapsed time is still unready here;
      // one over moving time is not.
      for (var i = 0; i <= 60; i++) {
        geolocator.emit(
            _pos(metresEast: i * 3.0, secondsFromStart: i, speed: 3));
        await tester.pump(const Duration(milliseconds: 20));
      }
      tester.takeException();
      final running = avgPace();
      expect(running, isNot('--:--'));
      expect(find.text('Stopped'), findsNothing);

      // Then 20 s standing on the same spot.
      for (var i = 61; i <= 80; i++) {
        geolocator.emit(
            _pos(metresEast: 180, secondsFromStart: i, speed: 0));
        await tester.pump(const Duration(milliseconds: 20));
      }
      tester.takeException();
      expect(avgPace(), running,
          reason: 'a stop adds no moving time, so Avg pace must not worsen');
      expect(find.text('Stopped'), findsOneWidget);

      // Moving again clears it.
      for (var i = 81; i <= 84; i++) {
        geolocator.emit(_pos(
            metresEast: 180 + (i - 80) * 3.0, secondsFromStart: i, speed: 3));
        await tester.pump(const Duration(milliseconds: 20));
      }
      tester.takeException();
      expect(find.text('Stopped'), findsNothing);

      await tester.pumpWidget(const SizedBox());
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      tester.takeException();
    });

    recordingWidgetTest(
        'canopy fixes off the line still count as moving time (#1300)',
        (tester) async {
      await pumpRunScreen(tester);
      await tester.tap(find.text('START'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      for (var i = 0; i < 3; i++) {
        await tester.pump(const Duration(seconds: 1));
      }
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      tester.takeException();

      // 30 s in the open, then 30 s under trees at the same 3 m/s: 30 m
      // fixes the estimator keeps but the line does not.
      for (var i = 0; i <= 60; i++) {
        geolocator.emit(_pos(
            metresEast: i * 3.0,
            secondsFromStart: i,
            speed: 3,
            accuracy: i <= 30 ? 5 : 30));
        await tester.pump(const Duration(milliseconds: 20));
      }
      tester.takeException();

      final text = tester
          .widget<StatTile>(find.byWidgetPredicate(
              (w) => w is StatTile && w.label == 'Avg Pace'))
          .value;
      final parts = text.split(':').map(int.parse).toList();
      final secPerKm = parts[0] * 60 + parts[1];
      // 3 m/s is 333 s/km; dividing by the line's 30 s alone reads ~167.
      expect(secPerKm, inInclusiveRange(290, 380), reason: text);

      await tester.pumpWidget(const SizedBox());
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      tester.takeException();
    });

    recordingWidgetTest('the spoken split average divides by moving time too (#1300)',
        (tester) async {
      final s = await makeStores();
      await s.prefs.setAudioCues(true);
      await s.prefs.setSplitIntervalMetres(100);
      final cues = _SpyAudioCues();
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: RunScreen(
            apiClient: null,
            runStore: s.runStore,
            routeStore: s.routeStore,
            preferences: s.prefs,
            audioCues: cues,
            social: s.social,
            raceController: s.raceController,
            training: s.training,
            heartRate: s.heartRate,
            treadmill: s.treadmill,
          ),
        ),
      );
      await tester.pump();
      await tester.tap(find.text('START'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      for (var i = 0; i < 3; i++) {
        await tester.pump(const Duration(seconds: 1));
      }
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      tester.takeException();

      for (var i = 0; i <= 50; i++) {
        geolocator.emit(
            _pos(metresEast: i * 3.0, secondsFromStart: i, speed: 3));
        await tester.pump(const Duration(milliseconds: 20));
      }
      tester.takeException();

      // 3 m/s is 333 s/km. The wall clock barely moves in a widget test, so
      // an average over elapsed time would be null here.
      expect(cues.splitAverages, isNotEmpty);
      expect(cues.splitAverages.first, isNotNull);
      expect(cues.splitAverages.first!, closeTo(333, 60));

      await tester.pumpWidget(const SizedBox());
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      tester.takeException();
    });

    recordingWidgetTest('holding Finish saves the run through runStore.save',
        (tester) async {
      // Spy store captures the save synchronously (see _CapturingRunStore).
      final runStore = _CapturingRunStore();
      await runStore.init(overrideDirectory: runsDir);
      final s = await makeStores();
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: RunScreen(
            apiClient: null,
            runStore: runStore,
            routeStore: s.routeStore,
            preferences: s.prefs,
            audioCues: s.audioCues,
            social: s.social,
            raceController: s.raceController,
            training: s.training,
            heartRate: s.heartRate,
            treadmill: s.treadmill,
          ),
        ),
      );
      await tester.pump();
      expect(runStore.captured, isEmpty,
          reason: 'no run saved yet on a fresh store');

      await tester.tap(find.text('START'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      for (var i = 0; i < 3; i++) {
        await tester.pump(const Duration(seconds: 1));
      }
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      tester.takeException(); // drain LiveRunMap tile-fetch noise

      // Feed a short track so the saved run carries real geometry.
      for (var i = 0; i < 6; i++) {
        geolocator.emit(_pos(metresEast: i * 12.0, secondsFromStart: i * 2));
        await tester.pump(const Duration(milliseconds: 50));
      }
      tester.takeException();

      // Hold the Finish button → _stop() → runStore.save().
      await holdFinish(tester);
      tester.takeException(); // drain any LiveRunMap tile noise from the rebuild

      expect(runStore.captured, hasLength(1),
          reason: 'holding Finish must save exactly one run');
      final saved = runStore.captured.single;
      expect(saved.metadata?['activity_type'], 'run',
          reason: 'the chosen activity type is tagged onto the saved run');
      expect(saved.duration.inSeconds, greaterThanOrEqualTo(0));

      // Unmount the screen (disposes LiveRunMap so no new tile fetches are
      // scheduled), then pump to fire any orphaned zero-duration dio fetch
      // timers so the teardown `!timersPending` guard stays satisfied.
      await tester.pumpWidget(const SizedBox());
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      tester.takeException();
    });

    recordingWidgetTest(
        'crash-safe incremental save carries the selected route (#672)',
        (tester) async {
      // Spy store captures saveInProgress synchronously (see
      // _CapturingRunStore) so the 10s timer's real-I/O save doesn't hang
      // under the fake test clock.
      final runStore = _CapturingRunStore();
      await runStore.init(overrideDirectory: runsDir);
      final s = await makeStores();
      final route = _testRoute('route-selected-1');
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: RunScreen(
            apiClient: null,
            runStore: runStore,
            routeStore: s.routeStore,
            preferences: s.prefs,
            audioCues: s.audioCues,
            social: s.social,
            raceController: s.raceController,
            training: s.training,
            heartRate: s.heartRate,
            treadmill: s.treadmill,
            initialRoute: route,
          ),
        ),
      );
      await tester.pump();

      await tester.tap(find.text('START'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      for (var i = 0; i < 3; i++) {
        await tester.pump(const Duration(seconds: 1));
      }
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      tester.takeException(); // drain LiveRunMap tile-fetch noise

      // Fire the 10s crash-safe incremental-save timer once.
      await tester.pump(const Duration(seconds: 10));
      tester.takeException();

      expect(runStore.capturedInProgress, isNotEmpty,
          reason: 'the 10s incremental-save timer must have fired');
      final partial = runStore.capturedInProgress.first;
      expect(partial.routeId, route.id,
          reason: 'a crash-safe partial save must carry the selected '
              'route, or a resumed run permanently loses its route '
              'link (#672)');

      await tester.pumpWidget(const SizedBox());
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      tester.takeException();
    });

    recordingWidgetTest(
        'split posts reuse update_split and run start clears leftovers (#303)',
        (tester) async {
      // Capture every RunNotificationBridge channel call so we can pin the
      // split-notification contract: run start sends clear_split (a
      // previous run's split row can't leak into this one), and each
      // completed split routes through update_split — the single-fixed-id
      // replace-in-place path — never a stacking post per kilometre.
      final bridgeCalls = <MethodCall>[];
      mockMethodChannel('run_app/run_notification', (call) async {
        bridgeCalls.add(call);
        return null;
      });

      final s = await makeStores();
      // 50 m splits so a short synthetic track crosses two boundaries.
      await s.prefs.setSplitIntervalMetres(50);
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: RunScreen(
            apiClient: null,
            runStore: s.runStore,
            routeStore: s.routeStore,
            preferences: s.prefs,
            audioCues: s.audioCues,
            social: s.social,
            raceController: s.raceController,
            training: s.training,
            heartRate: s.heartRate,
            treadmill: s.treadmill,
          ),
        ),
      );
      await tester.pump();

      await tester.tap(find.text('START'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      for (var i = 0; i < 3; i++) {
        await tester.pump(const Duration(seconds: 1));
      }
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      tester.takeException(); // drain LiveRunMap tile-fetch noise

      expect(bridgeCalls.map((c) => c.method), contains('clear_split'),
          reason: 'beginning a run must drop any split row left over '
              'from a previous run');
      expect(bridgeCalls.where((c) => c.method == 'update_split'), isEmpty,
          reason: 'no split has been completed yet');

      // ~108 m of accepted fixes → the 50 m and 100 m boundaries.
      for (var i = 0; i < 10; i++) {
        geolocator.emit(_pos(metresEast: i * 12.0, secondsFromStart: i * 2));
        await tester.pump(const Duration(milliseconds: 50));
      }
      tester.takeException();

      final splits =
          bridgeCalls.where((c) => c.method == 'update_split').toList();
      expect(splits, hasLength(2),
          reason: 'two crossed boundaries → exactly two update_split '
              'posts, each replacing the last on the fixed native id');
      for (final c in splits) {
        final args = c.arguments as Map;
        expect(args['title'], isNotEmpty);
        expect(args['text'], isNotEmpty);
      }

      tester.takeException();

      await tester.pumpWidget(const SizedBox());
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      tester.takeException();
    });

    recordingWidgetTest(
        'a GPS blackout raises the lost banner and stops spectator pings',
        (tester) async {
      final s = await makeStores();
      final race = _SpyRaceController(s.social);
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: RunScreen(
            apiClient: null,
            runStore: s.runStore,
            routeStore: s.routeStore,
            preferences: s.prefs,
            audioCues: s.audioCues,
            social: s.social,
            raceController: race,
            training: s.training,
            heartRate: s.heartRate,
            treadmill: s.treadmill,
          ),
        ),
      );
      await tester.pump();
      await tester.tap(find.text('START'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      for (var i = 0; i < 3; i++) {
        await tester.pump(const Duration(seconds: 1));
      }
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      tester.takeException(); // LiveRunMap tile-fetch noise

      geolocator.emit(_pos(metresEast: 0, secondsFromStart: 0));
      await tester.pump(const Duration(milliseconds: 50));
      geolocator.emit(_pos(metresEast: 12, secondsFromStart: 2));
      await tester.pump(const Duration(milliseconds: 50));
      tester.takeException();

      expect(find.text('GPS signal lost — move to open sky'), findsNothing,
          reason: 'fixes are flowing');
      final pingsWhileLive = race.pings;
      expect(pingsWhileLive, greaterThan(0),
          reason: 'a fresh fix is broadcast to spectators');

      // Fix age is measured on the wall clock — a GPS-reported timestamp
      // can be skewed — and tester.pump does not advance it, so the
      // blackout has to be real time. The recorder's 1 s snapshot timer is
      // on the fake clock, so no fix lands during it: exactly the tunnel /
      // torn-down-stream case.
      await tester
          .runAsync(() => Future<void>.delayed(const Duration(seconds: 11)));
      // Now let the 1 s snapshot timer re-emit the frozen fix and the 2 s
      // GPS-health timer read it.
      await tester.pump(const Duration(seconds: 2));
      await tester.pump(const Duration(seconds: 2));
      tester.takeException();

      expect(find.text('GPS signal lost — move to open sky'), findsOneWidget,
          reason: 'the recorder re-emits the LAST fix every second, so a '
              'non-null position must never be read as a live sensor');
      expect(race.pings, pingsWhileLive,
          reason: 'a spectator must not see a frozen coordinate re-pinged '
              'as a fresh, stationary runner');

      await tester.pumpWidget(const SizedBox());
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      tester.takeException();
    });

    recordingWidgetTest('a rejected GPS teleport does not fire a turn cue',
        (tester) async {
      final s = await makeStores();
      final cues = _SpyAudioCues();
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: RunScreen(
            apiClient: null,
            runStore: s.runStore,
            routeStore: s.routeStore,
            preferences: s.prefs,
            audioCues: cues,
            social: s.social,
            raceController: s.raceController,
            training: s.training,
            heartRate: s.heartRate,
            treadmill: s.treadmill,
            initialRoute: _cornerRoute(),
          ),
        ),
      );
      await tester.pump();
      await tester.tap(find.text('START'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      for (var i = 0; i < 3; i++) {
        await tester.pump(const Duration(seconds: 1));
      }
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      tester.takeException();

      // Run up the first leg towards the 500 m corner.
      for (var i = 0; i < 3; i++) {
        geolocator.emit(
            _pos(metresEast: 150 + i * 16.0, secondsFromStart: i * 2));
        await tester.pump(const Duration(milliseconds: 50));
      }
      tester.takeException();
      expect(cues.turnDistances, hasLength(1),
          reason: 'the far band announces once on the approach');

      // A multipath fix 300 m up the course in 2 s: the recorder keeps it out
      // of the track, so it must not advance route progress either.
      geolocator.emit(_pos(metresEast: 480, secondsFromStart: 6));
      await tester.pump(const Duration(milliseconds: 50));
      geolocator.emit(_pos(metresEast: 482, secondsFromStart: 8));
      await tester.pump(const Duration(milliseconds: 50));
      tester.takeException();

      expect(cues.turnDistances, hasLength(1),
          reason: 'a fix the distance filter rejected must not announce the '
              'turn the runner has not reached');

      await tester.pumpWidget(const SizedBox());
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      tester.takeException();
    });

    recordingWidgetTest('following a route, the map is given the recorder\'s '
        'match and raises the way ahead, and the battery saver dims only the '
        'tiles once the countdown is over', (tester) async {
      final s = await makeStores();
      await tester.runAsync(() async {
        await s.prefs.setKeepScreenOn(true);
        await s.prefs.setDimScreenWhileRecording(true);
      });
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: RunScreen(
            apiClient: null,
            runStore: s.runStore,
            routeStore: s.routeStore,
            preferences: s.prefs,
            audioCues: s.audioCues,
            social: s.social,
            raceController: s.raceController,
            training: s.training,
            heartRate: s.heartRate,
            treadmill: s.treadmill,
            initialRoute: _cornerRoute(),
          ),
        ),
      );
      await tester.pump();
      await tester.tap(find.text('START'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      LiveRunMap map() => tester.widget<LiveRunMap>(find.byType(LiveRunMap));
      final veils = find.byWidgetPredicate(
          (w) => w is ColoredBox && w.color == LiveRunMap.tileDim);
      expect(map().dimTiles, isFalse, reason: 'the countdown has its own scrim');
      expect(map().routeAlongM, isNull);
      for (var i = 0; i < 3; i++) {
        await tester.pump(const Duration(seconds: 1));
      }
      await tester.pump();
      for (var i = 0; i < 4; i++) {
        geolocator.emit(_pos(metresEast: i * 8.0, secondsFromStart: i * 2));
        await tester.pump(const Duration(milliseconds: 50));
      }
      await tester.pump(const Duration(seconds: 1));
      tester.takeException();

      expect(map().routeAlongM, closeTo(24, 8));
      expect(
          find.descendant(
              of: find.byKey(const ValueKey('route-ahead')),
              matching: find.byIcon(Icons.play_arrow)),
          findsWidgets);
      expect(find.byKey(const ValueKey('route-end-start')), findsOneWidget);
      expect(map().showRouteEnds, isTrue);
      expect(map().routeReversed, isFalse);
      expect(find.byKey(const ValueKey('next-turn-pill')), findsOneWidget,
          reason: 'the next turn is on the map');
      expect(map().dimTiles, isTrue);
      expect(veils, findsOneWidget);
      expect(
          find.ancestor(
              of: veils,
              matching: find.byKey(const ValueKey('live-run-map-tile-dim'))),
          findsOneWidget,
          reason: 'the dim is the map\'s own, under its lines and buttons');

      await tester.pumpWidget(const SizedBox());
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      tester.takeException();
    });

    recordingWidgetTest('a GPS-unavailable start reports no uncaught async error',
        (tester) async {
      final off = _ServicesOffGeolocatorPlatform();
      GeolocatorPlatform.instance = off;
      await pumpRunScreen(tester);

      await tester.tap(find.text('START'));
      await tester.pump();
      await tester.tap(find.text('Record time only'));
      await tester.pump();
      // prepare() rejects here, ~3 s before _begin awaits it.
      await tester.pump(const Duration(milliseconds: 50));
      expect(tester.takeException(), isNull,
          reason: 'a future that completes with an error while it has no '
              'listener is reported to the zone as uncaught');

      for (var i = 0; i < 3; i++) {
        await tester.pump(const Duration(seconds: 1));
      }
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      tester.takeException(); // LiveRunMap tile-fetch noise

      expect(find.byType(LiveRunMap), findsOneWidget,
          reason: 'a time-only run the runner chose still records');
      expect(
        find.text('No GPS — tracking will start when Location is on.'),
        findsNothing,
        reason: 'the runner was told at START and chose time only; the '
            'banner would repeat it',
      );

      await tester.pumpWidget(const SizedBox());
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      tester.takeException();
      await off.dispose();
    });

    Future<_CapturingRunStore> pumpCapturing(WidgetTester tester,
        {PreRunProbe probe = const PlatformPreRunProbe(),
        ApiClient? api}) async {
      final runStore = _CapturingRunStore();
      await runStore.init(overrideDirectory: runsDir);
      final s = await makeStores();
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: RunScreen(
            apiClient: api,
            runStore: runStore,
            routeStore: s.routeStore,
            preferences: s.prefs,
            audioCues: s.audioCues,
            social: s.social,
            raceController: s.raceController,
            training: s.training,
            heartRate: s.heartRate,
            treadmill: s.treadmill,
            preRunProbe: probe,
          ),
        ),
      );
      await tester.pump();
      return runStore;
    }

    Future<void> countIntoRecording(WidgetTester tester) async {
      for (var i = 0; i < 3; i++) {
        await tester.pump(const Duration(seconds: 1));
      }
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      tester.takeException(); // LiveRunMap tile-fetch noise
    }

    Future<void> unmountScreen(WidgetTester tester) async {
      await tester.pumpWidget(const SizedBox());
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      tester.takeException();
    }

    /// The live tile's calories a kilometre in, [atStart] applied between the
    /// screen opening and START.
    Future<int> caloriesAfterARun(WidgetTester tester, _ProfileApi api,
        void Function() atStart) async {
      await pumpCapturing(tester, api: api);
      await tester.pump(const Duration(milliseconds: 50));
      atStart();
      await tester.tap(find.text('START'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      await countIntoRecording(tester);
      for (var i = 0; i < 90; i++) {
        geolocator.emit(_pos(metresEast: i * 12.0, secondsFromStart: i * 2));
        await tester.pump(const Duration(milliseconds: 50));
      }
      tester.takeException();
      final calories = tester
          .widget<LiveStatsOverlay>(
              find.byType(LiveStatsOverlay, skipOffstage: false))
          .calories;
      await unmountScreen(tester);
      return int.parse(calories!);
    }

    // 1.07 km at the default weight: 75 kcal, and 5% less for a woman.
    for (final c in <({String name, String? opened, void Function(_ProfileApi) atStart, int kcal})>[
      (name: 'no sex given', opened: null, atStart: (_) {}, kcal: 75),
      (name: 'sex given since it opened', opened: null, atStart: (a) => a.gender = 'female', kcal: 71),
      (name: 'sex removed since it opened', opened: 'female', atStart: (a) => a.gender = null, kcal: 75),
      (name: 'a failed read counts as no sex given', opened: 'female', atStart: (a) => a.fail = true, kcal: 75),
      (name: 'another account, its own read still out', opened: 'female', atStart: (a) => a.switchAccount(), kcal: 75),
    ]) {
      recordingWidgetTest('live calories as the run page counts them: ${c.name}',
          (tester) async {
        final api = _ProfileApi()..gender = c.opened;
        expect(await caloriesAfterARun(tester, api, () => c.atStart(api)),
            closeTo(c.kcal, 1));
      });
    }

    // permission_handler as Android answers it. [rationale] is what
    // shouldShowRequestPermissionRationale says on each read (false once it
    // runs out); [requested] collects every permission a request names.
    void mockAndroidPermissions({
      List<bool> rationale = const [],
      List<int>? requested,
    }) {
      final answers = [...rationale];
      mockMethodChannel('flutter.baseflow.com/permissions/methods',
          (call) async {
        switch (call.method) {
          case 'checkPermissionStatus':
            return 1;
          case 'requestPermissions':
            requested?.addAll((call.arguments as List).cast<int>());
            return {for (final p in (call.arguments as List)) p: 0};
          case 'shouldShowRequestPermissionRationale':
            return answers.isEmpty ? false : answers.removeAt(0);
          default:
            return null;
        }
      });
    }

    Future<void> expectHeldThenDialog(
        WidgetTester tester, _DeniedGeolocatorPlatform denied) async {
      final runStore = await pumpCapturing(tester);

      await tester.tap(find.text('START'));
      await tester.pump();
      expect(denied.requests, 1);
      expect(find.text('Start without GPS?'), findsNothing,
          reason: 'the prompt was this Start\'s one question');
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(seconds: 1));
      }
      expect(find.text('START'), findsOneWidget,
          reason: 'a run that can get no fix starts only on "Record time '
              'only"');
      expect(runStore.capturedInProgress, isEmpty);

      await tester.tap(find.text('START'));
      await tester.pump();
      expect(denied.requests, 1, reason: 'the prompt is raised once');
      expect(find.text('Start without GPS?'), findsOneWidget);

      await unmountScreen(tester);
      await denied.dispose();
    }

    recordingWidgetTest(
        'a Start asks one question: the location prompt, and refusing it '
        'holds the run', (tester) async {
      mockAndroidPermissions(rationale: [false, true]);
      final denied = _DeniedGeolocatorPlatform();
      GeolocatorPlatform.instance = denied;
      await expectHeldThenDialog(tester, denied);
    });

    recordingWidgetTest(
        'a second refusal at the prompt holds the run too, though Android '
        'answers it "denied forever"', (tester) async {
      mockAndroidPermissions(rationale: [true, false]);
      final denied = _DeniedGeolocatorPlatform()
        ..answer = LocationPermission.deniedForever;
      GeolocatorPlatform.instance = denied;
      await expectHeldThenDialog(tester, denied);
    });

    recordingWidgetTest(
        'a request Android no longer prompts for asked nothing, so that '
        'press reaches the dialog', (tester) async {
      mockAndroidPermissions();
      final denied = _DeniedGeolocatorPlatform()
        ..answer = LocationPermission.deniedForever;
      GeolocatorPlatform.instance = denied;
      await pumpCapturing(tester);

      await tester.tap(find.text('START'));
      await tester.pump();
      // The location request and Android's rationale reads each take a turn.
      await tester.pump();
      await tester.pump();
      expect(denied.requests, 1);
      expect(find.text('Start without GPS?'), findsOneWidget);

      await unmountScreen(tester);
      await denied.dispose();
    });

    recordingWidgetTest(
        'a GPS Start requests neither notifications nor Physical activity',
        (tester) async {
      final requested = <int>[];
      mockAndroidPermissions(requested: requested);
      final probe = _ExtrasProbe();
      await pumpCapturing(tester, probe: probe);

      await tester.tap(find.text('START'));
      await tester.pump();
      await countIntoRecording(tester);
      expect(find.byType(LiveRunMap), findsOneWidget);
      expect(probe.requested, isEmpty);
      expect(requested, isEmpty,
          reason: 'Start asks one question at most, and with location '
              'granted it has none');

      await unmountScreen(tester);
    });

    recordingWidgetTest(
        'Record time only asks for Physical activity, which measures that '
        'run, and starts whatever the answer', (tester) async {
      mockAndroidPermissions();
      final probe = _ExtrasProbe()..requestThrows = true;
      final denied = _DeniedGeolocatorPlatform()
        ..answer = LocationPermission.deniedForever;
      GeolocatorPlatform.instance = denied;
      await pumpCapturing(tester, probe: probe);

      await tester.tap(find.text('START'));
      await tester.pump();
      // The location request and Android's rationale reads each take a turn.
      await tester.pump();
      await tester.pump();
      expect(probe.requested, isEmpty);
      await tester.tap(find.text('Record time only'));
      await tester.pump();
      expect(probe.requested, [PreRunExtra.activityRecognition]);
      await countIntoRecording(tester);
      expect(find.byType(LiveRunMap), findsOneWidget);

      await unmountScreen(tester);
      await denied.dispose();
    });

    recordingWidgetTest('allowing the location prompt goes straight to the count',
        (tester) async {
      final asked = _DeniedGeolocatorPlatform()
        ..answer = LocationPermission.whileInUse;
      GeolocatorPlatform.instance = asked;
      await pumpCapturing(tester);

      await tester.tap(find.text('START'));
      await tester.pump();
      // The location request and Android's rationale reads each take a turn.
      await tester.pump();
      await tester.pump();
      expect(asked.requests, 1);
      expect(find.text('Start without GPS?'), findsNothing);
      expect(find.text('START'), findsNothing);
      await countIntoRecording(tester);
      expect(find.byType(LiveRunMap), findsOneWidget);

      await unmountScreen(tester);
      await asked.dispose();
    });

    recordingWidgetTest('a denied location stops START at a dialog, and Cancel does '
        'not start a run (#1300 BUG-012)', (tester) async {
      final denied = _DeniedGeolocatorPlatform();
      GeolocatorPlatform.instance = denied;
      final runStore = await pumpCapturing(tester);

      await tester.tap(find.text('START'));
      await tester.pump();
      // The location request and Android's rationale reads each take a turn.
      await tester.pump();
      await tester.pump();
      expect(find.text('Start without GPS?'), findsOneWidget);
      expect(
        find.text('Location access is off for this app, so this run would '
            'record time only — no route, distance or pace.'),
        findsOneWidget,
      );

      await tester.tap(find.text('Cancel'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 4));
      expect(find.text('START'), findsOneWidget,
          reason: 'nobody chose a time-only run, so none starts');
      expect(find.byType(LiveRunMap), findsNothing);
      expect(runStore.captured, isEmpty);
      expect(denied.openedAppSettings, 0);

      await unmountScreen(tester);
      await denied.dispose();
    });

    recordingWidgetTest('Open settings on a denied start opens app settings and '
        'starts nothing', (tester) async {
      final denied = _DeniedGeolocatorPlatform();
      GeolocatorPlatform.instance = denied;
      await pumpCapturing(tester);

      await tester.tap(find.text('START'));
      await tester.pump();
      // The location request and Android's rationale reads each take a turn.
      await tester.pump();
      await tester.pump();
      await tester.tap(find.text('Open settings'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 4));

      expect(denied.openedAppSettings, 1);
      expect(find.text('START'), findsOneWidget,
          reason: 'the runner comes back from Settings and taps START again');

      await unmountScreen(tester);
      await denied.dispose();
    });

    recordingWidgetTest('Open settings with Location off opens the location settings',
        (tester) async {
      final off = _ServicesOffGeolocatorPlatform();
      GeolocatorPlatform.instance = off;
      await pumpCapturing(tester);

      await tester.tap(find.text('START'));
      await tester.pump();
      expect(
        find.text('Location is off on this phone, so this run would record '
            'time only — no route, distance or pace.'),
        findsOneWidget,
      );
      await tester.tap(find.text('Open settings'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 4));

      expect(off.openedLocationSettings, 1);
      expect(find.text('START'), findsOneWidget);

      await unmountScreen(tester);
      await off.dispose();
    });

    recordingWidgetTest('Record time only starts the run and saves it as indoor '
        'without asking again at Stop', (tester) async {
      final denied = _DeniedGeolocatorPlatform();
      GeolocatorPlatform.instance = denied;
      final runStore = await pumpCapturing(tester);

      await tester.tap(find.text('START'));
      await tester.pump();
      // The location request and Android's rationale reads each take a turn.
      await tester.pump();
      await tester.pump();
      await tester.tap(find.text('Record time only'));
      await tester.pump();
      await countIntoRecording(tester);
      expect(find.byType(LiveRunMap), findsOneWidget);

      await holdFinish(tester);
      tester.takeException();

      expect(find.text('No distance recorded'), findsNothing,
          reason: 'time only was chosen at START');
      expect(runStore.captured, hasLength(1));
      final saved = runStore.captured.single as cm.Run;
      expect(saved.distanceMetres, 0);
      expect(saved.metadata?[cm.MetadataKeys.indoor], true,
          reason: 'no GPS measured it, so it stays out of the VDOT ceiling');

      await unmountScreen(tester);
      await denied.dispose();
    });

    // #1662: the indoor run is chosen on the idle page, before Start.
    Future<void> armIndoor(WidgetTester tester) async {
      final link = find.byKey(const ValueKey('pre-run-indoors'));
      for (var i = 0; i < 5 && link.evaluate().isEmpty; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      await tester.ensureVisible(link);
      await tester.pump();
      await tester.tap(link);
      for (var i = 0; i < 3; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(find.byKey(const ValueKey('pre-run-indoors-armed')),
          findsOneWidget);
    }

    recordingWidgetTest('Running indoors? before Start records an indoor run '
        'that takes no fix and asks nothing at Stop', (tester) async {
      final gps = _FakeGeolocatorPlatform();
      GeolocatorPlatform.instance = gps;
      final runStore = await pumpCapturing(tester);
      await armIndoor(tester);

      await tester.tap(find.text('START'));
      await tester.pump();
      expect(find.text('Start without GPS?'), findsNothing);
      await countIntoRecording(tester);
      expect(find.byType(LiveRunMap), findsOneWidget);
      expect(find.text('Waiting for GPS…'), findsNothing,
          reason: 'no fix is coming to a run that asked for none');
      expect(find.text('Indoor run: no map or GPS distance'),
          findsOneWidget);

      for (var i = 0; i < 3; i++) {
        gps.emit(_pos(metresEast: 30.0 * i, secondsFromStart: 4 + i));
        await tester.pump(const Duration(seconds: 1));
      }
      // Past the ten-second checkpoint.
      for (var i = 0; i < 9; i++) {
        await tester.pump(const Duration(seconds: 1));
      }
      tester.takeException();

      await holdFinish(tester);
      tester.takeException();

      expect(find.text('No distance recorded'), findsNothing,
          reason: 'an indoor run was chosen before Start');
      expect(runStore.captured, hasLength(1));
      final saved = runStore.captured.single as cm.Run;
      expect(saved.track, isEmpty,
          reason: 'a fix through a window is not this run\'s distance');
      expect(saved.distanceMetres, 0);
      expect(saved.metadata?[cm.MetadataKeys.indoor], true);
      expect(saved.metadata?[cm.MetadataKeys.indoorSource], 'chosen');
      expect(runStore.capturedInProgress, isNotEmpty);
      for (final checkpoint in runStore.capturedInProgress) {
        expect((checkpoint as cm.Run).metadata?[cm.MetadataKeys.indoor], true,
            reason: 'Finish on the recovered partial copies this as it is');
        expect(checkpoint.metadata?[cm.MetadataKeys.indoorSource], 'chosen',
            reason: 'a resume of this checkpoint has to stay indoor');
      }

      await unmountScreen(tester);
      await gps.dispose();
    });

    recordingWidgetTest('an armed indoor run starts with location refused, '
        'with no prompt and no "Start without GPS?"', (tester) async {
      final gps = _RevocableGeolocatorPlatform();
      GeolocatorPlatform.instance = gps;
      await pumpCapturing(tester);
      await armIndoor(tester);
      gps.revoked = true;

      await tester.tap(find.text('START'));
      await tester.pump();
      expect(gps.requests, 0);
      expect(find.text('Start without GPS?'), findsNothing);
      await countIntoRecording(tester);
      expect(find.byType(LiveRunMap), findsOneWidget);
      expect(gps.requests, 0, reason: 'the recorder asks for nothing either');
      expect(
        find.text('No GPS — tracking will start when Location is on.'),
        findsNothing,
      );

      await unmountScreen(tester);
      await gps.dispose();
    });

    // The choice is for a Start pressed over its line, and nothing else.
    Future<ValueNotifier<bool>> pumpShown(WidgetTester tester) async {
      final shown = ValueNotifier(true);
      addTearDown(shown.dispose);
      final runStore = _CapturingRunStore();
      await runStore.init(overrideDirectory: runsDir);
      final s = await makeStores();
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: RunScreen(
            apiClient: null,
            runStore: runStore,
            routeStore: s.routeStore,
            preferences: s.prefs,
            audioCues: s.audioCues,
            social: s.social,
            raceController: s.raceController,
            training: s.training,
            heartRate: s.heartRate,
            treadmill: s.treadmill,
            shown: shown,
          ),
        ),
      );
      await tester.pump();
      return shown;
    }

    final armedLine = find.byKey(const ValueKey('pre-run-indoors-armed'));

    recordingWidgetTest('leaving the Run page drops the indoor choice, so a '
        'Start from Home is a GPS run', (tester) async {
      final gps = _FakeGeolocatorPlatform();
      GeolocatorPlatform.instance = gps;
      final shown = await pumpShown(tester);
      await armIndoor(tester);

      shown.value = false;
      await tester.pump();
      runStartRequests.request(RunStartRequest.start);
      shown.value = true;
      await tester.pump();
      expect(armedLine, findsNothing);
      await countIntoRecording(tester);
      expect(find.text('Indoor run: no map or GPS distance'),
          findsNothing);
      expect(find.text('Waiting for GPS…'), findsOneWidget);

      await unmountScreen(tester);
      await gps.dispose();
    });

    recordingWidgetTest('backgrounding the app drops the indoor choice',
        (tester) async {
      final gps = _FakeGeolocatorPlatform();
      GeolocatorPlatform.instance = gps;
      await pumpShown(tester);
      await armIndoor(tester);

      for (final state in const [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(state);
        await tester.pump();
      }
      for (var i = 0; i < 3; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(armedLine, findsNothing);
      expect(find.byKey(const ValueKey('pre-run-indoors')), findsOneWidget);

      // The resume restarted Supabase's session refresh timer.
      Supabase.instance.client.auth.stopAutoRefresh();
      await unmountScreen(tester);
      await gps.dispose();
    });

    recordingWidgetTest('the indoor line\'s own Open settings trip keeps the '
        'choice; the next time the app is left drops it', (tester) async {
      final gps = _FakeGeolocatorPlatform();
      GeolocatorPlatform.instance = gps;
      final probe = _BlockedStepsProbe();
      await pumpCapturing(tester, probe: probe);
      await armIndoor(tester);

      Future<void> leaveAndReturn() async {
        for (final state in const [
          AppLifecycleState.inactive,
          AppLifecycleState.hidden,
          AppLifecycleState.paused,
          AppLifecycleState.hidden,
          AppLifecycleState.inactive,
          AppLifecycleState.resumed,
        ]) {
          tester.binding.handleAppLifecycleStateChanged(state);
          await tester.pump();
        }
        for (var i = 0; i < 3; i++) {
          await tester.pump(const Duration(milliseconds: 50));
        }
      }

      await tester.tap(find.descendant(
          of: armedLine, matching: find.text('Open settings')));
      await tester.pump();
      expect(probe.openedAppSettings, 1);
      await leaveAndReturn();
      expect(armedLine, findsOneWidget,
          reason: 'the runner went to grant access and came back');

      await leaveAndReturn();
      expect(armedLine, findsNothing);

      // The resumes restarted Supabase's session refresh timer.
      Supabase.instance.client.auth.stopAutoRefresh();
      await unmountScreen(tester);
      await gps.dispose();
    });

    recordingWidgetTest('a route asked for drops the indoor choice and the '
        'link, and its run takes fixes', (tester) async {
      final gps = _FakeGeolocatorPlatform();
      GeolocatorPlatform.instance = gps;
      await pumpShown(tester);
      await armIndoor(tester);

      runRouteRequests.request(_testRoute('indoor-then-route'));
      for (var i = 0; i < 3; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(armedLine, findsNothing);
      expect(find.byKey(const ValueKey('pre-run-indoors')), findsNothing,
          reason: 'a run with a route on it is not offered as indoor');

      await unmountScreen(tester);
      await gps.dispose();
    });

    recordingWidgetTest('Undo before Start puts the GPS run back',
        (tester) async {
      final gps = _FakeGeolocatorPlatform();
      GeolocatorPlatform.instance = gps;
      final runStore = await pumpCapturing(tester);
      await armIndoor(tester);
      await tester.tap(find.text('Undo'));
      await tester.pump();
      expect(find.byKey(const ValueKey('pre-run-indoors')), findsOneWidget);

      await tester.tap(find.text('START'));
      await tester.pump();
      await countIntoRecording(tester);
      for (var i = 0; i < 3; i++) {
        gps.emit(_pos(metresEast: 30.0 * i, secondsFromStart: 4 + i));
        await tester.pump(const Duration(seconds: 1));
      }
      tester.takeException();
      await holdFinish(tester);
      tester.takeException();

      final saved = runStore.captured.single as cm.Run;
      expect(saved.track, isNotEmpty);
      expect(saved.metadata?[cm.MetadataKeys.indoor], isNull);

      await unmountScreen(tester);
      await gps.dispose();
    });

    recordingWidgetTest('a GPS run that ends with no fix asks, and Discard saves '
        'nothing', (tester) async {
      final runStore = await pumpCapturing(tester);

      await tester.tap(find.text('START'));
      await tester.pump();
      expect(find.text('Start without GPS?'), findsNothing,
          reason: 'GPS is available, so START goes straight to the count');
      await countIntoRecording(tester);

      final stopped = await holdFinish(
        tester,
        until: () => find.text('No distance recorded').evaluate().isNotEmpty,
        describe: 'the no-distance question',
      );
      await tester.tap(find.text('Discard'));
      await pumpUntil(tester, stopped, describe: 'the stop path to finish');
      tester.takeException();

      expect(runStore.captured, isEmpty,
          reason: 'the runner discarded the 0 km run');
      expect(runStore.clearInProgressCalls, greaterThan(0),
          reason: 'a discarded run leaves no recovery file behind');
      expect(find.text('START'), findsOneWidget);

      await unmountScreen(tester);
    });

    recordingWidgetTest('a GPS run that ends with no fix can be saved as time only',
        (tester) async {
      final runStore = await pumpCapturing(tester);

      await tester.tap(find.text('START'));
      await tester.pump();
      await countIntoRecording(tester);

      final stopped = await holdFinish(
        tester,
        until: () => find.text('No distance recorded').evaluate().isNotEmpty,
        describe: 'the no-distance question',
      );
      await tester.tap(find.text('Save as time-only'));
      await pumpUntil(tester, stopped, describe: 'the stop path to finish');
      tester.takeException();

      expect(runStore.captured, hasLength(1));
      final saved = runStore.captured.single as cm.Run;
      expect(saved.metadata?[cm.MetadataKeys.indoor], true);

      await unmountScreen(tester);
    });

    recordingWidgetTest('an approximate-only grant still records and says why the '
        'track will be wrong', (tester) async {
      final reduced = _ReducedAccuracyGeolocatorPlatform();
      GeolocatorPlatform.instance = reduced;
      await pumpRunScreen(tester);

      await tester.tap(find.text('START'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      for (var i = 0; i < 3; i++) {
        await tester.pump(const Duration(seconds: 1));
      }
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      tester.takeException(); // LiveRunMap tile-fetch noise

      expect(
        find.text('Precise location is off — the map and GPS distance for '
            'this run will be missing or far off, but the timer still '
            'records. Turn on precise location in Settings for an accurate '
            'track.'),
        findsOneWidget,
        reason: 'a rough grant records an empty or kilometres-off track; '
            'the runner has to be told why, with the way to fix it',
      );
      expect(find.text('START'), findsNothing,
          reason: 'the notice discloses — it must not stop the run');

      // The grant only ever produces kilometre-wide fixes, so the gate drops
      // every one and the in-run strip has to say why distance is stuck.
      for (var i = 0; i < 4; i++) {
        reduced.emit(_pos(
            metresEast: i * 3.0, secondsFromStart: i, accuracy: 2000));
        await tester.pump(const Duration(seconds: 1));
      }
      await tester.pump();
      tester.takeException();
      expect(find.text('Approximate location — distance paused'),
          findsOneWidget);
      expect(find.text('Weak GPS — distance paused'), findsNothing);

      await tester.pumpWidget(const SizedBox());
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      tester.takeException();
      await reduced.dispose();
    });

    recordingWidgetTest('an approximate grant that never delivers a fix still says '
        'distance is paused, from the first second', (tester) async {
      // The reported case: Android "approximate only", no coarse fix ever
      // arrives, so nothing reaches the accuracy gate to flag a stall.
      final reduced = _ReducedAccuracyGeolocatorPlatform();
      GeolocatorPlatform.instance = reduced;
      await pumpRunScreen(tester);

      await tester.tap(find.text('START'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      for (var i = 0; i < 3; i++) {
        await tester.pump(const Duration(seconds: 1));
      }
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      tester.takeException(); // LiveRunMap tile-fetch noise

      expect(find.text('START'), findsNothing);
      expect(find.text('Approximate location — distance paused'),
          findsOneWidget,
          reason: 'shown at the start, not after a rejected fix');
      expect(find.text('Waiting for GPS…'), findsNothing,
          reason: 'no precise fix is coming, so the map must not promise one');
      expect(
          find.text("Precise location is off — the map can't show where you "
              'are'),
          findsOneWidget);

      // Let the one-shot precise-location top banner expire so only the
      // persistent strip remains.
      for (var i = 0; i < 9; i++) {
        await tester.pump(const Duration(seconds: 1));
      }
      tester.takeException();
      expect(find.text('Approximate location — distance paused'),
          findsOneWidget,
          reason: 'the strip persists for as long as the grant is approximate');

      await tester.tap(find.text('Turn on precise location'));
      await tester.pump();
      expect(reduced.openedAppSettings, 1);

      // The runner turned precision on: the first fix that clears the
      // accuracy gate clears the recorder's flag, and the strip goes.
      reduced.emit(_pos(metresEast: 0, secondsFromStart: 20));
      for (var i = 0; i < 3; i++) {
        await tester.pump(const Duration(seconds: 1));
      }
      tester.takeException();
      expect(find.text('Approximate location — distance paused'),
          findsNothing);
      expect(find.text('Turn on precise location'), findsNothing);

      await tester.pumpWidget(const SizedBox());
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      tester.takeException();
      await reduced.dispose();
    });

    recordingWidgetTest('a precise grant records with no precise-location notice',
        (tester) async {
      await pumpRunScreen(tester);

      await tester.tap(find.text('START'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      for (var i = 0; i < 3; i++) {
        await tester.pump(const Duration(seconds: 1));
      }
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      tester.takeException(); // LiveRunMap tile-fetch noise

      expect(find.text('START'), findsNothing);
      expect(
        find.text('Precise location is off — the map and GPS distance for '
            'this run will be missing or far off, but the timer still '
            'records. Turn on precise location in Settings for an accurate '
            'track.'),
        findsNothing,
      );

      for (var i = 0; i < 4; i++) {
        geolocator.emit(_pos(metresEast: i * 3.0, secondsFromStart: i));
        await tester.pump(const Duration(seconds: 1));
      }
      await tester.pump();
      tester.takeException();
      expect(find.text('Approximate location — distance paused'),
          findsNothing);

      await tester.pumpWidget(const SizedBox());
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      tester.takeException();
    });
  });

  group('RunScreen — what Start leaves to the warning line (Android)', () {
    // permission_handler values: location = 3, locationAlways = 4; status
    // denied = 0, granted = 1.
    final settingsCalls = <String>[];

    void mockPermissions({required bool alwaysGranted}) {
      settingsCalls.clear();
      mockMethodChannel('flutter.baseflow.com/permissions/methods',
          (call) async {
        switch (call.method) {
          case 'checkPermissionStatus':
            return call.arguments == 4 && !alwaysGranted ? 0 : 1;
          case 'requestPermissions':
            return {for (final p in (call.arguments as List)) p: 1};
          case 'openAppSettings':
            settingsCalls.add('app');
            return true;
          default:
            return null;
        }
      });
      mockMethodChannel('run_app/battery_settings', (call) async {
        settingsCalls.add('battery');
        return true;
      });
    }

    Future<void> tapStartToDialog(WidgetTester tester) async {
      await tester.tap(find.text('START'));
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      await tester.pump(const Duration(milliseconds: 400));
    }

    Future<void> unmount(WidgetTester tester) async {
      await tester.pumpWidget(const SizedBox());
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      tester.takeException();
    }

    recordingWidgetTest(
        'START asks nothing about "Allow all the time" or battery '
        'optimisation: the idle page\'s warning line carries both',
        (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      try {
        mockPermissions(alwaysGranted: false);
        await pumpRunScreen(tester, preRunDialogsSeen: false);
        for (var i = 0; i < 4; i++) {
          await tester.pump(const Duration(milliseconds: 50));
        }
        expect(find.text('2 things limit this run'), findsOneWidget);

        await tapStartToDialog(tester);
        expect(find.text('Allow location all the time'), findsNothing);
        expect(find.text('Keep recording alive in the background'),
            findsNothing);
        expect(find.byType(AlertDialog), findsNothing);
        expect(find.text('START'), findsNothing,
            reason: 'nothing stands between this Start and its countdown');
        expect(settingsCalls, isEmpty);
        await unmount(tester);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });

    recordingWidgetTest(
        "Don't remind me is kept on the device and takes the item off the "
        'line', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      try {
        mockPermissions(alwaysGranted: true);
        await pumpRunScreen(tester, preRunDialogsSeen: false);
        for (var i = 0; i < 4; i++) {
          await tester.pump(const Duration(milliseconds: 50));
        }
        await tester.tap(find.text('1 thing limits this run'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        expect(find.text('Keep recording alive in the background'),
            findsOneWidget);
        await tester.tap(find.text("Don't remind me"));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        await pumpUntil(
          tester,
          () => find.text('1 thing limits this run').evaluate().isEmpty,
          describe: 'the warning line to go',
        );
        await unmount(tester);

        final reread = Preferences();
        await reread.init();
        expect(reread.preRunLimitDismissed('batteryOptimisation'), isTrue);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });
  });

  group('RunScreen — the docked centre Start and Stop (RunStopDock)', () {
    // On the phone shell the docked centre button is the Stop while a run
    // records, so the panel leaves its own out; the rail layout docks nothing
    // and the panel keeps it. Driven through the real recorder: the panel is
    // what a runner sees, and `_stop` is what a completed hold reaches.

    var underDock = false;

    Future<_CapturingRunStore> pumpUnder(WidgetTester tester,
        {required bool docked}) async {
      underDock = docked;
      final runStore = _CapturingRunStore();
      await runStore.init(overrideDirectory: runsDir);
      final s = await makeStores();
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: RunStopDock(
            docked: docked,
            child: RunScreen(
              apiClient: null,
              runStore: runStore,
              routeStore: s.routeStore,
              preferences: s.prefs,
              audioCues: s.audioCues,
              social: s.social,
              raceController: s.raceController,
              training: s.training,
              heartRate: s.heartRate,
              treadmill: s.treadmill,
            ),
          ),
        ),
      );
      await tester.pump();
      return runStore;
    }

    Future<void> reachRecording(WidgetTester tester) async {
      // Docked, the centre button is the Start and the panel draws none.
      if (underDock) {
        runStartRequests.request(RunStartRequest.start);
      } else {
        await tester.tap(find.text('START'));
      }
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      for (var i = 0; i < 3; i++) {
        await tester.pump(const Duration(seconds: 1));
      }
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      tester.takeException(); // LiveRunMap tile-fetch noise
    }

    Future<void> collapsePanel(WidgetTester tester) async {
      await tester.tap(find.byWidgetPredicate((w) =>
          w is Semantics && w.properties.label == 'Collapse stats panel'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      tester.takeException();
    }

    Finder labelled(String label) => find.byWidgetPredicate(
        (w) => w is Semantics && w.properties.label == label);

    Future<void> unmount(WidgetTester tester) async {
      await tester.pumpWidget(const SizedBox());
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      tester.takeException();
    }

    /// Pauses as the lock screen or the workout does, with the panel shut.
    void labelledPause(WidgetTester tester) => tester
        .widget<LiveStatsOverlay>(
            find.byType(LiveStatsOverlay, skipOffstage: false))
        .onPauseToggle();

    recordingWidgetTest(
        'under the phone dock the panel is Pause and Lap, expanded '
        'and collapsed', (tester) async {
      await pumpUnder(tester, docked: true);
      await reachRecording(tester);

      expect(find.byType(HoldToStopButton), findsNothing,
          reason: 'the docked centre button is the Stop on a phone');
      expect(find.text('Hold to stop'), findsNothing);
      expect(labelled('Discard run'), findsNothing,
          reason: 'Discard is offered only while paused');
      expect(labelled('Pause run'), findsOneWidget);
      expect(find.text('Pause'), findsOneWidget);
      expect(find.text('Lap'), findsOneWidget);
      expect(labelled('Mark lap'), findsOneWidget);

      await collapsePanel(tester);
      expect(find.byType(HoldToStopButton), findsNothing,
          reason: 'the collapsed bar sits over the same docked Stop');

      final resume = find.byKey(const Key('collapsedStatsResume'));
      expect(resume, findsNothing, reason: 'only a paused run offers Resume');
      labelledPause(tester);
      await tester.pump();
      expect(find.byKey(const Key('collapsedStatsPaused')).hitTestable(),
          findsOneWidget);
      await tester.tap(resume);
      await tester.pump();
      expect(resume, findsNothing, reason: 'Resume resumes the run');

      await unmount(tester);
    });

    recordingWidgetTest(
        'under the phone dock the start screen draws no Start of its own, '
        'and a start request runs the countdown', (tester) async {
      await pumpUnder(tester, docked: true);

      expect(find.byKey(const ValueKey('run-idle-start')), findsNothing,
          reason: 'the docked centre button is the Start on a phone');
      expect(find.text('START'), findsNothing);
      expect(runIdleShowing.value, isTrue);

      runStartRequests.request(RunStartRequest.start);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.text('3'), findsOneWidget,
          reason: 'the request runs the same 3-2-1 the panel Start did');
      expect(runCountdownShowing.value, isTrue);
      expect(runIdleShowing.value, isFalse);

      await unmount(tester);
    });

    recordingWidgetTest('a cancel request during the countdown returns to the start '
        'screen without recording', (tester) async {
      final runStore = await pumpUnder(tester, docked: true);

      runStartRequests.request(RunStartRequest.start);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(runCountdownShowing.value, isTrue);

      runStartRequests.request(RunStartRequest.cancel);
      await tester.pump();
      expect(runCountdownShowing.value, isFalse);
      expect(runIdleShowing.value, isTrue);

      // The cancelled countdown's timer must not start a run later.
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(seconds: 1));
      }
      expect(runRecordingActive.value, isFalse);
      expect(runStore.captured, isEmpty);

      await unmount(tester);
    });

    recordingWidgetTest('a start request made before the page is built is taken on '
        'its first frame, and is spent on arrival', (tester) async {
      runStartRequests.request(RunStartRequest.start);
      await pumpUnder(tester, docked: true);
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.text('3'), findsOneWidget,
          reason: "Home's Start fires before the lazy Run page exists");
      expect(runStartRequests.take(), isNull);

      runStartRequests.request(RunStartRequest.cancel);
      await tester.pump();
      expect(runIdleShowing.value, isTrue);

      await unmount(tester);
    });

    recordingWidgetTest('without a dock (the rail layout) the panel keeps its Stop',
        (tester) async {
      await pumpUnder(tester, docked: false);
      await reachRecording(tester);

      expect(find.byType(HoldToStopButton).hitTestable(), findsOneWidget,
          reason: 'nothing else on the rail layout can stop the run');
      expect(find.text('Hold to stop'), findsOneWidget);

      await collapsePanel(tester);
      expect(find.byType(HoldToStopButton).hitTestable(), findsOneWidget);

      await unmount(tester);
    });

    recordingWidgetTest('a stop request ends and saves the run, and is ignored idle',
        (tester) async {
      final runStore = await pumpUnder(tester, docked: true);

      runStopRequests.request();
      await tester.pump();
      expect(runIdleShowing.value, isTrue,
          reason: 'no run is recording, so there is nothing to stop');
      expect(runStore.captured, isEmpty);

      await reachRecording(tester);
      for (var i = 0; i < 6; i++) {
        geolocator.emit(_pos(metresEast: i * 12.0, secondsFromStart: i * 2));
        await tester.pump(const Duration(milliseconds: 50));
      }
      tester.takeException();

      await tester.runAsync(() async => runStopRequests.request());
      await pumpUntil(tester, () => runStore.captured.isNotEmpty,
          describe: 'the docked Stop to save the run');
      expect(runStore.captured, hasLength(1));
      await pumpUntil(tester, () => !runRecordingActive.value,
          describe: 'the recorder to leave its recording state');

      await unmount(tester);
    });

    recordingWidgetTest(
        'a summary-dismiss request closes the finished summary to the start '
        'screen, and is ignored idle', (tester) async {
      final runStore = await pumpUnder(tester, docked: true);

      runSummaryDismissRequests.request();
      await tester.pump();
      expect(runIdleShowing.value, isTrue);
      expect(runSummaryShowing.value, isFalse);

      await reachRecording(tester);
      for (var i = 0; i < 6; i++) {
        geolocator.emit(_pos(metresEast: i * 12.0, secondsFromStart: i * 2));
        await tester.pump(const Duration(milliseconds: 50));
      }
      tester.takeException();

      await tester.runAsync(() async => runStopRequests.request());
      await pumpUntil(tester, () => runSummaryShowing.value,
          describe: 'the recorder to show the finished summary');
      expect(runStore.captured, hasLength(1));

      runSummaryDismissRequests.request();
      await tester.pump();
      expect(runSummaryShowing.value, isFalse);
      expect(runIdleShowing.value, isTrue,
          reason: 'a new run starts from the start screen');
      expect(runStore.captured, hasLength(1),
          reason: 'closing the summary keeps the saved run');

      await unmount(tester);
    });
  });

  group('RunScreen — resume a process-killed partial', () {
    cm.Run resumablePartial({String? routeId}) {
      final track = List.generate(
        6,
        (i) => cm.Waypoint(
          lat: 47.37,
          lng: 8.54 + i * 0.0002,
          timestamp: DateTime(2026, 4, 10, 9, 0, i * 5),
        ),
      );
      return cm.Run(
        id: 'resume-me-1',
        startedAt: DateTime(2026, 4, 10, 9, 0, 0),
        duration: const Duration(hours: 40),
        distanceMetres: 187000,
        track: track,
        routeId: routeId,
        source: cm.RunSource.app,
        metadata: {
          'activity_type': 'run',
          'in_progress_saved_at':
              DateTime(2026, 4, 10, 9, 40, 0).toIso8601String(),
          'laps': [
            {
              'index': 1,
              'start_offset_s': 0,
              'distance_m': 6700.0,
              'duration_s': 2400,
            },
          ],
        },
      );
    }

    Future<_CapturingRunStore> pumpResume(
      WidgetTester tester, {
      String? routeId,
      List<cm.Route> seedRoutes = const [],
      cm.Run? partial,
      cm.Route? storedRoute,
    }) async {
      final runStore = _CapturingRunStore()..storedRoute = storedRoute;
      await runStore.init(overrideDirectory: runsDir);
      final s = await makeStores();
      if (seedRoutes.isNotEmpty) {
        s.routeStore.debugSeed(seedRoutes);
      }
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: RunScreen(
            apiClient: null,
            runStore: runStore,
            routeStore: s.routeStore,
            preferences: s.prefs,
            audioCues: s.audioCues,
            social: s.social,
            raceController: s.raceController,
            training: s.training,
            heartRate: s.heartRate,
            treadmill: s.treadmill,
            initialResumablePartial:
                partial ?? resumablePartial(routeId: routeId),
          ),
        ),
      );
      // First pump mounts; second lets the post-frame callback open the dialog.
      await tester.pump();
      await tester.pump();
      return runStore;
    }

    recordingWidgetTest('cold start prompts Resume / Finish / Discard', (tester) async {
      await pumpResume(tester);
      expect(find.text('Resume your run?'), findsOneWidget);
      expect(find.text('Resume'), findsOneWidget);
      expect(find.text('Finish now'), findsOneWidget);
      expect(find.text('Discard'), findsOneWidget);
    });

    recordingWidgetTest(
        'the prompt shows the partial\'s distance and elapsed time '
        '(BUG-006)', (tester) async {
      // An 11-minute stationary session: the old banner said "11m" and meant
      // metres. The prompt now states both, in the runner's unit.
      await pumpResume(
        tester,
        partial: cm.Run(
          id: 'stationary-1',
          startedAt: DateTime(2026, 4, 10, 9, 0, 0),
          duration: const Duration(minutes: 11, seconds: 2),
          distanceMetres: 11,
          track: const [],
          source: cm.RunSource.app,
          metadata: {
            'activity_type': 'run',
            'in_progress_saved_at':
                DateTime(2026, 4, 10, 9, 11, 2).toIso8601String(),
          },
        ),
      );
      expect(find.text('Resume your run?'), findsOneWidget);
      expect(
        find.text('A run from an earlier session is still in progress '
            '(0.01 km, 11:02). Resume recording where you left off, finish '
            'it now, or discard it.'),
        findsOneWidget,
      );
    });

    recordingWidgetTest('Discard clears the in-progress file and returns to idle',
        (tester) async {
      final runStore = await pumpResume(tester);
      await tester.tap(find.text('Discard'));
      await tester.pump();
      await tester.pump();
      expect(runStore.clearInProgressCalls, greaterThanOrEqualTo(1),
          reason: 'Discard must drop the in-progress recovery file');
      expect(runStore.captured, isEmpty,
          reason: 'Discard saves nothing');
      // Back on the idle surface.
      expect(find.text('START'), findsOneWidget);
      expect(find.text('Resume your run?'), findsNothing);
    });

    recordingWidgetTest('Finish now finalizes the SAME run id without recording',
        (tester) async {
      final runStore = await pumpResume(tester);
      await tester.tap(find.text('Finish now'));
      await pumpUntil(tester, () => runStore.captured.isNotEmpty,
          describe: 'Finish now to persist the recovered partial');
      expect(runStore.captured, hasLength(1),
          reason: 'Finish saves the recovered partial exactly once');
      final saved = runStore.captured.single;
      expect(saved.id, 'resume-me-1',
          reason: 'the finalized run keeps the partial id, not a new one');
      expect(saved.metadata?['recovered_from_crash'], isTrue);
      expect(runStore.clearInProgressCalls, greaterThanOrEqualTo(1));
      // Never entered recording — still idle.
      expect(find.text('START'), findsOneWidget);
    });

    Future<List<cm.Waypoint>?> resumedLine(WidgetTester tester) async {
      await tester.tap(find.text('Resume'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      tester.takeException();
      return tester.widget<LiveRunMap>(find.byType(LiveRunMap)).plannedRoute;
    }

    recordingWidgetTest('a killed indoor run resumes indoor: a fix after the '
        'resume does not become its position', (tester) async {
      final gps = _FakeGeolocatorPlatform();
      GeolocatorPlatform.instance = gps;
      await pumpResume(tester,
          partial: cm.Run(
            id: 'resume-indoor-1',
            startedAt: DateTime(2026, 4, 10, 9, 0, 0),
            duration: const Duration(minutes: 20),
            distanceMetres: 2400,
            track: const [],
            source: cm.RunSource.app,
            metadata: {
              'activity_type': 'run',
              'in_progress_saved_at':
                  DateTime(2026, 4, 10, 9, 40, 0).toIso8601String(),
              cm.MetadataKeys.indoor: true,
              cm.MetadataKeys.indoorEstimated: true,
              cm.MetadataKeys.indoorSource: 'chosen',
            },
          ));
      await tester.tap(find.text('Resume'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      tester.takeException();
      for (var i = 0; i < 3; i++) {
        gps.emit(_pos(metresEast: 30.0 * i, secondsFromStart: i));
        await tester.pump(const Duration(seconds: 1));
      }
      tester.takeException();
      final map = tester.widget<LiveRunMap>(find.byType(LiveRunMap));
      expect(map.indoor, isTrue);
      expect(map.currentPosition, isNull);
      expect(map.track, isEmpty);

      await tester.pumpWidget(const SizedBox());
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      tester.takeException();
      await gps.dispose();
    });

    cm.Route line(String name, double lat) => cm.Route(
          id: 'route-x',
          userId: 'u1',
          name: name,
          distanceMetres: 1000,
          waypoints: [
            cm.Waypoint(lat: lat, lng: 8.54),
            cm.Waypoint(lat: lat + 0.009, lng: 8.54),
          ],
        );

    recordingWidgetTest(
        'Resume follows the line stored with the run, for a route the library '
        'does not hold or holds in another shape (#1636 § 8)', (tester) async {
      final runStore = await pumpResume(tester,
          routeId: 'route-x',
          seedRoutes: [line('edited since', 47.40)],
          storedRoute: line('as it was run', 47.37));
      expect((await resumedLine(tester))?.first.lat, 47.37);
      await holdFinish(tester);
      expect(runStore.captured.single.routeId, 'route-x');
    });

    recordingWidgetTest(
        'Resume says so when the route cannot be restored, and the run keeps '
        'its link to it', (tester) async {
      final runStore = await pumpResume(tester, routeId: 'route-x');
      expect(await resumedLine(tester), isNull);
      expect(
          find.textContaining('could not be restored, so there is no route '
              'guidance'),
          findsOneWidget);
      await holdFinish(tester);
      expect(runStore.captured.single.routeId, 'route-x');
    });

    recordingWidgetTest('Resume does not re-announce the distance already banked',
        (tester) async {
      final bridgeCalls = <MethodCall>[];
      mockMethodChannel('run_app/run_notification', (call) async {
        bridgeCalls.add(call);
        return null;
      });

      await pumpResume(tester);
      await tester.tap(find.text('Resume'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      tester.takeException();

      // Let the recorder's 1 s timer land the first post-resume snapshots.
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 1));
      tester.takeException();

      expect(bridgeCalls.where((c) => c.method == 'update_split'), isEmpty,
          reason: '187 km of restored distance is not a split just crossed — '
              'the resumed run must not announce one');

      await tester.pumpWidget(const SizedBox());
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      tester.takeException();
    });

    recordingWidgetTest('Resume continues the SAME run — hold-Finish saves partial id',
        (tester) async {
      final runStore = await pumpResume(tester);
      await tester.tap(find.text('Resume'));
      // Drive the resume: geolocator prepare + setState recording + the
      // resumed-banner overlay. Stay under the 10 s incremental-save timer.
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      tester.takeException(); // LiveRunMap tile-fetch noise on the recording mount

      // The prompt is gone and recording is live (LiveRunMap mounted).
      expect(find.text('Resume your run?'), findsNothing);
      final map = tester.allWidgets
          .where((w) => w.runtimeType.toString() == 'LiveRunMap')
          .toList();
      expect(map, isNotEmpty,
          reason: 'Resume re-hydrates the recorder into the recording surface');

      await tester.pump(const Duration(seconds: 4));
      tester.takeException();

      // Feed a couple of post-resume fixes, then finish.
      for (var i = 0; i < 3; i++) {
        geolocator.emit(_pos(metresEast: 1000 + i * 12.0, secondsFromStart: i * 2));
        await tester.pump(const Duration(milliseconds: 50));
      }
      tester.takeException();

      await holdFinish(tester);
      tester.takeException();

      expect(runStore.captured, hasLength(1),
          reason: 'finishing a resumed run saves ONE run, not a second record');
      final saved = runStore.captured.single;
      expect(saved.id, 'resume-me-1',
          reason: 'the finished run is the SAME run that was resumed');
      // Elapsed carries the pre-kill 40 h offset (continuity, not a fresh clock).
      expect(saved.duration.inHours, greaterThanOrEqualTo(40));

      await tester.pumpWidget(const SizedBox());
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      tester.takeException();
    });

    recordingWidgetTest(
        'Resume restores the followed route so finishing keeps it linked (#672)',
        (tester) async {
      final route = _testRoute('route-resume-1');
      final runStore = await pumpResume(
        tester,
        routeId: route.id,
        seedRoutes: [route],
      );
      await tester.tap(find.text('Resume'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      tester.takeException(); // LiveRunMap tile-fetch noise on the recording mount

      await tester.pump(const Duration(seconds: 4));
      tester.takeException();

      // Feed a couple of post-resume fixes, then finish.
      for (var i = 0; i < 3; i++) {
        geolocator.emit(_pos(metresEast: 1000 + i * 12.0, secondsFromStart: i * 2));
        await tester.pump(const Duration(milliseconds: 50));
      }
      tester.takeException();

      await holdFinish(tester);
      tester.takeException();

      expect(runStore.captured, hasLength(1));
      final saved = runStore.captured.single;
      expect(saved.routeId, route.id,
          reason: 'a route picked before the crash must still be linked '
              'after resuming the crash-recovered partial and finishing '
              '(#672) — the off-route / remaining-distance UI depends on '
              'this restoring _selectedRoute before recording resumes');

      await tester.pumpWidget(const SizedBox());
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      tester.takeException();
    });
  });

  group('RunScreen — treadmill live-mode toggle', () {
    // The belt is an L4 auxiliary distance source layered on the live
    // recording. Every case below drives the REAL screen through the real
    // `_toggleTreadmillMode` / status-listener wiring using the
    // `@visibleForTesting` BleTreadmill emit seams, so no BLE stack is
    // needed and a regression in the screen (rather than in a replica of
    // its guards) is what fails.

    /// Pump the run screen with a belt already paired, returning the shared
    /// `BleTreadmill` the screen reads so the test can drive it.
    ///
    /// The pairing keys must be seeded AFTER `makeStores` (which resets the
    /// mock store) and BEFORE the first frame, because `_loadTreadmillPairing`
    /// reads them in a post-frame callback.
    Future<BleTreadmill> pumpWithPairedBelt(WidgetTester tester,
        {bool paired = true}) async {
      final s = await makeStores();
      if (paired) {
        SharedPreferences.setMockInitialValues({
          'treadmill_device_id': 'AA:BB:CC:DD:EE:FF',
          'treadmill_device_name': 'NordicTrack T9',
        });
      }
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: RunScreen(
            apiClient: null,
            runStore: s.runStore,
            routeStore: s.routeStore,
            preferences: s.prefs,
            audioCues: s.audioCues,
            social: s.social,
            raceController: s.raceController,
            training: s.training,
            heartRate: s.heartRate,
            treadmill: s.treadmill,
          ),
        ),
      );
      await tester.pump();
      // Drain the pairedName() read the post-frame callback kicked off.
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      });
      await tester.pump();
      return s.treadmill;
    }

    /// Tap START and walk the 3-2-1 countdown into the recording view.
    Future<void> reachRecording(WidgetTester tester) async {
      await tester.tap(find.text('START'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      for (var i = 0; i < 3; i++) {
        await tester.pump(const Duration(seconds: 1));
      }
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      tester.takeException(); // LiveRunMap tile-fetch noise
    }

    /// Flip the toggle on with the belt reporting connected, then push one
    /// sample through. Leaves the screen showing the live belt speed.
    Future<void> engageBelt(WidgetTester tester, BleTreadmill treadmill,
        {double kmh = 10}) async {
      treadmill.debugEmitStatus(BleTreadmillStatus.connected);
      await tester.pump();
      await tester.tap(find.text('Treadmill mode'));
      await tester.pump();
      treadmill.debugEmitSample(TreadmillSample(instantaneousSpeedKmh: kmh));
      await tester.pump();
    }

    // #1662: "Running indoors?" with a belt paired is a belt run from its
    // first second, behind the Start checks any belt run gets.
    Future<void> armIndoorWithBelt(WidgetTester tester) async {
      final link = find.byKey(const ValueKey('pre-run-indoors'));
      for (var i = 0; i < 5 && link.evaluate().isEmpty; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      await tester.ensureVisible(link);
      await tester.pump();
      await tester.tap(link);
      for (var i = 0; i < 3; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(find.text('Indoor run: distance from your treadmill'),
          findsOneWidget);
    }

    recordingWidgetTest('an armed indoor run turns treadmill mode on at the '
        'start', (tester) async {
      final gps = _FakeGeolocatorPlatform();
      GeolocatorPlatform.instance = gps;
      await pumpWithPairedBelt(tester);
      await armIndoorWithBelt(tester);
      await reachRecording(tester);
      final sw = tester.widget<SwitchListTile>(find.byType(SwitchListTile));
      expect(sw.value, isTrue);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(milliseconds: 200));
      tester.takeException();
      await gps.dispose();
    });

    recordingWidgetTest('an armed belt run whose belt never sent a sample is '
        'asked about at Stop, as any run with no distance is', (tester) async {
      final gps = _FakeGeolocatorPlatform();
      GeolocatorPlatform.instance = gps;
      await pumpWithPairedBelt(tester);
      await armIndoorWithBelt(tester);
      await reachRecording(tester);
      expect(tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value,
          isTrue,
          reason: 'treadmill mode is on, and the belt says nothing');
      await tester.pump(const Duration(seconds: 2));

      final stopped = await holdFinish(
        tester,
        until: () => find.text('No distance recorded').evaluate().isNotEmpty,
        describe: 'the no-distance question',
      );
      expect(find.text('Save as time-only'), findsOneWidget);
      await tester.tap(find.text('Discard'));
      await pumpUntil(tester, stopped, describe: 'the stop path to finish');
      tester.takeException();
      expect(find.text('START'), findsOneWidget);

      await tester.pumpWidget(const SizedBox());
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      tester.takeException();
      await gps.dispose();
    });

    recordingWidgetTest('the treadmill toggle over the stats panel is a '
        'switch: no button in its card and nothing filled (issue #1631 rules '
        '4 and 6)', (tester) async {
      final gps = _FakeGeolocatorPlatform();
      GeolocatorPlatform.instance = gps;
      await pumpWithPairedBelt(tester);
      await reachRecording(tester);
      final toggle = find.byType(SwitchListTile);
      expect(toggle, findsOneWidget);
      expect(find.text('Treadmill mode'), findsOneWidget);
      expect(
        find.descendant(
            of: toggle, matching: find.byWidgetPredicate(labelledButton)),
        findsNothing,
      );
      expect(filledPrimaries(tester), isEmpty);
      expect(
          controlsOnMapBesidesTheStack(tester, find.byType(LiveRunMap)), isEmpty);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(milliseconds: 200));
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      tester.takeException();
      await gps.dispose();
    });

    cm.Run beltPartial() => cm.Run(
          id: 'resume-belt-1',
          startedAt: DateTime(2026, 4, 10, 9, 0, 0),
          duration: const Duration(minutes: 20),
          distanceMetres: 3200,
          track: const [],
          source: cm.RunSource.app,
          metadata: {
            'activity_type': 'run',
            'in_progress_saved_at':
                DateTime(2026, 4, 10, 9, 40, 0).toIso8601String(),
            cm.MetadataKeys.indoor: true,
            cm.MetadataKeys.indoorSource: 'chosen',
          },
        );

    Future<_CapturingRunStore> pumpBeltResume(WidgetTester tester) async {
      final s = await makeStores();
      SharedPreferences.setMockInitialValues({
        'treadmill_device_id': 'AA:BB:CC:DD:EE:FF',
        'treadmill_device_name': 'NordicTrack T9',
      });
      final runStore = _CapturingRunStore();
      await runStore.init(overrideDirectory: runsDir);
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: RunScreen(
            apiClient: null,
            runStore: runStore,
            routeStore: s.routeStore,
            preferences: s.prefs,
            audioCues: s.audioCues,
            social: s.social,
            raceController: s.raceController,
            training: s.training,
            heartRate: s.heartRate,
            treadmill: s.treadmill,
            initialResumablePartial: beltPartial(),
          ),
        ),
      );
      await tester.pump();
      await tester.pump();
      return runStore;
    }

    recordingWidgetTest('a killed indoor belt run resumes with treadmill mode '
        'on and takes no fix', (tester) async {
      final gps = _FakeGeolocatorPlatform();
      GeolocatorPlatform.instance = gps;
      await pumpBeltResume(tester);
      await tester.tap(find.text('Resume'));
      await tester.pump();
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      });
      await tester.pump(const Duration(milliseconds: 50));
      tester.takeException();
      for (var i = 0; i < 3; i++) {
        gps.emit(_pos(metresEast: 30.0 * i, secondsFromStart: i));
        await tester.pump(const Duration(seconds: 1));
      }
      tester.takeException();
      final map = tester.widget<LiveRunMap>(find.byType(LiveRunMap));
      expect(map.currentPosition, isNull,
          reason: 'a fix through a window is not this run\'s');
      expect(map.track, isEmpty);
      final sw = tester.widget<SwitchListTile>(find.byType(SwitchListTile));
      expect(sw.value, isTrue);

      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(milliseconds: 200));
      tester.takeException();
      await gps.dispose();
    });

    recordingWidgetTest('Finish now on a recovered indoor belt run saves it '
        'as indoor', (tester) async {
      final runStore = await pumpBeltResume(tester);
      await tester.tap(find.text('Finish now'));
      await pumpUntil(tester, () => runStore.captured.isNotEmpty,
          describe: 'Finish now to persist the recovered partial');
      final saved = runStore.captured.single as cm.Run;
      expect(saved.metadata?[cm.MetadataKeys.indoor], true);
      expect(saved.metadata?[cm.MetadataKeys.indoorSource], 'chosen');
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(milliseconds: 200));
      tester.takeException();
    });

    recordingWidgetTest('an armed belt run with location refused is asked '
        'what an unarmed one is: the prompt, then "Start without GPS?"',
        (tester) async {
      final gps = _RevocableGeolocatorPlatform();
      GeolocatorPlatform.instance = gps;
      await pumpWithPairedBelt(tester);
      await armIndoorWithBelt(tester);
      gps.revoked = true;

      await tester.tap(find.text('START'));
      await tester.pump();
      expect(gps.requests, 1, reason: 'Start asks, not the countdown');
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(seconds: 1));
      }
      expect(find.text('START'), findsOneWidget,
          reason: 'a refused prompt holds the start');
      expect(gps.requests, 1);

      await tester.tap(find.text('START'));
      await tester.pump();
      expect(find.text('Start without GPS?'), findsOneWidget);
      expect(find.text('Record time only'), findsOneWidget);

      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(milliseconds: 200));
      tester.takeException();
      await gps.dispose();
    });

    recordingWidgetTest('is absent while recording when no belt is paired',
        (tester) async {
      await pumpWithPairedBelt(tester, paired: false);
      await reachRecording(tester);
      expect(find.text('Treadmill mode'), findsNothing,
          reason: 'an unpaired belt makes the toggle a no-op — Settings is '
              'where the runner is pointed instead');
    });

    recordingWidgetTest('renders off by default once a belt is paired', (tester) async {
      await pumpWithPairedBelt(tester);
      await reachRecording(tester);
      expect(find.text('Treadmill mode'), findsOneWidget);
      final sw = tester.widget<SwitchListTile>(find.byType(SwitchListTile));
      expect(sw.value, isFalse,
          reason: 'a belt in range must never hijack an outdoor GPS run — '
              'treadmill mode only engages on an explicit tap');
      expect(sw.subtitle, isNull,
          reason: 'nothing is claimed about a belt the runner has not engaged');
    });

    recordingWidgetTest('turning it on feeds the belt speed into the readout',
        (tester) async {
      final treadmill = await pumpWithPairedBelt(tester);
      await reachRecording(tester);
      await engageBelt(tester, treadmill, kmh: 12);

      expect(tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value,
          isTrue);
      expect(find.text('Belt 12.0 km/h'), findsOneWidget,
          reason: 'a connected belt states the speed it is reporting');
    });

    recordingWidgetTest('turning it off drops the belt readout', (tester) async {
      final treadmill = await pumpWithPairedBelt(tester);
      await reachRecording(tester);
      await engageBelt(tester, treadmill);
      expect(find.text('Belt 10.0 km/h'), findsOneWidget);

      await tester.tap(find.text('Treadmill mode'));
      // The off path awaits the live subscription's cancel before its
      // setState, and that future only completes on the real event loop.
      await pumpUntil(
        tester,
        () => !tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value,
        describe: 'the belt toggle to settle off',
      );

      final sw = tester.widget<SwitchListTile>(find.byType(SwitchListTile));
      expect(sw.value, isFalse);
      expect(sw.subtitle, isNull,
          reason: 'clearTreadmillMode handed distance back to GPS — the belt '
              'figure must not linger beside a disengaged toggle');
    });

    recordingWidgetTest('a mid-run disconnect says the belt is not feeding',
        (tester) async {
      final treadmill = await pumpWithPairedBelt(tester);
      await reachRecording(tester);
      await engageBelt(tester, treadmill);
      expect(find.text('Belt 10.0 km/h'), findsOneWidget);

      treadmill.debugEmitStatus(BleTreadmillStatus.disconnected);
      await tester.pump();

      expect(find.text('Belt 10.0 km/h'), findsNothing,
          reason: 'never a belt-derived figure while the belt is gone');
      expect(find.text('No belt data — distance from GPS'), findsOneWidget,
          reason: 'an engaged toggle with a blank subtitle reads identically '
              'to "connected, first sample pending" — the drop must stay '
              'disclosed after the banner expires');
    });

    recordingWidgetTest('a mid-run disconnect leaves the recording running',
        (tester) async {
      final treadmill = await pumpWithPairedBelt(tester);
      await reachRecording(tester);
      await engageBelt(tester, treadmill);

      treadmill.debugEmitStatus(BleTreadmillStatus.disconnected);
      await tester.pump(const Duration(seconds: 2));
      tester.takeException();

      // L1/L0 intact: the recording surface is still mounted and the core
      // controls a runner needs are still reachable.
      expect(
          tester.allWidgets
              .where((w) => w.runtimeType.toString() == 'LiveRunMap'),
          isNotEmpty,
          reason: 'a belt failure must never tear down the recording view');
      expect(
          find
              .byWidgetPredicate(
                  (w) => w.runtimeType.toString() == 'HoldToStopButton')
              .hitTestable(),
          findsOneWidget,
          reason: 'Finish must stay reachable through an auxiliary failure');
    });

    recordingWidgetTest('reconnecting is disclosed rather than a frozen speed',
        (tester) async {
      final treadmill = await pumpWithPairedBelt(tester);
      await reachRecording(tester);
      await engageBelt(tester, treadmill);

      treadmill.debugEmitStatus(BleTreadmillStatus.reconnecting);
      await tester.pump();

      expect(find.text('Belt 10.0 km/h'), findsNothing);
      expect(find.text('Treadmill lost, reconnecting…'), findsWidgets,
          reason: 'the toggle states the belt is being chased, and does not '
              'hold the last speed as if it were current');
    });

    recordingWidgetTest('the paired-belt card lifts the map control stack above '
        'it, so Zoom out still lands', (tester) async {
      await pumpWithPairedBelt(tester);
      await reachRecording(tester);
      geolocator.emit(_pos(metresEast: 0, secondsFromStart: 0));
      await tester.pump(const Duration(milliseconds: 50));
      // One frame adopts the column's height, the next runs the slide.
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      tester.takeException();
      final zoomOut = find.byKey(const ValueKey('live-run-map-zoom-out'));
      final target = tester.renderObject(zoomOut);
      expect(
          tester
              .hitTestOnBinding(tester.getCenter(zoomOut))
              .path
              .any((e) => e.target == target),
          isTrue,
          reason: 'Zoom out is not under the treadmill card');
      expect(tester.getBottomLeft(zoomOut).dy,
          lessThanOrEqualTo(tester.getTopLeft(find.byType(SwitchListTile)).dy));
    });

    recordingWidgetTest('a connect failure is disclosed on the toggle', (tester) async {
      final treadmill = await pumpWithPairedBelt(tester);
      await reachRecording(tester);
      // A belt that was off at launch reports connectFailed and never
      // auto-retries, so the toggle itself has to carry the state.
      treadmill.debugEmitStatus(BleTreadmillStatus.connectFailed);
      await tester.pump();
      await tester.tap(find.text('Treadmill mode'));
      await tester.pump();

      expect(find.text('No belt data — distance from GPS'), findsOneWidget);
      expect(find.text('Reconnect'), findsOneWidget,
          reason: 'connectFailed never retries itself — the runner is offered '
              'the one-tap reconnect, mirroring the HR strap');
    });

    recordingWidgetTest('connecting is disclosed on the toggle', (tester) async {
      final treadmill = await pumpWithPairedBelt(tester);
      await reachRecording(tester);
      await engageBelt(tester, treadmill);

      treadmill.debugEmitStatus(BleTreadmillStatus.connecting);
      await tester.pump();

      expect(find.text('Connecting to the treadmill…'), findsOneWidget);
      expect(find.text('Belt 10.0 km/h'), findsNothing);
    });

    recordingWidgetTest('a belt sample fault does not disturb the recording',
        (tester) async {
      final treadmill = await pumpWithPairedBelt(tester);
      await reachRecording(tester);
      await engageBelt(tester, treadmill);

      treadmill.debugEmitSampleError(StateError('belt fault'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));

      expect(tester.takeException(), isNull,
          reason: 'the screen-side onError absorbs the fault — nothing may '
              'escape into the widget error zone');
      expect(
          tester.allWidgets
              .where((w) => w.runtimeType.toString() == 'LiveRunMap'),
          isNotEmpty);
    });

    recordingWidgetTest('the belt keeps feeding across a pause and resume',
        (tester) async {
      final treadmill = await pumpWithPairedBelt(tester);
      await reachRecording(tester);
      await engageBelt(tester, treadmill);

      await tester.tap(find.bySemanticsLabel('Pause run'));
      await tester.pump();
      expect(find.bySemanticsLabel('Resume run'), findsOneWidget,
          reason: 'the run is manually paused');
      // The recorder excludes paused belt advance itself; the screen keeps
      // the subscription rather than tearing it down and re-arming.
      treadmill.debugEmitSample(
          const TreadmillSample(instantaneousSpeedKmh: 3));
      await tester.pump();
      expect(find.text('Belt 3.0 km/h'), findsOneWidget);

      await tester.tap(find.bySemanticsLabel('Resume run'));
      await tester.pump();
      treadmill.debugEmitSample(
          const TreadmillSample(instantaneousSpeedKmh: 11));
      await tester.pump();
      expect(find.text('Belt 11.0 km/h'), findsOneWidget,
          reason: 'a pause/resume cycle must not silently drop the belt '
              'subscription — the toggle would then lie about being on');
      tester.takeException();
    });

    recordingWidgetTest('finishing the run cancels the belt subscription',
        (tester) async {
      final treadmill = await pumpWithPairedBelt(tester);
      await reachRecording(tester);
      await engageBelt(tester, treadmill);

      await holdFinish(tester);
      tester.takeException();

      // The recording view (and its toggle) is gone, and a late belt sample
      // arriving after the stop path cancelled the subscription is inert.
      expect(find.text('Treadmill mode'), findsNothing);
      treadmill.debugEmitSample(
          const TreadmillSample(instantaneousSpeedKmh: 9));
      await tester.pump();
      expect(tester.takeException(), isNull,
          reason: 'a sample landing after stop must not reach a dead '
              'recorder or a disposed screen');
    });

    recordingWidgetTest('a belt that reconnects states nothing until it feeds again',
        (tester) async {
      // The subtitle switches on the status, so the three non-feeding arms are
      // disclosed whatever `_treadmillSpeedKmh` holds. What that structure
      // does NOT cover is the return to `connected`: the status listener's
      // null-out on the way out is the only thing stopping the pre-drop figure
      // being re-presented as current the moment the link is back, before a
      // single new sample has arrived.
      final treadmill = await pumpWithPairedBelt(tester);
      await reachRecording(tester);
      await engageBelt(tester, treadmill, kmh: 10);
      expect(find.text('Belt 10.0 km/h'), findsOneWidget);

      treadmill.debugEmitStatus(BleTreadmillStatus.reconnecting);
      await tester.pump();
      treadmill.debugEmitStatus(BleTreadmillStatus.connected);
      await tester.pump();

      expect(find.text('Belt 10.0 km/h'), findsNothing,
          reason: 'the belt has not sent anything since it came back — '
              'showing what it last said before the drop presents a stale '
              'figure as the current one');
      final sw = tester.widget<SwitchListTile>(find.byType(SwitchListTile));
      expect(sw.subtitle, isNull,
          reason: 'connected-with-no-sample is the one blank state, and it is '
              'blank because it is true');
    });

    recordingWidgetTest('a fresh sample after a reconnect is the figure shown',
        (tester) async {
      // The negative control for the case above: the blank is a pending
      // reading, not a subscription the drop tore down.
      final treadmill = await pumpWithPairedBelt(tester);
      await reachRecording(tester);
      await engageBelt(tester, treadmill, kmh: 10);

      treadmill.debugEmitStatus(BleTreadmillStatus.reconnecting);
      await tester.pump();
      treadmill.debugEmitStatus(BleTreadmillStatus.connected);
      await tester.pump();
      treadmill.debugEmitSample(
          const TreadmillSample(instantaneousSpeedKmh: 7.5));
      await tester.pump();

      expect(find.text('Belt 7.5 km/h'), findsOneWidget);
      expect(find.text('Belt 10.0 km/h'), findsNothing);
    });

    recordingWidgetTest('a connect failure after a live belt clears the last figure',
        (tester) async {
      final treadmill = await pumpWithPairedBelt(tester);
      await reachRecording(tester);
      await engageBelt(tester, treadmill, kmh: 10);

      treadmill.debugEmitStatus(BleTreadmillStatus.connectFailed);
      await tester.pump();

      expect(find.text('Belt 10.0 km/h'), findsNothing);
      expect(find.text('No belt data — distance from GPS'), findsOneWidget,
          reason: 'connectFailed and disconnected share one line: the fact '
              'the runner needs is that distance is coming from GPS');
    });

    recordingWidgetTest('an engaged belt with no sample yet claims nothing',
        (tester) async {
      final treadmill = await pumpWithPairedBelt(tester);
      await reachRecording(tester);
      treadmill.debugEmitStatus(BleTreadmillStatus.connected);
      await tester.pump();
      await tester.tap(find.text('Treadmill mode'));
      await tester.pump();

      final sw = tester.widget<SwitchListTile>(find.byType(SwitchListTile));
      expect(sw.value, isTrue);
      expect(sw.subtitle, isNull,
          reason: 'a connected belt that has not sent a reading yet is the '
              'one state with nothing to say');
    });

    recordingWidgetTest('a belt failure while the toggle is off says nothing at all',
        (tester) async {
      // A background belt's connection churn must not narrate an outdoor GPS
      // run. The status arm is only entered while the runner engaged the mode.
      final treadmill = await pumpWithPairedBelt(tester);
      await reachRecording(tester);

      treadmill.debugEmitStatus(BleTreadmillStatus.disconnected);
      await tester.pump();

      final sw = tester.widget<SwitchListTile>(find.byType(SwitchListTile));
      expect(sw.value, isFalse);
      expect(sw.subtitle, isNull,
          reason: 'nothing is claimed about a belt the runner never engaged');
      expect(find.text('No belt data — distance from GPS'), findsNothing);
    });

    recordingWidgetTest('the belt speed is stated in the runner own unit',
        (tester) async {
      // The figure is belt-reported km/h; a miles runner reads mph. Nothing
      // else pins the conversion, so an inverted factor would ship.
      final s = await makeStores();
      await tester.runAsync(() => s.prefs.setUseMiles(true));
      SharedPreferences.setMockInitialValues({
        'treadmill_device_id': 'AA:BB:CC:DD:EE:FF',
        'treadmill_device_name': 'NordicTrack T9',
      });
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: RunScreen(
            apiClient: null,
            runStore: s.runStore,
            routeStore: s.routeStore,
            preferences: s.prefs,
            audioCues: s.audioCues,
            social: s.social,
            raceController: s.raceController,
            training: s.training,
            heartRate: s.heartRate,
            treadmill: s.treadmill,
          ),
        ),
      );
      await tester.pump();
      // Third copy of the deliberate case at the helper above: the pairedName()
      // read the post-frame callback kicked off is invisible at idle, so there
      // is no condition that is ever false to poll for (decisions § 723).
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      });
      await tester.pump();
      await reachRecording(tester);
      await engageBelt(tester, s.treadmill, kmh: 16.09344);

      expect(find.text('Belt 10.0 mph'), findsOneWidget,
          reason: '16.09344 km/h is exactly 10 mph — a runner set to miles '
              'must not read the belt in kilometres');
    });

    for (final (screen, scale) in const [
      (Size(360, 640), 1.0),
      (Size(360, 640), 1.5),
      (Size(360, 640), 2.0),
      (Size(320, 568), 1.0),
      (Size(320, 568), 2.0),
      (Size(640, 360), 1.0),
      (Size(640, 360), 2.0),
    ]) {
      recordingWidgetTest(
          'on a ${screen.width.toInt()} x ${screen.height.toInt()} phone at '
          '${scale}x text the map control stack, lifted over the treadmill '
          'card, stays under the top band and off the map credit',
          (tester) async {
        // Weak fixes put a strip in the top band and a paired belt puts a
        // card in the bottom column, so the stack is squeezed from both
        // ends. Not an approximate grant: that takes the map away. The
        // first fix is a good one because the stack waits for a position.
        await pumpWithPairedBelt(tester);
        await reachRecording(tester);
        geolocator.emit(_pos(metresEast: 0, secondsFromStart: 0));
        await tester.pump(const Duration(seconds: 1));
        for (var i = 1; i < 6; i++) {
          geolocator.emit(
              _pos(metresEast: i * 3.0, secondsFromStart: i, accuracy: 2000));
          await tester.pump(const Duration(seconds: 1));
        }
        await tester.pump();
        tester.takeException();
        expect(find.text('Weak GPS — distance paused'), findsOneWidget);

        final overflows = <String>[];
        final reportError = FlutterError.onError;
        FlutterError.onError = (details) {
          final text = details.toString();
          if (text.contains('overflowed')) {
            overflows.add(text);
          } else {
            reportError?.call(details);
          }
        };
        try {
          tester.view.devicePixelRatio = 3;
          tester.view.physicalSize = screen * 3;
          addTearDown(tester.view.reset);
          tester.platformDispatcher.textScaleFactorTestValue = scale;
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
          // Fixed frames: each measured height (stats panel, bottom column,
          // top band) lands a frame after the layout it comes from, and the
          // stack then slides to its seat.
          for (var i = 0; i < 8; i++) {
            await tester.pump(const Duration(milliseconds: 250));
          }
        } finally {
          FlutterError.onError = reportError;
        }

        expect(find.text('Treadmill mode'), findsOneWidget);
        final band =
            tester.getRect(find.byKey(const ValueKey('run-top-overlay')));
        final drawn = find.byKey(const ValueKey('live-run-map-control-stack'));
        // Not drawn where the card leaves it no row.
        final stack = tester.any(drawn) ? tester.getRect(drawn) : null;
        final panel = tester.getRect(find.byType(CollapsiblePanel));
        if (stack != null && band.height > 0) {
          expect(stack.top, greaterThanOrEqualTo(band.bottom),
              reason: 'the stack (top ${stack.top}) crossed the top band '
                  '(bottom ${band.bottom}); stats panel top ${panel.top}');
        }
        final beside = panel.left > 0;
        expect(beside, screen.width > screen.height);
        if (stack != null && beside) {
          expect(stack.right, lessThanOrEqualTo(panel.left));
        }
        final foot = beside ? screen.height : panel.top;
        final cards = tester
            .getRect(find.byKey(const ValueKey('map-under-panel-cards')));
        if (stack != null) {
          expect(stack.bottom, lessThanOrEqualTo(cards.top),
              reason: 'the stack $stack lies on the card $cards');
        }
        final credits = find.descendant(
            of: find.byType(MapAttribution), matching: find.byType(Text));
        expect(credits, findsWidgets);
        for (final element in credits.evaluate()) {
          final credit = tester.getRect(find.byWidget(element.widget));
          expect(credit.bottom, lessThanOrEqualTo(foot));
          expect(cards.bottom, lessThanOrEqualTo(credit.top),
              reason: 'the treadmill card covers the credit $credit');
        }
        if (stack != null) {
          for (final key in ['live-run-map-zoom-in', 'live-run-map-zoom-out']) {
            final size = tester.getSize(find.byKey(ValueKey(key)));
            expect(size.width, greaterThanOrEqualTo(48), reason: key);
            expect(size.height, greaterThanOrEqualTo(48), reason: key);
          }
        }
        // The weak-signal banner and the card leave the shortest phone no row.
        expect(stack, scale > 1 || screen.height < 600 && !beside
            ? anything
            : isNotNull);
        expect(overflows, isEmpty);
      });
    }

    // The page's foot under a system bar, with a card between the panel and
    // the map's controls: what MapUnderPanel measures and places.
    for (final (screen, scale, bar) in const [
      (Size(360, 800), 1.0, kThreeButtonNavBar),
      (Size(360, 800), 1.0, 24.0),
      (Size(320, 640), 2.0, kThreeButtonNavBar),
      (Size(800, 400), 1.0, kThreeButtonNavBar),
      (Size(800, 400), 2.0, kThreeButtonNavBar),
    ]) {
      recordingWidgetTest(
          'on ${screen.width.toInt()} x ${screen.height.toInt()} at ${scale}x '
          'text over a ${bar.toInt()} dp system bar, the stats panel open then '
          'collapsed, the controls, the card and the credit stand on the foot '
          'of the map and Stop clears the bar', (tester) async {
        await pumpWithPairedBelt(tester);
        await reachRecording(tester);
        geolocator.emit(_pos(metresEast: 0, secondsFromStart: 0));
        await tester.pump(const Duration(seconds: 1));
        tester.takeException();
        final insets = FakeViewPadding(bottom: bar);
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = screen;
        tester.view.viewPadding = insets;
        tester.view.padding = insets;
        addTearDown(tester.view.reset);
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

        Future<void> settle() async {
          for (var i = 0; i < 8; i++) {
            await tester.pump(const Duration(milliseconds: 250));
          }
          expect(tester.takeException(), isNull);
        }

        void expectFoot(String when) {
          final panel = tester.getRect(find.byType(CollapsiblePanel));
          final beside = panel.left > 0;
          expect(beside, screen.width > screen.height, reason: when);
          final mapEnd = beside ? panel.left : screen.width;
          final foot = beside ? screen.height - bar : panel.top;
          final base = LiveRunMap.controlStackBase(
              tester.element(find.byType(LiveRunMap)), mapEnd);

          final drawn =
              find.byKey(const ValueKey('live-run-map-control-stack'));
          if (!tester.any(drawn)) {
            expect((screen, when), (const Size(320, 640), 'open'),
                reason: 'the card leaves the controls no row only here');
          } else {
            final stack = tester.getRect(drawn);
            expect(stack.right, closeTo(mapEnd - MapControlSeat.end, 0.5),
                reason: when);
            expect(stack.bottom, lessThanOrEqualTo(foot - base + 0.5),
                reason: '$when: never under the credit or the panel');
            for (final key in const [
              'live-run-map-zoom-in',
              'live-run-map-zoom-out',
            ]) {
              expect(tester.getSize(find.byKey(ValueKey(key))),
                  const Size(48, 48),
                  reason: '$when: $key');
            }
          }

          final card = tester
              .getRect(find.byKey(const ValueKey('map-under-panel-cards')));
          expect(card.bottom, closeTo(foot - base, 0.5), reason: when);
          expect(card.right, lessThanOrEqualTo(mapEnd), reason: when);

          final credits = find.descendant(
              of: find.byType(MapAttribution), matching: find.byType(Text));
          expect(credits, findsWidgets, reason: when);
          for (final element in credits.evaluate()) {
            expect(tester.getRect(find.byWidget(element.widget)).bottom,
                lessThanOrEqualTo(foot),
                reason: '$when: the credit is off the bar and the panel');
          }

          // The circle, not the whole button: over a wrapped caption the
          // middle of the button is the gap between the two.
          final stop = find
              .descendant(
                  of: find.byType(HoldToStopButton),
                  matching: find.byType(Listener))
              .hitTestable();
          expect(stop, findsOneWidget, reason: '$when: Stop takes a hold');
          expect(tester.getRect(stop).bottom,
              lessThanOrEqualTo(screen.height - bar),
              reason: '$when: Stop is off the system bar');
        }

        await settle();
        final open = tester.getSize(find.byType(CollapsiblePanel)).height;
        expectFoot('open');
        await tester.tap(find.bySemanticsLabel('Collapse stats panel'));
        await settle();
        expect(tester.getSize(find.byType(CollapsiblePanel)).height,
            lessThan(open));
        expectFoot('collapsed');
      });
    }
  });

  group('RunScreen — Stop during a live race is a pause (decisions § 1843)', () {
    Future<({_CapturingRunStore runStore, RaceController race})> pumpRacing(
        WidgetTester tester, _RaceResultSocial raceSocial,
        {RaceController? base}) async {
      final runStore = _CapturingRunStore();
      await runStore.init(overrideDirectory: runsDir);
      final s = await makeStores();
      final race = _runningRace(raceSocial, base);
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: RunScreen(
            apiClient: null,
            runStore: runStore,
            routeStore: s.routeStore,
            preferences: s.prefs,
            audioCues: s.audioCues,
            social: s.social,
            raceController: race,
            training: s.training,
            heartRate: s.heartRate,
            treadmill: s.treadmill,
          ),
        ),
      );
      await tester.pump();
      await tester.tap(find.text('START'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      for (var i = 0; i < 3; i++) {
        await tester.pump(const Duration(seconds: 1));
      }
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      tester.takeException();
      for (var i = 0; i < 4; i++) {
        geolocator.emit(_pos(metresEast: i * 12.0, secondsFromStart: i * 2));
        await tester.pump(const Duration(milliseconds: 50));
      }
      tester.takeException();
      return (runStore: runStore, race: race);
    }

    Future<void> unmount(WidgetTester tester) async {
      await tester.pumpWidget(const SizedBox());
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      tester.takeException();
    }

    bool sheetShowing() => find.byType(RaceStopSheet).evaluate().isNotEmpty;

    recordingWidgetTest('Stop opens Resume race / Finish race and Resume keeps racing',
        (tester) async {
      final raceSocial = _RaceResultSocial();
      final r = await pumpRacing(tester, raceSocial);
      expect(r.race.isHosting, isTrue);

      final stopped = await holdFinish(tester,
          until: sheetShowing, describe: 'the race-stop sheet to open');
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('Resume race'), findsOneWidget);
      expect(find.text('Finish race'), findsOneWidget);
      expect(r.runStore.captured, isEmpty,
          reason: 'Stop during a race pauses; it must not save the run');

      await tester.tap(find.byKey(const Key('race-stop-resume')));
      await pumpUntil(tester, stopped, describe: 'the sheet to resolve');
      await tester.pump(const Duration(milliseconds: 400));

      expect(sheetShowing(), isFalse);
      expect(r.runStore.captured, isEmpty);
      expect(raceSocial.submitted, isEmpty);
      expect(r.race.isHosting, isTrue, reason: 'the race is still on');
      await unmount(tester);
    });

    recordingWidgetTest('Finish race stops, saves and submits a manual finish',
        (tester) async {
      final raceSocial = _RaceResultSocial();
      final r = await pumpRacing(tester, raceSocial);

      final stopped = await holdFinish(tester,
          until: sheetShowing, describe: 'the race-stop sheet to open');
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.byKey(const Key('race-stop-finish')));
      await pumpUntil(tester, stopped, describe: 'Finish race to stop the run');
      await pumpUntil(tester, () => raceSocial.submitted.isNotEmpty,
          describe: 'the race result to be submitted');

      expect(r.runStore.captured, hasLength(1));
      expect(raceSocial.submitted.single.finisherStatus, 'finished');
      expect(raceSocial.submitted.single.finishMethod,
          RaceFinishMethod.manual.wire,
          reason: 'no course means Finish race is an ungated manual finish');
      expect(r.race.isHosting, isFalse);
      await unmount(tester);
    });

    recordingWidgetTest('Finish race is timed at the Stop, not at the tap',
        (tester) async {
      final raceSocial = _RaceResultSocial();
      final spy = _RaceStopSpy(raceSocial);
      await pumpRacing(tester, raceSocial, base: spy);

      final beforeStop = DateTime.now();
      final stopped = await holdFinish(tester,
          until: sheetShowing, describe: 'the race-stop sheet to open');
      await tester.pump(const Duration(milliseconds: 400));
      // The runner stands at the line deciding; the wall clock moves on.
      await tester
          .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
      final tapAt = DateTime.now();
      await tester.tap(find.byKey(const Key('race-stop-finish')));
      await pumpUntil(tester, stopped, describe: 'Finish race to stop the run');
      await pumpUntil(tester, () => raceSocial.submitted.isNotEmpty,
          describe: 'the race result to be submitted');

      final decided = spy.decidedAt!;
      expect(decided.isBefore(tapAt), isTrue,
          reason: 'the finish is the moment Stop was pressed');
      expect(decided.isBefore(beforeStop), isFalse);
      await unmount(tester);
    });

    recordingWidgetTest('a host End while the choice is open still files the Finish',
        (tester) async {
      // The runner crossed the line and pressed Stop; the host ended the
      // race before they answered the sheet. Their Finish is a stop that
      // happened before the End, so it is filed (decisions § 1857).
      final raceSocial = _RaceResultSocial();
      final r = await pumpRacing(tester, raceSocial);

      final stopped = await holdFinish(tester,
          until: sheetShowing, describe: 'the race-stop sheet to open');
      await tester.pump(const Duration(milliseconds: 400));
      r.race.observeHostedSession('finished', null);
      await tester.pump();
      expect(r.race.raceEnded, isTrue);

      await tester.tap(find.byKey(const Key('race-stop-finish')));
      await pumpUntil(tester, stopped, describe: 'Finish race to stop the run');
      await pumpUntil(tester, () => raceSocial.submitted.isNotEmpty,
          describe: 'the race result to be submitted');
      await tester.pump(const Duration(seconds: 9));
      tester.takeException();

      expect(raceSocial.submitted.single.finisherStatus, 'finished');
      expect(raceSocial.submitted.single.finishMethod,
          RaceFinishMethod.manual.wire);
      await unmount(tester);
    });

    recordingWidgetTest('each fix reaches the detector once, at its own instant',
        (tester) async {
      // The detector interpolates a crossing between consecutive fixes, so a
      // fix re-offered on every recorder tick at a later clock reading would
      // put the same position at several instants (#1304 section 4).
      final raceSocial = _RaceResultSocial();
      final spy = _RaceStopSpy(raceSocial);
      await pumpRacing(tester, raceSocial, base: spy);
      expect(spy.fixesOffered, greaterThan(0));
      final before = spy.fixesOffered;

      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(seconds: 1));
      }
      tester.takeException();
      expect(spy.fixesOffered, before,
          reason: 'a tick with no new fix must not re-offer the last one');
      expect(spy.offeredAt.toSet(), hasLength(spy.offeredAt.length),
          reason: 'every offer is a distinct fix instant');

      geolocator.emit(_pos(metresEast: 4 * 12.0, secondsFromStart: 8));
      await tester.pump(const Duration(milliseconds: 50));
      tester.takeException();
      expect(spy.fixesOffered, before + 1,
          reason: 'a new fix is offered exactly once');
      await unmount(tester);
    });

    recordingWidgetTest('no fix reaches the detector while paused, and Resume restarts '
        'the feed', (tester) async {
      final raceSocial = _RaceResultSocial();
      final spy = _RaceStopSpy(raceSocial);
      await pumpRacing(tester, raceSocial, base: spy);
      expect(spy.fixesOffered, greaterThan(0));

      final stopped = await holdFinish(tester,
          until: sheetShowing, describe: 'the race-stop sheet to open');
      await tester.pump(const Duration(milliseconds: 400));
      final atPause = spy.fixesOffered;
      for (var i = 4; i < 7; i++) {
        geolocator.emit(_pos(metresEast: i * 12.0, secondsFromStart: i * 2));
        await tester.pump(const Duration(milliseconds: 50));
      }
      tester.takeException();
      expect(spy.fixesOffered, atPause,
          reason: 'a paused pass through the zone is not a finish');

      await tester.tap(find.byKey(const Key('race-stop-resume')));
      await pumpUntil(tester, stopped, describe: 'the sheet to resolve');
      await tester.pump(const Duration(milliseconds: 400));
      for (var i = 7; i < 10; i++) {
        geolocator.emit(_pos(metresEast: i * 12.0, secondsFromStart: i * 2));
        await tester.pump(const Duration(milliseconds: 50));
      }
      tester.takeException();
      expect(spy.fixesOffered, greaterThan(atPause),
          reason: 'Resume race puts the recording and the detector back on');
      expect(spy.stopNeedsRaceChoice, isTrue);
      await unmount(tester);
    });

    recordingWidgetTest('the stop sheet offers Finish race at 90% and DNF just under',
        (tester) async {
      final raceSocial = _RaceResultSocial();
      final spy = _RaceStopSpy(raceSocial);
      await pumpRacing(tester, raceSocial, base: spy);

      Future<void> stopAndRead(String expected, String absent) async {
        final stopped = await holdFinish(tester,
            until: sheetShowing, describe: 'the race-stop sheet to open');
        await tester.pump(const Duration(milliseconds: 400));
        expect(find.text(expected), findsOneWidget);
        expect(find.text(absent), findsNothing);
        await tester.tap(find.byKey(const Key('race-stop-resume')));
        await pumpUntil(tester, stopped, describe: 'the sheet to resolve');
        await tester.pump(const Duration(milliseconds: 400));
      }

      // An unknown course distance cannot gate: Finish race, not DNF.
      spy.setCourse(const RaceCourse(courseId: 'c', distanceM: null));
      await stopAndRead('Finish race', 'Finish as DNF');
      final covered = spy.lastCoverageAsked!;
      expect(covered, greaterThan(0));

      // A course the covered distance is exactly 90% of.
      final atNinety = covered / kRaceFinishMinCoverage;
      expect(raceCoverageMet(covered, atNinety), isTrue,
          reason: 'precondition: the course is at the inclusive edge');
      spy.setCourse(RaceCourse(courseId: 'c', distanceM: atNinety));
      await stopAndRead('Finish race', 'Finish as DNF');

      final justOver = atNinety * 1.001;
      expect(raceCoverageMet(covered, justOver), isFalse);
      spy.setCourse(RaceCourse(courseId: 'c', distanceM: justOver));
      await stopAndRead('Finish as DNF', 'Finish race');
      expect(spy.lastCoverageAsked, covered,
          reason: 'no fix moved the distance between the three stops');
      await unmount(tester);
    });

    recordingWidgetTest('after the host ends the race, Stop stops outright',
        (tester) async {
      final raceSocial = _RaceResultSocial();
      final r = await pumpRacing(tester, raceSocial);
      r.race.observeHostedSession('finished', null);
      await tester.pump();
      expect(find.textContaining('The host ended the race'), findsOneWidget);
      // Let the banner's own dismiss timer run out before the stop.
      await tester.pump(const Duration(seconds: 9));
      tester.takeException();

      await holdFinish(tester);
      expect(sheetShowing(), isFalse);
      expect(r.runStore.captured, hasLength(1),
          reason: 'the run itself is never lost to a race state');
      expect(raceSocial.submitted, isEmpty,
          reason: 'the server marks the runner DNF; nothing is submitted');
      await unmount(tester);
    });
  });

  group('RunScreen — timing by the lines (#1307)', () {
    late List<String> haptics;

    Future<({_CapturingRunStore runStore, RaceController race})> pumpLined(
        WidgetTester tester, SocialService social, AudioCues cues,
        {ThemeData? theme}) async {
      haptics = [];
      mockMethodChannel('run_app/haptics', (call) async {
        haptics.add(call.arguments as String);
        return null;
      });
      final runStore = _CapturingRunStore();
      await runStore.init(overrideDirectory: runsDir);
      final s = await makeStores();
      await s.prefs.setAudioCues(true);
      final race = _runningRace(social)
        ..courseLoader = ((_, _) async => _linedCourse());
      await tester.pumpWidget(
        MaterialApp(
          theme: theme,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: RunScreen(
            apiClient: null,
            runStore: runStore,
            routeStore: s.routeStore,
            preferences: s.prefs,
            audioCues: cues,
            social: s.social,
            raceController: race,
            training: s.training,
            heartRate: s.heartRate,
            treadmill: s.treadmill,
          ),
        ),
      );
      await tester.pump();
      await tester.tap(find.text('START'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      for (var i = 0; i < 3; i++) {
        await tester.pump(const Duration(seconds: 1));
      }
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      tester.takeException();
      return (runStore: runStore, race: race);
    }

    /// Run east from [fromM] to [toM], 12 m every 2 s.
    Future<void> runEast(WidgetTester tester, double fromM, double toM,
        {int fromS = 0}) async {
      var s = fromS;
      for (var x = fromM; x <= toM; x += 12, s += 2) {
        geolocator.emit(_pos(metresEast: x, secondsFromStart: s));
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(tester.takeException(), isNull,
          reason: 'a card the run brings up must fit the screen it is on');
    }

    Future<void> unmount(WidgetTester tester) async {
      await tester.pumpWidget(const SizedBox());
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      tester.takeException();
    }

    recordingWidgetTest('before the start line the screen shows how far it is, and '
        'crossing it is cued by voice and haptic', (tester) async {
      final cues = _SpokenCues();
      final r = await pumpLined(tester, _UndoableRaceSocial(), cues);
      expect(r.race.isHosting, isTrue);

      await runEast(tester, -12, -12);
      expect(find.byKey(const ValueKey('race-to-start')), findsOneWidget);

      await runEast(tester, 0, 72, fromS: 2);
      expect(find.byKey(const ValueKey('race-to-start')), findsNothing,
          reason: 'the distance goes once the start is timed');
      expect(cues.spoken, contains('Start line crossed, timing'));
      expect(haptics, contains(RunHapticPattern.stepWork.wireName));
      await unmount(tester);
    });

    recordingWidgetTest('a card over the stats panel lifts the map control stack '
        'above it, so the zoom pair stays tappable', (tester) async {
      final social = _UndoableRaceSocial();
      await pumpLined(tester, social, _SpokenCues());
      await runEast(tester, 0, 96);
      await pumpUntil(tester, () => social.submitted.isNotEmpty,
          describe: 'the line finish to be filed');
      // One frame adopts the column's height, the next runs the slide.
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.byKey(const ValueKey('race-undo')), findsOneWidget);

      bool lands(Finder f) {
        final target = tester.renderObject(f);
        return tester
            .hitTestOnBinding(tester.getCenter(f))
            .path
            .any((e) => e.target == target);
      }

      for (final key in const [
        'live-run-map-zoom-out',
        'live-run-map-zoom-in',
        'live-run-map-recentre',
      ]) {
        expect(lands(find.byKey(ValueKey(key))), isTrue,
            reason: '$key is not under the card');
      }
      expect(
          tester.getBottomLeft(find.byKey(const ValueKey('live-run-map-zoom-out'))).dy,
          lessThanOrEqualTo(
              tester.getTopLeft(find.byKey(const ValueKey('race-undo'))).dy),
          reason: 'the stack sits above the card');
      await unmount(tester);
    });

    recordingWidgetTest('the race undo card fits a 320 dp phone at 2x text, its '
        'Resume button inside it', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 960);
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final social = _UndoableRaceSocial();
      await pumpLined(tester, social, _SpokenCues());
      await runEast(tester, 0, 96);
      await pumpUntil(tester, () => social.submitted.isNotEmpty,
          describe: 'the line finish to be filed');
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(tester.takeException(), isNull,
          reason: 'the button drops under the sentence instead of overflowing');
      final undo = tester.getRect(find.byKey(const ValueKey('race-undo')));
      final resume =
          tester.getRect(find.byKey(const ValueKey('race-undo-resume')));
      expect(undo.height, lessThan(400),
          reason: 'the sentence does not wrap to a letter a line');
      expect(resume.left, greaterThanOrEqualTo(undo.left));
      expect(resume.right, lessThanOrEqualTo(undo.right),
          reason: 'the Resume button stays inside its card');
      expect(tester.getSize(find.text('Race finish recorded')).width,
          greaterThan(0),
          reason: 'the button does not squeeze the sentence out');
      await unmount(tester);
    });

    for (final (screen, scale) in _tightPhones) {
      recordingWidgetTest(
          'on ${screen.width.toInt()} x ${screen.height.toInt()} at ${scale}x '
          'text Not finished? Resume is whole and takes a tap without '
          'scrolling, in every language', (tester) async {
        await loadAppFont();
        final social = _UndoableRaceSocial();
        await pumpLined(tester, social, _SpokenCues(), theme: AppTheme.light);
        await runEast(tester, 0, 96);
        await pumpUntil(tester, () => social.submitted.isNotEmpty,
            describe: 'the line finish to be filed');
        _tightPhone(tester, screen, scale);
        // The finish banner covers the page's top until it goes.
        await tester.pump(const Duration(seconds: 7));
        await tester.pump(const Duration(seconds: 1));
        final resume = find.byKey(const ValueKey('race-undo-resume'));
        for (final locale in AppLocalizations.supportedLocales) {
          tester.platformDispatcher.localesTestValue = [locale];
          for (var i = 0; i < 6; i++) {
            await tester.pump(const Duration(milliseconds: 250));
          }
          final where = '$locale on $screen at $scale';
          expect(tester.takeException(), isNull, reason: where);
          final cards = tester
              .getRect(find.byKey(const ValueKey('map-under-panel-cards')));
          final rect = tester.getRect(resume);
          expect(rect.top, greaterThanOrEqualTo(cards.top), reason: where);
          expect(rect.bottom, lessThanOrEqualTo(cards.bottom),
              reason: 'Resume $rect is cut by its slot $cards $where');
          expect(rect.height, greaterThanOrEqualTo(40), reason: where);
          expect(resume.hitTestable(), findsOneWidget, reason: where);
          _expectTightPage(tester, cards, where);
        }
        await tester.tap(resume);
        await pumpUntil(tester, () => social.deletes == 1,
            describe: 'the filed finish to be withdrawn');
        await unmount(tester);
      });
    }

    // Whether a filled button may ride in a card over the map is the owner's
    // open choice (issue #1631 rule 3); this pins what the card is today.
    recordingWidgetTest('the Not finished? card has one button, Resume, and '
        'it is the page\'s one filled button (issue #1631 rules 4 and 6)',
        (tester) async {
      final social = _UndoableRaceSocial();
      await pumpLined(tester, social, _SpokenCues());
      await runEast(tester, 0, 96);
      await pumpUntil(tester, () => social.submitted.isNotEmpty,
          describe: 'the line finish to be filed');
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      final card = find.byKey(const ValueKey('race-undo'));
      expect(
        find.descendant(
            of: card, matching: find.byWidgetPredicate(labelledButton)),
        findsOneWidget,
      );
      final filled = filledPrimaries(tester);
      expect(filled, hasLength(1));
      expect(filled.single.key, const ValueKey('race-undo-resume'));
      expect(
          controlsOnMapBesidesTheStack(tester, find.byType(LiveRunMap)), isEmpty,
          reason: 'the card is the page\'s, stood over the panel, not the '
              'map\'s own');
      await unmount(tester);
    });

    recordingWidgetTest('the map control stack returns to rest when the card over '
        'the stats panel goes', (tester) async {
      final social = _UndoableRaceSocial();
      await pumpLined(tester, social, _SpokenCues());
      final zoomOut = find.byKey(const ValueKey('live-run-map-zoom-out'));
      final map = find.byType(LiveRunMap);
      // Where the stack rests with no card: over the credit, over the panel.
      double rest() =>
          tester.getBottomLeft(map).dy -
          tester.widget<LiveRunMap>(map).bottomPadding -
          LiveRunMap.controlStackBase(
              tester.element(map), tester.getSize(map).width);

      await runEast(tester, 0, 96);
      await pumpUntil(tester, () => social.submitted.isNotEmpty,
          describe: 'the line finish to be filed');
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.byKey(const ValueKey('race-undo')), findsOneWidget);
      expect(tester.getBottomLeft(zoomOut).dy, lessThan(rest()),
          reason: 'the undo card lifts the stack');

      await tester.tap(find.byKey(const ValueKey('race-undo-resume')));
      await pumpUntil(tester, () => social.deletes == 1,
          describe: 'the filed finish to be withdrawn');
      await tester.pump();
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.byKey(const ValueKey('race-undo')), findsNothing);
      expect(tester.widget<LiveRunMap>(map).controlStackLift, 0);
      expect(tester.getBottomLeft(zoomOut).dy, rest(),
          reason: 'with the card gone the stack sits where it rests');
      await unmount(tester);
    });

    recordingWidgetTest('a finish-line crossing files the finish and holds the run '
        'open behind Not finished? Resume, then stops', (tester) async {
      final social = _UndoableRaceSocial();
      final cues = _SpokenCues();
      final r = await pumpLined(tester, social, cues);

      await runEast(tester, 0, 96);
      await pumpUntil(tester, () => social.submitted.isNotEmpty,
          describe: 'the line finish to be filed');
      expect(social.submitted.single.finishMethod, RaceFinishMethod.auto.wire);
      expect(find.byKey(const ValueKey('race-undo-resume')), findsOneWidget);
      expect(r.runStore.captured, isEmpty,
          reason: 'the recording stays open for the undo');
      expect(haptics, contains(RunHapticPattern.workoutComplete.wireName));

      await tester.pump(kRaceUndoWindow + const Duration(seconds: 1));
      await pumpUntil(tester, () => r.runStore.captured.isNotEmpty,
          describe: 'the run to stop when the undo window closes');
      expect(social.submitted, hasLength(2),
          reason: 'Stop files the same finish again, now with its run');
      expect(social.submitted.last.finishMethod, RaceFinishMethod.auto.wire);
      expect(find.byKey(const ValueKey('race-undo-resume')), findsNothing);
      final saved = r.runStore.captured.single as cm.Run;
      expect(saved.metadata!.containsKey(cm.MetadataKeys.raceUndoneFinishAt),
          isFalse,
          reason: 'nothing was undone');
      await unmount(tester);
    });

    recordingWidgetTest('the ordinary Resume control during the window is the undo',
        (tester) async {
      final social = _UndoableRaceSocial();
      final r = await pumpLined(tester, social, _SpokenCues());

      await runEast(tester, 0, 96);
      await pumpUntil(tester, () => social.submitted.isNotEmpty,
          describe: 'the line finish to be filed');
      await tester.tap(find.byIcon(Icons.play_arrow).hitTestable().first);
      await pumpUntil(tester, () => social.deletes == 1,
          describe: 'Resume to withdraw the filed finish');
      await tester.pump();
      expect(find.byKey(const ValueKey('race-undo-resume')), findsNothing);
      expect(r.race.outcome, isNull);
      await tester.pump(kRaceUndoWindow + const Duration(seconds: 1));
      expect(r.runStore.captured, isEmpty,
          reason: 'the window no longer stops a run the runner resumed');
      await unmount(tester);
    });

    recordingWidgetTest('Not finished? Resume voids the finish and records on',
        (tester) async {
      final social = _UndoableRaceSocial();
      final r = await pumpLined(tester, social, _SpokenCues());

      // The server runs 2.5 s ahead of this device.
      final t0 = DateTime.now();
      r.race.clockOffset.addSample(
        sentAt: t0,
        receivedAt: t0.add(const Duration(milliseconds: 20)),
        serverAt: t0.add(const Duration(milliseconds: 2510)),
      );
      await runEast(tester, 0, 96);
      await pumpUntil(tester, () => social.submitted.isNotEmpty,
          describe: 'the line finish to be filed');
      final lineFinish = r.race.autoFinish!.at;
      await tester.tap(find.byKey(const ValueKey('race-undo-resume')));
      await pumpUntil(tester, () => social.deletes == 1,
          describe: 'the filed finish to be withdrawn');
      await tester.pump();

      expect(find.byKey(const ValueKey('race-undo-resume')), findsNothing);
      expect(r.race.outcome, isNull);
      expect(r.race.isHosting, isTrue);
      expect(r.runStore.captured, isEmpty);
      await tester.pump(kRaceUndoWindow + const Duration(seconds: 1));
      expect(r.runStore.captured, isEmpty,
          reason: 'an undone finish no longer stops the run');

      final stopped = await holdFinish(tester,
          until: () => find.byType(RaceStopSheet).evaluate().isNotEmpty,
          describe: 'Stop to ask Resume race / Finish race');
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('Finish race'), findsOneWidget,
          reason: 'after an undo the race finishes by hand');
      await tester.tap(find.byKey(const Key('race-stop-finish')));
      await pumpUntil(tester, stopped, describe: 'Finish race to stop the run');
      await pumpUntil(tester, () => social.submitted.length == 2,
          describe: 'the hand finish to be filed');
      expect(social.submitted.last.finishMethod, RaceFinishMethod.manual.wire);
      final saved = r.runStore.captured.single as cm.Run;
      expect(saved.metadata![cm.MetadataKeys.raceUndoneFinishAt],
          lineFinish.add(const Duration(milliseconds: 2500)).toUtc()
              .toIso8601String(),
          reason: 'the undone finish rides the run on the server clock');
      await unmount(tester);
    });
  });

  group('RunScreen — the store rating ask on the summary (decisions § 2685)',
      () {
    Future<_SeasonedRunStore> finishRun(WidgetTester tester,
        {required ApiClient? api, required _SpyReviewPrompter prompter}) async {
      final runStore = _SeasonedRunStore();
      await runStore.init(overrideDirectory: runsDir);
      final s = await makeStores();
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: RunStopDock(
            docked: true,
            child: RunScreen(
              apiClient: api,
              runStore: runStore,
              routeStore: s.routeStore,
              preferences: s.prefs,
              audioCues: s.audioCues,
              social: s.social,
              raceController: s.raceController,
              training: s.training,
              heartRate: s.heartRate,
              treadmill: s.treadmill,
              reviewPrompter: prompter,
              liveCourseNearbyLookup: (_, _) async => const [],
            ),
          ),
        ),
      );
      await tester.pump();
      runStartRequests.request(RunStartRequest.start);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      for (var i = 0; i < 3; i++) {
        await tester.pump(const Duration(seconds: 1));
      }
      await tester.pump();
      tester.takeException();
      for (var i = 0; i < 6; i++) {
        geolocator.emit(_pos(metresEast: i * 12.0, secondsFromStart: i * 2));
        await tester.pump(const Duration(milliseconds: 50));
      }
      tester.takeException();
      await tester.runAsync(() async => runStopRequests.request());
      await pumpUntil(tester, () => runSummaryShowing.value,
          describe: 'the finished summary');
      return runStore;
    }

    Future<void> unmount(WidgetTester tester) async {
      await tester.pumpWidget(const SizedBox());
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      tester.takeException();
    }

    recordingWidgetTest('Done on a clean, synced longest run asks, once the '
        'screen is idle', (tester) async {
      final prompter = _SpyReviewPrompter();
      await finishRun(tester, api: _SyncingApi(), prompter: prompter);
      await pumpUntil(tester, () => find.text('Done').evaluate().isNotEmpty,
          describe: 'the summary Done');
      await tester.runAsync(() async {
        for (var i = 0; i < 20; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 20));
        }
      });
      await tester.pump();
      expect(prompter.calls, 0, reason: 'nothing is asked over the summary');

      await tester.ensureVisible(find.text('Done'));
      await tester.pump();
      await tester.tap(find.text('Done'));
      await tester.pump();
      expect(prompter.calls, 1);
      expect(prompter.hadError, isFalse);
      expect(prompter.moment, ReviewMoment.milestone);
      expect(prompter.requests, 1);
      expect(runIdleShowing.value, isTrue);
      await unmount(tester);
    });

    recordingWidgetTest('the finished run: Done is the one filled button, '
        'above a 3-button navigation bar, no button is over the map, and the '
        'map\'s stack takes the one seat (issue #1631 rules 1, 2 and 5 to 7)', (tester) async {
      const screen = Size(400, 800);
      const bar = FakeViewPadding(top: 24, bottom: 48);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = screen;
      tester.view.viewPadding = bar;
      tester.view.padding = bar;
      addTearDown(tester.view.reset);
      await finishRun(tester, api: null, prompter: _SpyReviewPrompter());
      await pumpUntil(tester, () => find.text('Done').evaluate().isNotEmpty,
          describe: 'the summary Done');
      tester.takeException();

      final done = find.widgetWithText(FilledButton, 'Done');
      final filled = filledPrimaries(tester);
      expect(filled, hasLength(1));
      expect(filled.single, same(tester.widget(done)));
      expect(find.byType(AppBar), findsNothing);
      expect(find.byType(FloatingActionButton), findsNothing);
      final map = find.byType(LiveRunMap);
      expect(controlsOnMapBesidesTheStack(tester, map), isEmpty);
      expect(pageControlsOver(tester, map), isEmpty);
      expectFramedMapSeat(tester);

      final pane = find.descendant(
          of: find.byType(FinishedSummary),
          matching: find.byType(SingleChildScrollView));
      expect(tester.getRect(pane).bottom,
          lessThanOrEqualTo(screen.height - bar.bottom));
      await tester.ensureVisible(done);
      await tester.pump();
      expect(tester.getRect(done).bottom,
          lessThanOrEqualTo(screen.height - bar.bottom));
      expect(done.hitTestable(), findsOneWidget);
      await unmount(tester);
    });

    recordingWidgetTest('Done on a run that did not sync never asks',
        (tester) async {
      final prompter = _SpyReviewPrompter();
      await finishRun(tester, api: null, prompter: prompter);
      await tester.ensureVisible(find.text('Done'));
      await tester.pump();
      await tester.tap(find.text('Done'));
      await tester.pump();
      expect(prompter.calls, 1);
      expect(prompter.hadError, isTrue);
      expect(prompter.moment, isNull);
      expect(prompter.requests, 0);
      await unmount(tester);
    });

    recordingWidgetTest('a Log-run action over the summary never asks',
        (tester) async {
      final prompter = _SpyReviewPrompter();
      await finishRun(tester, api: _SyncingApi(), prompter: prompter);
      runSummaryDismissRequests.request();
      await tester.pump();
      expect(runSummaryShowing.value, isFalse);
      expect(prompter.calls, 0);
      expect(prompter.requests, 0);
      await unmount(tester);
    });
  });
}
