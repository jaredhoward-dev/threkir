import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ui_kit/ui_kit.dart';

/// An overflow menu opens below the button that opened it. Flutter's default
/// drew it over the button, so the three dots a reader just tapped vanished
/// under the menu they opened (owner report, 2026-12-05).
void main() {
  for (final entry in {
    'light': AppTheme.light,
    'dark': AppTheme.dark,
  }.entries) {
    test('the ${entry.key} theme opens menus under their button', () {
      expect(entry.value.popupMenuTheme.position, PopupMenuPosition.under);
    });

    testWidgets('a menu opened from a top-bar button leaves the button in '
        'view (${entry.key})', (tester) async {
      await tester.pumpWidget(MaterialApp(
        theme: entry.value,
        home: Scaffold(
          appBar: AppBar(
            actions: [
              PopupMenuButton<int>(
                key: const Key('menu'),
                itemBuilder: (_) => const [
                  PopupMenuItem(value: 1, child: Text('First')),
                  PopupMenuItem(value: 2, child: Text('Second')),
                ],
              ),
            ],
          ),
        ),
      ));
      final button = tester.getRect(find.byKey(const Key('menu')));
      await tester.tap(find.byKey(const Key('menu')));
      await tester.pumpAndSettle();
      final first = tester.getRect(find.text('First'));
      expect(first.top, greaterThanOrEqualTo(button.bottom));
    });
  }
}
