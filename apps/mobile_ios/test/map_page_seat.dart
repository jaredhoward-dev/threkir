// The one measurement every template map page takes (issue #1631 rules 1 and
// 7, decisions § 3253): its control stack sits MapControlSeat.end in from the
// end edge and MapControlSeat.gap above whatever follows it at the map's foot,
// the floating column stands on the sheet, the panel or the system bar, and
// nothing of the page's is drawn under a 3-button navigation bar.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ui_kit/ui_kit.dart' show MapControlSeat, MapRoundButton;

import '../lib/widgets/live_run_map.dart';
import '../lib/widgets/map_attribution.dart';

const Size kSeatScreen = Size(360, 780);
const FakeViewPadding kThreeButtonBar = FakeViewPadding(top: 24, bottom: 48);

/// Call before the page is pumped.
void simulateThreeButtonBar(WidgetTester tester) {
  tester.view.physicalSize = kSeatScreen;
  tester.view.devicePixelRatio = 1;
  tester.view.padding = kThreeButtonBar;
  tester.view.viewPadding = kThreeButtonBar;
  addTearDown(tester.view.reset);
}

/// Reads the screen and its navigation bar from the test view, so it measures
/// under [simulateThreeButtonBar] and under the worst-case phone alike. A page
/// in the shell ends on the shell's own bar instead, whose top is [shellBar].
void expectMapPageSeat(WidgetTester tester, {double? shellBar}) {
  final screen = tester.view.physicalSize / tester.view.devicePixelRatio;
  final navBar = tester.view.viewPadding.bottom / tester.view.devicePixelRatio;
  expect(shellBar ?? navBar, greaterThan(0),
      reason: 'measured over a navigation bar');
  final column = find.byKey(const ValueKey('map-first-controls'));
  expect(column, findsOneWidget);
  final columnRect = tester.getRect(column);
  final buttons = find.descendant(
      of: column, matching: find.byType(MapRoundButton));
  expect(buttons, findsWidgets, reason: 'the page has a control stack');
  final lowest = [
    for (final e in buttons.evaluate()) tester.getRect(find.byWidget(e.widget)),
  ].reduce((a, b) =>
      (a.bottom - b.bottom).abs() < 0.5
          ? (a.right >= b.right ? a : b)
          : (a.bottom > b.bottom ? a : b));

  final barTop = shellBar ?? screen.height - navBar;
  final pageFoot = shellBar ?? screen.height;
  final sideBar = tester.view.viewPadding.right / tester.view.devicePixelRatio;
  expect(screen.width - sideBar - lowest.right, closeTo(MapControlSeat.end, 0.5),
      reason: 'the end inset every map page gives its stack');

  final rows = <Rect>[];
  tester.element(column).visitChildren((child) {
    final box = child.renderObject;
    if (box is RenderBox && box.hasSize) {
      rows.add(box.localToGlobal(Offset.zero) & box.size);
    }
  });
  final row = rows.singleWhere(
      (r) =>
          r.top <= lowest.top &&
          r.bottom >= lowest.bottom &&
          r.left <= lowest.left &&
          r.right >= lowest.right,
      orElse: () => fail('the lowest control is in no row of the column'));
  expect(row.bottom - lowest.bottom, closeTo(MapControlSeat.gap, 0.5),
      reason: 'the gap under the stack, above what follows it');
  final below = rows.where((r) => r.top >= row.bottom - 0.5).toList()
    ..sort((a, b) => a.top.compareTo(b.top));
  var edge = row.bottom;
  for (final r in below) {
    expect(r.top, closeTo(edge, 0.5),
        reason: 'nothing but the footer and the credit under the stack');
    edge = r.bottom;
  }
  expect(columnRect.bottom, closeTo(edge, 0.5));

  final sheet = find.byKey(const ValueKey('map-first-sheet'));
  final panel = find.byKey(const ValueKey('map-first-panel'));
  final double foot;
  if (sheet.evaluate().isNotEmpty) {
    final surface = tester.getRect(
        find.descendant(of: sheet, matching: find.byType(Material)).first);
    // On a phone on its side the sheet may stand beside the map, and the
    // stack then on the bar.
    foot = surface.width < screen.width ? barTop : surface.top;
    final list = tester.getRect(find
        .descendant(of: sheet, matching: find.byType(CustomScrollView))
        .first);
    expect(list.bottom, lessThanOrEqualTo(barTop + 0.5),
        reason: "the sheet's list ends above the navigation bar");
    expect(surface.bottom, closeTo(pageFoot, 0.5),
        reason: "the sheet's surface runs on under the bar");
  } else if (panel.evaluate().isNotEmpty) {
    foot = tester.getRect(panel).top;
    final list = tester.getRect(find
        .descendant(of: panel, matching: find.byType(SingleChildScrollView))
        .first);
    expect(list.bottom, lessThanOrEqualTo(barTop + 0.5),
        reason: "the panel's content ends above the navigation bar");
    expect(tester.getRect(panel).bottom, closeTo(pageFoot, 0.5),
        reason: "the panel's surface runs on under the bar");
  } else {
    foot = barTop;
  }
  expect(columnRect.bottom, closeTo(foot, 0.5),
      reason: 'the stack stands on the resting sheet, the panel or the bar');

  final credits = find.descendant(
      of: find.byType(MapAttribution), matching: find.byType(Text));
  expect(credits, findsWidgets);
  for (final e in credits.evaluate()) {
    expect(tester.getRect(find.byWidget(e.widget)).bottom,
        lessThanOrEqualTo(foot + 0.5),
        reason: 'the map credit is above the foot of the map');
  }
}

/// The same seat on a map framed in its page (route detail, run detail, their
/// public pages, the finished run): the stack is `LiveRunMap`'s own, so it is
/// measured against the map's frame and the credit drawn in it, never against
/// the map's own answer for where it should stand.
void expectFramedMapSeat(WidgetTester tester) {
  final screen = tester.view.physicalSize / tester.view.devicePixelRatio;
  final navBar = tester.view.viewPadding.bottom / tester.view.devicePixelRatio;
  expect(navBar, greaterThan(0), reason: 'measured over a navigation bar');
  final mapFinder = find.byType(LiveRunMap);
  expect(mapFinder, findsOneWidget);
  final map = tester.getRect(mapFinder);
  expect(map.bottom, lessThanOrEqualTo(screen.height - navBar),
      reason: 'the framed map ends above the navigation bar');

  final credit = tester.getRect(find
      .descendant(
          of: find.byType(MapAttribution), matching: find.byType(DecoratedBox))
      .first);
  expect(credit.top, greaterThanOrEqualTo(map.top));
  expect(credit.bottom, lessThanOrEqualTo(map.bottom),
      reason: 'the map credit is inside the frame');

  final buttons =
      find.descendant(of: mapFinder, matching: find.byType(MapRoundButton));
  expect(buttons, findsWidgets, reason: 'the map has a control stack');
  final rects = <Rect>[];
  for (final e in buttons.evaluate()) {
    final button = find.byWidget(e.widget);
    final rect = tester.getRect(button);
    rects.add(rect);
    final name = (e.widget as MapRoundButton).label;
    expect(rect.width, greaterThanOrEqualTo(48 - 0.05), reason: name);
    expect(rect.height, greaterThanOrEqualTo(48 - 0.05), reason: name);
    expect(rect.top, greaterThanOrEqualTo(map.top), reason: name);
    expect(button.hitTestable(), findsOneWidget,
        reason: 'a tap on $name lands on something else');
  }
  final right = rects.map((r) => r.right).reduce((a, b) => a > b ? a : b);
  final bottom = rects.map((r) => r.bottom).reduce((a, b) => a > b ? a : b);
  expect(map.right - right, closeTo(MapControlSeat.end, 0.5),
      reason: 'the end inset every map page gives its stack');
  expect(credit.top - bottom, closeTo(MapControlSeat.gap, 0.5),
      reason: 'the gap under the stack, above the credit');
}
