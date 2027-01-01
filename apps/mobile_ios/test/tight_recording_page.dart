import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../lib/widgets/collapsible_panel.dart';
import '../lib/screens/run_screen.dart';
import '../lib/widgets/map_attribution.dart';

/// What is wrong with the recording page on a small screen, and nothing when
/// the clock, the distance and the panel's controls are seen whole and the
/// map's controls stand clear of [cards] and the credit, or are not drawn.
List<String> tightPageFaults(WidgetTester tester, Rect cards) {
  final faults = <String>[];
  final panel = tester.getRect(find.byType(CollapsiblePanel));
  final pause = find.descendant(
      of: find.byType(LiveStatsOverlay),
      matching: find.byWidgetPredicate((w) =>
          w is Icon && (w.icon == Icons.pause || w.icon == Icons.play_arrow)));
  if (!tester.any(pause.hitTestable())) {
    return ['the pause control takes no tap'];
  }
  final controls = tester.getRect(pause).top - 16;
  final line = find.byKey(const Key('liveStatsDistanceLine'));
  final scroll = find.byKey(const Key('liveStatsScroll'));
  for (final (name, stat) in [
    ('clock', find.byKey(const Key('liveStatsClock'))),
    (
      'distance',
      tester.any(line) ? line : find.byKey(const Key('liveStatsPager'))
    ),
  ]) {
    final rect = tester.getRect(stat);
    if (rect.height < 24) faults.add('the $name $rect is too small to read');
    if (rect.top < panel.top || rect.bottom > controls) {
      faults.add('the $name $rect is not between the top of the panel '
          '${panel.top} and its controls $controls');
    }
    if (tester.any(scroll) &&
        rect.bottom > tester.getRect(scroll).bottom + 0.5) {
      faults.add('the $name $rect is cut by the panel '
          '${tester.getRect(scroll)}');
    }
  }
  final stack = find.byKey(const ValueKey('live-run-map-control-stack'));
  if (!tester.any(stack)) return faults;
  final rect = tester.getRect(stack);
  final credit = tester.getRect(find
      .descendant(
          of: find.byType(MapAttribution), matching: find.byType(DecoratedBox))
      .first);
  for (final (name, other) in [('cards', cards), ('credit', credit)]) {
    if (rect.overlaps(other)) {
      faults.add('the map controls $rect lie on the $name $other');
    }
  }
  return faults;
}
