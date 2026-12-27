import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ui_kit/ui_kit.dart';

/// A tonal button must not draw the primary fill (issue #1631 rule 6: one
/// filled primary per screen). `FilledButton.tonal` reads `filledButtonTheme`
/// too, so a colour set there paints both variants alike; these read the
/// `Material` each button draws under the shipped themes.

double _luminance(Color c) {
  double channel(double v) =>
      v <= 0.03928 ? v / 12.92 : math.pow((v + 0.055) / 1.055, 2.4).toDouble();
  return 0.2126 * channel(c.r) + 0.7152 * channel(c.g) + 0.0722 * channel(c.b);
}

double _contrast(Color a, Color b) {
  final la = _luminance(a), lb = _luminance(b);
  return (math.max(la, lb) + 0.05) / (math.min(la, lb) + 0.05);
}

Material _surface(WidgetTester tester, Key key) => tester.widget<Material>(
      find
          .descendant(of: find.byKey(key), matching: find.byType(Material))
          .first,
    );

Color _label(WidgetTester tester, Key key) => tester
    .widget<RichText>(
      find.descendant(of: find.byKey(key), matching: find.byType(RichText)),
    )
    .text
    .style!
    .color!;

const _filled = Key('filled');
const _tonal = Key('tonal');
const _filledOff = Key('filled-off');
const _tonalOff = Key('tonal-off');

void main() {
  for (final entry in {
    'light': AppTheme.light,
    'dark': AppTheme.dark,
  }.entries) {
    final theme = entry.value;
    final scheme = theme.colorScheme;

    testWidgets('${entry.key}: filled draws the primary pair, tonal the '
        'secondary container pair', (tester) async {
      await tester.pumpWidget(MaterialApp(
        theme: theme,
        home: Scaffold(
          body: Column(children: [
            FilledButton(
                key: _filled, onPressed: () {}, child: const Text('Start')),
            FilledButton.tonal(
                key: _tonal, onPressed: () {}, child: const Text('Post')),
            const FilledButton(
                key: _filledOff, onPressed: null, child: Text('Start')),
            const FilledButton.tonal(
                key: _tonalOff, onPressed: null, child: Text('Post')),
          ]),
        ),
      ));

      expect(_surface(tester, _filled).color, scheme.primary);
      expect(_label(tester, _filled), scheme.onPrimary);
      expect(_surface(tester, _tonal).color, scheme.secondaryContainer);
      expect(_label(tester, _tonal), scheme.onSecondaryContainer);
      expect(_surface(tester, _tonal).color,
          isNot(_surface(tester, _filled).color));

      expect(
          _contrast(scheme.onSecondaryContainer, scheme.secondaryContainer),
          greaterThanOrEqualTo(4.5),
          reason: 'the tonal label on its fill, WCAG AA');
      expect(_contrast(scheme.secondaryContainer, scheme.primary),
          greaterThanOrEqualTo(3),
          reason: 'the two fills must not read as one');

      final off = _surface(tester, _filledOff).color!;
      expect(_surface(tester, _tonalOff).color, off);
      expect(off.a, lessThan(0.2),
          reason: 'a disabled button is a wash of onSurface, not a fill');
      expect(_label(tester, _tonalOff), _label(tester, _filledOff));
      expect(_label(tester, _tonalOff).a, lessThan(0.5));

      for (final key in [_filled, _tonal]) {
        final shape = _surface(tester, key).shape! as RoundedRectangleBorder;
        expect(shape.borderRadius, BorderRadius.circular(12));
        expect(_surface(tester, key).textStyle!.fontFamily,
            contains(AppTheme.fontFamily));
      }
      expect(tester.getSize(find.byKey(_tonal)).height,
          tester.getSize(find.byKey(_filled)).height);
    });
  }
}
