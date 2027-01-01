import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ui_kit/ui_kit.dart';

Future<void> _pump(WidgetTester tester, double scale) async {
  tester.view.physicalSize = const Size(320, 640);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
    theme: AppTheme.light,
    home: MediaQuery(
      data: MediaQueryData(textScaler: TextScaler.linear(scale)),
      child: Scaffold(
        body: ActionListTile(
          title: const Text('Sam'),
          subtitle: const Text('Pending'),
          action: TextButton(onPressed: () {}, child: const Text('Remove')),
        ),
      ),
    ),
  ));
}

void main() {
  testWidgets('the button stands beside the text at 1x', (tester) async {
    await _pump(tester, 1);
    expect(tester.getTopLeft(find.byType(TextButton)).dx,
        greaterThan(tester.getTopRight(find.text('Pending')).dx));
  });

  for (final scale in [1.5, 2.0]) {
    testWidgets('at ${scale}x the button has its own line and its whole height',
        (tester) async {
      await _pump(tester, scale);
      expect(tester.takeException(), isNull);
      final button = tester.getRect(find.byType(TextButton));
      final label = tester.getRect(find.text('Remove'));
      expect(button.top,
          greaterThanOrEqualTo(tester.getRect(find.text('Pending')).bottom));
      expect(button.expandToInclude(label), button);
      expect(button.right, greaterThan(280));
    });
  }
}
