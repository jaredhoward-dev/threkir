// Issue #1594 IK-10: start a run and turn the phone so Android's 3-button
// navigation bar is on the side. Do Stop, Pause, Lap or the re-centre button
// sit under the bar, and does a long list (Runs) keep its rows clear of it?
//
// In landscape the bar is a 48 dp side inset, on the left or the right
// depending on which way the phone turned. The recorder and the Runs list
// only ever mount inside the shell, so both are driven through the real
// shell with the real recorder: the inset each control sees is the one the
// shell hands it.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:core_models/core_models.dart' as cm;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wakelock_plus_platform_interface/wakelock_plus_platform_interface.dart';

import '../lib/audio_cues.dart';
import '../lib/ble_heart_rate.dart';
import '../lib/ble_treadmill.dart';
import '../lib/l10n/gen/app_localizations.dart';
import '../lib/local_food_store.dart';
import '../lib/local_gear_store.dart';
import '../lib/local_gym_store.dart';
import '../lib/local_route_store.dart';
import '../lib/local_run_store.dart';
import '../lib/preferences.dart';
import '../lib/race_controller.dart';
import '../lib/screens/home_screen.dart';
import '../lib/screens/run_screen.dart';
import '../lib/social_service.dart';
import '../lib/training_service.dart';
import '../lib/widgets/run_list_tile.dart';
import 'pre_run_dialogs.dart';
import 'pump_until.dart';
import 'store_write_watch.dart';
import 'supabase_test_init.dart';
import 'three_button_nav_bar.dart' show kThreeButtonNavBar;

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
  Future<void> toggle({required bool enable}) async {
    _on = enable;
  }

  @override
  Future<bool> get enabled async => _on;
}

Position _pos({required double metresEast, required int secondsFromStart}) {
  const metrePerDegLng = 111320 * 0.6773;
  return Position(
    longitude: 8.54 + metresEast / metrePerDegLng,
    latitude: 47.37,
    timestamp: DateTime(2026, 4, 10, 10, 0, secondsFromStart),
    accuracy: 5,
    altitude: 400,
    altitudeAccuracy: 2,
    heading: 90,
    headingAccuracy: 5,
    speed: 6,
    speedAccuracy: 1,
  );
}

/// The landscape screens IK-10 asks about: a 360 dp-tall phone turned on its
/// side, a shorter one, and a large phone past the 840 dp breakpoint, where
/// the shell swaps its bottom bar for a rail and the panel keeps its own Stop.
const _screens = [Size(800, 360), Size(640, 360), Size(900, 412)];

/// Landscape Android draws the status bar along the top as well.
const _statusBar = 24.0;

enum _Side { left, right }

void main() {
  late _FakeGeolocatorPlatform geolocator;
  final tempDirs = <Directory>[];
  final mockedChannels = <MethodChannel>[];
  var supabaseReady = false;

  void mockChannel(MethodChannel channel,
      Future<Object?> Function(MethodCall) handler) {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, handler);
    mockedChannels.add(channel);
  }

  Directory tempDir(String prefix) {
    final dir = Directory.systemTemp.createTempSync(prefix);
    tempDirs.add(dir);
    return dir;
  }

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await initializeDateFormatting();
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

  setUp(() {
    geolocator = _FakeGeolocatorPlatform();
    GeolocatorPlatform.instance = geolocator;
    WakelockPlusPlatformInterface.instance = _NoOpWakelock();
    mockChannel(const MethodChannel('flutter.baseflow.com/permissions/methods'),
        (call) async {
      if (call.arguments is List) {
        return {for (final p in (call.arguments as List)) p: 1};
      }
      return 1;
    });
    mockChannel(const MethodChannel('flutter_tts'), (call) async => 1);
    mockChannel(
        const MethodChannel('run_app/run_notification'), (call) async => null);
    mockChannel(const MethodChannel('step_count', StandardMethodCodec()),
        (call) async => null);
    mockChannel(const MethodChannel('step_detection', StandardMethodCodec()),
        (call) async => null);
  });

  tearDown(() async {
    for (final channel in mockedChannels) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    }
    mockedChannels.clear();
    await geolocator.dispose();
    runRecordingActive.value = false;
    runSummaryShowing.value = false;
    for (final dir in tempDirs) {
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    }
    tempDirs.clear();
  });

  /// The phone turned with the bar on [side], at [textScale].
  EdgeInsets landscape(WidgetTester tester, Size size, _Side side,
      double textScale) {
    final bar = FakeViewPadding(
      top: _statusBar,
      left: side == _Side.left ? kThreeButtonNavBar : 0,
      right: side == _Side.right ? kThreeButtonNavBar : 0,
    );
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    tester.view.viewPadding = bar;
    tester.view.padding = bar;
    tester.view.systemGestureInsets = bar;
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    return EdgeInsets.fromLTRB(bar.left, bar.top, bar.right, bar.bottom);
  }

  /// Every layout overflow reported from here on; other errors (the map's
  /// tile fetches, which have no network here) pass through as before.
  List<String> collectOverflows() {
    final overflows = <String>[];
    final previous = FlutterError.onError;
    FlutterError.onError = (details) {
      final text = details.toString();
      if (text.contains('overflowed')) overflows.add(text);
      previous?.call(details);
    };
    addTearDown(() => FlutterError.onError = previous);
    return overflows;
  }

  Future<LocalRunStore> pumpShell(
    WidgetTester tester, {
    List<cm.Run> runs = const [],
  }) async {
    SharedPreferences.setMockInitialValues({
      'runs_filters_v1': jsonEncode({'range': 'all', 'sort': 'newest'}),
    });
    final prefs = Preferences();
    await prefs.init();
    await markPreRunDialogsSeen(prefs);
    final store = LocalRunStore();
    await store.init(overrideDirectory: tempDir('landscape_runs_'));
    if (runs.isNotEmpty) {
      await tester.runAsync(() async => store.saveManyFromRemote(runs));
    }
    final gearStore = LocalGearStore();
    await gearStore.init(overrideDirectory: tempDir('landscape_gear_'));
    final gymStore = LocalGymStore();
    await gymStore.init(overrideDirectory: tempDir('landscape_gym_'));
    final foodStore = LocalFoodStore();
    await foodStore.init(overrideDirectory: tempDir('landscape_food_'));
    final social = SocialService();

    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: HomeScreen(
          apiClient: null,
          runStore: store,
          routeStore: LocalRouteStore(),
          gearStore: gearStore,
          gymStore: gymStore,
          foodStore: foodStore,
          preferences: prefs,
          audioCues: AudioCues(),
          social: social,
          raceController: RaceController(social),
          training: TrainingService(),
          heartRate: BleHeartRate(),
          treadmill: BleTreadmill(),
        ),
      ),
    );
    await tester.pump();
    return store;
  }

  Future<void> unmount(WidgetTester tester) async {
    await pumpUntilStoreWritesSettle(tester);
    await tester.pumpWidget(const SizedBox());
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    await pumpUntilStoreWritesSettle(tester);
    tester.takeException();
  }

  Finder labelled(String label) => find.byWidgetPredicate(
      (w) => w is Semantics && w.properties.label == label);

  /// [control] lies wholly inside the screen less its insets, keeps a 48 dp
  /// target, and is what a tap at its centre reaches rather than the map,
  /// the panel or the bar under it.
  void expectClear(WidgetTester tester, Finder control, String name,
      Size screen, EdgeInsets inset, String where) {
    expect(control, findsOneWidget, reason: '$name is shown $where');
    final rect = tester.getRect(control);
    expect(rect.left, greaterThanOrEqualTo(inset.left),
        reason: '$name (${rect.left}..${rect.right}) sits '
            '${inset.left - rect.left} dp under the left bar $where');
    expect(rect.right, lessThanOrEqualTo(screen.width - inset.right),
        reason: '$name (${rect.left}..${rect.right}) sits '
            '${rect.right - (screen.width - inset.right)} dp under the right '
            'bar $where');
    expect(rect.top, greaterThanOrEqualTo(inset.top),
        reason: '$name is under the status bar $where');
    expect(rect.bottom, lessThanOrEqualTo(screen.height - inset.bottom),
        reason: '$name runs off the foot of the screen $where');
    expect(rect.width, greaterThanOrEqualTo(48), reason: '$name $where');
    expect(rect.height, greaterThanOrEqualTo(48), reason: '$name $where');
    expect(control.hitTestable(), findsOneWidget,
        reason: 'a tap on $name lands on something else $where');
  }

  /// Lap and Pause each announce themselves in a top banner, which is an
  /// overlay over the whole page while it shows; the controls are checked
  /// once it has gone.
  Future<void> outlastBanner(WidgetTester tester) async {
    for (var i = 0; i < 28; i++) {
      await tester.pump(const Duration(milliseconds: 250));
    }
    tester.takeException();
  }

  Future<void> tapControl(WidgetTester tester, Finder control) async {
    await tester.tap(control);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    tester.takeException();
  }

  // The Stop's own square, not the button with its caption under it. The
  // collapsed bar's Stop stays mounted under the expanded panel on the rail,
  // behind an IgnorePointer, so the Stop is the one a tap can reach.
  final stop = find
      .byWidgetPredicate(
          (w) => w is Semantics && w.properties.label == 'Stop and save run')
      .hitTestable();
  const recentre = ValueKey('live-run-map-recentre');

  group('the recorder in landscape with the 3-button bar on the side', () {
    for (final screen in _screens) {
      final size = '${screen.width.toInt()} x ${screen.height.toInt()}';
      for (final side in _Side.values) {
        for (final scale in const [1.0, 2.0]) {
          testWidgets(
              '$size, bar on the ${side.name}, ${scale}x text: Stop, Pause, '
              'Lap, Resume and re-centre stay clear of the bar and take a tap',
              (tester) async {
            final inset = landscape(tester, screen, side, scale);
            final overflows = collectOverflows();
            final runStore = await pumpShell(tester);
            final rail = tester.any(find.byType(NavigationRail));

            final runButton = rail
                ? find.descendant(
                    of: find.byType(NavigationRail),
                    matching: find.byType(FloatingActionButton))
                : find.byType(FloatingActionButton);
            await tester.tap(runButton);
            await tester.pump();
            await tester.pump(const Duration(milliseconds: 400));
            tester.takeException();
            final panelStart = find.text('START');
            await tester.tap(tester.any(panelStart) ? panelStart : runButton);
            await tester.pump();
            await tester.pump(const Duration(milliseconds: 50));
            for (var i = 0; i < 3; i++) {
              await tester.pump(const Duration(seconds: 1));
            }
            await tester.pump();
            await tester.pump(const Duration(milliseconds: 50));
            tester.takeException();
            expect(runRecordingActive.value, isTrue);
            for (var i = 0; i < 6; i++) {
              geolocator
                  .emit(_pos(metresEast: i * 12.0, secondsFromStart: i * 2));
              await tester.pump(const Duration(milliseconds: 50));
            }
            for (var i = 0; i < 8; i++) {
              await tester.pump(const Duration(milliseconds: 250));
            }
            tester.takeException();

            final where = 'recording at $size, bar on the ${side.name}, '
                '${scale}x text${rail ? ' (rail)' : ''}';
            expectClear(tester, stop, 'Stop', screen, inset, where);
            expectClear(
                tester, labelled('Pause run'), 'Pause', screen, inset, where);
            expectClear(
                tester, labelled('Mark lap'), 'Lap', screen, inset, where);
            expectClear(tester, find.byKey(recentre), 'Re-centre', screen,
                inset, where);

            // The top band (the next turn, "to go", every warning) has height
            // to draw in: under the map, the panel left it none here.
            final band = tester.widget<RunTopOverlay>(find.byType(RunTopOverlay));
            final body = tester.getSize(find.byType(RunScreen));
            expect(band.endInset, greaterThanOrEqualTo(320), reason: where);
            expect(
                body.height - _statusBar - 8 - band.bottomClearance -
                    band.stackClearance,
                // The test font is twice as wide as the app's, so at 2x the
                // credit under the band takes three lines, not two.
                greaterThanOrEqualTo(scale == 1 ? 80 : 28),
                reason: where);

            await tapControl(tester, labelled('Mark lap'));
            expect(labelled('Mark lap, 1 so far'), findsOneWidget,
                reason: 'the tap on Lap reached it $where');
            await outlastBanner(tester);
            await tapControl(tester, find.byKey(recentre));
            await tapControl(tester, labelled('Pause run'));
            expect(labelled('Resume run'), findsOneWidget,
                reason: 'the tap on Pause reached it $where');
            await outlastBanner(tester);

            final paused = where.replaceFirst('recording', 'paused');
            expectClear(tester, stop, 'Finish', screen, inset, paused);
            expectClear(tester, labelled('Resume run'), 'Resume', screen,
                inset, paused);
            expectClear(tester, labelled('Mark lap, 1 so far'), 'Lap', screen,
                inset, paused);
            expectClear(tester, find.byKey(recentre), 'Re-centre', screen,
                inset, paused);
            await tapControl(tester, labelled('Resume run'));
            expect(labelled('Pause run'), findsOneWidget,
                reason: 'the tap on Resume reached it $where');

            final button = tester.widget<HoldToStopButton>(
                find.ancestor(of: stop, matching: find.byType(HoldToStopButton)));
            // On the rail the panel's Stop is the stop itself, whose save
            // runs on the real event loop that pumpUntil turns.
            button.onHoldComplete();
            await pumpUntil(
                tester, () => tester.any(find.byType(FinishedSummary)),
                describe: 'the finished summary after the Stop hold');
            tester.takeException();
            expect(runStore.runs, hasLength(1));
            expect(overflows, isEmpty, reason: where);
            await unmount(tester);
          });
        }
      }
    }
  });

  group('the Runs list in landscape with the 3-button bar on the side', () {
    final now = DateTime.now().toUtc();
    final runs = [
      for (var d = 1; d <= 25; d++)
        cm.Run(
          id: 'landscape-run-$d',
          startedAt: now.subtract(Duration(days: d)),
          duration: Duration(seconds: 1500 + d * 60),
          distanceMetres: 5000.0 + d * 250,
          source: cm.RunSource.app,
          metadata: const {'activity_type': 'run'},
        ),
    ];

    for (final screen in _screens) {
      final size = '${screen.width.toInt()} x ${screen.height.toInt()}';
      for (final side in _Side.values) {
        // Not 640 x 360 at 2x: there the hub's pinned tabs and filters leave
        // the list a 26 dp viewport, which no row fits (decisions § 2984).
        for (final scale in [1.0, if (screen.width > 640) 2.0]) {
          testWidgets(
              '$size, bar on the ${side.name}, ${scale}x text: every row '
              'stays clear of the bar as the list scrolls end to end',
              (tester) async {
            final inset = landscape(tester, screen, side, scale);
            final overflows = collectOverflows();
            await pumpShell(tester, runs: runs);
            final where = 'at $size, bar on the ${side.name}, ${scale}x text';

            await tester.tap(tester.any(find.byType(NavigationBar))
                ? find.byType(NavigationDestination).at(1)
                : find.descendant(
                    of: find.byType(NavigationRail),
                    matching: find.byWidgetPredicate((w) =>
                        w is Text &&
                        (w.data == 'Training' || w.data == 'Fitness'))));
            await tester.pump();
            await tester.pump(const Duration(milliseconds: 400));
            await tester.tap(find.text('Runs').first);
            await tester.pump();
            await tester.pump(const Duration(milliseconds: 400));
            // In landscape the hub's heading, tabs and filters fill the page,
            // and the list under them is built once they have scrolled away.
            await pumpUntil(tester, () {
              if (tester.any(find.byType(RunListTile))) return true;
              for (final e in find
                  .byWidgetPredicate((w) =>
                      w is Scrollable && w.axisDirection == AxisDirection.down)
                  .evaluate()) {
                final p = ((e as StatefulElement).state as ScrollableState)
                    .position;
                if (p.hasContentDimensions && p.pixels < p.maxScrollExtent) {
                  p.jumpTo(p.maxScrollExtent);
                }
              }
              return false;
            }, describe: 'the seeded runs to fill the list');
            tester.takeException();

            final list = find
                .ancestor(
                    of: find.byType(RunListTile).first,
                    matching: find.byType(Scrollable))
                .first;
            final position = tester.state<ScrollableState>(list).position;
            position.jumpTo(position.minScrollExtent);
            await tester.pump();
            // Only what the list lays out: the Home page kept alive behind
            // it reported its own layout on the first frame.
            overflows.clear();
            expect(position.maxScrollExtent, greaterThan(0),
                reason: 'a page of runs scrolls $where');
            final seen = <String>{};
            for (var step = 0; step <= 80; step++) {
              for (final row in find.byType(RunListTile).evaluate()) {
                final box = row.renderObject! as RenderBox;
                final rect = box.localToGlobal(Offset.zero) & box.size;
                if (rect.bottom <= 0 || rect.top >= screen.height) continue;
                final id = (row.widget.key as ValueKey<String>?)?.value ??
                    rect.top.toString();
                seen.add(id);
                expect(rect.left, greaterThanOrEqualTo(inset.left),
                    reason: 'a row reaches under the left bar $where');
                expect(rect.right,
                    lessThanOrEqualTo(screen.width - inset.right),
                    reason: 'a row reaches under the right bar $where');
              }
              if (position.pixels >= position.maxScrollExtent) break;
              position.jumpTo((position.pixels +
                      position.viewportDimension * 0.8)
                  .clamp(position.minScrollExtent, position.maxScrollExtent));
              await tester.pump();
            }
            expect(seen, hasLength(20),
                reason: 'the walk reached every run on the first page $where');
            final more = tester.getRect(find.ancestor(
                of: find.byIcon(Icons.expand_more),
                matching: find.byType(OutlinedButton)));
            expect(more.left, greaterThanOrEqualTo(inset.left),
                reason: 'Load more reaches under the left bar $where');
            expect(more.right, lessThanOrEqualTo(screen.width - inset.right),
                reason: 'Load more reaches under the right bar $where');
            expect(overflows, isEmpty, reason: where);
            await unmount(tester);
          });
        }
      }
    }
  });
}
