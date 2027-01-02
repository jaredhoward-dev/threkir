import 'dart:async';
import 'dart:io';

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart' hide Route;
import 'package:flutter/material.dart' hide Route;
import 'package:flutter/services.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wakelock_plus_platform_interface/wakelock_plus_platform_interface.dart';

import '../lib/audio_cues.dart';
import '../lib/ble_heart_rate.dart';
import '../lib/ble_treadmill.dart';
import '../lib/l10n/gen/app_localizations.dart';
import '../lib/local_route_store.dart';
import '../lib/local_run_store.dart';
import '../lib/preferences.dart';
import '../lib/orphaned_recording.dart';
import '../lib/race_controller.dart';
import '../lib/screens/run_screen.dart';
import '../lib/sign_out.dart';
import '../lib/social_service.dart';
import '../lib/training_service.dart';
import '../lib/widgets/live_share_indicator.dart';
import 'pump_until.dart';
import 'run_idle_options.dart';
import 'pre_run_dialogs.dart';
import 'supabase_test_init.dart';

/// A recording belongs to whoever was signed in when it started, whoever is
/// signed in when it ends (decisions § 3476).

/// Signed-in fake that records the visibility + broadcast calls the stop
/// path makes. Every remote leg the stop path touches is overridden so
/// nothing reaches the (uninitialised-network) Supabase client.
class _LiveApi extends ApiClient {
  final List<String> calls = [];
  final List<String> begun = [];
  int pings = 0;

  @override
  String? get userId => user;

  String? user = 'user-a';

  final _changes = StreamController<String?>.broadcast(sync: true);

  @override
  Stream<String?> get authUserChanges => _changes.stream;

  void become(String? id) {
    user = id;
    _changes.add(id);
  }

  /// Held open, the search for a saved route the run fits does not answer.
  Completer<void>? linkGate;
  bool linkAsked = false;

  bool failConclude = false;
  final List<(String, String?)> concluded = [];

  @override
  Future<void> beginLiveBroadcast({
    required String runId,
    required DateTime startedAt,
    String activityType = 'run',
    bool safetyAudience = false,
    String? routeId,
  }) async {
    begun.add(runId);
    calls.add('begin');
  }

  @override
  Future<void> insertLivePing({
    required String runId,
    required double lat,
    required double lng,
    double? distanceM,
    int? elapsedS,
    int? bpm,
    double? ele,
    bool weakGps = false,
  }) async {
    pings++;
  }

  @override
  Future<List<RouteLinkCandidate>> fetchRouteLinkCandidates(
    List<Waypoint> track, {
    int maxResults = 5,
  }) async {
    linkAsked = true;
    await linkGate?.future;
    return const [];
  }

  @override
  Future<void> saveRun(Run run, {bool? isPublic, bool followersOnly = false}) async {
    calls.add('saveRun as $user');
  }

  @override
  Future<void> makeRunPublic(String runId) async {
    calls.add('makeRunPublic');
  }

  @override
  Future<void> makeRunPrivate(String runId) async {
    calls.add('makeRunPrivate');
  }

  @override
  Future<void> concludeLiveBroadcast(String runId) async {
    if (failConclude) throw const SocketException('offline');
    concluded.add((runId, user));
    calls.add('conclude');
  }
}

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

/// Spy store — captures saves in memory so the Finish flow stays on the
/// fake clock (see run_screen_recording_flow_test.dart for the rationale).
class _CapturingRunStore extends LocalRunStore {
  final List<dynamic> captured = [];

  @override
  Future<Run> save(run) async {
    captured.add(run);
    // save() returns the RESIDENT instance so markManySynced can identify it;
    // the spy has no store, so the argument IS the resident copy here.
    return run;
  }

  final Map<String, String?> owners = {};
  final List<Run> checkpoints = [];
  int clears = 0;
  bool failSave = false;

  /// Accounts deleted on this phone, and runs put away behind the screen.
  final Set<String> erased = {};
  final Set<String> putAway = {};

  @override
  bool isErased(String? owner) => erased.contains(owner);

  void eraseNow(String owner) {
    erased.add(owner);
    notifyListeners();
  }

  @override
  bool hasRun(String id) => putAway.contains(id) || super.hasRun(id);

  @override
  Future<Run?> saveRecording(Run run,
      {required String? owner, bool unlessHeld = false}) async {
    if (isErased(owner)) return null;
    if (failSave) throw const FileSystemException('disk full');
    captured.add(run);
    owners[run.id] = owner;
    return run;
  }

  @override
  Future<void> saveInProgress(Run run) async => checkpoints.add(run);

  @override
  Future<void> clearInProgress() async => clears++;

  @override
  Future<void> markSynced(String id) async {}
}

class _CountingRace extends RaceController {
  _CountingRace(super.social);

  int pings = 0;
  int results = 0;

  @override
  Future<void> pushPing({
    required double lat,
    required double lng,
    double? distanceM,
    int? elapsedS,
    int? bpm,
  }) async =>
      pings++;

  @override
  Future<void> submitResult({
    required String runId,
    required int durationS,
    required double distanceM,
  }) async =>
      results++;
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

Position _pos({
  required double metresEast,
  required int secondsFromStart,
}) {
  const lat = 47.37;
  const lngBase = 8.54;
  const metrePerDegLng = 111320 * 0.6773;
  return Position(
    longitude: lngBase + metresEast / metrePerDegLng,
    latitude: lat,
    timestamp: DateTime(2026, 4, 10, 10, 0, secondsFromStart),
    accuracy: 5,
    altitude: 400,
    altitudeAccuracy: 2,
    heading: 90,
    headingAccuracy: 5,
    speed: 2.5,
    speedAccuracy: 1,
  );
}

void main() {
  late _FakeGeolocatorPlatform geolocator;
  late Directory runsDir;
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

    mockMethodChannel('flutter.baseflow.com/permissions/methods',
        (call) async {
      switch (call.method) {
        case 'checkPermissionStatus':
        case 'requestPermissions':
          if (call.arguments is List) {
            return {for (final p in (call.arguments as List)) p: 1};
          }
          return 1;
        default:
          return null;
      }
    });
    mockMethodChannel('flutter_tts', (call) async => 1);
    mockMethodChannel('run_app/run_notification', (call) async => null);
    // share_plus — the pre-start "Share live link" hands the URL to the OS
    // sheet; resolve it so the test doesn't rely on the caught
    // MissingPluginException path.
    mockMethodChannel('dev.fluttercommunity.plus/share', (call) async => '');
    mockEventChannelAsSilent('step_count');
    mockEventChannelAsSilent('step_detection');

    runsDir = Directory.systemTemp.createTempSync('run_screen_live_vis_');
  });

  /// The store the last `pumpLiveRunScreen` built, so the teardown can wait on
  /// the in-progress recording write before deleting the directory under it.
  _CapturingRunStore? lastRunStore;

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
    // The incremental-save Timer.periodic drives `saveInProgress` fire-and-
    // forget, and that path is deliberately off the store's write chain, so
    // `debugWritesSettled()` does not answer for it. Deleting `runsDir` with
    // an append still in the air is the § 723 race — wait on the path's own
    // signal first (decisions § 1012).
    await lastRunStore?.debugInProgressSettled();
    lastRunStore = null;
    if (runsDir.existsSync()) runsDir.deleteSync(recursive: true);
  });

  Future<({_LiveApi api, _CapturingRunStore runStore, Preferences prefs})>
      pumpLiveRunScreen(WidgetTester tester,
          {Run? partial, _CountingRace? race}) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = Preferences();
    await prefs.init();
    await markPreRunDialogsSeen(prefs);

    final api = _LiveApi();
    final runStore = _CapturingRunStore();
    lastRunStore = runStore;
    runStore.currentUserIdProvider = () => api.userId;
    await runStore.init(overrideDirectory: runsDir);
    final social = SocialService();

    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: RunScreen(
          apiClient: api,
          runStore: runStore,
          routeStore: LocalRouteStore(),
          preferences: prefs,
          audioCues: AudioCues(),
          social: social,
          raceController: race ?? RaceController(social),
          training: TrainingService(),
          heartRate: BleHeartRate(),
          treadmill: BleTreadmill(),
          initialResumablePartial: partial,
        ),
      ),
    );
    await tester.pump();
    return (api: api, runStore: runStore, prefs: prefs);
  }

  /// Share the live link pre-start (attaches the broadcaster via the fake
  /// api), run through the countdown, feed a short track.
  Future<void> shareAndRecord(WidgetTester tester, _LiveApi api) async {
    await openRunOptions(tester);
    await tester.tap(find.text('Share live link'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(api.calls, contains('begin'),
        reason: 'the pre-start share must begin the live broadcast');

    await tester.tap(find.text('START'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    for (var i = 0; i < 3; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    tester.takeException(); // LiveRunMap tile-fetch noise

    for (var i = 0; i < 5; i++) {
      geolocator.emit(_pos(metresEast: i * 12.0, secondsFromStart: i * 2));
      await tester.pump(const Duration(milliseconds: 50));
    }
    tester.takeException();
  }

  Future<void> drainAndUnmount(WidgetTester tester) async {
    tester.takeException();
    await tester.pumpWidget(const SizedBox());
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    tester.takeException();
  }

  Future<void> finishAndSettle(WidgetTester tester, bool Function() until,
      {String describe = 'the run to be saved'}) async {
    await holdFinish(tester, until: until, describe: describe);
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    tester.takeException();
  }

  const signInAgain =
      'Run saved. Sign in to the account that started it to see it.';

  group('RunScreen — a recording that outlives a sign-out', () {
    testWidgets("is saved as its starter's, and nothing goes out as the next "
        "account's", (tester) async {
      final s = await pumpLiveRunScreen(tester);
      await shareAndRecord(tester, s.api);
      final pings = s.api.pings;
      expect(pings, greaterThan(0));

      s.api.user = null;
      await tester.pump(const Duration(seconds: 1));
      s.api.user = 'user-b';
      // Past the ping throttle and the 10 s checkpoint.
      for (var i = 5; i < 20; i++) {
        geolocator.emit(_pos(metresEast: i * 12.0, secondsFromStart: i * 2));
        await tester.pump(const Duration(seconds: 1));
      }
      expect(s.api.pings, pings);
      expect(s.runStore.checkpoints.map(recordingOwner).toSet(), {'user-a'});

      await finishAndSettle(tester, () => s.runStore.captured.isNotEmpty);

      final run = s.runStore.captured.single as Run;
      expect(run.track, isNotEmpty);
      expect(s.runStore.owners[run.id], 'user-a');
      expect(s.api.calls.where((c) => c.startsWith('saveRun')), isEmpty);
      expect(s.api.calls, isNot(contains('conclude')));
      expect(find.byKey(const ValueKey('live-share-keep-public-dialog')),
          findsNothing);
      expect(find.text(signInAgain), findsOneWidget);
      expect(find.text('START'), findsOneWidget,
          reason: 'the next account is not shown the summary');
      await drainAndUnmount(tester);
    });

    testWidgets('a save that fails keeps the checkpoint', (tester) async {
      final s = await pumpLiveRunScreen(tester);
      await shareAndRecord(tester, s.api);
      s.api.user = 'user-b';
      s.runStore.failSave = true;
      await finishAndSettle(tester, () => find.text('START').evaluate().isNotEmpty,
          describe: 'the start screen');
      expect(s.runStore.clears, 0);
      await drainAndUnmount(tester);
    });

    testWidgets('a save that fails keeps the checkpoint past the summary',
        (tester) async {
      final s = await pumpLiveRunScreen(tester);
      await shareAndRecord(tester, s.api);
      s.runStore.failSave = true;
      await finishAndSettle(tester, () => find.text('Done').evaluate().isNotEmpty,
          describe: 'the summary');
      await tester.ensureVisible(find.text('Done'));
      await tester.tap(find.text('Done'));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('START'), findsOneWidget);
      expect(s.runStore.clears, 0,
          reason: 'the summary said to reopen the app to recover this run');
      await drainAndUnmount(tester);
    });

    testWidgets('a new start puts a waiting checkpoint out of its way',
        (tester) async {
      final s = await pumpLiveRunScreen(tester);
      await tester.runAsync(() => File('${runsDir.path}/in_progress.json')
          .writeAsString('{"h":{"id":"waiting"},"w":[]}\n'));
      await shareAndRecord(tester, s.api);
      expect(File('${runsDir.path}/in_progress.json').existsSync(), isFalse);
      expect(
          runsDir
              .listSync()
              .where((f) => f.path.endsWith('_in_progress.json')),
          hasLength(1));
      await drainAndUnmount(tester);
    });

    testWidgets('with nobody signed in, the summary says how to see it',
        (tester) async {
      final s = await pumpLiveRunScreen(tester);
      await shareAndRecord(tester, s.api);
      s.api.user = null;
      await finishAndSettle(tester, () => s.runStore.captured.isNotEmpty);
      expect(s.runStore.owners.values, ['user-a']);
      expect(find.text(signInAgain), findsOneWidget);
      expect(s.api.calls.where((c) => c.startsWith('saveRun')), isEmpty);
      await drainAndUnmount(tester);
    });

    testWidgets('signed back in, it uploads and concludes as before',
        (tester) async {
      final s = await pumpLiveRunScreen(tester);
      await shareAndRecord(tester, s.api);
      s.api.user = 'user-b';
      await tester.pump(const Duration(seconds: 1));
      s.api.user = 'user-a';
      await finishAndSettle(tester, () => s.api.calls.contains('conclude'),
          describe: 'the share to be concluded');
      expect(s.api.calls, contains('saveRun as user-a'));
      await drainAndUnmount(tester);
    });

    testWidgets('a link shared before the start is not carried to the next '
        "account's run", (tester) async {
      final s = await pumpLiveRunScreen(tester);
      await openRunOptions(tester);
      await tester.tap(find.text('Share live link'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      final shared = s.api.begun.single;
      s.api.user = 'user-b';
      await tester.tap(find.text('START'));
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(seconds: 1));
      }
      tester.takeException();
      for (var i = 0; i < 5; i++) {
        geolocator.emit(_pos(metresEast: i * 12.0, secondsFromStart: i * 2));
        await tester.pump(const Duration(milliseconds: 50));
      }
      await finishAndSettle(tester, () => s.runStore.captured.isNotEmpty);
      final run = s.runStore.captured.first as Run;
      expect(run.id, isNot(shared));
      expect(s.runStore.owners[run.id], 'user-b');
      expect(s.api.begun, [shared]);
      expect(s.api.pings, 0);
      await drainAndUnmount(tester);
    });
  });

  const notKept = 'Run not kept. The account that started it has been deleted.';

  group('RunScreen — a recording whose account is deleted (decisions § 3501)',
      () {
    for (final next in ['user-b', null]) {
      testWidgets(
          'goes on until Stop, sends nothing more and is dropped, with '
          '${next ?? 'nobody'} signed in', (tester) async {
        final race = _CountingRace(SocialService());
        final s = await pumpLiveRunScreen(tester, race: race);
        await shareAndRecord(tester, s.api);
        final pings = s.api.pings;
        final racePings = race.pings;
        expect(pings, greaterThan(0));
        expect(racePings, greaterThan(0));

        s.runStore.erased.add('user-a');
        s.api.become(null);
        if (next != null) s.api.become(next);
        for (var i = 5; i < 20; i++) {
          geolocator.emit(_pos(metresEast: i * 12.0, secondsFromStart: i * 2));
          await tester.pump(const Duration(seconds: 1));
        }
        tester.takeException();
        expect(find.text('START'), findsNothing,
            reason: 'a deletion does not stop the recorder');
        expect(s.api.pings, pings);
        expect(race.pings, racePings);
        expect(s.runStore.checkpoints.map(recordingOwner).toSet(), {'user-a'},
            reason: 'the store refuses it by its owner');

        await finishAndSettle(
            tester, () => find.text('START').evaluate().isNotEmpty,
            describe: 'the start screen');
        expect(s.runStore.captured, isEmpty);
        expect(s.runStore.clears, greaterThan(0));
        expect(race.results, 0);
        expect(s.api.calls, ['begin']);
        expect(find.byType(FinishedSummary), findsNothing);
        expect(find.text(notKept), findsOneWidget);
        await drainAndUnmount(tester);
      });
    }
  });

  group('RunScreen — the live chip (decisions § 3522)', () {
    final chip = find.byType(LiveShareIndicator);

    testWidgets('goes out while its account is not signed in, and is back with '
        'it', (tester) async {
      final s = await pumpLiveRunScreen(tester);
      await shareAndRecord(tester, s.api);
      expect(chip, findsOneWidget);

      s.api.become(null);
      await tester.pump(const Duration(milliseconds: 50));
      expect(chip, findsNothing);
      s.api.become('user-b');
      await tester.pump(const Duration(milliseconds: 50));
      expect(chip, findsNothing);

      s.api.become('user-a');
      await tester.pump(const Duration(milliseconds: 50));
      expect(chip, findsOneWidget);
      await finishAndSettle(tester, () => s.runStore.captured.isNotEmpty);
      await drainAndUnmount(tester);
    });

    testWidgets('goes out when its account is deleted', (tester) async {
      final s = await pumpLiveRunScreen(tester);
      await shareAndRecord(tester, s.api);
      s.runStore.eraseNow('user-a');
      await tester.pump(const Duration(milliseconds: 50));
      expect(chip, findsNothing);
      expect(find.text('START'), findsNothing,
          reason: 'the recording goes on');
      s.api.become(null);
      await finishAndSettle(
          tester, () => find.text('START').evaluate().isNotEmpty,
          describe: 'the start screen');
      await drainAndUnmount(tester);
    });
  });

  group('RunScreen — signing out while a live link is shared '
      '(decisions § 3490)', () {
    Future<void> signOut(WidgetTester tester, _LiveApi api) async {
      var done = false;
      unawaited(signOutAfterSettling(
        settlePending: () async {},
        signOut: () async => api.become(null),
      ).whenComplete(() => done = true));
      await pumpUntil(tester, () => done, describe: 'the sign-out');
      await tester.pump(const Duration(milliseconds: 50));
    }

    testWidgets('ends the share as its owner, and the recording goes on',
        (tester) async {
      final s = await pumpLiveRunScreen(tester);
      await shareAndRecord(tester, s.api);
      final shared = s.api.begun.single;
      await signOut(tester, s.api);
      expect(s.api.concluded, [(shared, 'user-a')]);
      expect(find.text('Live sharing stopped'), findsOneWidget);

      final pings = s.api.pings;
      for (var i = 5; i < 20; i++) {
        geolocator.emit(_pos(metresEast: i * 12.0, secondsFromStart: i * 2));
        await tester.pump(const Duration(seconds: 1));
      }
      await finishAndSettle(tester, () => s.runStore.captured.isNotEmpty);
      final run = s.runStore.captured.single as Run;
      expect(run.id, shared);
      expect(run.track.length, greaterThan(5));
      expect(s.runStore.owners[shared], 'user-a');
      expect(s.api.pings, pings);
      expect(s.api.concluded, hasLength(1));
      await drainAndUnmount(tester);
    });

    testWidgets('that the server did not take leaves it to the finish',
        (tester) async {
      final s = await pumpLiveRunScreen(tester);
      await shareAndRecord(tester, s.api);
      s.api.failConclude = true;
      await signOut(tester, s.api);
      expect(s.api.user, isNull);
      expect(s.api.concluded, isEmpty);
      expect(find.text('Live sharing stopped'), findsNothing);

      s.api.failConclude = false;
      s.api.become('user-a');
      await finishAndSettle(tester, () => s.api.concluded.isNotEmpty,
          describe: 'the share to be concluded');
      expect(s.api.concluded.single, (s.api.begun.single, 'user-a'));
      await drainAndUnmount(tester);
    });

    testWidgets('before the start: the ended link is not used by a later run',
        (tester) async {
      final s = await pumpLiveRunScreen(tester);
      await openRunOptions(tester);
      await tester.tap(find.text('Share live link'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      final shared = s.api.begun.single;
      await signOut(tester, s.api);
      expect(s.api.concluded, [(shared, 'user-a')]);

      s.api.become('user-a');
      await tester.tap(find.text('START'));
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(seconds: 1));
      }
      tester.takeException();
      for (var i = 0; i < 5; i++) {
        geolocator.emit(_pos(metresEast: i * 12.0, secondsFromStart: i * 2));
        await tester.pump(const Duration(milliseconds: 50));
      }
      await finishAndSettle(tester, () => s.runStore.captured.isNotEmpty);
      expect((s.runStore.captured.first as Run).id, isNot(shared));
      expect(s.api.begun, [shared]);
      await drainAndUnmount(tester);
    });

    testWidgets('with nothing shared, asks the server nothing', (tester) async {
      final s = await pumpLiveRunScreen(tester);
      await signOut(tester, s.api);
      expect(s.api.calls, isEmpty);
      await drainAndUnmount(tester);
      expect(liveShareEnders, isEmpty);
    });
  });

  group('RunScreen — a finished summary that outlives a sign-out '
      '(decisions § 3490)', () {
    final question = find.byKey(const ValueKey('live-share-keep-public-dialog'));
    final summary = find.byType(FinishedSummary);

    Future<bool Function()> untilAsked(WidgetTester tester) async {
      final stopped = await holdFinish(tester,
          until: () => question.evaluate().isNotEmpty,
          describe: 'the question about the share');
      await tester.pump(const Duration(milliseconds: 400));
      tester.takeException();
      return stopped;
    }

    testWidgets('goes, with its open question, when another account signs in, '
        'and not before', (tester) async {
      final s = await pumpLiveRunScreen(tester);
      await shareAndRecord(tester, s.api);
      final stopped = await untilAsked(tester);

      s.api.become(null);
      await tester.pump(const Duration(milliseconds: 400));
      expect(summary, findsOneWidget,
          reason: 'an expired session is not another runner');
      expect(question, findsOneWidget);

      s.api.become('user-b');
      await pumpUntil(tester, stopped, describe: 'the stop path to finish');
      await tester.pump(const Duration(milliseconds: 400));
      expect(question, findsNothing);
      expect(summary, findsNothing);
      expect(find.text('START'), findsOneWidget);
      expect(s.api.calls.where((c) => c.startsWith('makeRun')), isEmpty);
      expect(s.runStore.owners.values.toSet(), {'user-a'});
      await drainAndUnmount(tester);
    });

    testWidgets('stays for the same runner signing in again', (tester) async {
      final s = await pumpLiveRunScreen(tester);
      await shareAndRecord(tester, s.api);
      final stopped = await untilAsked(tester);
      s.api.become(null);
      s.api.become('user-a');
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.text('Keep private'));
      await pumpUntil(tester, stopped, describe: 'the choice to be sent');
      expect(s.api.calls, contains('makeRunPrivate'));
      expect(summary, findsOneWidget);
      await drainAndUnmount(tester);
    });

    testWidgets('a choice made after the sign-out is not sent', (tester) async {
      final s = await pumpLiveRunScreen(tester);
      await shareAndRecord(tester, s.api);
      final stopped = await untilAsked(tester);
      s.api.become(null);
      await tester.tap(find.text('Keep public'));
      await pumpUntil(tester, stopped, describe: 'the stop path to finish');
      await tester.pump(const Duration(milliseconds: 400));
      expect(s.api.calls, isNot(contains('makeRunPublic')));
      expect(find.textContaining('Could not make run public'), findsOneWidget);
      await drainAndUnmount(tester);
    });

    testWidgets('a summary closed before its upload sends nothing as the next '
        'account', (tester) async {
      final s = await pumpLiveRunScreen(tester);
      await shareAndRecord(tester, s.api);
      s.api.linkGate = Completer<void>();
      final stopped = await holdFinish(tester,
          until: () => s.api.linkAsked, describe: 'the search for its route');
      await tester.pump();
      s.api.become('user-b');
      await tester.pump(const Duration(milliseconds: 400));
      expect(summary, findsNothing);
      s.api.linkGate!.complete();
      await pumpUntil(tester, stopped, describe: 'the stop path to finish');
      expect(s.api.calls, ['begin']);
      await drainAndUnmount(tester);
    });

    testWidgets('whose run was not saved leaves the checkpoint',
        (tester) async {
      final s = await pumpLiveRunScreen(tester);
      await shareAndRecord(tester, s.api);
      s.runStore.failSave = true;
      await finishAndSettle(tester, () => summary.evaluate().isNotEmpty,
          describe: 'the summary');
      s.api.become('user-b');
      await tester.pump(const Duration(milliseconds: 400));
      expect(summary, findsNothing);
      expect(s.runStore.clears, 0);
      await drainAndUnmount(tester);
    });
  });

  group('RunScreen — an unfinished run found at launch', () {
    Run partial(String? owner) => Run(
          id: 'partial-1',
          startedAt: DateTime(2026, 4, 10, 9),
          duration: const Duration(minutes: 40),
          distanceMetres: 8000,
          source: RunSource.app,
          track: const [Waypoint(lat: 47.37, lng: 8.54)],
          metadata: {'activity_type': 'run', 'created_by_user_id': ?owner},
        );

    testWidgets('is put away, not offered, when it is another account\'s',
        (tester) async {
      final s = await pumpLiveRunScreen(tester, partial: partial('user-z'));
      await tester.pump();
      await tester.pump();
      expect(find.text('Resume your run?'), findsNothing);
      expect(s.runStore.owners, {'partial-1': 'user-z'});
      expect(s.runStore.clears, 1);
      await drainAndUnmount(tester);
    });

    testWidgets('Discard pressed by the next account does not discard it',
        (tester) async {
      final s = await pumpLiveRunScreen(tester, partial: partial('user-a'));
      await tester.pump();
      expect(find.text('Resume your run?'), findsOneWidget);
      s.api.user = 'user-b';
      await tester.tap(find.text('Discard'));
      await tester.pump();
      await tester.pump();
      expect(s.runStore.owners, {'partial-1': 'user-a'});
      await drainAndUnmount(tester);
    });

    testWidgets('is dropped, not offered, when its account was deleted',
        (tester) async {
      final s = await pumpLiveRunScreen(tester);
      s.runStore.erased.add('user-z');
      orphanedRecording.value = partial('user-z');
      await tester.pump();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(orphanedRecording.value, isNull);
      expect(find.text('Resume your run?'), findsNothing);
      expect(s.runStore.owners, isEmpty);
      expect(s.runStore.clears, 1);
      expect(find.text(notKept), findsOneWidget);
      await drainAndUnmount(tester);
    });

    for (final answer in ['Resume', 'Finish now', 'Discard']) {
      testWidgets('$answer drops it once its account was deleted',
          (tester) async {
        final s = await pumpLiveRunScreen(tester, partial: partial('user-a'));
        await tester.pump();
        s.runStore.erased.add('user-a');
        s.api.user = null;
        await tester.tap(find.text(answer));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        expect(s.runStore.owners, isEmpty);
        expect(s.runStore.clears, 1);
        expect(find.text('START'), findsOneWidget);
        expect(find.text(notKept), findsOneWidget);
        await drainAndUnmount(tester);
      });
    }

    testWidgets('Discard says the run was kept when a sign-out had saved it',
        (tester) async {
      final s = await pumpLiveRunScreen(tester, partial: partial('user-a'));
      await tester.pump();
      s.api.user = null;
      s.runStore.putAway.add('partial-1');
      await tester.tap(find.text('Discard'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text(signInAgain), findsOneWidget);
      expect(find.text('Discarded your previous run.'), findsNothing);
      await drainAndUnmount(tester);
    });

    testWidgets('Discard with the checkpoint still there discards it',
        (tester) async {
      final s = await pumpLiveRunScreen(tester, partial: partial('user-a'));
      await tester.pump();
      await tester.tap(find.text('Discard'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(s.runStore.clears, 1);
      expect(find.text('Discarded your previous run.'), findsOneWidget);
      await drainAndUnmount(tester);
    });

    testWidgets('Finish now saves it as its own account\'s', (tester) async {
      final s = await pumpLiveRunScreen(tester, partial: partial('user-a'));
      await tester.pump();
      s.api.user = null;
      await tester.tap(find.text('Finish now'));
      await tester.pump();
      await tester.pump();
      expect(s.runStore.owners, {'partial-1': 'user-a'});
      await drainAndUnmount(tester);
    });
  });
}
