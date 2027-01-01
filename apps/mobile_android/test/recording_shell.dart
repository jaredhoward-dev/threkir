import 'dart:async';
import 'dart:math' as math;

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart' as cm;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/services.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ui_kit/ui_kit.dart' show AppTheme;
import 'package:wakelock_plus_platform_interface/wakelock_plus_platform_interface.dart';

import '../lib/course_gates.dart';
import '../lib/l10n/gen/app_localizations.dart';
import '../lib/race_controller.dart';
import '../lib/run_route_request.dart';
import '../lib/screens/run_screen.dart';
import '../lib/social_service.dart';
import '../lib/widgets/cutoff_card.dart';
import '../lib/widgets/live_share_indicator.dart';
import '../lib/widgets/live_run_map.dart';
import 'app_font.dart';
import 'pre_run_dialogs.dart';
import 'pump_until.dart';
import 'run_idle_options.dart';
import 'shell_harness.dart';
import 'store_write_watch.dart';
import 'supabase_test_init.dart';
import 'three_button_nav_bar.dart' show kThreeButtonNavBar;
import 'tight_recording_page.dart';

const _metrePerDegLat = 111320;
const _metrePerDegLng = _metrePerDegLat * 0.6773;

/// Phones small enough, upright and on their side, that the recording page's
/// cards, the stats panel and the map's own chrome do not all fit.
const uprightPhones = [Size(320, 568), Size(320, 640), Size(360, 640)];
const sidewaysPhones = [Size(568, 320), Size(640, 360)];
const roomyPhones = [Size(412, 915)];

const _scales = [1.0, 1.5, 2.0];
const _bars = {
  'the gesture bar': 24.0,
  'the 3-button bar': kThreeButtonNavBar,
};
const _locales = [Locale('en'), Locale('de')];

class _Geolocator extends GeolocatorPlatform {
  final _positions = StreamController<Position>.broadcast();

  @override
  Future<bool> isLocationServiceEnabled() async => true;

  @override
  Future<LocationPermission> checkPermission() async =>
      LocationPermission.always;

  @override
  Future<LocationPermission> requestPermission() async =>
      LocationPermission.always;

  @override
  Stream<Position> getPositionStream({LocationSettings? locationSettings}) =>
      _positions.stream;

  void emit(double metresEast, int seconds,
          {double accuracy = 5, double metresNorth = 0}) =>
      _positions.add(Position(
        longitude: 8.54 + metresEast / _metrePerDegLng,
        latitude: 47.37 + metresNorth / _metrePerDegLat,
        timestamp: DateTime(2026, 4, 10, 10, 0, seconds),
        accuracy: accuracy,
        altitude: 400,
        altitudeAccuracy: 2,
        heading: 90,
        headingAccuracy: 5,
        speed: 6,
        speedAccuracy: 1,
      ));
}

class _Wakelock extends WakelockPlusPlatformInterface {
  bool _on = false;

  @override
  bool get isMock => true;

  @override
  Future<void> toggle({required bool enable}) async => _on = enable;

  @override
  Future<bool> get enabled async => _on;
}

class _RaceSocial extends SocialService {
  int submitted = 0;
  int deletes = 0;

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
    submitted++;
  }

  @override
  Future<void> deleteOwnAutoEventResult({
    required String eventId,
    required DateTime instance,
  }) async {
    deletes++;
  }
}

/// Signed out by default, with one cut-off 400 m along the followed route.
class _CutoffApi extends ApiClient {
  _CutoffApi(this.limitS, {this.userId, this.timed = false});

  final int limitS;

  /// Whether [_turningRoute] is a park course's, timed live.
  final bool timed;

  @override
  final String? userId;

  @override
  Future<void> beginLiveBroadcast({
    required String runId,
    required DateTime startedAt,
    String activityType = 'run',
    bool safetyAudience = false,
    String? routeId,
  }) async {}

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
  }) async {}

  @override
  Future<void> concludeLiveBroadcast(String runId) async {}

  @override
  Future<cm.ParkCourseListing?> fetchParkCourseForRoute(String routeId) async =>
      timed ? _timedCourse : null;

  @override
  Future<List<cm.RouteMarkerRow>> fetchRouteMarkers(String routeId) async => [
        cm.RouteMarkerRow(
          id: 'm1',
          routeId: routeId,
          userId: 'u1',
          kind: 'cutoff',
          label: 'Rifugio Bonatti',
          lat: 47.37,
          lng: 8.54 + 400 / _metrePerDegLng,
          positionM: 400,
          meta: {'cutoff_elapsed_s': limitS},
          createdAt: DateTime.utc(2026),
          updatedAt: DateTime.utc(2026),
        ),
      ];
}

RaceCourse _linedCourse() {
  CourseGate line(double eastM) => CourseGate(
        lat: 47.37,
        lng: 8.54 + eastM / _metrePerDegLng,
        bearingDeg: 90,
        halfWidthM: 15,
        source: GateSource.organiser,
      );
  return RaceCourse(
    courseId: 'course-100',
    distanceM: 100,
    finishLat: 47.37,
    finishLng: 8.54 + 90 / _metrePerDegLng,
    startGate: line(6),
    finishGate: line(90),
  );
}

late _Geolocator _geolocator;

void useRecordingShell() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await initializeDateFormatting();
    SharedPreferences.setMockInitialValues({});
    dotenv.loadFromString(
      envString: 'TILE_URL_TEMPLATE=offline-no-network://tiles/{z}/{x}/{y}.png',
      isOptional: true,
    );
    await loadAppFont();
    await initializeTestSupabase();
  });

  setUp(() {
    GeolocatorPlatform.instance = _geolocator = _Geolocator();
    WakelockPlusPlatformInterface.instance = _Wakelock();
    void answer(MethodChannel channel, Object? Function(MethodCall) reply) {
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async => reply(call));
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    }

    answer(const MethodChannel('flutter.baseflow.com/permissions/methods'),
        (call) => switch (call.arguments) {
              final List<Object?> asked => {for (final p in asked) p: 1},
              _ => 1,
            });
    answer(const MethodChannel('flutter_tts'), (_) => 1);
    answer(const MethodChannel('dev.fluttercommunity.plus/share'), (_) => '');
    answer(const MethodChannel('run_app/run_notification'), (_) => null);
    answer(const MethodChannel('run_app/haptics'), (_) => null);
    for (final name in const ['step_count', 'step_detection']) {
      answer(MethodChannel(name, const StandardMethodCodec()), (_) => null);
    }
  });

  tearDown(() {
    runRecordingActive.value = false;
    runSummaryShowing.value = false;
  });
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void _usePhone(WidgetTester tester, Size size, double scale, double bar,
    [Locale locale = const Locale('en')]) {
  final insets = FakeViewPadding(top: 24, bottom: bar);
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  tester.view.viewPadding = insets;
  tester.view.padding = insets;
  tester.platformDispatcher.textScaleFactorTestValue = scale;
  tester.platformDispatcher.localesTestValue = [locale];
}

/// Records in the real shell on a large phone, where the docked button starts
/// the run, and leaves the run going.
Future<void> _record(WidgetTester tester, ShellStores stores,
    {ApiClient? api, cm.Route? route, bool share = false}) async {
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearAllTestValues);
  _usePhone(tester, const Size(400, 800), 1, 24);
  await markPreRunDialogsSeen(stores.prefs);
  await pumpShell(tester, stores, api: api, theme: AppTheme.light);
  addTearDown(() async {
    await pumpUntilStoreWritesSettle(tester);
    await tester.pumpWidget(const SizedBox());
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    await pumpUntilStoreWritesSettle(tester);
    tester.takeException();
  });
  final docked = find.byType(FloatingActionButton);
  await tester.tap(docked);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
  if (route != null) {
    runRouteRequests.request(route);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }
  if (share) {
    await openRunOptions(tester);
    await tester.tap(find.text('Share live link'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }
  final start = find.text('START');
  await tester.tap(tester.any(start) ? start : docked);
  await tester.pump();
  for (var i = 0; i < 4; i++) {
    await tester.pump(const Duration(seconds: 1));
  }
  tester.takeException();
  expect(runRecordingActive.value, isTrue);
}

/// What is wrong with the page where [lead] must be whole and, given
/// [tappable], take a tap anywhere on it.
List<String> _faults(WidgetTester tester, Finder lead, {Finder? tappable}) {
  final faults = <String>[];
  if (tester.takeException() case final Object e) faults.add('$e');
  final slot = find.byKey(const ValueKey('map-under-panel-cards'));
  if (!tester.any(slot) || !tester.any(lead)) return [...faults, 'not shown'];
  final cards = tester.getRect(slot);
  final rect = tester.getRect(lead);
  if (rect.top < cards.top - 0.5 || rect.bottom > cards.bottom + 0.5) {
    faults.add('$rect is cut by its slot $cards');
  }
  for (final text in find
      .descendant(of: lead, matching: find.byType(RichText), matchRoot: true)
      .evaluate()) {
    if ((text.renderObject! as RenderParagraph).didExceedMaxLines) {
      faults.add('the words are cut short');
    }
  }
  if (tappable != null) faults.addAll(_missedTaps(tester, tappable));
  return faults..addAll(tightPageFaults(tester, cards));
}

List<String> _missedTaps(WidgetTester tester, Finder tappable) {
  final target = tester.renderObject(tappable);
  final box = tester.getRect(tappable).deflate(4);
  return [
    for (final at in [
      box.center,
      box.topLeft,
      box.topRight,
      box.bottomLeft,
      box.bottomRight,
    ])
      if (!tester
          .hitTestOnBinding(at)
          .path
          .any((entry) => entry.target == target))
        'a tap at $at on $box misses',
  ];
}

Future<void> _everySetting(WidgetTester tester, Size phone,
    void Function(String setting) check) async {
  for (final scale in _scales) {
    for (final MapEntry(key: barName, value: bar) in _bars.entries) {
      for (final locale in _locales) {
        _usePhone(tester, phone, scale, bar, locale);
        await _settle(tester);
        check('${scale}x over $barName in $locale');
      }
    }
  }
}

String _named(Size phone) =>
    '${phone.width.toInt()} x ${phone.height.toInt()}';

/// East for 400 m, a cut-off there, then a left turn.
cm.Route _turningRoute() => cm.Route(
      id: 'turning',
      userId: 'u1',
      name: 'Turning',
      waypoints: [
        for (final (east, north) in const [(0, 0), (400, 0), (400, 400)])
          cm.Waypoint(
              lat: 47.37 + north / _metrePerDegLat,
              lng: 8.54 + east / _metrePerDegLng),
      ],
      distanceMetres: 800,
      isPublic: false,
    );

Iterable<(String, WidgetTesterCallback)> statsPanelCases(
    List<Size> phones) sync* {
  for (final phone in phones) {
    for (final withCutoff in [false, true]) {
      yield (
        '${_named(phone)} ${withCutoff ? 'with' : 'without'} the cut-off '
            'card: the pace-cue mute takes a tap and a pause is said whole at '
            'every text size, over both bars, in English and German',
        (tester) async {
          final stores = await makeShellStores();
          await stores.prefs.setAudioCues(true);
          await stores.prefs.setTargetPaceSecPerKm(300);
          await _record(tester, stores,
              api: withCutoff ? _CutoffApi(3600) : null,
              route: withCutoff ? _turningRoute() : null);
          for (var i = 0; i < 14; i++) {
            _geolocator.emit(i * 12.0, i * 2);
            await tester.pump(const Duration(milliseconds: 50));
          }
          final mute = find.byKey(const Key('liveStatsPaceMute'));
          final chip = find.byKey(const Key('liveStatsPaused'));
          final faults = <String>[];
          for (final paused in [false, true]) {
            if (paused) {
              await tester.tap(find.descendant(
                  of: find.byType(LiveStatsOverlay),
                  matching: find.byIcon(Icons.pause)));
              await _settle(tester);
            }
            await _everySetting(tester, phone, (setting) {
              final where = '${paused ? 'paused' : 'running'} at $setting';
              if (tester.takeException() case final Object e) {
                faults.add('$where: $e');
              }
              final found = [
                ...tightPageFaults(
                    tester,
                    tester.getRect(
                        find.byKey(const ValueKey('map-under-panel-cards')))),
                if (!tester.any(mute))
                  'no mute'
                else ...[
                  if (tester.getSize(mute).shortestSide < 48)
                    'the mute is ${tester.getSize(mute)}',
                  ..._missedTaps(tester, mute),
                ],
                if (paused && !tester.any(chip))
                  'no Paused chip'
                else if (paused)
                  ..._chipFaults(tester, chip),
              ];
              faults.addAll(found.map((fault) => '$where: $fault'));
            });
          }
          expect(faults, isEmpty);
          await tester.tap(mute);
          await _settle(tester);
          expect(tester.widget<IconButton>(mute).isSelected, isTrue);
        },
      );
    }
  }
}

List<String> _chipFaults(WidgetTester tester, Finder chip) {
  final rect = tester.getRect(chip);
  final panel = tester.getRect(find.byType(LiveStatsOverlay));
  final scroll = find.byKey(const Key('liveStatsScroll'));
  final room = tester.any(scroll) ? tester.getRect(scroll) : panel;
  return [
    if (rect.height < 18) 'the Paused chip $rect is too small to read',
    if (!room.inflate(0.5).contains(rect.topLeft) ||
        !room.inflate(0.5).contains(rect.bottomRight))
      'the Paused chip $rect is cut by $room',
  ];
}

Iterable<(String, WidgetTesterCallback)> nextTurnCases(
    List<Size> phones) sync* {
  for (final phone in phones) {
    yield (
      '${_named(phone)}: beside the cut-off card the way back to the route is '
          'whole, and the next turn whole or gone, at every text size, over '
          'both bars, in English and German',
      (tester) async {
        final stores = await makeShellStores();
        await _record(tester, stores,
            api: _CutoffApi(3600), route: _turningRoute());
        var step = 0;
        Future<void> run(int fixes, {required double north}) async {
          for (var i = 1; i <= fixes; i++, step++) {
            _geolocator.emit(step < 14 ? step * 12.0 : 168, step * 2,
                metresNorth: north * i);
            await tester.pump(const Duration(milliseconds: 50));
          }
        }

        final faults = <String>[];
        void look(String state, {required bool required}) {
          if (tester.takeException() case final Object e) {
            faults.add('$state: $e');
          }
          final cards = tester
              .getRect(find.byKey(const ValueKey('map-under-panel-cards')));
          final pill = find.byKey(ValueKey(
              required ? 'next-turn-pill-off-route' : 'next-turn-pill'));
          final found = tightPageFaults(tester, cards);
          final card = find.byType(CutoffCard);
          if (tester.any(card) && cards.height > 0) {
            final rect = tester.getRect(card);
            if (rect.top < cards.top - 0.5 || rect.bottom > cards.bottom + 0.5) {
              found.add('the cut-off card $rect is cut by $cards');
            }
          }
          if (!tester.any(pill)) {
            if (required) found.add('no way back');
          } else {
            final rect = tester.getRect(pill);
            final band =
                tester.getRect(find.byKey(const ValueKey('run-top-overlay')));
            final words =
                tester.getRect(find.byKey(const ValueKey('next-turn-distance')));
            if (rect.top < band.top - 0.5 || rect.bottom > band.bottom + 0.5) {
              found.add('the pill $rect is cut by its band $band');
            }
            if (words.height < 20) found.add('its words $words are too small');
            for (final (name, other) in [
              if (cards.height > 0) ('the cards', cards),
              ('the panel', tester.getRect(find.byType(LiveStatsOverlay))),
            ]) {
              if (rect.overlaps(other)) {
                found.add('$name $other cover the pill $rect');
              }
            }
          }
          faults.addAll(found.map((fault) => '$state: $fault'));
        }

        await run(14, north: 0);
        expect(find.byKey(const ValueKey('next-turn-pill')), findsOneWidget);
        await _everySetting(tester, phone,
            (setting) => look('on the route at $setting', required: false));
        await run(10, north: -12);
        await _everySetting(tester, phone,
            (setting) => look('off the route at $setting', required: true));
        expect(faults, isEmpty);
      },
    );
  }
}

Map<String, dynamic> _at(double east, double north) => {
      'lat': 47.37 + north / _metrePerDegLat,
      'lng': 8.54 + east / _metrePerDegLng,
    };

/// A park course along [_turningRoute], its first checkpoint 300 m in.
final _timedCourse = cm.ParkCourseListing(
  course: cm.ParkCourseRow.fromJson({
    'id': 'c1',
    'park_id': 'p1',
    'global_segment_id': 's1',
    'route_id': 'turning',
    'slug': 'river',
    'short_name': 'River 5K',
    'course_shape': 'point_to_point',
    'status': 'open',
    'geometry_source': 'osm',
    'seasonal_closures': const <dynamic>[],
    'checkpoints': [_at(300, 0), _at(400, 200)],
    'created_at': '2026-11-20T00:00:00Z',
  }),
  segment: cm.GlobalSegmentRow.fromJson({
    'id': 's1',
    'name': 'River Park',
    'waypoints': [_at(20, 0), _at(400, 0), _at(400, 400)],
    'distance_m': 780,
    'surface': 'trail',
    'is_active': true,
    'created_at': '2026-11-20T00:00:00Z',
    'start_gate_lat': 47.37,
    'start_gate_lng': 8.54 + 20 / _metrePerDegLng,
    'start_gate_bearing_deg': 90,
    'start_gate_half_width_m': 15,
    'end_gate_lat': 47.37 + 400 / _metrePerDegLat,
    'end_gate_lng': 8.54 + 400 / _metrePerDegLng,
    'end_gate_bearing_deg': 0,
    'end_gate_half_width_m': 15,
  }),
);

enum _Held { offRoute, offCourse, undo, treadmill }

/// The states whose warning or card competes with the live share, each with a
/// live location being shared.
Iterable<(String, WidgetTesterCallback)> heldShareCases(
    List<Size> phones) sync* {
  for (final held in _Held.values) {
    yield (
      '${held.name}: the live share takes a tap and what it stands beside is '
          'whole and can be read, at every text size, in English and German',
      (tester) async {
        final undo = held == _Held.undo;
        final stores =
            await makeShellStores(social: undo ? _RaceSocial() : null);
        if (undo) _armRace(stores);
        if (held == _Held.treadmill) {
          final device = await SharedPreferences.getInstance();
          await device.setString('treadmill_device_id', 'AA:BB:CC:DD:EE:FF');
          await device.setString('treadmill_device_name', 'NordicTrack T9');
        }
        await _record(tester, stores,
            api: _CutoffApi(3600,
                userId: 'u1', timed: held == _Held.offCourse),
            route: held == _Held.offRoute || held == _Held.offCourse
                ? _turningRoute()
                : null,
            share: true);
        final lead = switch (held) {
          _Held.offRoute => find.byKey(const ValueKey('next-turn-pill-off-route')),
          _Held.offCourse => find.byKey(const ValueKey('course-off-course')),
          _Held.undo => find.byKey(const ValueKey('race-undo-resume')),
          _Held.treadmill => find.byType(SwitchListTile),
        };
        for (var i = 0; i < (undo ? 10 : 24) && !tester.any(lead); i++) {
          _geolocator.emit(math.min(i, 14) * 12.0, i * 2,
              metresNorth: math.max(0, i - 13) * -12);
          await tester.pump(const Duration(milliseconds: 50));
        }
        await tester.pump(const Duration(seconds: 10));
        final share = find.byType(LiveShareIndicator);
        final chip = find.byKey(const ValueKey('run-top-chip'));
        final faults = <String>[];
        for (final phone in phones) {
          for (final scale in _topBandScales) {
            for (final locale in _locales) {
              _usePhone(tester, phone, scale, 24, locale);
              await _settle(tester);
              void fault(String what) => faults
                  .add('${_named(phone)} at ${scale}x in $locale: $what');
              if (tester.takeException() case final Object e) fault('$e');
              if (!tester.any(share)) {
                fault('no live share');
                continue;
              }
              _missedTaps(tester, share).forEach(fault);
              if (!tester.any(lead)) {
                fault('no ${held.name}');
                continue;
              }
              final shared = tester.getRect(share);
              final rect = tester.getRect(lead);
              if (rect.overlaps(shared)) fault('$rect is on the share $shared');
              final box = tester.renderObject<RenderBox>(lead);
              final drawn = rect.height / box.size.height;
              // A phone on its side has 110 dp for both.
              final least = phone.width > phone.height ? 0.55 : 0.8;
              if (drawn < least) fault('$rect is drawn at $drawn');
              if (undo || held == _Held.treadmill) {
                _missedTaps(tester, lead).forEach(fault);
              }
              if (tester.any(chip)) {
                final band = tester
                    .getRect(find.byKey(const ValueKey('run-top-overlay')));
                final at = tester.getRect(chip);
                if (at.bottom > band.bottom + 0.5) fault('the chip $at is cut');
                if (at.width < 100) fault('the chip $at is crushed');
              }
            }
          }
        }
        expect(faults, isEmpty);
      },
    );
  }
}

const _topBandScales = [1.0, 1.3, 2.0, 3.1];

/// On the route with the cut-off card: [turnShown] are the text sizes at which
/// the next turn has to be there, while sharing and not.
Iterable<(String, WidgetTesterCallback)> topBandCases(
    Map<Size, ({List<double> shared, List<double> alone})> turnShown) sync* {
  for (final MapEntry(key: phone, value: shown) in turnShown.entries) {
    yield (
      '${_named(phone)}: on the route the live share is over the cut-off card '
          'and takes a tap, and the next turn and the chip are whole or gone, '
          'at every text size, in English and German',
      (tester) async {
        final stores = await makeShellStores();
        await _record(tester, stores,
            api: _CutoffApi(3600, userId: 'u1'),
            route: _turningRoute(),
            share: true);
        for (var i = 0; i < 14; i++) {
          _geolocator.emit(i * 12.0, i * 2);
          await tester.pump(const Duration(milliseconds: 50));
        }
        final share = find.byType(LiveShareIndicator);
        final map = tester.element(find.byType(LiveRunMap));
        final faults = <String>[];

        Future<void> everySize({required bool sharing}) async {
          for (final scale in _topBandScales) {
            for (final locale in _locales) {
              _usePhone(tester, phone, scale, 24, locale);
              await _settle(tester);
              final found = _topBandFaults(tester,
                  sharing: sharing,
                  turn: (sharing ? shown.shared : shown.alone).contains(scale));
              faults.addAll(found.map((fault) =>
                  '${sharing ? 'sharing' : 'not sharing'} at ${scale}x in '
                  '$locale: $fault'));
            }
          }
        }

        await everySize(sharing: true);
        _usePhone(tester, const Size(400, 800), 1, 24);
        await _settle(tester);
        await tester.tap(share);
        await _settle(tester);
        await tester.tap(find.text('Stop sharing'));
        await _settle(tester);
        expect(share, findsNothing);
        await everySize(sharing: false);
        expect(faults, isEmpty);
        expect(tester.element(find.byType(LiveRunMap)), same(map));
      },
    );
  }
}

List<String> _topBandFaults(WidgetTester tester,
    {required bool sharing, required bool turn}) {
  final faults = <String>[];
  if (tester.takeException() case final Object e) faults.add('$e');
  final cards =
      tester.getRect(find.byKey(const ValueKey('map-under-panel-cards')));
  final band = tester.getRect(find.byKey(const ValueKey('run-top-overlay')));
  faults.addAll(tightPageFaults(tester, cards));
  final card = find.byType(CutoffCard);
  if (!tester.any(card)) {
    faults.add('no cut-off card');
  } else {
    final rect = tester.getRect(card);
    if (rect.top < cards.top - 0.5 || rect.bottom > cards.bottom + 0.5) {
      faults.add('the cut-off card $rect is cut by $cards');
    }
  }
  final pill = find.byKey(const ValueKey('next-turn-pill'));
  final share = find.byType(LiveShareIndicator);
  if (turn && !tester.any(pill)) faults.add('no next turn');
  if (sharing) {
    faults.addAll(tester.any(share)
        ? _missedTaps(tester, share)
        : ['no live share']);
  }
  for (final (name, part) in [
    ('next turn', pill),
    ('live share', share),
    ('chip', find.byKey(const ValueKey('run-top-chip'))),
  ]) {
    if (!tester.any(part)) continue;
    final rect = tester.getRect(part);
    if (rect.overlaps(cards)) faults.add('the cards $cards cover the $name $rect');
    if (rect.top < band.top - 0.5 || rect.bottom > band.bottom + 0.5) {
      faults.add('the $name $rect is cut by its band $band');
    }
  }
  return faults;
}

/// A finish held open with a cut-off on the route and a treadmill paired.
Iterable<(String, WidgetTesterCallback)> raceUndoCardsCases(
    {required List<Size> tight, required List<Size> roomy}) sync* {
  for (final phone in [...tight, ...roomy]) {
    final others = roomy.contains(phone);
    final beside = others
        ? ', and at 1x the cut-off and the treadmill switch stay beside it'
        : '';
    yield (
      '${_named(phone)}: while a finish can be undone, Resume is whole at '
          'every text size$beside',
      (tester) async {
        final stores = await makeShellStores(social: _RaceSocial());
        final device = await SharedPreferences.getInstance();
        await device.setString('treadmill_device_id', 'AA:BB:CC:DD:EE:FF');
        await device.setString('treadmill_device_name', 'NordicTrack T9');
        _armRace(stores);
        await _record(tester, stores,
            api: _CutoffApi(3600), route: _turningRoute());
        final resume = find.byKey(const ValueKey('race-undo-resume'));
        for (var i = 0; i < 10 && !tester.any(resume); i++) {
          _geolocator.emit(i * 12.0, i * 2);
          await tester.pump(const Duration(milliseconds: 50));
        }
        final faults = <String>[];
        await _everySetting(tester, phone, (setting) {
          faults.addAll(_faults(tester, resume, tappable: resume)
              .map((fault) => '$setting: $fault'));
          if (!others || !setting.startsWith('1.0x')) return;
          final toggle = find.byType(SwitchListTile);
          final cards = tester
              .getRect(find.byKey(const ValueKey('map-under-panel-cards')));
          for (final (name, card) in [
            ('cut-off', find.byType(CutoffCard)),
            ('treadmill switch', toggle),
          ]) {
            if (!tester.any(card)) {
              faults.add('$setting: no $name');
            } else if (tester.getRect(card).bottom > cards.bottom + 0.5) {
              faults.add('$setting: the $name is cut');
            }
          }
        });
        expect(faults, isEmpty);
      },
    );
  }
}

void _armRace(ShellStores stores) => stores.raceController
  ..courseLoader = ((_, _) async => _linedCourse())
  ..pingWriter = ((_) async {})
  ..userIdReader = (() => 'user-runner')
  ..setActiveForTest(ActiveRace(
    eventId: 'event-1',
    instanceStart: DateTime.utc(2026, 10, 13, 9),
    status: 'running',
    startedAt: DateTime.now().toUtc().subtract(const Duration(minutes: 1)),
    eventTitle: 'Club 5K',
  ));

Iterable<(String, WidgetTesterCallback)> raceResumeCases(List<Size> phones) sync* {
  for (final phone in phones) {
    for (final scale in _scales) {
      for (final MapEntry(key: barName, value: bar) in _bars.entries) {
        for (final locale in _locales) {
          yield (
              '${phone.width.toInt()} x ${phone.height.toInt()} at ${scale}x '
              'over $barName in $locale: Not finished? Resume is whole and '
              'takes a tap for its whole window', (tester) async {
            final social = _RaceSocial();
            final stores = await makeShellStores(social: social);
            _armRace(stores);
            await _record(tester, stores);
            for (var i = 0; i < 7; i++) {
              _geolocator.emit(i * 12.0, i * 2);
              await tester.pump(const Duration(milliseconds: 50));
            }
            _usePhone(tester, phone, scale, bar, locale);
            await _settle(tester);
            final resume = find.byKey(const ValueKey('race-undo-resume'));
            for (var i = 7; i < 10 && !tester.any(resume); i++) {
              _geolocator.emit(i * 12.0, i * 2);
              await tester.pump(const Duration(milliseconds: 50));
            }
            final faults = <String>[];
            await _settle(tester);
            expect(
                find.textContaining(
                    locale.languageCode == 'de' ? 'Im Ziel!' : 'Finished!'),
                findsOneWidget);
            for (final (wait, moment) in const [
              (Duration.zero, 'as the finish is said'),
              (Duration(seconds: 7), 'after the banner'),
              (Duration(seconds: 51), 'at the end of the window'),
            ]) {
              await tester.pump(wait);
              faults.addAll(_faults(tester, resume, tappable: resume)
                  .map((fault) => '$moment: $fault'));
            }
            expect(faults, isEmpty);
            await tester.tap(resume);
            await pumpUntil(tester, () => social.deletes == 1,
                describe: 'the filed finish to be withdrawn');
          },
          );
        }
      }
    }
  }
}

Iterable<(String, WidgetTesterCallback)> cutoffVerdictCases(List<Size> phones) sync* {
  for (final phone in phones) {
    for (final (limitS, states) in <(int, List<String>)>[
      (3600, ['waiting', 'ahead', 'lost']),
      (35, ['behind']),
      (1, ['expired']),
    ]) {
      yield (
          '${phone.width.toInt()} x ${phone.height.toInt()}: the cut-off '
          'verdict (${states.join(', ')}) is whole without scrolling at every '
          'text size, over both bars, in English and German', (tester) async {
        final stores = await makeShellStores();
        cm.Waypoint at(double eastM) =>
            cm.Waypoint(lat: 47.37, lng: 8.54 + eastM / _metrePerDegLng);
        await _record(
          tester,
          stores,
          api: _CutoffApi(limitS),
          route: cm.Route(
            id: 'straight',
            userId: 'u1',
            name: 'Straight',
            waypoints: [at(0), at(400), at(800)],
            distanceMetres: 800,
            isPublic: false,
          ),
        );
        final recording = Stopwatch()..start();
        var step = 0;
        Future<void> run(int fixes, {double accuracy = 5}) async {
          for (var i = 0; i < fixes; i++, step++) {
            _geolocator.emit(step * 12.0, step * 2, accuracy: accuracy);
            await tester.pump(const Duration(milliseconds: 50));
          }
        }

        final faults = <String>[];
        for (final state in states) {
          await switch (state) {
            'waiting' => run(4),
            'lost' => run(3, accuracy: 2000),
            _ => run(14),
          };
          if (state == 'expired') {
            await pumpUntil(
                tester, () => recording.elapsed > Duration(seconds: limitS),
                describe: 'the recording to pass its cut-off time');
            await run(1);
          }
          for (final scale in _scales) {
            for (final MapEntry(key: barName, value: bar) in _bars.entries) {
              for (final locale in _locales) {
                _usePhone(tester, phone, scale, bar, locale);
                await _settle(tester);
                final l10n = AppLocalizations.of(
                    tester.element(find.byType(LiveRunMap)));
                final card = find.byType(CutoffCard);
                Finder says(Pattern text) =>
                    find.descendant(of: card, matching: find.textContaining(text));
                final verdicts = switch (state) {
                  'waiting' => [says(l10n.liveCutoffWaitingSignal)],
                  'lost' => [says(l10n.liveCutoffSignalLost)],
                  'ahead' => [says(l10n.liveCutoffAhead('').trim())],
                  'behind' => [says(l10n.liveCutoffBehind('').trim())],
                  _ => [
                      says(l10n.liveCutoffExpired),
                      says(l10n.liveCutoffBehind('').trim()),
                    ],
                };
                for (final verdict in verdicts) {
                  faults.addAll(_faults(tester, verdict).map((fault) =>
                      '$state at ${scale}x over $barName in $locale: $fault'));
                }
              }
            }
          }
        }
        expect(faults, isEmpty);
      },
      );
    }
  }
}
