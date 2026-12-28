import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

/// Puts keyboard focus on the button whose label or icon [inside] finds.
Future<void> focusButton(WidgetTester tester, Finder inside) async {
  Focus.of(tester.element(inside)).requestFocus();
  await tester.pump();
}

/// Holds [key] down as a hardware keyboard does: one press, [repeats] repeats,
/// then the release. [between] runs before each repeat, to let time pass.
Future<void> holdKey(
  WidgetTester tester,
  LogicalKeyboardKey key, {
  required Future<void> Function() between,
  int repeats = 4,
}) async {
  await tester.sendKeyDownEvent(key);
  await tester.pump();
  for (var i = 0; i < repeats; i++) {
    await between();
    await tester.sendKeyRepeatEvent(key);
    await tester.pump();
  }
  await tester.sendKeyUpEvent(key);
  await tester.pump();
}
