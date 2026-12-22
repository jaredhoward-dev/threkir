import 'dart:io';

import 'package:core_models/core_models.dart';
import 'package:flutter/material.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ui_kit/ui_kit.dart';

import '../lib/detail_map_height.dart';
import '../lib/l10n/gen/app_localizations.dart';
import '../lib/local_route_store.dart';
import '../lib/local_run_store.dart';
import '../lib/preferences.dart';
import '../lib/screens/run_detail_screen.dart';
import '../lib/widgets/live_run_map.dart';
import '../lib/widgets/map_attribution.dart';
import '../lib/widgets/section_scroll_view.dart';

late Directory _runsDir;

Run _timedRun() {
  final start = DateTime.utc(2026, 4, 15, 7, 30);
  return Run(
    id: 'run-1',
    startedAt: start,
    duration: const Duration(minutes: 5),
    distanceMetres: 1000,
    source: RunSource.app,
    track: [
      for (var i = 0; i <= 10; i++)
        Waypoint(
          lat: -37.8136 + i * 0.0009,
          lng: 144.9631,
          timestamp: start.add(Duration(seconds: i * 30)),
        ),
    ],
  );
}

Future<void> _pump(
  WidgetTester tester, {
  required double screenHeight,
  double textScale = 1,
  FakeViewPadding? inset,
}) async {
  tester.view.physicalSize = Size(640, screenHeight);
  tester.view.devicePixelRatio = 1;
  if (inset != null) {
    tester.view.padding = inset;
    tester.view.viewPadding = inset;
  }
  addTearDown(tester.view.reset);
  SharedPreferences.setMockInitialValues({});
  final prefs = Preferences();
  await prefs.init();
  _runsDir = Directory.systemTemp.createTempSync('run_detail_map_controls_');
  final runStore = LocalRunStore();
  await runStore.init(overrideDirectory: _runsDir);
  await tester.pumpWidget(
    MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(textScale)),
        child: child!,
      ),
      home: RunDetailScreen(
        apiClient: null,
        run: _timedRun(),
        runStore: runStore,
        routeStore: LocalRouteStore(),
        preferences: prefs,
      ),
    ),
  );
  await tester.pump();
  await tester.pump(Duration.zero);
}

final _map = find.byType(LiveRunMap);
final _chip = find.byType(FilterChip);
final _replay = find.byKey(const ValueKey('live-run-map-replay'));
final _zoomIn = find.byKey(const ValueKey('live-run-map-zoom-in'));
final _zoomOut = find.byKey(const ValueKey('live-run-map-zoom-out'));

void _expectApart(WidgetTester tester, {required bool legend}) {
  final map = tester.getRect(_map);
  final top = [
    tester.getRect(_chip),
    if (legend) tester.getRect(find.text('Faster')),
  ];
  final controls = [
    tester.getRect(_zoomIn),
    tester.getRect(_zoomOut),
    tester.getRect(_replay),
  ];
  for (final control in controls) {
    // A hair under at 2x, where the foot of the map is scaled to fit.
    expect(control.width, closeTo(48, 0.05));
    expect(control.height, closeTo(48, 0.05));
    expect(map.contains(control.topLeft), isTrue, reason: '$control in $map');
    expect(map.contains(control.bottomRight - const Offset(1, 1)), isTrue,
        reason: '$control in $map');
  }
  expect(controls[0].overlaps(controls[1]), isFalse);
  expect(controls[0].overlaps(controls[2]), isFalse);
  expect(controls[1].overlaps(controls[2]), isFalse);
  for (final other in top) {
    expect(other.top, greaterThanOrEqualTo(map.bottom),
        reason: '$other floats over the map $map');
  }
  expect(
      find.descendant(of: _map, matching: find.byType(FilterChip)), findsNothing);
}

void main() {
  setUpAll(() => dotenv.loadFromString(isOptional: true));

  tearDown(() {
    if (_runsDir.existsSync()) _runsDir.deleteSync(recursive: true);
  });

  testWidgets('with room, Replay is the top round button of the one stack, '
      'over the zoom pair, and the Pace colours chip is under the map', (tester) async {
    await _pump(tester, screenHeight: 800);
    final map = tester.getRect(_map);
    final zoomIn = tester.getRect(_zoomIn);
    final zoomOut = tester.getRect(_zoomOut);
    final replay = tester.getRect(_replay);
    // Above the credit, as on every other map.
    expect(zoomOut.bottomRight, map.bottomRight - const Offset(MapControlSeat.end, 36));
    expect(zoomIn.bottomRight, zoomOut.topRight - const Offset(0, 8));
    expect(replay.bottomRight, zoomIn.topRight - const Offset(0, 8));
    expect(
        find.descendant(
            of: find.byKey(const ValueKey('live-run-map-control-stack')),
            matching: _replay),
        findsOneWidget);
    expect(find.byType(FloatingActionButton), findsNothing);
    expect(tester.widget<MapRoundButton>(_replay).label, 'Replay this run');

    await tester.tap(_replay);
    await tester.pump();
    expect(tester.widget<MapRoundButton>(_replay).label, 'Pause replay');
    expect(tester.widget<MapRoundButton>(_replay).icon, Icons.pause);
    await tester.tap(_replay);
    await tester.pump();
    expect(tester.widget<MapRoundButton>(_replay).label, 'Replay this run');
    expect(tester.getRect(_chip).top, greaterThanOrEqualTo(map.bottom));
    expect(tester.getSize(_chip).height, greaterThanOrEqualTo(48));
    _expectApart(tester, legend: false);
  });

  testWidgets('over a 3-button bar the stack keeps its seat and the page '
      'ends above the bar', (tester) async {
    await _pump(tester,
        screenHeight: 800,
        inset: const FakeViewPadding(top: 24, bottom: 48));
    final map = tester.getRect(_map);
    final replay = tester.getRect(_replay);
    final zoomOut = tester.getRect(_zoomOut);
    expect(map.right - replay.right, closeTo(MapControlSeat.end, 0.5));
    expect(map.right - zoomOut.right, closeTo(MapControlSeat.end, 0.5));
    expect(
        map.bottom - zoomOut.bottom,
        closeTo(
            LiveRunMap.controlStackBase(tester.element(_map), map.width),
            0.5));

    // Scrolled directly: a drag over the map would pan the map instead.
    final position = tester
        .state<ScrollableState>(find
            .descendant(
                of: find.byType(SectionScrollView),
                matching: find.byType(Scrollable))
            .first)
        .position;
    position.jumpTo(position.maxScrollExtent);
    await tester.pump();
    final last = tester.getRect(find
        .descendant(
            of: find.byType(SectionScrollView), matching: find.byType(Text))
        .last);
    expect(last.bottom, lessThanOrEqualTo(800 - 48));
  });

  for (final textScale in [1.0, 2.0]) {
    // A 56 dp app bar over each: the first leaves the map its 160 dp floor,
    // the second a viewport the peek rule cuts the map below that on.
    for (final screenHeight in [336.0, 300.0]) {
      testWidgets('a ${screenHeight.round()} dp screen at ${textScale}x text '
          'keeps the stack in one row with Replay, and nothing else on the map',
          (tester) async {
        await _pump(tester, screenHeight: screenHeight, textScale: textScale);
        expect(
          tester.getSize(_map).height,
          detailMapHeight(screenHeight - kToolbarHeight),
        );
        expect(tester.getSize(_map).height, lessThanOrEqualTo(160));
        _expectApart(tester, legend: false);
        final replay = tester.getRect(_replay);
        final zoomIn = tester.getRect(_zoomIn);
        final zoomOut = tester.getRect(_zoomOut);
        expect(zoomOut.right, tester.getRect(_map).right - MapControlSeat.end);
        expect(
            zoomOut.bottom,
            lessThanOrEqualTo(tester
                .getRect(find.descendant(
                    of: find.byType(MapAttribution),
                    matching: find.byType(GestureDetector)).first)
                .top),
            reason: 'the stack stands above the credit');
        expect(zoomIn.centerRight, zoomOut.centerLeft - const Offset(8, 0));
        expect(replay.centerRight, zoomIn.centerLeft - const Offset(8, 0));

        await tester.tap(_chip);
        await tester.pump();
        expect(tester.widget<FilterChip>(_chip).selected, isTrue);
        _expectApart(tester, legend: true);

        await tester.tap(_zoomIn);
        await tester.pump();
        expect(find.byKey(const ValueKey('live-run-map-whole-route')),
            findsOneWidget);
        _expectApart(tester, legend: true);
        expect(find.byType(MapRoundButton), findsNWidgets(4));
      });
    }
  }
}
