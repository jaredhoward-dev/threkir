import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ui_kit/ui_kit.dart';

/// A held button tints its own ground toward its label, twice over (the
/// highlight and the ripple), so each label is measured on the pixels beside it
/// while a finger is down.
double _luminance(Color c) {
  double chan(double v) =>
      v <= 0.03928 ? v / 12.92 : math.pow((v + 0.055) / 1.055, 2.4).toDouble();
  return 0.2126 * chan(c.r) + 0.7152 * chan(c.g) + 0.0722 * chan(c.b);
}

double _contrast(Color a, Color b) {
  final la = _luminance(a);
  final lb = _luminance(b);
  return (math.max(la, lb) + 0.05) / (math.min(la, lb) + 0.05);
}

/// The label's contrast at rest and while held.
Future<(double, double)> _measure(
  WidgetTester tester,
  ThemeData theme,
  Color? ground,
  Widget Function(BuildContext) button,
) async {
  final shot = GlobalKey();
  final built = Builder(builder: button);
  await tester.pumpWidget(RepaintBoundary(
    key: shot,
    child: MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: theme,
      home: ground == null
          ? Scaffold(body: AlertDialog(actions: [built]))
          : Scaffold(
              body: Material(color: ground, child: Center(child: built))),
    ),
  ));
  final label = find.text('held');
  final box = tester.getRect(find.ancestor(
      of: label, matching: find.byWidgetPredicate((w) => w is ButtonStyleButton)));

  Future<double> read() async {
    final ink = tester.renderObject<RenderParagraph>(label).text.style!.color!;
    late Color beside;
    await tester.runAsync(() async {
      final image = await (shot.currentContext!.findRenderObject()!
              as RenderRepaintBoundary)
          .toImage();
      final bytes = (await image.toByteData())!;
      final at =
          (box.center.dy.round() * image.width + box.left.round() + 7) * 4;
      beside = Color.fromARGB(255, bytes.getUint8(at), bytes.getUint8(at + 1),
          bytes.getUint8(at + 2));
      image.dispose();
    });
    return _contrast(ink, beside);
  }

  final rest = await read();
  final hold = await tester.startGesture(box.center);
  await tester.pump();
  await tester.pump(const Duration(seconds: 1));
  await tester.pump(const Duration(seconds: 1));
  final held = await read();
  await hold.up();
  await tester.pumpAndSettle();
  return (rest, held);
}

void main() {
  void nothing() {}
  const held = Text('held');

  for (final (name, theme) in [
    ('light', AppTheme.light),
    ('dark', AppTheme.dark),
  ]) {
    final semantic = AppSemanticColors.ofTheme(theme);
    final grounds = <String, Color?>{
      'dialog': null,
      'card': theme.cardTheme.color,
      'sheet': theme.bottomSheetTheme.modalBackgroundColor,
      'page': theme.scaffoldBackgroundColor,
      'tile': theme.colorScheme.surfaceContainerHighest,
    };

    final buttons = <String, (Map<String, Color?>, Widget Function(BuildContext))>{
      'text': (
        grounds,
        (_) => TextButton(onPressed: nothing, child: held)
      ),
      'outlined': (
        grounds,
        (_) => OutlinedButton(onPressed: nothing, child: held)
      ),
      'elevated': (
        {'page': grounds['page']},
        (_) => ElevatedButton(onPressed: nothing, child: held)
      ),
      'red text': (
        grounds,
        (c) => TextButton(
            onPressed: nothing, style: AppButtonStyles.danger(c), child: held)
      ),
      'red outlined': (
        grounds,
        (c) => OutlinedButton(
            onPressed: nothing, style: AppButtonStyles.danger(c), child: held)
      ),
      'red filled': (
        {'dialog': null},
        (c) => FilledButton(
            onPressed: nothing,
            style: AppButtonStyles.dangerFill(c),
            child: held)
      ),
      'filled': (
        {'page': grounds['page']},
        (_) => FilledButton(onPressed: nothing, child: held)
      ),
      'tonal': (
        {'page': grounds['page']},
        (_) => FilledButton.tonal(onPressed: nothing, child: held)
      ),
      'warning strip': (
        {'warning': semantic.warning},
        (_) => TextButton(
            onPressed: nothing,
            style: AppButtonStyles.label(semantic.onWarning),
            child: held)
      ),
    };
    for (final MapEntry(key: kind, value: (on, build)) in buttons.entries) {
      for (final MapEntry(key: where, value: ground) in on.entries) {
        testWidgets('$name: a held $kind button on the $where is readable',
            (tester) async {
          final (rest, held) = await _measure(tester, theme, ground, build);
          printOnFailure('rest $rest, held $held');
          expect(held, isNot(closeTo(rest, 0.01)),
              reason: 'holding it must still show');
          expect(held, greaterThanOrEqualTo(4.5));
        });
      }
    }

    testWidgets('$name: Material\'s own tint is why red has a style',
        (tester) async {
      final (_, held) = await _measure(
          tester,
          theme,
          null,
          (c) => TextButton(
              onPressed: () {},
              style: TextButton.styleFrom(
                  foregroundColor: Theme.of(c).colorScheme.error),
              child: const Text('held')));
      expect(held, lessThan(4.5));
    });

    testWidgets('$name: a held map chip that is on is readable',
        (tester) async {
      final (_, held) = await _measure(
          tester,
          theme,
          theme.scaffoldBackgroundColor,
          (_) => MapControlButton(
              label: 'held',
              icon: Icons.map,
              selected: true,
              onPressed: () {}));
      expect(held, greaterThanOrEqualTo(4.5));
    });
  }
}
