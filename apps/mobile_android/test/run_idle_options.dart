import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Opens the idle Run page's Options sheet (issue #1662). Fixed pumps, not
/// `pumpAndSettle`: several run-screen harnesses keep an animation running.
Future<void> openRunOptions(WidgetTester tester) async {
  await tester.tap(find.byTooltip('Options'));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
}

/// What the Options icon announces as set, or null while nothing is.
String? runOptionsSet(WidgetTester tester) {
  final f = find.byWidgetPredicate((w) =>
      w is Semantics &&
      (w.properties.label?.startsWith('Options. Set: ') ?? false));
  return f.evaluate().isEmpty
      ? null
      : tester.widget<Semantics>(f).properties.label;
}
