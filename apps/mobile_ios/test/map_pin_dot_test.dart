// `MapPinDot` is the one pin Explore and the Look around map draw: a dot of
// the given size in its layer's colour, ringed in the theme's surface colour
// so it stands off the basemap, holding its child (a glyph, tick or count).
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../lib/widgets/map_pin_dot.dart';

Future<void> _pump(WidgetTester tester, ThemeData theme, Widget pin) =>
    tester.pumpWidget(MaterialApp(
      theme: theme,
      home: Scaffold(body: SizedBox(width: 80, height: 80, child: pin)),
    ));

BoxDecoration _decoration(WidgetTester tester) => tester
    .widget<Container>(find.descendant(
        of: find.byType(MapPinDot), matching: find.byType(Container)))
    .decoration! as BoxDecoration;

void main() {
  for (final (name, theme) in [
    ('light', ThemeData.light()),
    ('dark', ThemeData.dark()),
  ]) {
    testWidgets('a $name pin is a dot of its size and colour, ringed in the '
        'surface colour', (tester) async {
      await _pump(tester, theme,
          const MapPinDot(size: 24, color: Colors.orange));
      expect(tester.getSize(find.byType(Container)), const Size(24, 24));
      final d = _decoration(tester);
      expect(d.shape, BoxShape.circle);
      expect(d.color, Colors.orange);
      final ring = (d.border! as Border).top;
      expect(ring.color, theme.colorScheme.surface);
      expect(ring.width, 2);
    });
  }

  testWidgets('it holds its child, centred in the dot', (tester) async {
    await _pump(
      tester,
      ThemeData.light(),
      const MapPinDot(
        size: 28,
        color: Colors.teal,
        child: Icon(Icons.check, key: ValueKey('tick'), size: 18),
      ),
    );
    final tick = find.byKey(const ValueKey('tick'));
    expect(find.descendant(of: find.byType(MapPinDot), matching: tick),
        findsOneWidget);
    expect(tester.getCenter(tick), tester.getCenter(find.byType(Container)));
  });
}
