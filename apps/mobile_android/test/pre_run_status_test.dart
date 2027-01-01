import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:core_models/core_models.dart'
    show
        DistanceUnit,
        GlobalSegmentRow,
        ParkCourseListing,
        ParkCourseRow,
        Waypoint;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';
import 'package:permission_handler/permission_handler.dart' as ph;
import 'package:ui_kit/ui_kit.dart' show AppTheme, MapControlSeat, MapRoundButton;

import '../lib/backend_timeout.dart';
import '../lib/course_walk_left.dart' show CourseWalkLeft;
import '../lib/gate_crossing.dart' show Gate;
import '../lib/l10n/gen/app_localizations.dart';
import '../lib/nearby_courses.dart';
import '../lib/pre_run_status.dart';
import '../lib/screens/help_screen.dart' show GuideScreen;
import '../lib/screens/run_glance_map_screen.dart';
import '../lib/tile_cache.dart';
import '../lib/widgets/live_run_map.dart';
import '../lib/widgets/pre_run_status.dart';
import 'pump_until.dart';
import 'screen_rules.dart';
import 'worst_case_layout.dart';

// The idle Run page used to end at its setup row, so a phone with location
// off, permission refused or no fix yet showed a blank area down to the
// bottom bar and said nothing until START. These pin each state the page now
// shows in that area, and what each one's action reaches.

Position _position({double accuracy = 5, double lat = 37.42}) => Position(
      latitude: lat,
      longitude: -122.08,
      timestamp: DateTime.utc(2026, 11, 13),
      accuracy: accuracy,
      altitude: 0,
      altitudeAccuracy: 0,
      heading: 0,
      headingAccuracy: 0,
      speed: 0,
      speedAccuracy: 0,
    );

class _FakeProbe implements PreRunProbe {
  bool servicesOn = true;
  LocationPermission permission = LocationPermission.whileInUse;
  LocationPermission afterRequest = LocationPermission.whileInUse;
  bool precise = true;
  Position? lastKnown;
  final Map<PreRunExtra, ph.PermissionStatus?> extras = {
    PreRunExtra.activityRecognition: ph.PermissionStatus.granted,
    PreRunExtra.notifications: ph.PermissionStatus.granted,
  };
  ph.PermissionStatus extraAfterRequest = ph.PermissionStatus.granted;

  final calls = <String>[];
  final _fixes = StreamController<Position>.broadcast();
  int listens = 0;

  bool get listening => _fixes.hasListener;
  void emit(Position p) => _fixes.add(p);

  @override
  Future<bool> locationServiceEnabled() async => servicesOn;

  @override
  Future<LocationPermission> locationPermission() async => permission;

  @override
  Future<LocationPermission> requestLocationPermission() async {
    calls.add('requestLocationPermission');
    permission = afterRequest;
    return permission;
  }

  @override
  Future<bool> preciseLocation() async => precise;

  @override
  bool promptsForPrecise = true;
  bool preciseAfterRequest = true;

  @override
  Future<void> requestPreciseLocation() async {
    calls.add('requestPreciseLocation');
    precise = preciseAfterRequest;
  }

  @override
  Future<Position?> lastKnownPosition() async => lastKnown;

  @override
  Stream<Position> positions() {
    listens++;
    return _fixes.stream;
  }

  @override
  Future<ph.PermissionStatus?> extraStatus(PreRunExtra extra) async =>
      extras[extra];

  @override
  Future<ph.PermissionStatus> requestExtra(PreRunExtra extra) async {
    calls.add('request:${extra.name}');
    extras[extra] = extraAfterRequest;
    return extraAfterRequest;
  }

  @override
  Future<void> openLocationSettings() async =>
      calls.add('openLocationSettings');

  @override
  Future<void> openAppSettings() async => calls.add('openAppSettings');

  @override
  Future<void> openBatterySettings() async => calls.add('openBatterySettings');
}

class _CountingGeolocator extends GeolocatorPlatform {
  int requests = 0;

  @override
  Future<LocationPermission> requestPermission() async {
    requests++;
    return LocationPermission.whileInUse;
  }
}

/// A tile provider whose every tile fails to decode, as a dead tile server's
/// error page would, until the server is [back].
class _BrokenTileProvider extends TileProvider {
  bool back = false;

  @override
  ImageProvider getImage(TileCoordinates coordinates, TileLayer options) =>
      MemoryImage(back
          ? TileProvider.transparentImage
          : Uint8List.fromList(utf8.encode('not a png')));
}

class _ThrowingProbe extends _FakeProbe {
  @override
  Future<ph.PermissionStatus?> extraStatus(PreRunExtra extra) =>
      throw StateError('no plugin');
}

final _l10n = lookupAppLocalizations(const Locale('en'));

class _Clock {
  DateTime now = DateTime.utc(2026, 11, 13, 7);
  DateTime call() => now;
}

Future<void> _pump(
  WidgetTester tester,
  _FakeProbe probe, {
  ValueListenable<bool>? shown,
  ValueListenable<bool>? fixesAllowed,
  _Clock? clock,
  ({Gate start, Gate finish})? courseBoxes,
  List<({double lat, double lng})>? courseWalkIn,
  List<Waypoint>? plannedRoute,
  NearbyCourseRead? nearbyCourses,
  GroupRunCourseRead? groupRunCourse,
  Future<void> Function(ParkCourseListing course)? onRunCourse,
  Set<PreRunExtra> dismissedLimits = const {},
  Future<void> Function(PreRunExtra extra, bool dismissed)? onLimitDismissed,
  bool indoorArmed = false,
  bool indoorFromBelt = false,
  bool indoorCountsSteps = true,
  ValueChanged<bool>? onIndoorChanged,
}) async {
  await tester.pumpWidget(MaterialApp(
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: Scaffold(
        body: _host(probe,
            shown: shown,
            fixesAllowed: fixesAllowed,
            clock: clock,
            courseBoxes: courseBoxes,
            courseWalkIn: courseWalkIn,
            plannedRoute: plannedRoute,
            nearbyCourses: nearbyCourses,
            groupRunCourse: groupRunCourse,
            onRunCourse: onRunCourse,
            dismissedLimits: dismissedLimits,
            onLimitDismissed: onLimitDismissed,
            indoorArmed: indoorArmed,
            indoorFromBelt: indoorFromBelt,
            indoorCountsSteps: indoorCountsSteps,
            onIndoorChanged: onIndoorChanged)),
  ));
  await _settleChecks(tester);
}

Widget _host(_FakeProbe probe,
        {ValueListenable<bool>? shown,
        ValueListenable<bool>? fixesAllowed,
        _Clock? clock,
        ({Gate start, Gate finish})? courseBoxes,
        List<({double lat, double lng})>? courseWalkIn,
        List<Waypoint>? plannedRoute,
        NearbyCourseRead? nearbyCourses,
        GroupRunCourseRead? groupRunCourse,
        Future<void> Function(ParkCourseListing course)? onRunCourse,
        Set<PreRunExtra> dismissedLimits = const {},
        Future<void> Function(PreRunExtra extra, bool dismissed)?
            onLimitDismissed,
        bool indoorArmed = false,
        bool indoorFromBelt = false,
        bool indoorCountsSteps = true,
        ValueChanged<bool>? onIndoorChanged}) =>
    CustomScrollView(
      slivers: [
        const SliverToBoxAdapter(child: SizedBox(height: 120)),
        SliverPadding(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          sliver: PreRunStatusSliver(
            probe: probe,
            shown: shown,
            fixesAllowed: fixesAllowed,
            unit: DistanceUnit.km,
            courseBoxes: courseBoxes,
            courseWalkIn: courseWalkIn,
            courseWalkLeft: CourseWalkLeft.of(courseWalkIn),
            plannedRoute: plannedRoute,
            nearbyCourses: nearbyCourses,
            groupRunCourse: groupRunCourse,
            onRunCourse: onRunCourse,
            dismissedLimits: dismissedLimits,
            onLimitDismissed: onLimitDismissed,
            indoorArmed: indoorArmed,
            indoorFromBelt: indoorFromBelt,
            indoorCountsSteps: indoorCountsSteps,
            onIndoorChanged: onIndoorChanged,
            clock: (clock ?? _Clock()).call,
          ),
        ),
      ],
    );

/// A loop course whose start line is [startLat] on the fixes' meridian.
ParkCourseListing _course(
  String id,
  String name, {
  double startLat = 37.4205,
  String? shortName,
  int laps = 1,
  String status = 'open',
  String? routeId = 'route',
}) =>
    ParkCourseListing(
      course: ParkCourseRow.fromJson({
        'id': id,
        'park_id': 'p1',
        'global_segment_id': 's-$id',
        'route_id': routeId == null ? null : '$routeId-$id',
        'slug': id,
        'short_name': shortName,
        'laps': laps,
        'course_shape': 'loop',
        'status': status,
        'geometry_source': 'osm',
        'seasonal_closures': const <dynamic>[],
        'checkpoints': const <dynamic>[],
        'created_at': '2026-11-20T00:00:00Z',
      }),
      segment: GlobalSegmentRow.fromJson({
        'id': 's-$id',
        'name': name,
        'waypoints': [
          {'lat': startLat, 'lng': -122.08},
          {'lat': startLat + 0.004, 'lng': -122.08},
        ],
        'distance_m': 10000,
        'surface': 'trail',
        'is_active': true,
        'created_at': '2026-11-20T00:00:00Z',
        'start_gate_lat': startLat,
        'start_gate_lng': -122.08,
        'start_gate_bearing_deg': 0,
        'start_gate_half_width_m': 15,
        'end_gate_lat': startLat,
        'end_gate_lng': -122.08,
        'end_gate_bearing_deg': 0,
        'end_gate_half_width_m': 15,
      }),
    );

/// The checks are microtask chains over the fake probe; a few pumps drain them
/// and paint the result. No pumpAndSettle: the map's dot pulses forever.
Future<void> _settleChecks(WidgetTester tester) async {
  for (var i = 0; i < 3; i++) {
    await tester.pump();
  }
}

void main() {
  setUpAll(() => dotenv.loadFromString(isOptional: true));

  group('resolvePreRunGps', () {
    PreRunGps resolve({
      bool? servicesOn = true,
      LocationPermission? permission = LocationPermission.whileInUse,
      double? accuracyM,
      Duration? fixAge = Duration.zero,
    }) =>
        resolvePreRunGps(
          servicesOn: servicesOn,
          permission: permission,
          accuracyM: accuracyM,
          fixAge: fixAge,
        );

    test('services off wins over everything', () {
      expect(
          resolve(
              servicesOn: false,
              permission: LocationPermission.deniedForever,
              accuracyM: 3),
          PreRunGps.servicesOff);
    });

    test('a refusal the system will ask again is needed, a final one blocked',
        () {
      expect(resolve(permission: LocationPermission.denied),
          PreRunGps.permissionNeeded);
      expect(resolve(permission: LocationPermission.deniedForever),
          PreRunGps.permissionBlocked);
    });

    test('an unreadable check is never reported as a block', () {
      expect(resolve(servicesOn: null, permission: null), PreRunGps.searching);
    });

    test('grades a current fix against the recorder gate', () {
      expect(resolve(accuracyM: 20), PreRunGps.ready);
      expect(resolve(accuracyM: 20.5), PreRunGps.weak);
    });

    test('a fix older than the GPS-lost age is searching again', () {
      expect(resolve(accuracyM: 5, fixAge: kPreRunFixMaxAge), PreRunGps.ready);
      expect(
          resolve(
              accuracyM: 5,
              fixAge: kPreRunFixMaxAge + const Duration(milliseconds: 1)),
          PreRunGps.searching);
      expect(resolve(accuracyM: null), PreRunGps.searching);
    });
  });

  group('preRunRemedy', () {
    test('asks while Android will still prompt, then sends to settings', () {
      for (final extra in [
        PreRunExtra.activityRecognition,
        PreRunExtra.notifications,
      ]) {
        expect(preRunRemedy(extra, ph.PermissionStatus.denied),
            PreRunRemedy.request);
        expect(preRunRemedy(extra, ph.PermissionStatus.permanentlyDenied),
            PreRunRemedy.openSettings);
        expect(preRunRemedy(extra, ph.PermissionStatus.restricted),
            PreRunRemedy.openSettings);
      }
    });

    test('"Allow all the time" and the battery exemption are settings only',
        () {
      for (final extra in [
        PreRunExtra.backgroundLocation,
        PreRunExtra.batteryOptimisation,
      ]) {
        expect(preRunRemedy(extra, ph.PermissionStatus.denied),
            PreRunRemedy.openSettings);
      }
    });

    test('says nothing for a grant or an unread status', () {
      for (final extra in PreRunExtra.values) {
        for (final s in [
          ph.PermissionStatus.granted,
          ph.PermissionStatus.limited,
          ph.PermissionStatus.provisional,
          null,
        ]) {
          expect(preRunRemedy(extra, s), isNull, reason: '$extra $s');
        }
      }
    });
  });

  group('the idle page says what stands in the way', () {
    testWidgets('location off: says so and opens location settings',
        (tester) async {
      final probe = _FakeProbe()..servicesOn = false;
      await _pump(tester, probe);
      expect(find.byKey(const ValueKey('pre-run-services-off')), findsOneWidget);
      expect(find.text(_l10n.runPreRunLocationOffBody), findsOneWidget);
      expect(probe.listens, 0, reason: 'no fixes to wait for with Location off');
      await tester.tap(find.text(_l10n.runPreRunTurnOnLocation));
      await _settleChecks(tester);
      expect(probe.calls, ['openLocationSettings']);
    });

    testWidgets('permission not given: Allow asks, then the page searches',
        (tester) async {
      final probe = _FakeProbe()..permission = LocationPermission.denied;
      await _pump(tester, probe);
      expect(find.byKey(const ValueKey('pre-run-permission')), findsOneWidget);
      await tester.tap(find.text(_l10n.runPreRunAllowLocation));
      await _settleChecks(tester);
      expect(probe.calls, ['requestLocationPermission']);
      expect(find.byKey(const ValueKey('pre-run-searching')), findsOneWidget);
      expect(probe.listening, isTrue);
    });

    testWidgets('permission blocked: Open settings goes to the app page',
        (tester) async {
      final probe = _FakeProbe()..permission = LocationPermission.deniedForever;
      await _pump(tester, probe);
      expect(find.byKey(const ValueKey('pre-run-permission-blocked')),
          findsOneWidget);
      await tester.tap(find.text(_l10n.runOpenSettings));
      await _settleChecks(tester);
      expect(probe.calls, ['openAppSettings']);
    });

    testWidgets('a refusal Android marks final mid-page moves to settings',
        (tester) async {
      final probe = _FakeProbe()
        ..permission = LocationPermission.denied
        ..afterRequest = LocationPermission.deniedForever;
      await _pump(tester, probe);
      await tester.tap(find.text(_l10n.runPreRunAllowLocation));
      await _settleChecks(tester);
      expect(find.byKey(const ValueKey('pre-run-permission-blocked')),
          findsOneWidget);
    });
  });

  // Issue #1631 rule 6: Start is the idle Run page's one filled button, so
  // the way past whatever stands in its way is a tonal button under it.
  group('what stands in the way leaves Start the one filled button', () {
    final states = <String, (_FakeProbe Function(), String)>{
      'pre-run-services-off': (
        () => _FakeProbe()..servicesOn = false,
        _l10n.runPreRunTurnOnLocation,
      ),
      'pre-run-permission': (
        () => _FakeProbe()..permission = LocationPermission.denied,
        _l10n.runPreRunAllowLocation,
      ),
      'pre-run-permission-blocked': (
        () => _FakeProbe()..permission = LocationPermission.deniedForever,
        _l10n.runOpenSettings,
      ),
    };
    for (final MapEntry(key: key, value: (probe, action)) in states.entries) {
      for (final theme in [AppTheme.light, AppTheme.dark]) {
        testWidgets('$key (${theme.brightness.name})', (tester) async {
          await tester.pumpWidget(MaterialApp(
            theme: theme,
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(body: _host(probe())),
          ));
          await _settleChecks(tester);
          final message = find.byKey(ValueKey(key));
          expect(message, findsOneWidget);
          expect(
            find.descendant(
                of: message,
                matching:
                    find.byWidgetPredicate(labelledButton)),
            findsOneWidget,
            reason: 'one thing fixes it',
          );
          expect(find.widgetWithText(FilledButton, action), findsOneWidget);
          expect(filledPrimaries(tester), isEmpty);
        });
      }
    }

    testWidgets('an armed indoor run with steps refused: two text buttons',
        (tester) async {
      final probe = _FakeProbe()
        ..extras[PreRunExtra.activityRecognition] =
            ph.PermissionStatus.permanentlyDenied;
      await tester.pumpWidget(MaterialApp(
        theme: AppTheme.light,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: _host(probe, indoorArmed: true, onIndoorChanged: (_) {}),
        ),
      ));
      await _settleChecks(tester);
      final armed = find.byKey(const ValueKey('pre-run-indoors-armed'));
      expect(armed, findsOneWidget);
      expect(
        find.descendant(
            of: armed,
            matching: find.byWidgetPredicate(labelledButton)),
        findsNWidgets(2),
        reason: 'rule 4: a card has at most two buttons',
      );
      expect(filledPrimaries(tester), isEmpty);
    });
  });

  group('GPS once location works', () {
    testWidgets('no fix yet: searching, with no map and no spinner',
        (tester) async {
      final probe = _FakeProbe();
      await _pump(tester, probe);
      expect(find.byKey(const ValueKey('pre-run-searching')), findsOneWidget);
      expect(find.text(_l10n.runPreRunSearchingHint), findsOneWidget);
      expect(_l10n.runPreRunSearchingHint, contains('GPS track'));
      expect(_l10n.runPreRunSearchingHint.toLowerCase(),
          isNot(contains('route')),
          reason: 'a route is a saved route; the line a run records is its '
              'GPS track');
      expect(find.byType(LiveRunMap), findsNothing);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(probe.listening, isTrue);
    });

    // #1558: the glance takes no gestures, so one tap opens the same place
    // on a map that does, and the Run page keeps feeding it fixes.
    Future<void> settleRoute(WidgetTester tester) async {
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
    }

    Future<void> unmount(WidgetTester tester) async {
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 5));
    }

    LiveRunMap fullMap(WidgetTester tester) => tester.widget<LiveRunMap>(
        find.byKey(const ValueKey('run-glance-full-map')));

    testWidgets('the round Look around button opens the glance on a movable map that '
        'follows new fixes, and back returns to the Run page', (tester) async {
      final probe = _FakeProbe();
      await _pump(tester, probe);
      probe.emit(_position());
      await _settleChecks(tester);
      final chip = find.byKey(const ValueKey('pre-run-look-around'));
      expect(find.text(_l10n.parksMapLookAround), findsNothing,
          reason: 'round, in the map stack\'s style: its name is the tooltip');
      expect(find.byTooltip(_l10n.parksMapLookAround), findsOneWidget);
      expect(tester.widget(chip), isA<MapRoundButton>());
      expect(tester.getSize(chip), const Size.square(48));
      final glance = find.byType(LiveRunMap);
      final seat = tester.getRect(chip);
      final stage = tester.getRect(glance);
      expect(stage.right - seat.right, MapControlSeat.end);
      expect(
          stage.bottom - seat.bottom,
          moreOrLessEquals(LiveRunMap.controlStackBase(
              tester.element(glance), stage.width)));
      await tester.tap(chip);
      await settleRoute(tester);

      expect(find.byType(RunGlanceMapScreen), findsOneWidget);
      var map = fullMap(tester);
      expect(map.interactive, isTrue);
      expect(map.controlStack, isTrue);
      expect(map.currentPosition!.lat, 37.42);
      expect(map.coarsePosition, isFalse);
      expect(find.byKey(const ValueKey('live-run-map-zoom-in')),
          findsOneWidget);
      expect(find.byKey(const ValueKey('live-run-map-zoom-out')),
          findsOneWidget);
      expect(find.byKey(const ValueKey('live-run-map-recentre')),
          findsOneWidget);

      final inner = find.descendant(
          of: find.byKey(const ValueKey('run-glance-full-map')),
          matching: find.byType(FlutterMap));
      MapCamera camera() =>
          tester.widget<FlutterMap>(inner).mapController!.camera;
      final framed = camera();
      await tester.drag(inner, const Offset(-120, 60));
      await tester.pump();
      expect(camera().center.longitude,
          isNot(closeTo(framed.center.longitude, 1e-9)));
      await tester.tap(find.byKey(const ValueKey('live-run-map-zoom-out')));
      await tester.pump(const Duration(milliseconds: 500));
      expect(camera().zoom, lessThan(framed.zoom));

      expect(probe.listening, isTrue,
          reason: 'the Run page under the map keeps reading fixes');
      probe.emit(_position(lat: 37.43));
      await _settleChecks(tester);
      map = fullMap(tester);
      expect(map.currentPosition!.lat, 37.43);

      await tester.pageBack();
      await settleRoute(tester);
      expect(find.byType(RunGlanceMapScreen), findsNothing);
      expect(chip, findsOneWidget);
      expect(tester.widget<LiveRunMap>(find.byType(LiveRunMap)).interactive,
          isFalse);
      await unmount(tester);
    });

    testWidgets('a tap on the glance opens the movable map; a tap on the '
        'credit line does not', (tester) async {
      final probe = _FakeProbe()..lastKnown = _position();
      await _pump(tester, probe);
      final stage = tester.getRect(find.byType(LiveRunMap));
      await tester.tapAt(stage.bottomLeft + const Offset(8, -8));
      await settleRoute(tester);
      expect(find.byType(RunGlanceMapScreen), findsNothing);
      await tester.tapAt(stage.center);
      await settleRoute(tester);
      expect(find.byType(RunGlanceMapScreen), findsOneWidget);
      expect(fullMap(tester).coarsePosition, isTrue,
          reason: 'a cached place stays marked as not current');
      await unmount(tester);
    });

    testWidgets('the last known place shows the map while still searching',
        (tester) async {
      final probe = _FakeProbe()..lastKnown = _position();
      await _pump(tester, probe);
      expect(find.byType(LiveRunMap), findsOneWidget);
      final map = tester.widget<LiveRunMap>(find.byType(LiveRunMap));
      expect(map.coarsePosition, isTrue,
          reason: 'a cached place is not a current fix');
      expect(map.interactive, isFalse,
          reason: 'a drag over the preview scrolls the page');
      expect(find.text(_l10n.runPreRunSearchingCanStart), findsOneWidget);
    });

    testWidgets('a good fix reads GPS ready with its accuracy', (tester) async {
      final probe = _FakeProbe();
      await _pump(tester, probe);
      probe.emit(_position(accuracy: 4.6));
      await _settleChecks(tester);
      expect(find.text(_l10n.runPreRunGpsReady('5 m')), findsOneWidget);
      expect(tester.widget<LiveRunMap>(find.byType(LiveRunMap)).coarsePosition,
          isFalse);
      expect(find.bySemanticsLabel(_l10n.runPreRunGpsReadyA11y('5 m')),
          findsOneWidget);
      expect(find.bySemanticsLabel(_l10n.runPreRunGpsReady('5 m')),
          findsNothing,
          reason: 'the chip is read once, as a sentence');
    });

    testWidgets('a coarse fix reads weak GPS', (tester) async {
      final probe = _FakeProbe();
      await _pump(tester, probe);
      probe.emit(_position(accuracy: 35));
      await _settleChecks(tester);
      expect(find.text(_l10n.runPreRunGpsWeak('35 m')), findsOneWidget);
      expect(tester.widget<LiveRunMap>(find.byType(LiveRunMap)).weakPosition,
          isTrue);
    });

    testWidgets('fixes that stop arriving go back to searching',
        (tester) async {
      final probe = _FakeProbe();
      final clock = _Clock();
      await _pump(tester, probe, clock: clock);
      probe.emit(_position());
      await _settleChecks(tester);
      expect(find.text(_l10n.runPreRunGpsReady('5 m')), findsOneWidget);
      clock.now = clock.now.add(const Duration(seconds: 11));
      await tester.pump(kPreRunRecheckInterval);
      await _settleChecks(tester);
      expect(find.text(_l10n.runPreRunSearchingCanStart), findsOneWidget);
    });

    testWidgets('Location switched off while the page shows is caught',
        (tester) async {
      final probe = _FakeProbe();
      await _pump(tester, probe);
      expect(probe.listening, isTrue);
      probe.servicesOn = false;
      await tester.pump(kPreRunRecheckInterval);
      await _settleChecks(tester);
      expect(find.byKey(const ValueKey('pre-run-services-off')), findsOneWidget);
      expect(probe.listening, isFalse);
    });
  });

  // At Cold Harbor the runner stood in the car park with the course loaded
  // and the map showed only their own dot: the start was 353 yd off screen
  // until Start was pressed.
  group('a followed course before Start', () {
    ({Gate start, Gate finish}) loopAt(double lat) {
      final gate = Gate(lat: lat, lng: -122.08, bearingDeg: 0, halfWidthM: 15);
      return (start: gate, finish: gate);
    }

    LiveRunMap map(WidgetTester tester) =>
        tester.widget<LiveRunMap>(find.byType(LiveRunMap));

    testWidgets('away from the start: says how far and frames both',
        (tester) async {
      final probe = _FakeProbe();
      await _pump(tester, probe, courseBoxes: loopAt(37.423));
      probe.emit(_position());
      await _settleChecks(tester);

      final chip = find.byKey(const ValueKey('pre-run-course-chip'));
      expect(
          find.descendant(of: chip, matching: find.text('334 m to the start')),
          findsOneWidget);
      expect(map(tester).keepInView?.lat, 37.423);
      expect(
          find.byKey(const ValueKey('keep-in-view-pointer')), findsOneWidget);

      await _settleChecks(tester);
      final view = MapCamera.of(tester.element(find.byKey(const ValueKey('keep-in-view-pointer')))).visibleBounds;
      expect(view.contains(const LatLng(37.42, -122.08)), isTrue);
      expect(view.contains(const LatLng(37.423, -122.08)), isTrue);
    });

    testWidgets(
        'away from the start of a course with a stored walk: the walk in '
        'place of the pointer, framed with the runner and the start',
        (tester) async {
      const walk = [
        (lat: 37.426, lng: -122.083),
        (lat: 37.423, lng: -122.08),
      ];
      final probe = _FakeProbe();
      await _pump(tester, probe,
          courseBoxes: loopAt(37.423), courseWalkIn: walk);
      probe.emit(_position());
      await _settleChecks(tester);

      final chip = find.byKey(const ValueKey('pre-run-course-chip'));
      expect(
          find.descendant(of: chip, matching: find.text('334 m to the start')),
          findsOneWidget);
      final layer = find.byKey(const ValueKey('park-course-walk-in'));
      expect(layer, findsOneWidget);
      expect(find.byKey(const ValueKey('keep-in-view-pointer')), findsNothing);

      await _settleChecks(tester);
      final view = MapCamera.of(tester.element(layer)).visibleBounds;
      expect(view.contains(const LatLng(37.42, -122.08)), isTrue);
      expect(view.contains(const LatLng(37.426, -122.083)), isTrue);
    });

    testWidgets(
        'where the stored walk begins: what is left along it, not the '
        'straight line beside it', (tester) async {
      final probe = _FakeProbe();
      await _pump(tester, probe, courseBoxes: loopAt(37.423), courseWalkIn: [
        (lat: 37.42, lng: -122.08),
        (lat: 37.42, lng: -122.083),
        (lat: 37.423, lng: -122.083),
        (lat: 37.423, lng: -122.08),
      ]);
      probe.emit(_position());
      await _settleChecks(tester);

      expect(
          find.descendant(
              of: find.byKey(const ValueKey('pre-run-course-chip')),
              matching: find.text('863 m to the start')),
          findsOneWidget,
          reason: '265 m west, 334 m north, 265 m east; 334 m straight');
      expect(map(tester).keepInView?.lat, 37.423);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
        'in the start box of a course with a stored walk: the walk stays '
        'drawn and the map stays on the runner', (tester) async {
      final probe = _FakeProbe();
      await _pump(tester, probe, courseBoxes: loopAt(37.42), courseWalkIn: [
        (lat: 37.423, lng: -122.083),
        (lat: 37.42, lng: -122.08),
      ]);
      probe.emit(_position());
      await _settleChecks(tester);

      expect(find.text('In the start box'), findsOneWidget);
      expect(map(tester).keepInView, isNull);
      expect(
          find.byKey(const ValueKey('park-course-walk-in')), findsOneWidget);
    });

    testWidgets('in the start box: says so and stays on the runner',
        (tester) async {
      final probe = _FakeProbe();
      await _pump(tester, probe, courseBoxes: loopAt(37.42));
      probe.emit(_position());
      await _settleChecks(tester);

      expect(find.text('In the start box'), findsOneWidget);
      expect(map(tester).keepInView, isNull);
      expect(find.byKey(const ValueKey('keep-in-view-pointer')), findsNothing);
    });

    testWidgets('a start too far to frame still says how far', (tester) async {
      final probe = _FakeProbe();
      await _pump(tester, probe, courseBoxes: loopAt(37.92));
      probe.emit(_position());
      await _settleChecks(tester);

      expect(find.textContaining('km to the start'), findsOneWidget);
      expect(map(tester).keepInView, isNull);
    });

    testWidgets('the last known place is not measured from', (tester) async {
      final probe = _FakeProbe()..lastKnown = _position();
      await _pump(tester, probe, courseBoxes: loopAt(37.423));

      expect(find.byType(LiveRunMap), findsOneWidget);
      expect(find.byKey(const ValueKey('pre-run-course-chip')), findsNothing);
    });

    testWidgets('no course: no second chip', (tester) async {
      final probe = _FakeProbe();
      await _pump(tester, probe);
      probe.emit(_position());
      await _settleChecks(tester);

      expect(find.byKey(const ValueKey('pre-run-course-chip')), findsNothing);
    });
  });

  // At Deep Run Park the idle map showed no start line and no course, and
  // the run then adopted one 100 m in (#1661). Near a start the page now
  // offers the course; only a tap chooses it.
  group('a course starting where the runner stands', () {
    const chip = ValueKey('pre-run-nearby-chip');

    LiveRunMap map(WidgetTester tester) =>
        tester.widget<LiveRunMap>(find.byType(LiveRunMap));

    testWidgets('one course: its short name, how far, Run it, and its boxes',
        (tester) async {
      final probe = _FakeProbe();
      final ran = <String>[];
      await _pump(tester, probe,
          nearbyCourses: (lat, lng) async => [
                _course('c1', 'Deep Run Park, 10 km (2 laps)',
                    shortName: 'Deep Run 10K'),
              ],
          onRunCourse: (c) async => ran.add(c.course.id));
      expect(find.byKey(chip), findsNothing);

      probe.emit(_position());
      await _settleChecks(tester);

      expect(
          find.descendant(
              of: find.byKey(chip), matching: find.text('Deep Run 10K')),
          findsOneWidget);
      expect(
          find.descendant(
              of: find.byKey(chip),
              matching: find.text('Starts 56 m from you')),
          findsOneWidget);
      expect(tester.getRect(find.byKey(chip)).bottom,
          lessThanOrEqualTo(tester.getRect(find.byType(LiveRunMap)).top),
          reason: 'above the map, never over it');
      expect(find.byType(FilledButton), findsNothing,
          reason: 'Start is the page\'s one filled button');
      expect(
          find.descendant(of: find.byKey(chip), matching: find.text('Run it')),
          findsOneWidget);
      expect(find.bySemanticsLabel('Run Deep Run 10K. Its start is 56 m away.'),
          findsOneWidget);
      expect(tester.getSize(find.byKey(chip)).height, greaterThanOrEqualTo(48));
      expect(map(tester).courseBoxes, isNull,
          reason: 'a finish box is drawn for a chosen course only');
      expect(map(tester).offeredCourseBoxes.single.start.lat, 37.4205);
      expect(find.byKey(const ValueKey('course-start-boxes')), findsOneWidget);
      expect(find.byKey(const ValueKey('park-course-boxes')), findsNothing);
      expect(map(tester).keepInView, isNull);
      expect(find.byKey(const ValueKey('pre-run-course-chip')), findsNothing);
      expect(ran, isEmpty);

      await tester.tap(find.text('Deep Run 10K'));
      await _settleChecks(tester);
      expect(ran, isEmpty,
          reason: 'the row takes the place of "Running indoors?" as GPS '
              'locks, so a thumb on its way there attaches nothing');
      await tester.tap(find.text('Run it'));
      await _settleChecks(tester);
      expect(ran, ['c1']);
    });

    testWidgets('a screen reader hears the row as one button', (tester) async {
      final semantics = tester.ensureSemantics();
      final probe = _FakeProbe();
      await _pump(tester, probe,
          nearbyCourses: (lat, lng) async => [_course('c1', 'Loop')],
          onRunCourse: (_) async {});
      probe.emit(_position());
      await _settleChecks(tester);
      expect(
          tester.getSemantics(
              find.bySemanticsLabel('Run Loop. Its start is 56 m away.')),
          isSemantics(isButton: true, isEnabled: true, hasTapAction: true));
      expect(find.bySemanticsLabel('Run it'), findsNothing);
      semantics.dispose();
    });

    testWidgets('the row coming and going moves nothing but the map\'s top, '
        'and the map keeps its state and camera', (tester) async {
      final probe = _FakeProbe()..precise = false;
      final read = Completer<List<ParkCourseListing>>();
      Future<void> pump({List<Waypoint>? plannedRoute}) => _pump(tester, probe,
          plannedRoute: plannedRoute,
          nearbyCourses: (lat, lng) => read.future,
          onRunCourse: (_) async {});
      await pump();
      probe.emit(_position());
      await _settleChecks(tester);
      final glance = find.byType(LiveRunMap);
      final button = find.byKey(const ValueKey('pre-run-look-around'));
      final warning = find.byKey(const ValueKey('pre-run-approximate'));
      MapCamera camera() =>
          tester.widget<FlutterMap>(find.byType(FlutterMap)).mapController!.camera;
      final state = tester.state(glance);
      final before = camera();
      final buttonAt = tester.getRect(button);
      final warningAt = tester.getRect(warning);
      final mapAt = tester.getRect(glance);
      void expectKept(String when) {
        expect(tester.state(glance), same(state), reason: when);
        expect(camera().zoom, before.zoom, reason: when);
        expect(camera().center.latitude,
            moreOrLessEquals(before.center.latitude, epsilon: 1e-9),
            reason: when);
        expect(tester.getRect(button), buttonAt, reason: when);
        expect(tester.getRect(warning), warningAt, reason: when);
        expect(tester.getRect(glance).bottom, mapAt.bottom, reason: when);
      }

      read.complete([_course('c1', 'Loop')]);
      await _settleChecks(tester);
      expect(find.byKey(chip), findsOneWidget);
      expect(tester.getRect(glance).top, greaterThan(mapAt.top));
      expectKept('the row came');

      await pump(plannedRoute: const [
        Waypoint(lat: 37.42, lng: -122.08),
        Waypoint(lat: 37.4201, lng: -122.08),
      ]);
      expect(find.byKey(chip), findsNothing);
      expect(tester.getRect(glance), mapAt);
      expect(tester.state(glance), same(state));
    });

    testWidgets('two courses: a count that opens a picker', (tester) async {
      final probe = _FakeProbe();
      final ran = <String>[];
      await _pump(tester, probe,
          nearbyCourses: (lat, lng) async => [
                _course('c5', 'Deep Run Park, 5 km', startLat: 37.4207),
                _course('c10', 'Deep Run Park, 10 km (2 laps)', laps: 2),
              ],
          onRunCourse: (c) async => ran.add(c.course.id));
      probe.emit(_position());
      await _settleChecks(tester);

      expect(
          find.descendant(
              of: find.byKey(chip), matching: find.text('2 courses')),
          findsOneWidget);
      expect(find.text('Run it'), findsNothing);
      expect(
          find.bySemanticsLabel('2 courses start here. Choose one to run.'),
          findsOneWidget);
      expect(map(tester).courseBoxes, isNull);
      expect([for (final b in map(tester).offeredCourseBoxes) b.start.lat],
          [37.4205, 37.4207],
          reason: 'every offered course has its start box on the map');
      final drawn = tester.widget<PolygonLayer>(
          find.byKey(const ValueKey('course-start-boxes')));
      expect(drawn.polygons, hasLength(2));

      await tester.tap(find.byKey(chip));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('Courses starting here'), findsOneWidget);
      expect(find.text('10.00 km · 2 laps · 56 m away'), findsOneWidget);
      expect(find.text('10.00 km · 78 m away'), findsOneWidget);
      expect(ran, isEmpty);

      await tester
          .tap(find.byKey(const ValueKey('pre-run-nearby-course-c5')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(ran, ['c5']);
      expect(find.text('Courses starting here'), findsNothing);
    });

    testWidgets('a course or route already chosen: no chip and no read',
        (tester) async {
      final gate =
          Gate(lat: 37.4205, lng: -122.08, bearingDeg: 0, halfWidthM: 15);
      for (final chosen in ['course', 'route']) {
        final probe = _FakeProbe();
        var reads = 0;
        await _pump(tester, probe,
            courseBoxes:
                chosen == 'course' ? (start: gate, finish: gate) : null,
            plannedRoute: const [
              Waypoint(lat: 37.4205, lng: -122.08),
              Waypoint(lat: 37.4245, lng: -122.08),
            ],
            nearbyCourses: (lat, lng) async {
              reads++;
              return [_course('c1', 'Loop')];
            },
            onRunCourse: (_) async {});
        probe.emit(_position());
        await _settleChecks(tester);

        expect(find.byKey(chip), findsNothing, reason: chosen);
        expect(reads, 0, reason: chosen);
        await tester.pumpWidget(const SizedBox());
      }
    });

    testWidgets('a start further off, a closed course and one with no route '
        'are not offered', (tester) async {
      final probe = _FakeProbe();
      await _pump(tester, probe,
          nearbyCourses: (lat, lng) async => [
                _course('far', 'Far loop', startLat: 37.423),
                _course('closed', 'Closed loop', status: 'closed'),
                _course('lineless', 'No route', routeId: null),
              ],
          onRunCourse: (_) async {});
      probe.emit(_position());
      await _settleChecks(tester);

      expect(find.byKey(chip), findsNothing);
      expect(map(tester).courseBoxes, isNull);
    });

    testWidgets('a failed read leaves the page as it was, and is not retried '
        'on every fix', (tester) async {
      final probe = _FakeProbe();
      final clock = _Clock();
      var reads = 0;
      var fail = true;
      await _pump(tester, probe,
          clock: clock,
          nearbyCourses: (lat, lng) async {
            reads++;
            if (fail) throw StateError('offline');
            return [_course('c1', 'Loop')];
          },
          onRunCourse: (_) async {});
      for (var i = 0; i < 5; i++) {
        probe.emit(_position());
        await _settleChecks(tester);
      }

      expect(reads, 1);
      expect(tester.takeException(), isNull);
      expect(find.byKey(chip), findsNothing);
      expect(find.text('GPS ready · ±5 m'), findsOneWidget);
      expect(find.byKey(const ValueKey('pre-run-look-around')), findsOneWidget);
      expect(map(tester).courseBoxes, isNull);

      fail = false;
      clock.now = clock.now.add(kPreRunCourseRetry);
      probe.emit(_position());
      await _settleChecks(tester);
      expect(reads, 2);
      expect(find.byKey(chip), findsOneWidget);
    });

    testWidgets('a read that never answers is given up on, so a later fix '
        'reads again', (tester) async {
      final probe = _FakeProbe();
      final clock = _Clock();
      var reads = 0;
      await _pump(tester, probe,
          clock: clock,
          nearbyCourses: (lat, lng) {
            reads++;
            return reads == 1
                ? Completer<List<ParkCourseListing>>().future
                : Future.value([_course('c1', 'Loop')]);
          },
          onRunCourse: (_) async {});
      probe.emit(_position());
      await _settleChecks(tester);
      clock.now = clock.now.add(kPreRunCourseRetry);
      probe.emit(_position());
      await _settleChecks(tester);
      expect(reads, 1, reason: 'the first read is still out');

      await tester.pump(kBackendLoadTimeout);
      probe.emit(_position());
      await _settleChecks(tester);
      expect(reads, 2);
      expect(find.byKey(chip), findsOneWidget);
    });

    testWidgets('Run it shows it is loading and takes no second tap',
        (tester) async {
      final probe = _FakeProbe();
      final ran = <String>[];
      final gate = Completer<void>();
      await _pump(tester, probe,
          nearbyCourses: (lat, lng) async => [_course('c1', 'Loop')],
          onRunCourse: (c) {
            ran.add(c.course.id);
            return gate.future;
          });
      probe.emit(_position());
      await _settleChecks(tester);
      const loading = ValueKey('pre-run-nearby-loading');
      expect(find.byKey(loading), findsNothing);

      await tester.tap(find.text('Run it'));
      await tester.pump();
      expect(find.byKey(loading), findsOneWidget);
      expect(tester.getSemantics(find.bySemanticsLabel('Loading…')),
          isSemantics(isButton: true, isEnabled: false, isLiveRegion: true));
      await tester.tap(find.text('Run it'));
      await tester.pump();
      expect(ran, ['c1']);

      gate.complete();
      await _settleChecks(tester);
      expect(find.byKey(loading), findsNothing);
      await tester.tap(find.text('Run it'));
      await tester.pump();
      expect(ran, ['c1', 'c1']);
    });

    testWidgets('once chosen, the row is gone and the map says how far',
        (tester) async {
      final probe = _FakeProbe();
      await _pump(tester, probe,
          nearbyCourses: (lat, lng) async => [_course('c1', 'Loop')],
          onRunCourse: (_) async {});
      probe.emit(_position());
      await _settleChecks(tester);
      expect(find.byKey(chip), findsOneWidget);

      final gate =
          Gate(lat: 37.4205, lng: -122.08, bearingDeg: 0, halfWidthM: 15);
      await _pump(tester, probe, courseBoxes: (start: gate, finish: gate));
      probe.emit(_position());
      await _settleChecks(tester);
      expect(find.byKey(chip), findsNothing);
      final approach =
          tester.getRect(find.byKey(const ValueKey('pre-run-course-chip')));
      final glance = tester.getRect(find.byType(LiveRunMap));
      expect(approach.right, moreOrLessEquals(glance.right - 12));
      expect(approach.top, greaterThan(glance.top));
    });

    testWidgets('reads once where the runner stands, again after moving',
        (tester) async {
      final probe = _FakeProbe();
      var reads = 0;
      await _pump(tester, probe,
          nearbyCourses: (lat, lng) async {
            reads++;
            return [_course('c1', 'Loop')];
          },
          onRunCourse: (_) async {});
      for (var i = 0; i < 4; i++) {
        probe.emit(_position(lat: 37.42 + i * 0.0001));
        await _settleChecks(tester);
      }
      expect(reads, 1);

      probe.emit(_position(lat: 37.4219));
      await _settleChecks(tester);
      expect(reads, 2);
    });
  });

  group('the course of a group run the runner is going to (#1627)', () {
    const chip = ValueKey('pre-run-nearby-chip');
    final startsAt = DateTime.utc(2026, 11, 13, 7, 30);

    GroupRunCourse groupRun(ParkCourseListing listing) => GroupRunCourse(
        listing: listing, eventTitle: 'Tuesday tempo', startsAt: startsAt);

    // Its start is 11 km from the fixes.
    ParkCourseListing away() =>
        _course('g1', 'Far Park, 10 km', shortName: 'Far Park 10K', startLat: 37.52);

    testWidgets('offered away from its start, naming the run, read once',
        (tester) async {
      final probe = _FakeProbe();
      final ran = <String>[];
      var reads = 0;
      await _pump(tester, probe,
          groupRunCourse: () async {
            reads++;
            return groupRun(away());
          },
          onRunCourse: (c) async => ran.add(c.course.id));
      probe.emit(_position());
      await _settleChecks(tester);
      probe.emit(_position());
      await _settleChecks(tester);

      expect(reads, 1);
      expect(
          find.descendant(
              of: find.byKey(chip),
              matching: find.text('Far Park 10K')),
          findsOneWidget);
      expect(
          find.descendant(
              of: find.byKey(chip), matching: find.text('Tuesday tempo')),
          findsOneWidget);
      expect(
          find.bySemanticsLabel('Run Far Park 10K, the course of Tuesday '
              'tempo, the group run you are going to.'),
          findsOneWidget);
      expect(tester.getSize(find.byKey(chip)).height, greaterThanOrEqualTo(48));
      expect(ran, isEmpty);

      await tester.tap(find.text('Run it'));
      await _settleChecks(tester);
      expect(ran, ['g1']);
    });

    testWidgets('shares the picker with the courses starting here, and a '
        'course is listed once', (tester) async {
      final probe = _FakeProbe();
      final ran = <String>[];
      await _pump(tester, probe,
          groupRunCourse: () async =>
              groupRun(_course('c10', 'Deep Run Park, 10 km (2 laps)', laps: 2)),
          nearbyCourses: (lat, lng) async => [
                _course('c5', 'Deep Run Park, 5 km', startLat: 37.4207),
                _course('c10', 'Deep Run Park, 10 km (2 laps)', laps: 2),
              ],
          onRunCourse: (c) async => ran.add(c.course.id));
      probe.emit(_position());
      await _settleChecks(tester);

      expect(
          find.descendant(
              of: find.byKey(chip), matching: find.text('2 courses')),
          findsOneWidget);
      expect(
          find.bySemanticsLabel(
              '2 courses to choose from. Choose one to run.'),
          findsOneWidget);

      await tester.tap(find.byKey(chip));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('Choose a course'), findsOneWidget);
      expect(find.text('10.00 km · 2 laps · Tuesday tempo'), findsOneWidget);
      expect(find.text('10.00 km · 78 m away'), findsOneWidget);

      await tester
          .tap(find.byKey(const ValueKey('pre-run-nearby-course-c10')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(ran, ['c10']);
    });

    testWidgets('not offered once its window has closed, when the read '
        'fails, for a closed course, or with a route chosen', (tester) async {
      Future<void> expectNoChip(
        GroupRunCourseRead read, {
        _Clock? clock,
        List<Waypoint>? plannedRoute,
      }) async {
        final probe = _FakeProbe();
        await _pump(tester, probe,
            clock: clock,
            plannedRoute: plannedRoute,
            groupRunCourse: read,
            onRunCourse: (_) async {});
        probe.emit(_position());
        await _settleChecks(tester);
        expect(find.byKey(chip), findsNothing);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      }

      await expectNoChip(() async => groupRun(away()),
          clock: _Clock()..now = startsAt.add(const Duration(hours: 2)));
      await expectNoChip(() async => groupRun(away()),
          clock: _Clock()
            ..now = startsAt.subtract(const Duration(hours: 2, minutes: 1)));
      await expectNoChip(() => throw StateError('offline'));
      await expectNoChip(() async => null);
      await expectNoChip(
          () async => groupRun(_course('g1', 'Far Park', status: 'closed')));
      await expectNoChip(() async => groupRun(away()), plannedRoute: const [
        Waypoint(lat: 37.42, lng: -122.08),
        Waypoint(lat: 37.43, lng: -122.08),
      ]);
    });

    testWidgets('read again each time the page comes back on screen',
        (tester) async {
      final probe = _FakeProbe();
      final shown = ValueNotifier(true);
      var reads = 0;
      await _pump(tester, probe,
          shown: shown,
          groupRunCourse: () async {
            reads++;
            return null;
          },
          onRunCourse: (_) async {});
      expect(reads, 1);
      shown.value = false;
      await _settleChecks(tester);
      shown.value = true;
      await _settleChecks(tester);
      expect(reads, 2);
    });
  });

  worstCaseTestWidgets('The idle group run course row', (tester, locale) async {
    final probe = _FakeProbe();
    await tester.pumpWidget(worstCaseApp(
      locale: locale,
      home: Scaffold(
        body: _host(probe,
            groupRunCourse: () async => GroupRunCourse(
                  listing: _course('c1',
                      'Shenandoah River Raymond R. Guest Jr. State Park, 10 km (2 laps)',
                      startLat: 37.52),
                  eventTitle:
                      'Shenandoah Valley Runners Saturday morning long run',
                  startsAt: DateTime.utc(2026, 11, 13, 7, 30),
                ),
            onRunCourse: (_) async {}),
      ),
    ));
    await _settleChecks(tester);
    probe.emit(_position());
    await _settleChecks(tester);
    expect(find.byKey(const ValueKey('pre-run-nearby-chip')), findsOneWidget);
  });

  worstCaseTestWidgets('The idle nearby course row', (tester, locale) async {
    final probe = _FakeProbe();
    await tester.pumpWidget(worstCaseApp(
      locale: locale,
      home: Scaffold(
        body: _host(probe,
            nearbyCourses: (lat, lng) async => [
                  _course('c1',
                      'Shenandoah River Raymond R. Guest Jr. State Park, 10 km (2 laps)'),
                ],
            onRunCourse: (_) async {}),
      ),
    ));
    await _settleChecks(tester);
    probe.emit(_position());
    await _settleChecks(tester);
    expect(find.byKey(const ValueKey('pre-run-nearby-chip')), findsOneWidget);
  });

  worstCaseTestWidgets('The status over the idle map', (tester, locale) async {
    final probe = _FakeProbe();
    final gate =
        Gate(lat: 37.423, lng: -122.08, bearingDeg: 0, halfWidthM: 15);
    await tester.pumpWidget(worstCaseApp(
      locale: locale,
      // A page so full that the map is at its least height.
      home: Scaffold(
          body: SizedBox(
              height: 240,
              child: _host(probe, courseBoxes: (start: gate, finish: gate)))),
    ));
    await _settleChecks(tester);
    probe.emit(_position(accuracy: 30));
    await _settleChecks(tester);
    final button =
        tester.getRect(find.byKey(const ValueKey('pre-run-look-around')));
    expect(
        tester
            .getRect(find.byKey(const ValueKey('pre-run-course-chip')))
            .bottom,
        lessThanOrEqualTo(button.top),
        reason: 'the status never covers the round button');
  });

  worstCaseTestWidgets('The idle nearby course picker', (tester, locale) async {
    final probe = _FakeProbe();
    await tester.pumpWidget(worstCaseApp(
      locale: locale,
      home: Scaffold(
        body: _host(probe,
            nearbyCourses: (lat, lng) async => [
                  _course('c1',
                      'Shenandoah River Raymond R. Guest Jr. State Park, 10 km (2 laps)',
                      laps: 2),
                  _course('c2', 'Deep Run Park, 5 km', startLat: 37.4207),
                ],
            onRunCourse: (_) async {}),
      ),
    ));
    await _settleChecks(tester);
    probe.emit(_position());
    await _settleChecks(tester);
    await tester.tap(find.byKey(const ValueKey('pre-run-nearby-chip')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byKey(const ValueKey('pre-run-nearby-course-c2')),
        findsOneWidget);
    await expectSheetClearsNavBar(tester, 'the course picker');
  });

  worstCaseTestWidgets('The idle warning line and its sheet',
      (tester, locale) async {
    final probe = _FakeProbe()
      ..precise = false
      ..extras[PreRunExtra.activityRecognition] = ph.PermissionStatus.denied
      ..extras[PreRunExtra.notifications] = ph.PermissionStatus.permanentlyDenied
      ..extras[PreRunExtra.backgroundLocation] = ph.PermissionStatus.denied
      ..extras[PreRunExtra.batteryOptimisation] = ph.PermissionStatus.denied;
    await tester.pumpWidget(worstCaseApp(
      locale: locale,
      home: Scaffold(body: _host(probe)),
    ));
    await _settleChecks(tester);
    final line = find.byKey(const ValueKey('pre-run-limits'));
    expect(line, findsOneWidget);
    expect(find.byKey(const ValueKey('pre-run-approximate')), findsOneWidget);
    await tester.ensureVisible(line);
    await tester.pump();
    await tester.tap(line);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byKey(const ValueKey('pre-run-limit-batteryOptimisation')),
        findsOneWidget);
    await expectSheetClearsNavBar(tester, 'the limits list');
  });

  // #1662: an indoor run is chosen before Start, on the page, while GPS is
  // still searching; the choice and its Undo then stay whatever GPS does.
  group('Running indoors?', () {
    final link = find.byKey(const ValueKey('pre-run-indoors'));
    final armedLine = find.byKey(const ValueKey('pre-run-indoors-armed'));

    Future<ValueNotifier<bool>> pumpArmable(
        WidgetTester tester, _FakeProbe probe,
        {bool belt = false, bool steps = true, _Clock? clock}) async {
      final armed = ValueNotifier(false);
      addTearDown(armed.dispose);
      await tester.pumpWidget(MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: ValueListenableBuilder<bool>(
            valueListenable: armed,
            builder: (_, on, __) => _host(probe,
                clock: clock,
                indoorArmed: on,
                indoorFromBelt: belt,
                indoorCountsSteps: steps,
                onIndoorChanged: (v) => armed.value = v),
          ),
        ),
      ));
      await _settleChecks(tester);
      return armed;
    }

    testWidgets('the link shows only while GPS is searching', (tester) async {
      final probe = _FakeProbe();
      await pumpArmable(tester, probe);
      expect(link, findsOneWidget);
      expect(find.text(_l10n.runPreRunIndoorsLink), findsOneWidget);
      expect(tester.getSize(link).height, greaterThanOrEqualTo(48));

      probe.emit(_position());
      await _settleChecks(tester);
      expect(find.text(_l10n.runPreRunGpsReady('5 m')), findsOneWidget);
      expect(link, findsNothing);
    });

    for (final state in ['services off', 'permission blocked']) {
      testWidgets('no link with $state: that page has its own fix',
          (tester) async {
        final probe = _FakeProbe();
        if (state == 'services off') {
          probe.servicesOn = false;
        } else {
          probe.permission = LocationPermission.deniedForever;
        }
        await pumpArmable(tester, probe);
        expect(link, findsNothing);
      });
    }

    testWidgets('no link where the page was given nothing to arm',
        (tester) async {
      await _pump(tester, _FakeProbe());
      expect(link, findsNothing);
    });

    testWidgets('a tap arms the indoor run, and Undo takes it back',
        (tester) async {
      final probe = _FakeProbe();
      final armed = await pumpArmable(tester, probe);
      await tester.tap(link);
      await _settleChecks(tester);
      expect(armed.value, isTrue);
      expect(link, findsNothing);
      expect(find.text(_l10n.runPreRunIndoorsArmed), findsOneWidget);
      expect(probe.calls, isEmpty,
          reason: 'Physical activity is already granted');
      expect(
          find.ancestor(
              of: armedLine,
              matching: find.byWidgetPredicate(
                  (w) => w is Semantics && w.properties.liveRegion == true)),
          findsOneWidget,
          reason: 'a screen reader hears the change the tap made');

      await tester.tap(find.text(_l10n.runPreRunIndoorsUndo));
      await _settleChecks(tester);
      expect(armed.value, isFalse);
      expect(armedLine, findsNothing);
      expect(link, findsOneWidget);
    });

    testWidgets('a fix arriving leaves the indoor choice and its Undo',
        (tester) async {
      final probe = _FakeProbe();
      final armed = await pumpArmable(tester, probe);
      await tester.tap(link);
      await _settleChecks(tester);
      probe.emit(_position());
      await _settleChecks(tester);
      expect(find.text(_l10n.runPreRunGpsReady('5 m')), findsNothing);
      expect(find.text(_l10n.runPreRunIndoorsChip), findsOneWidget,
          reason: 'the map chip says what this run is, not what GPS is');
      expect(armed.value, isTrue);
      expect(armedLine, findsOneWidget);
      expect(find.text(_l10n.runPreRunIndoorsUndo), findsOneWidget);
    });

    testWidgets('armed while searching: neither the mapless message nor '
        'the chip says "you can start now"', (tester) async {
      final probe = _FakeProbe();
      await pumpArmable(tester, probe);
      await tester.tap(link);
      await _settleChecks(tester);
      expect(find.byKey(const ValueKey('pre-run-indoor')), findsOneWidget);
      expect(find.byKey(const ValueKey('pre-run-searching')), findsNothing);

      final withPlace = _FakeProbe()..lastKnown = _position();
      await tester.pumpWidget(const SizedBox());
      final armed = await pumpArmable(tester, withPlace);
      expect(find.text(_l10n.runPreRunSearchingCanStart), findsOneWidget);
      armed.value = true;
      await _settleChecks(tester);
      expect(find.text(_l10n.runPreRunSearchingCanStart), findsNothing);
      expect(find.text(_l10n.runPreRunIndoorsChip), findsOneWidget);
    });

    testWidgets('a paired treadmill is named as the distance, and steps are '
        'not asked for', (tester) async {
      final probe = _FakeProbe()
        ..extras[PreRunExtra.activityRecognition] = ph.PermissionStatus.denied;
      await pumpArmable(tester, probe, belt: true);
      await tester.tap(link);
      await _settleChecks(tester);
      expect(find.text(_l10n.runPreRunIndoorsArmedBelt), findsOneWidget);
      expect(probe.calls, isEmpty);
    });

    testWidgets('arming asks for Physical activity when it is not granted',
        (tester) async {
      final probe = _FakeProbe()
        ..extras[PreRunExtra.activityRecognition] = ph.PermissionStatus.denied;
      final armed = await pumpArmable(tester, probe);
      expect(find.byKey(const ValueKey('pre-run-limits')), findsOneWidget,
          reason: 'the link never takes a warning\'s place');
      await tester.tap(link);
      await _settleChecks(tester);
      expect(probe.calls, ['request:activityRecognition']);
      expect(armed.value, isTrue);
      expect(find.text(_l10n.runPreRunIndoorsArmed), findsOneWidget);
      expect(find.byKey(const ValueKey('pre-run-limits')), findsNothing);
    });

    testWidgets('a refused Physical activity still arms, and says the run '
        'is time only with the way to allow it', (tester) async {
      final probe = _FakeProbe()
        ..extras[PreRunExtra.activityRecognition] = ph.PermissionStatus.denied
        ..extraAfterRequest = ph.PermissionStatus.permanentlyDenied;
      final armed = await pumpArmable(tester, probe);
      await tester.tap(link);
      await _settleChecks(tester);
      expect(armed.value, isTrue);
      expect(find.text(_l10n.runPreRunIndoorsArmedNoSteps), findsOneWidget);
      await tester.tap(find.descendant(
          of: armedLine, matching: find.text(_l10n.runOpenSettings)));
      await _settleChecks(tester);
      expect(probe.calls, contains('openAppSettings'));
    });

    testWidgets('an activity that counts no steps is promised time only, '
        'and Physical activity is not asked for', (tester) async {
      final probe = _FakeProbe()
        ..extras[PreRunExtra.activityRecognition] = ph.PermissionStatus.denied;
      await pumpArmable(tester, probe, steps: false);
      await tester.tap(link);
      await _settleChecks(tester);
      expect(find.text(_l10n.runPreRunIndoorsArmedTimeOnly), findsOneWidget);
      expect(find.text(_l10n.runPreRunIndoorsArmed), findsNothing);
      expect(probe.calls, isEmpty);
      expect(
          find.descendant(
              of: armedLine, matching: find.text(_l10n.runPreRunAllow)),
          findsNothing);
    });

    test('a request that throws is caught, and reads as unknown', () async {
      expect(await requestActivityForStepDistance(_ThrowingProbe()), isNull);
    });

    test('nothing is asked once Android will not prompt, or where the '
        'status is not read', () async {
      for (final status in [
        ph.PermissionStatus.granted,
        ph.PermissionStatus.permanentlyDenied,
        null,
      ]) {
        final probe = _FakeProbe()
          ..extras[PreRunExtra.activityRecognition] = status;
        expect(await requestActivityForStepDistance(probe), status);
        expect(probe.calls, isEmpty);
      }
    });
  });

  for (final state in ['link', 'armed', 'armed, no steps']) {
    worstCaseTestWidgets('The idle indoor line ($state)',
        (tester, locale) async {
      final probe = _FakeProbe()
        ..precise = false
        ..extras[PreRunExtra.notifications] =
            ph.PermissionStatus.permanentlyDenied;
      if (state == 'armed, no steps') {
        probe.extras[PreRunExtra.activityRecognition] =
            ph.PermissionStatus.denied;
      }
      await tester.pumpWidget(worstCaseApp(
        locale: locale,
        home: Scaffold(
            body: _host(probe,
                indoorArmed: state != 'link', onIndoorChanged: (_) {})),
      ));
      await _settleChecks(tester);
      expect(
          find.byKey(ValueKey(
              state == 'link' ? 'pre-run-indoors' : 'pre-run-indoors-armed')),
          findsOneWidget);
      await walkScrollable(tester, primaryScrollable(), 'idle indoor line');
    });
  }

  group('losses the run can start with', () {
    final approximate = find.byKey(const ValueKey('pre-run-approximate'));

    testWidgets('approximate location asks the system for precise first',
        (tester) async {
      final probe = _FakeProbe()..precise = false;
      await _pump(tester, probe);
      expect(find.text(_l10n.runPreciseLocationOff), findsOneWidget);
      await tester.tap(find.descendant(
          of: approximate, matching: find.text(_l10n.runPreRunAllow)));
      await _settleChecks(tester);
      expect(probe.calls, ['requestPreciseLocation']);
      expect(approximate, findsNothing);
    });

    testWidgets('a refused upgrade leaves Settings as the row\'s action',
        (tester) async {
      final probe = _FakeProbe()
        ..precise = false
        ..preciseAfterRequest = false;
      await _pump(tester, probe);
      await tester.tap(find.descendant(
          of: approximate, matching: find.text(_l10n.runPreRunAllow)));
      await _settleChecks(tester);
      expect(find.descendant(
              of: approximate, matching: find.text(_l10n.runPreRunAllow)),
          findsNothing);
      await tester.tap(find.descendant(
          of: approximate, matching: find.text(_l10n.runOpenSettings)));
      await _settleChecks(tester);
      expect(probe.calls, ['requestPreciseLocation', 'openAppSettings']);
    });

    testWidgets('where the system has no upgrade prompt the row opens Settings',
        (tester) async {
      final probe = _FakeProbe()
        ..precise = false
        ..promptsForPrecise = false;
      await _pump(tester, probe);
      await tester.tap(find.descendant(
          of: approximate, matching: find.text(_l10n.runOpenSettings)));
      await _settleChecks(tester);
      expect(probe.calls, ['openAppSettings']);
    });

    final line = find.byKey(const ValueKey('pre-run-limits'));

    Future<void> openSheet(WidgetTester tester) async {
      await tester.tap(line);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
    }

    Future<void> tapInRow(
        WidgetTester tester, PreRunExtra extra, String label) async {
      final button = find.descendant(
          of: find.byKey(ValueKey('pre-run-limit-${extra.name}')),
          matching: find.text(label));
      await tester.ensureVisible(button);
      await tester.tap(button);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await _settleChecks(tester);
    }

    testWidgets('approximate location stays its own line with no dismiss',
        (tester) async {
      final probe = _FakeProbe()..precise = false;
      await _pump(tester, probe);
      expect(line, findsNothing);
      expect(find.text(_l10n.runPreRunDontRemind), findsNothing);
    });

    testWidgets('one line counts what limits the run and is a 48 dp button',
        (tester) async {
      final handle = tester.ensureSemantics();
      final probe = _FakeProbe()
        ..extras[PreRunExtra.activityRecognition] = ph.PermissionStatus.denied
        ..extras[PreRunExtra.notifications] = ph.PermissionStatus.denied
        ..extras[PreRunExtra.batteryOptimisation] = ph.PermissionStatus.denied;
      await _pump(tester, probe);
      expect(line, findsOneWidget);
      expect(find.text(_l10n.runPreRunLimits(3)), findsOneWidget);
      expect(find.text(_l10n.runPreRunActivityOff), findsNothing,
          reason: 'the cards are gone: one line, then the sheet');
      expect(tester.getSize(line).height, greaterThanOrEqualTo(48));
      expect(
          tester.getSemantics(find.text(_l10n.runPreRunLimits(3))),
          matchesSemantics(
            label: '3 things limit this run',
            isButton: true,
            hasTapAction: true,
            hasFocusAction: true,
            hasEnabledState: true,
            isEnabled: true,
            isFocusable: true,
          ));
      handle.dispose();
    });

    testWidgets('one thing reads in the singular', (tester) async {
      final probe = _FakeProbe()
        ..extras[PreRunExtra.notifications] = ph.PermissionStatus.denied;
      await _pump(tester, probe);
      expect(find.text('1 thing limits this run'), findsOneWidget);
    });

    testWidgets('the sheet lists each limit with its fix', (tester) async {
      final probe = _FakeProbe()
        ..extras[PreRunExtra.activityRecognition] = ph.PermissionStatus.denied
        ..extras[PreRunExtra.batteryOptimisation] = ph.PermissionStatus.denied;
      await _pump(tester, probe);
      await openSheet(tester);
      expect(find.text(_l10n.runPreRunActivityOff), findsOneWidget);
      expect(find.text(_l10n.runBatteryOptHintBody), findsOneWidget);
      expect(find.text(_l10n.runPreRunDontRemind), findsNWidgets(2));
      await tapInRow(
          tester, PreRunExtra.activityRecognition, _l10n.runPreRunAllow);
      expect(probe.calls, ['request:activityRecognition']);
      expect(find.text(_l10n.runPreRunLimits(1)), findsOneWidget);

      await openSheet(tester);
      await tapInRow(
          tester, PreRunExtra.batteryOptimisation, _l10n.runOpenSettings);
      expect(probe.calls, ['request:activityRecognition', 'openBatterySettings']);
    });

    testWidgets('a final refusal turns Allow into Open settings',
        (tester) async {
      final probe = _FakeProbe()
        ..extras[PreRunExtra.notifications] = ph.PermissionStatus.denied
        ..extraAfterRequest = ph.PermissionStatus.permanentlyDenied;
      await _pump(tester, probe);
      await openSheet(tester);
      expect(find.text(_l10n.runNotificationsOffHint), findsOneWidget);
      await tapInRow(tester, PreRunExtra.notifications, _l10n.runPreRunAllow);
      await openSheet(tester);
      await tapInRow(tester, PreRunExtra.notifications, _l10n.runOpenSettings);
      expect(probe.calls, ['request:notifications', 'openAppSettings']);
    });

    testWidgets('"Allow all the time" is listed only once location is granted',
        (tester) async {
      final probe = _FakeProbe()
        ..permission = LocationPermission.denied
        ..extras[PreRunExtra.backgroundLocation] = ph.PermissionStatus.denied;
      await _pump(tester, probe);
      expect(line, findsNothing);
      probe.permission = LocationPermission.whileInUse;
      await tester.pump(kPreRunRecheckInterval);
      await _settleChecks(tester);
      expect(line, findsOneWidget);
      await openSheet(tester);
      expect(find.text(_l10n.runBackgroundLocationNudgeBody), findsOneWidget);
      await tapInRow(
          tester, PreRunExtra.backgroundLocation, _l10n.runOpenSettings);
      expect(probe.calls, ['openAppSettings']);
    });

    testWidgets(
        'the "Allow all the time" row, and no other, offers the location '
        'guide, and coming back finds the sheet still open', (tester) async {
      final probe = _FakeProbe()
        ..extras[PreRunExtra.backgroundLocation] = ph.PermissionStatus.denied
        ..extras[PreRunExtra.notifications] = ph.PermissionStatus.denied
        ..extras[PreRunExtra.batteryOptimisation] = ph.PermissionStatus.denied;
      await _pump(tester, probe);
      await openSheet(tester);
      expect(find.text(_l10n.infoTipReadGuide), findsOneWidget);
      await tapInRow(
          tester, PreRunExtra.backgroundLocation, _l10n.infoTipReadGuide);
      final guide = tester.widget<GuideScreen>(find.byType(GuideScreen));
      expect(guide.guideId, 'location-permission');
      expect(probe.calls, isEmpty);

      await tester.pageBack();
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 200));
      }
      expect(find.byType(GuideScreen), findsNothing);
      await tapInRow(
          tester, PreRunExtra.backgroundLocation, _l10n.runOpenSettings);
      expect(probe.calls, ['openAppSettings']);
    });

    testWidgets("Don't remind me stores the choice and drops the item",
        (tester) async {
      final probe = _FakeProbe()
        ..extras[PreRunExtra.notifications] = ph.PermissionStatus.denied
        ..extras[PreRunExtra.batteryOptimisation] = ph.PermissionStatus.denied;
      final stored = <(PreRunExtra, bool)>[];
      await _pump(tester, probe,
          onLimitDismissed: (extra, dismissed) async =>
              stored.add((extra, dismissed)));
      await openSheet(tester);
      await tapInRow(
          tester, PreRunExtra.notifications, _l10n.runPreRunDontRemind);
      expect(stored, [(PreRunExtra.notifications, true)]);
      expect(probe.calls, isEmpty);

      await _pump(tester, probe,
          dismissedLimits: const {PreRunExtra.notifications});
      expect(find.text(_l10n.runPreRunLimits(1)), findsOneWidget);
      await _pump(tester, probe, dismissedLimits: const {
        PreRunExtra.notifications,
        PreRunExtra.batteryOptimisation,
      });
      expect(line, findsNothing);
    });

    testWidgets('a preference that cannot be written leaves the page standing',
        (tester) async {
      final probe = _FakeProbe()
        ..extras[PreRunExtra.notifications] = ph.PermissionStatus.denied;
      await _pump(tester, probe,
          onLimitDismissed: (_, __) async => throw StateError('disk full'));
      await openSheet(tester);
      await tapInRow(
          tester, PreRunExtra.notifications, _l10n.runPreRunDontRemind);
      expect(tester.takeException(), isNull);
      expect(line, findsOneWidget);
    });

    testWidgets(
        'a dismissed "Allow all the time" is re-armed once it is seen granted',
        (tester) async {
      final probe = _FakeProbe()
        ..extras[PreRunExtra.backgroundLocation] = ph.PermissionStatus.granted;
      final stored = <(PreRunExtra, bool)>[];
      await _pump(tester, probe,
          dismissedLimits: const {PreRunExtra.backgroundLocation},
          onLimitDismissed: (extra, dismissed) async =>
              stored.add((extra, dismissed)));
      expect(stored, [(PreRunExtra.backgroundLocation, false)]);
    });

    testWidgets('an unread permission is not reported', (tester) async {
      final probe = _FakeProbe()
        ..extras[PreRunExtra.activityRecognition] = null
        ..extras[PreRunExtra.notifications] = null;
      await _pump(tester, probe);
      expect(find.byType(TextButton), findsNothing);
    });
  });

  testWidgets('listens only while the Run page shows', (tester) async {
    final probe = _FakeProbe();
    final shown = ValueNotifier<bool>(false);
    addTearDown(shown.dispose);
    await _pump(tester, probe, shown: shown);
    expect(probe.listens, 0);
    shown.value = true;
    await _settleChecks(tester);
    expect(probe.listening, isTrue);
    shown.value = false;
    await _settleChecks(tester);
    expect(probe.listening, isFalse);
  });

  testWidgets('lets go of its fixes the moment a recorder is built',
      (tester) async {
    final probe = _FakeProbe();
    final allowed = ValueNotifier<bool>(true);
    addTearDown(allowed.dispose);
    await _pump(tester, probe, fixesAllowed: allowed);
    expect(probe.listening, isTrue);
    allowed.value = false;
    expect(probe.listening, isFalse,
        reason: 'synchronously, before the recorder asks for its stream');
    allowed.value = true;
    await _settleChecks(tester);
    expect(probe.listening, isTrue);
  });

  group('a map that cannot load', () {
    final notice = find.byKey(const ValueKey('pre-run-map-failed'));
    late _BrokenTileProvider tiles;

    setUp(() {
      final previous = TileCache.debugTileProviderOverride;
      tiles = _BrokenTileProvider();
      TileCache.debugTileProviderOverride = tiles;
      addTearDown(() => TileCache.debugTileProviderOverride = previous);
    });

    testWidgets('says so in the map\'s place, with the GPS status and the '
        'course row still there', (tester) async {
      final probe = _FakeProbe();
      await _pump(tester, probe,
          nearbyCourses: (lat, lng) async => [_course('c1', 'Loop')],
          onRunCourse: (_) async {});
      probe.emit(_position());
      await _settleChecks(tester);
      final mapAt = tester.getRect(find.byType(LiveRunMap));
      await pumpUntil(tester, () => notice.evaluate().isNotEmpty,
          describe: 'the map-failed message');

      expect(find.text(_l10n.runPreRunMapFailedTitle), findsOneWidget);
      expect(find.text(_l10n.runPreRunMapFailedBody), findsOneWidget);
      expect(find.byType(LiveRunMap), findsNothing,
          reason: 'a message in the map\'s place, not a card over it');
      expect(find.byKey(const ValueKey('pre-run-look-around')), findsNothing);
      expect(tester.getCenter(notice).dx, moreOrLessEquals(mapAt.center.dx));
      expect(find.text(_l10n.runPreRunGpsReady('5 m')), findsOneWidget,
          reason: 'the GPS status does not depend on the map');
      expect(find.byKey(const ValueKey('pre-run-nearby-chip')), findsOneWidget);

      await tester.tap(find.text(_l10n.runPreRunMapRetry));
      await tester.pump();
      expect(notice, findsNothing, reason: 'Try again starts a fresh map');
      expect(find.byType(LiveRunMap), findsOneWidget);
    });

    testWidgets('comes back by itself once a tile loads', (tester) async {
      final probe = _FakeProbe();
      await _pump(tester, probe);
      probe.emit(_position());
      await pumpUntil(tester, () => notice.evaluate().isNotEmpty,
          describe: 'the map-failed message');
      // Decoded ahead, so what is left is the glide and the tiles' fade, both
      // on the test clock.
      await tester.runAsync(() => precacheImage(
          MemoryImage(TileProvider.transparentImage),
          tester.element(find.byType(Scaffold))));
      tiles.back = true;
      probe.emit(_position(lat: 37.47));
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(notice, findsNothing);
      expect(find.byType(LiveRunMap), findsOneWidget);
    });

    const route = [
      Waypoint(lat: 37.4202, lng: -122.08),
      Waypoint(lat: 37.4242, lng: -122.08),
    ];
    final gate =
        Gate(lat: 37.423, lng: -122.08, bearingDeg: 0, halfWidthM: 15);
    final boxes = (start: gate, finish: gate);
    final row = find.byKey(const ValueKey('pre-run-map-failed-row'));
    final glance = find.byType(LiveRunMap);
    final button = find.byKey(const ValueKey('pre-run-look-around'));

    testWidgets('keeps a chosen course on the blank map, says so in a row '
        'above it, and a tap still opens the full screen', (tester) async {
      final probe = _FakeProbe()..precise = false;
      await _pump(tester, probe, plannedRoute: route, courseBoxes: boxes);
      probe.emit(_position());
      await _settleChecks(tester);
      final state = tester.state(glance);
      final warningAt =
          tester.getRect(find.byKey(const ValueKey('pre-run-approximate')));
      final buttonAt = tester.getRect(button);
      await pumpUntil(tester, () => row.evaluate().isNotEmpty,
          describe: 'the map-failed row');

      expect(notice, findsNothing);
      expect(
          find.descendant(
              of: row, matching: find.text(_l10n.runPreRunMapFailedTitle)),
          findsOneWidget);
      expect(tester.state(glance), same(state));
      expect(tester.widget<LiveRunMap>(glance).plannedRoute, route);
      expect(find.byKey(const ValueKey('park-course-boxes')), findsOneWidget);
      expect(find.byKey(const ValueKey('keep-in-view-pointer')),
          findsOneWidget);
      expect(find.byKey(const ValueKey('pre-run-course-chip')),
          findsOneWidget);
      expect(tester.getRect(row).bottom,
          lessThanOrEqualTo(tester.getRect(glance).top),
          reason: 'nothing labelled over the map');
      expect(
          tester.getRect(find.byKey(const ValueKey('pre-run-approximate'))),
          warningAt);
      expect(tester.getRect(button), buttonAt);

      await tester.tapAt(tester.getCenter(glance));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.byType(RunGlanceMapScreen), findsOneWidget);
      await tester.pageBack();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      await tester.tap(find.descendant(
          of: row, matching: find.text(_l10n.runPreRunMapRetry)));
      await tester.pump();
      expect(row, findsNothing);
      expect(tester.state(glance), isNot(same(state)),
          reason: 'Try again starts a fresh map');
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 5));
    });

    testWidgets('a route chosen or cleared while failed swaps the message and '
        'the map', (tester) async {
      final probe = _FakeProbe();
      await _pump(tester, probe);
      probe.emit(_position());
      await pumpUntil(tester, () => notice.evaluate().isNotEmpty,
          describe: 'the map-failed message');
      expect(row, findsNothing);

      await _pump(tester, probe, plannedRoute: route);
      expect(notice, findsNothing);
      expect(row, findsOneWidget);
      expect(glance, findsOneWidget);
      expect(button, findsOneWidget);
      final state = tester.state(glance);

      await _pump(tester, probe);
      expect(notice, findsOneWidget);
      expect(row, findsNothing);
      expect(glance, findsNothing);
      expect(button, findsNothing);
      expect(tester.state(find.byType(LiveRunMap, skipOffstage: false)),
          same(state));
    });

    testWidgets('with a route the row goes once a tile loads', (tester) async {
      final probe = _FakeProbe();
      await _pump(tester, probe, plannedRoute: route);
      probe.emit(_position());
      await pumpUntil(tester, () => row.evaluate().isNotEmpty,
          describe: 'the map-failed row');
      final state = tester.state(glance);
      await tester.runAsync(() => precacheImage(
          MemoryImage(TileProvider.transparentImage),
          tester.element(find.byType(Scaffold))));
      tiles.back = true;
      probe.emit(_position(lat: 37.47));
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(row, findsNothing);
      expect(notice, findsNothing);
      expect(tester.state(glance), same(state));
    });

    worstCaseTestWidgets('The map-failed row over a chosen course',
        (tester, locale) async {
      final probe = _FakeProbe();
      await tester.pumpWidget(worstCaseApp(
        locale: locale,
        home: Scaffold(
            body: _host(probe, plannedRoute: route, courseBoxes: boxes)),
      ));
      await _settleChecks(tester);
      probe.emit(_position());
      await pumpUntil(tester, () => row.evaluate().isNotEmpty,
          describe: 'the map-failed row');
      await walkScrollable(tester, primaryScrollable(), 'map failed row');
    });

    worstCaseTestWidgets('The map-failed message', (tester, locale) async {
      final probe = _FakeProbe();
      await tester.pumpWidget(worstCaseApp(
        locale: locale,
        home: Scaffold(body: _host(probe)),
      ));
      await _settleChecks(tester);
      probe.emit(_position());
      await pumpUntil(tester, () => notice.evaluate().isNotEmpty,
          describe: 'the map-failed message');
      await walkScrollable(tester, primaryScrollable(), 'map failed');
    });
  });

  for (final state in ['services-off', 'permission-blocked', 'warnings']) {
    worstCaseTestWidgets('The idle GPS status ($state)', (tester, locale) async {
      final probe = _FakeProbe();
      switch (state) {
        case 'services-off':
          probe.servicesOn = false;
        case 'permission-blocked':
          probe.permission = LocationPermission.deniedForever;
        default:
          probe
            ..precise = false
            ..extras[PreRunExtra.activityRecognition] =
                ph.PermissionStatus.denied
            ..extras[PreRunExtra.notifications] =
                ph.PermissionStatus.permanentlyDenied;
      }
      await tester.pumpWidget(worstCaseApp(
        locale: locale,
        home: Scaffold(body: _host(probe)),
      ));
      await _settleChecks(tester);
      await walkScrollable(tester, primaryScrollable(), 'idle GPS status');
    });
  }

  test('the precise upgrade asks permission_handler for location, never '
      'geolocator, whose request adds background location', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    const channel = MethodChannel('flutter.baseflow.com/permissions/methods');
    final requested = <Object?>[];
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method != 'requestPermissions') return null;
      requested.add(call.arguments);
      return {for (final p in call.arguments as List) p: 1};
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final geolocator = _CountingGeolocator();
    final before = GeolocatorPlatform.instance;
    GeolocatorPlatform.instance = geolocator;
    addTearDown(() => GeolocatorPlatform.instance = before);

    await const PlatformPreRunProbe().requestPreciseLocation();

    expect(requested, [
      [ph.Permission.location.value]
    ]);
    expect(geolocator.requests, 0);
  });

  test('every fix the page reads goes through LocationManager', () {
    final src = File('lib/pre_run_status.dart').readAsStringSync();
    expect(
        RegExp(r'getPositionStream\(').allMatches(src).length, 1);
    expect(src, contains('forceLocationManager: true'));
    expect(src, contains('getLastKnownPosition(forceAndroidLocationManager: true)'));
  });
}
