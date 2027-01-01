// The recording page inside the app shell on a phone whose system bar is along
// the bottom: the gesture bar, or Android's 3-button bar. The page reads the
// bottom inset the shell hands it, which is zero once the shell has spent it
// (on its bottom bar, or on the rail layout's SafeArea), so the inset each
// control and the map sees here is the one the real shell leaves.
//
// Four layouts: the stats panel below the map and beside it, each over the
// bottom bar and beside the rail.
import 'dart:async';
import 'dart:io';

import 'package:core_models/core_models.dart' as cm;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ui_kit/ui_kit.dart' show AppTheme, MapControlSeat;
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
import '../lib/run_route_request.dart';
import '../lib/screens/home_screen.dart';
import '../lib/screens/run_screen.dart';
import '../lib/social_service.dart';
import '../lib/training_service.dart';
import '../lib/fab_clearance.dart';
import '../lib/widgets/collapsible_panel.dart';
import '../lib/widgets/countdown_route_card.dart';
import '../lib/widgets/live_run_map.dart';
import '../lib/widgets/map_attribution.dart';
import 'app_font.dart';
import 'map_page_seat.dart';
import 'pre_run_dialogs.dart';
import 'pump_until.dart';
import 'screen_rules.dart';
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


/// The gesture bar's height, which the platform reports as the bottom
/// `viewPadding` the way it does the 3-button bar's.
const _gestureBar = 24.0;

const _statusBar = 24.0;

/// A phone upright (panel below, bottom bar), on its side (panel beside,
/// bottom bar), a large phone on its side (panel beside, rail) and a small
/// tablet (panel below, rail).
const _screens = [
  (size: Size(400, 800), beside: false, rail: false),
  (size: Size(800, 360), beside: true, rail: false),
  (size: Size(900, 412), beside: true, rail: true),
  (size: Size(1000, 700), beside: false, rail: true),
];

const _bars = [
  (name: 'the gesture bar', height: _gestureBar),
  (name: 'the 3-button bar', height: kThreeButtonNavBar),
];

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
    await loadAppFont();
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


  EdgeInsets phone(WidgetTester tester, Size size, double barHeight) {
    final bar = FakeViewPadding(top: _statusBar, bottom: barHeight);
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    tester.view.viewPadding = bar;
    tester.view.padding = bar;
    tester.view.systemGestureInsets = bar;
    addTearDown(tester.view.reset);
    return EdgeInsets.fromLTRB(bar.left, bar.top, bar.right, bar.bottom);
  }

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

  Future<LocalRunStore> pumpShell(WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = Preferences();
    await prefs.init();
    await markPreRunDialogsSeen(prefs);
    final store = LocalRunStore();
    await store.init(overrideDirectory: tempDir('bottom_inset_runs_'));
    final gearStore = LocalGearStore();
    await gearStore.init(overrideDirectory: tempDir('bottom_inset_gear_'));
    final gymStore = LocalGymStore();
    await gymStore.init(overrideDirectory: tempDir('bottom_inset_gym_'));
    final foodStore = LocalFoodStore();
    await foodStore.init(overrideDirectory: tempDir('bottom_inset_food_'));
    final social = SocialService();

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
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
    expect(rect.left, greaterThanOrEqualTo(0),
        reason: '$name runs off the left of the screen $where');
    expect(rect.right, lessThanOrEqualTo(screen.width),
        reason: '$name runs off the right of the screen $where');
    expect(rect.top, greaterThanOrEqualTo(inset.top),
        reason: '$name is under the status bar $where');
    expect(rect.bottom, lessThanOrEqualTo(screen.height - inset.bottom),
        reason: '$name (${rect.top}..${rect.bottom}) reaches '
            '${rect.bottom - (screen.height - inset.bottom)} dp into the '
            'system bar $where');
    expect(rect.width, greaterThanOrEqualTo(48), reason: '$name $where');
    expect(rect.height, greaterThanOrEqualTo(48), reason: '$name $where');
    expect(control.hitTestable(), findsOneWidget,
        reason: 'a tap on $name lands on something else $where');
  }

  /// Issue #1631 rules 3, 5 and 6 while a run records or is paused.
  void expectOnlyTheStackOnTheMap(WidgetTester tester, String where) {
    expect(controlsOnMapBesidesTheStack(tester, find.byType(LiveRunMap)),
        isEmpty,
        reason: where);
    expect(filledPrimaries(tester), isEmpty, reason: where);
    expect(
        find.descendant(
            of: find.byType(RunScreen), matching: find.byType(AppBar)),
        findsNothing,
        reason: where);
  }

  /// The countdown: no stack and no button of the page's, the hint and the
  /// credit clear of the system bar and of the docked Cancel, and a tap on
  /// the map is the cancel.
  void expectCountdown(
      WidgetTester tester, Size screen, EdgeInsets inset, String where) {
    final map = find.byType(LiveRunMap);
    expectOnlyTheStackOnTheMap(tester, where);
    expect(find.byKey(const ValueKey('live-run-map-control-stack')),
        findsNothing,
        reason: where);
    final floor = screen.height - inset.bottom;
    final hint = find.byKey(const Key('runCountdownCancelHint'));
    final hintRect = tester.getRect(hint);
    expect(hintRect.bottom, lessThanOrEqualTo(floor), reason: where);
    expect(hintRect.center.dy, greaterThan(tester.getRect(map).center.dy),
        reason: where);
    final digit = tester.getRect(find.descendant(
        of: find.byType(FittedBox), matching: find.byType(AnimatedSwitcher)));
    expect(digit.bottom, lessThanOrEqualTo(hintRect.top + 0.5),
        reason: 'the digit $digit runs under the hint $hintRect $where');
    final credit = tester.getRect(find
        .descendant(
            of: find.byType(MapAttribution),
            matching: find.byType(DecoratedBox))
        .first);
    expect(credit.bottom, lessThanOrEqualTo(floor), reason: where);
    expect(hintRect.overlaps(credit), isFalse,
        reason: 'the hint $hintRect is on the credit $credit $where');
    for (final e in find.byType(FloatingActionButton).evaluate()) {
      final button = tester.getRect(find.byWidget(e.widget));
      expect(hintRect.overlaps(button), isFalse,
          reason: 'the hint $hintRect is under the docked button $button '
              '$where');
      expect(credit.overlaps(button), isFalse,
          reason: 'the credit $credit is under the docked button $button '
              '$where');
    }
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

  // The Stop's own square. On the rail the collapsed bar's Stop stays mounted
  // under the expanded panel behind an IgnorePointer, so the Stop is the one
  // a tap can reach.
  final stop = find
      .byWidgetPredicate(
          (w) => w is Semantics && w.properties.label == 'Stop and save run')
      .hitTestable();
  const mapControls = {
    'Re-centre': ValueKey('live-run-map-recentre'),
    'Zoom in': ValueKey('live-run-map-zoom-in'),
    'Zoom out': ValueKey('live-run-map-zoom-out'),
  };

  group('the countdown in the shell with a route picked', () {
    for (final (screen, scale) in const [
      (Size(360, 800), 1.0),
      (Size(320, 568), 2.0),
      (Size(360, 640), 2.0),
      (Size(640, 360), 1.0),
      (Size(640, 360), 1.5),
      (Size(640, 360), 2.0),
      (Size(568, 320), 1.0),
      (Size(568, 320), 2.0),
    ]) {
      for (final bar in _bars) {
        testWidgets(
            '${screen.width.toInt()} x ${screen.height.toInt()} at ${scale}x '
            'text over ${bar.name}: the digit stays readable and the route '
            'card gives way to it, in every language', (tester) async {
          phone(tester, const Size(400, 800), bar.height);
          final overflows = collectOverflows();
          await pumpShell(tester);
          addTearDown(() => unmount(tester));
          final runButton = find.byType(FloatingActionButton);
          await tester.tap(runButton);
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 400));
          runRouteRequests.request(const cm.Route(
            id: 'long',
            userId: 'u1',
            name: 'Morgenrunde um den Schlosspark und zurück am Fluss',
            distanceMetres: 5000,
            isPublic: false,
            waypoints: [
              cm.Waypoint(lat: 47.37, lng: 8.54),
              cm.Waypoint(lat: 47.38, lng: 8.55),
            ],
          ));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 400));
          tester.takeException();
          final start = find.text('START');
          await tester.tap(tester.any(start) ? start : runButton);
          await tester.pump();
          geolocator.emit(_pos(metresEast: 0, secondsFromStart: 0));
          await tester.pump(const Duration(milliseconds: 400));
          final inset = phone(tester, screen, bar.height);
          tester.platformDispatcher.textScaleFactorTestValue = scale;
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
          addTearDown(tester.platformDispatcher.clearLocalesTestValue);
          overflows.clear();
          for (final locale in AppLocalizations.supportedLocales) {
            tester.platformDispatcher.localesTestValue = [locale];
            await tester.pump();
            await tester.pump(const Duration(milliseconds: 50));
            final where = '$locale on $screen at $scale over ${bar.name}';
            expect(overflows, isEmpty, reason: where);
            expectCountdown(tester, screen, inset, where);
            final digit = tester.getRect(find.byWidgetPredicate(
                (w) => w is FittedBox && w.child is AnimatedSwitcher));
            expect(digit.height, greaterThanOrEqualTo(44), reason: where);
            final card = find.byType(CountdownRouteCard);
            if (tester.any(card)) {
              expect(digit.height, greaterThanOrEqualTo(110),
                  reason: 'the card takes the digit\'s room $where');
              expect(tester.getRect(card).bottom, lessThanOrEqualTo(digit.top),
                  reason: where);
            }
          }
          if (screen.height == 800) {
            expect(find.byKey(const ValueKey('countdown-route-drop')),
                findsOneWidget);
          }
        });
      }
    }
  });

  group('the recorder in the shell over a system bar along the bottom', () {
    for (final screen in _screens) {
      final size =
          '${screen.size.width.toInt()} x ${screen.size.height.toInt()}';
      final layout = 'the panel ${screen.beside ? 'beside' : 'below'} the '
          'map, ${screen.rail ? 'the rail' : 'the bottom bar'}';
      for (final bar in _bars) {
        testWidgets(
            '$size ($layout) over ${bar.name}: every recording control is '
            'above the bar and takes a tap, and the map pads its foot once',
            (tester) async {
          final inset = phone(tester, screen.size, bar.height);
          final overflows = collectOverflows();
          final runStore = await pumpShell(tester);
          // A case that fails still takes its recorder down, so the next
          // case starts its own.
          addTearDown(() => unmount(tester));
          final rail = tester.any(find.byType(NavigationRail));
          expect(rail, screen.rail, reason: 'the shell this case is about');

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
          // The credit is drawn once the map has a position to show.
          geolocator.emit(_pos(metresEast: 0, secondsFromStart: 0));
          await tester.pump(const Duration(milliseconds: 50));
          expectCountdown(
              tester, screen.size, inset, 'the countdown at $size ($layout)');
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
          // The panel's height lands a frame after its layout, and the map's
          // control stack then slides to its seat.
          for (var i = 0; i < 8; i++) {
            await tester.pump(const Duration(milliseconds: 250));
          }
          tester.takeException();

          final where = 'recording at $size over ${bar.name} ($layout)';
          final floor = screen.size.height - bar.height;

          void expectControls(String where, {required bool paused}) {
            expectClear(tester, stop, paused ? 'Finish' : 'Stop', screen.size,
                inset, where);
            expectClear(
                tester,
                labelled(paused ? 'Resume run' : 'Pause run'),
                paused ? 'Resume' : 'Pause',
                screen.size,
                inset,
                where);
            expectClear(
                tester,
                labelled(paused ? 'Mark lap, 1 so far' : 'Mark lap'),
                'Lap',
                screen.size,
                inset,
                where);
            for (final MapEntry(key: name, value: key)
                in mapControls.entries) {
              expectClear(
                  tester, find.byKey(key), name, screen.size, inset, where);
            }
          }

          expectControls(where, paused: false);
          expectOnlyTheStackOnTheMap(tester, where);

          // The shell has spent the bar before the page: on its bottom bar,
          // or on the rail layout's SafeArea. The page stops at the bar or
          // above it and is handed no bottom inset to pad a second time.
          final page = find.byType(RunScreen);
          final body = tester.getRect(page);
          final pageContext = tester.element(page);
          expect(MediaQuery.paddingOf(pageContext).bottom, 0,
              reason: 'the shell hands the page the bar it has already '
                  'cleared $where');
          final dock = DockedFabInset.of(pageContext);
          if (rail) {
            expect(body.bottom, closeTo(floor, 0.5),
                reason: 'the page ends on the bar, not under it and not a '
                    'second bar above it $where');
            expect(dock, 0, reason: where);
          } else {
            final navBar =
                tester.getRect(find.byKey(const ValueKey('shell-nav-bar')));
            expect(navBar.bottom, closeTo(screen.size.height, 0.5),
                reason: where);
            expect(body.bottom, closeTo(navBar.top, 0.5),
                reason: 'the page ends on the bottom bar $where');
            expect(body.bottom, lessThanOrEqualTo(floor), reason: where);
            expect(dock, kDockedFabOverhang, reason: where);
          }

          // The map runs the whole page and pads its foot once: by the panel
          // below it, or beside one by the docked button's overhang alone.
          final map = find.byType(LiveRunMap);
          expect(tester.getRect(map).bottom, closeTo(body.bottom, 0.5),
              reason: 'the map runs to the foot of the page $where');
          final panel = tester.getRect(find.byType(CollapsiblePanel));
          expect(panel.left > body.left + 1, screen.beside,
              reason: 'the layout this case is about $where');
          expect(panel.bottom, closeTo(body.bottom, 0.5),
              reason: 'the panel stands on the foot of the page $where');
          final mapEnd = screen.beside ? panel.left : body.right;
          final foot = screen.beside ? body.bottom - dock : panel.top;
          final mapWidget = tester.widget<LiveRunMap>(map);
          expect(mapWidget.bottomPadding, closeTo(body.bottom - foot, 1.5),
              reason: 'the map is padded by what covers its foot and by '
                  'nothing more $where');
          final base = LiveRunMap.controlStackBase(
              tester.element(map), mapEnd - body.left);
          final lifted =
              LiveRunMap.controlStackLifted(mapWidget.controlStackLift);
          final stack = tester.getRect(
              find.byKey(const ValueKey('live-run-map-control-stack')));
          expect(mapEnd - stack.right, closeTo(MapControlSeat.end, 0.5),
              reason: 'the end inset every map page gives its stack $where');
          expect(foot - stack.bottom, closeTo(base + lifted, 1.5),
              reason: 'the control stack stands the seat gap above the '
                  'foot of the map, with no bar counted twice $where');

          // With the bar gone the page is the same page, only longer where
          // the shell gives it the bar's height: nothing inside it stands a
          // bar's height off the foot for a bar the shell already cleared.
          Map<String, double> offFoot() {
            final foot = tester.getRect(page).bottom;
            return {
              'Pause': foot - tester.getRect(labelled('Pause run')).bottom,
              'Lap': foot - tester.getRect(labelled('Mark lap')).bottom,
              'the control stack': foot -
                  tester
                      .getRect(find.byKey(
                          const ValueKey('live-run-map-control-stack')))
                      .bottom,
              // Beside the map the panel takes the page's whole height.
              if (!screen.beside)
                'the top of the panel':
                    foot - tester.getRect(find.byType(CollapsiblePanel)).top,
            };
          }

          Future<void> setBar(double height) async {
            final bar = FakeViewPadding(top: _statusBar, bottom: height);
            tester.view.viewPadding = bar;
            tester.view.padding = bar;
            tester.view.systemGestureInsets = bar;
            for (var i = 0; i < 8; i++) {
              await tester.pump(const Duration(milliseconds: 250));
            }
            tester.takeException();
          }

          final overBar = offFoot();
          await setBar(0);
          final noBar = offFoot();
          await setBar(bar.height);
          for (final name in overBar.keys) {
            expect(overBar[name], closeTo(noBar[name]!, 1.5),
                reason: '$name stands ${overBar[name]} dp off the foot of '
                    'the page over the bar and ${noBar[name]} dp without '
                    'one $where');
          }

          await tapControl(tester, labelled('Mark lap'));
          expect(labelled('Mark lap, 1 so far'), findsOneWidget,
              reason: 'the tap on Lap reached it $where');
          await outlastBanner(tester);
          await tapControl(tester, labelled('Pause run'));
          expect(labelled('Resume run'), findsOneWidget,
              reason: 'the tap on Pause reached it $where');
          await outlastBanner(tester);

          final paused = where.replaceFirst('recording', 'paused');
          expectControls(paused, paused: true);
          expectOnlyTheStackOnTheMap(tester, paused);
          await tapControl(tester, labelled('Resume run'));
          expect(labelled('Pause run'), findsOneWidget,
              reason: 'the tap on Resume reached it $where');

          final button = tester.widget<HoldToStopButton>(find.ancestor(
              of: stop, matching: find.byType(HoldToStopButton)));
          button.onHoldComplete();
          await pumpUntil(
              tester, () => tester.any(find.byType(FinishedSummary)),
              describe: 'the finished summary after the Stop hold');
          tester.takeException();
          expect(runStore.runs, hasLength(1));
          expectFramedMapSeat(tester);
          expect(overflows, isEmpty, reason: where);
          await unmount(tester);
        });
      }
    }
  });
}
