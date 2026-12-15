// The idle Run page's Look around map runs edge to edge under the system
// bars, with nothing of the page between its foot and the 3-button bar, so
// its own control stack and its credit have to stand clear of the bar
// themselves (issue #1594). They used to sit at the map's foot, under it.
import 'dart:math' as math;

import 'package:core_models/core_models.dart' show Waypoint;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ui_kit/ui_kit.dart' show MapControlSeat;

import '../lib/l10n/gen/app_localizations.dart';
import '../lib/screens/run_glance_map_screen.dart';
import '../lib/widgets/map_attribution.dart';
import 'three_button_nav_bar.dart' show kThreeButtonNavBar;

const _statusBar = 24.0;

const _controls = [
  'live-run-map-recentre',
  'live-run-map-zoom-in',
  'live-run-map-zoom-out',
];

void main() {
  setUpAll(() => dotenv.loadFromString(
        envString:
            'TILE_URL_TEMPLATE=offline-no-network://tiles/{z}/{x}/{y}.png',
        isOptional: true,
      ));

  Future<EdgeInsets> pumpGlance(
      WidgetTester tester, Size size, FakeViewPadding bars) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    tester.view.viewPadding = bars;
    tester.view.padding = bars;
    tester.view.systemGestureInsets = bars;
    addTearDown(tester.view.reset);
    final view = ValueNotifier<RunGlanceView?>((
      lat: 37.42,
      lng: -122.08,
      current: true,
      weak: false,
      keepInView: null,
    ));
    addTearDown(view.dispose);
    await tester.pumpWidget(MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: RunGlanceMapScreen(
        view: view,
        plannedRoute: const [
          Waypoint(lat: 37.42, lng: -122.08),
          Waypoint(lat: 37.43, lng: -122.07),
        ],
      ),
    ));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    tester.takeException();
    return EdgeInsets.fromLTRB(bars.left, bars.top, bars.right, bars.bottom);
  }

  void expectClear(WidgetTester tester, Finder target, String name,
      Size screen, EdgeInsets inset, {bool tapTarget = true}) {
    expect(target, findsOneWidget, reason: '$name is shown');
    final rect = tester.getRect(target);
    expect(rect.left, greaterThanOrEqualTo(inset.left),
        reason: '$name (${rect.left}..${rect.right}) is under the left bar');
    expect(rect.right, lessThanOrEqualTo(screen.width - inset.right),
        reason: '$name (${rect.left}..${rect.right}) is under the right bar');
    expect(rect.bottom, lessThanOrEqualTo(screen.height - inset.bottom),
        reason: '$name (${rect.top}..${rect.bottom}) is under the bottom bar '
            'from ${screen.height - inset.bottom}');
    if (tapTarget) {
      expect(rect.width, greaterThanOrEqualTo(48), reason: name);
      expect(rect.height, greaterThanOrEqualTo(48), reason: name);
    }
    expect(target.hitTestable(), findsOneWidget,
        reason: 'a tap on $name lands on something else');
  }

  Finder credits() => find.descendant(
      of: find.byType(MapAttribution),
      matching: find.byType(GestureDetector));

  Future<void> expectChromeClear(
      WidgetTester tester, Size screen, EdgeInsets inset) async {
    final stack =
        tester.getRect(find.byKey(const ValueKey('live-run-map-control-stack')));
    final credit = [
      for (var i = 0; i < credits().evaluate().length; i++)
        tester.getRect(credits().at(i)).top,
    ].reduce(math.min);
    expect(stack.bottom, lessThanOrEqualTo(credit),
        reason: 'the stack stands above the credit, as on every map page');
    expect(stack.bottom, greaterThan(credit - 16),
        reason: 'and right above it');
    expect(stack.right, screen.width - inset.right - MapControlSeat.end,
        reason: 'the stack takes the map page\'s one end inset');
    for (final key in _controls) {
      expectClear(tester, find.byKey(ValueKey(key)), key, screen, inset);
    }
    expect(credits(), findsWidgets, reason: 'the map credits its sources');
    for (var i = 0; i < credits().evaluate().length; i++) {
      expectClear(tester, credits().at(i), 'credit ${i + 1}', screen, inset,
          tapTarget: false);
    }
    await tester.tap(find.byKey(const ValueKey('live-run-map-zoom-out')));
    await tester.pump(const Duration(milliseconds: 500));
    tester.takeException();
  }

  testWidgets(
      'portrait 360 x 800 with the 3-button bar: the stack and the credit '
      'stand above the bar and take a tap', (tester) async {
    const screen = Size(360, 800);
    final inset = await pumpGlance(tester, screen,
        const FakeViewPadding(top: _statusBar, bottom: kThreeButtonNavBar));
    await expectChromeClear(tester, screen, inset);
  });

  for (final side in const ['left', 'right']) {
    testWidgets(
        'landscape 800 x 360 with the 3-button bar on the $side: the stack '
        'and the credit stay clear of it and take a tap', (tester) async {
      const screen = Size(800, 360);
      final inset = await pumpGlance(
          tester,
          screen,
          FakeViewPadding(
            top: _statusBar,
            left: side == 'left' ? kThreeButtonNavBar : 0,
            right: side == 'right' ? kThreeButtonNavBar : 0,
          ));
      await expectChromeClear(tester, screen, inset);
    });
  }
}
