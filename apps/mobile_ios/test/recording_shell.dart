import 'dart:async';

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
import '../lib/widgets/live_run_map.dart';
import 'app_font.dart';
import 'pre_run_dialogs.dart';
import 'pump_until.dart';
import 'shell_harness.dart';
import 'store_write_watch.dart';
import 'supabase_test_init.dart';
import 'three_button_nav_bar.dart' show kThreeButtonNavBar;
import 'tight_recording_page.dart';

const _metrePerDegLng = 111320 * 0.6773;

/// Phones small enough, upright and on their side, that the recording page's
/// cards, the stats panel and the map's own chrome do not all fit.
const uprightPhones = [Size(320, 568), Size(320, 640), Size(360, 640)];
const sidewaysPhones = [Size(568, 320), Size(640, 360)];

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

  void emit(double metresEast, int seconds, {double accuracy = 5}) =>
      _positions.add(Position(
        longitude: 8.54 + metresEast / _metrePerDegLng,
        latitude: 47.37,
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

/// Signed out, with one cut-off 400 m along the followed route.
class _CutoffApi extends ApiClient {
  _CutoffApi(this.limitS);

  final int limitS;

  @override
  String? get userId => null;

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
    {ApiClient? api, cm.Route? route}) async {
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
  if (tappable != null) {
    final target = tester.renderObject(tappable);
    final box = tester.getRect(tappable).deflate(4);
    for (final at in [
      box.center,
      box.topLeft,
      box.topRight,
      box.bottomLeft,
      box.bottomRight,
    ]) {
      if (!tester
          .hitTestOnBinding(at)
          .path
          .any((entry) => entry.target == target)) {
        faults.add('a tap at $at on $box misses');
      }
    }
  }
  return faults..addAll(tightPageFaults(tester, cards));
}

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
            stores.raceController
              ..courseLoader = ((_, _) async => _linedCourse())
              ..pingWriter = ((_) async {})
              ..userIdReader = (() => 'user-runner')
              ..setActiveForTest(ActiveRace(
                eventId: 'event-1',
                instanceStart: DateTime.utc(2026, 10, 13, 9),
                status: 'running',
                startedAt: DateTime.now()
                    .toUtc()
                    .subtract(const Duration(minutes: 1)),
                eventTitle: 'Club 5K',
              ));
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
            await tester.runAsync(
                () => Future<void>.delayed(const Duration(seconds: 1)));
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
