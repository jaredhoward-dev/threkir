import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ui_kit/ui_kit.dart';

Future<void> _pump(WidgetTester tester, Widget icon, {double scale = 1}) =>
    tester.pumpWidget(MaterialApp(
      theme: AppTheme.light,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(scale)),
        child: child!,
      ),
      home: Scaffold(
        body: Center(child: IconButton(onPressed: () {}, icon: icon)),
      ),
    ));

/// The count's own pill: `Badge` with a child is as big as the icon.
Rect _pill(WidgetTester tester, String text) => tester.getRect(find
    .ancestor(of: find.text(text), matching: find.byType(Container))
    .first);

void main() {
  const glyph = Icons.chat_bubble_outline;

  testWidgets('at ordinary text the count stands where Material puts it',
      (tester) async {
    for (final count in [4, 37, 250]) {
      final text = count > 99 ? '99+' : '$count';
      await _pump(tester,
          Badge.count(count: count, maxCount: 99, child: const Icon(glyph)));
      final material = _pill(tester, text);
      final icon = tester.getRect(find.byIcon(glyph));
      await _pump(tester, CountedIcon(icon: glyph, count: count));
      expect(tester.getRect(find.byIcon(glyph)), icon);
      final ours = _pill(tester, text);
      expect((ours.topLeft - material.topLeft).distance, lessThan(0.5));
      expect((ours.bottomRight - material.bottomRight).distance, lessThan(0.5));
    }
  });

  for (final pinned in [false, true]) {
    testWidgets(
        '${pinned ? 'pinned, ' : ''}it covers no more of the icon at large '
        'text and stays in its seat', (tester) async {
      Future<double> covered(double scale) async {
        await _pump(
            tester, CountedIcon(icon: glyph, count: 250, pinned: pinned),
            scale: scale);
        final icon = tester.getRect(find.byIcon(glyph));
        final pill = _pill(tester, '99+');
        expect(pill.top, greaterThanOrEqualTo(icon.center.dy - 24 - 5),
            reason: '${scale}x');
        if (!pinned) expect(pill.left, closeTo(icon.left + 12, 0.5));
        return pill.bottom - icon.top;
      }

      final ordinary = await covered(1);
      for (final scale in [1.15, 1.3, 2.0, 3.0]) {
        expect(await covered(scale), lessThanOrEqualTo(ordinary + 1),
            reason: '${scale}x');
      }
    });
  }

  testWidgets('nothing to count draws the icon alone', (tester) async {
    await _pump(tester, const CountedIcon(icon: glyph, count: 0));
    expect(find.byIcon(glyph), findsOneWidget);
    expect(find.byType(Text), findsNothing);
  });
}
