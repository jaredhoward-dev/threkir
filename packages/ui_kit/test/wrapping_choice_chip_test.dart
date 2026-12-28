import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ui_kit/ui_kit.dart';

const _long = 'Solicitud: los administradores aprueban';

Future<void> _pump(
  WidgetTester tester,
  Widget child, {
  double width = 320,
  double scale = 1,
}) async {
  await tester.pumpWidget(MaterialApp(
    theme: AppTheme.light,
    home: MediaQuery(
      data: MediaQueryData(
        size: Size(width, 800),
        textScaler: TextScaler.linear(scale),
      ),
      child: Scaffold(
        body: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(width: width, child: Wrap(children: [child])),
        ),
      ),
    ),
  ));
  await tester.pumpAndSettle();
}

/// The drawn chip, without the padding that fills its tap target.
Size _drawn(WidgetTester tester) => tester.getSize(find
    .descendant(of: find.byType(ChoiceChip), matching: find.byType(Material))
    .first);

RenderParagraph _name(WidgetTester tester, String label) =>
    tester.renderObject<RenderParagraph>(find.descendant(
        of: find.text(label), matching: find.byType(RichText)));

/// The height all of the label's lines take in the width it was given.
double _whole(RenderParagraph name) {
  final painter = TextPainter(
    text: name.text,
    textDirection: name.textDirection,
    textScaler: name.textScaler,
  )..layout(maxWidth: name.size.width);
  final height = painter.height;
  painter.dispose();
  return height;
}

void main() {
  for (final selected in [false, true]) {
    final state = selected ? 'selected' : 'unselected';

    testWidgets('$state on one line, it has the size Material gives it',
        (tester) async {
      for (final icon in [null, Icons.map]) {
        await _pump(
          tester,
          ChoiceChip(
            label: const Text('Weekly'),
            avatar: icon == null ? null : Icon(icon, size: 18),
            selected: selected,
            onSelected: (_) {},
          ),
        );
        final material = _drawn(tester);
        await _pump(
          tester,
          wrappingChoiceChip(
            label: 'Weekly',
            leading: icon == null ? null : Icon(icon, size: 18),
            selected: selected,
            onSelected: (_) {},
          ),
        );
        final ours = _drawn(tester);
        expect(ours.width, closeTo(material.width, 0.5), reason: '$icon');
        expect(ours.height, closeTo(material.height, 0.5), reason: '$icon');
      }
    });

    testWidgets('$state, a name wider than the phone is shown whole',
        (tester) async {
      for (final leading in [null, const SizedBox.shrink()]) {
        await _pump(
          tester,
          wrappingChoiceChip(
            label: _long,
            leading: leading,
            selected: selected,
            onSelected: (_) {},
          ),
          scale: 2,
        );
        final name = _name(tester, _long);
        expect(name.didExceedMaxLines, isFalse);
        expect(name.size.height, greaterThanOrEqualTo(_whole(name) - 0.5));
        expect(name.size.height, greaterThan(60), reason: 'it wrapped');
        final chip = tester.getRect(find.byType(ChoiceChip));
        expect(chip.right, lessThanOrEqualTo(320));
        expect(chip.height, greaterThanOrEqualTo(48));
        expect(tester.takeException(), isNull);
      }
    });
  }

  testWidgets('a plain ChoiceChip cuts that name, which is why this exists',
      (tester) async {
    await _pump(
      tester,
      ChoiceChip(
        label: const Text(_long),
        selected: true,
        onSelected: (_) {},
      ),
      scale: 2,
    );
    final name = _name(tester, _long);
    expect(name.size.height, lessThan(_whole(name) - 1));
  });

  testWidgets('a ChoiceChipRow wraps a name wider than the row',
      (tester) async {
    await _pump(
      tester,
      ChoiceChipRow<int>(
        options: const [
          ChoiceChipOption(value: 0, label: _long),
          ChoiceChipOption(value: 1, label: 'Open'),
        ],
        selected: 0,
        onChanged: (_) {},
      ),
      scale: 2,
    );
    final name = _name(tester, _long);
    expect(name.size.height, greaterThanOrEqualTo(_whole(name) - 0.5));
    expect(name.size.height, greaterThan(60));
    expect(tester.takeException(), isNull);
  });

  testWidgets('it lays out where a dialog asks for its intrinsic width',
      (tester) async {
    await _pump(
      tester,
      IntrinsicWidth(
        child: wrappingChoiceChip(
          label: _long,
          selected: true,
          onSelected: (_) {},
        ),
      ),
      scale: 2,
    );
    expect(tester.takeException(), isNull);
    final name = _name(tester, _long);
    expect(name.size.height, greaterThanOrEqualTo(_whole(name) - 0.5));
  });

  testWidgets('selection shows a check unless told not to, and a leading '
      'glyph stays', (tester) async {
    await _pump(tester,
        wrappingChoiceChip(label: 'One', selected: true, onSelected: (_) {}));
    expect(tester.widget<Icon>(find.byIcon(Icons.check)).color,
        AppTheme.light.chipTheme.checkmarkColor);

    await _pump(
        tester,
        wrappingChoiceChip(
            label: 'One',
            selected: true,
            checkmark: false,
            onSelected: (_) {}));
    expect(find.byIcon(Icons.check), findsNothing);

    await _pump(
        tester,
        wrappingChoiceChip(
            label: 'One',
            selected: true,
            leading: const Icon(Icons.map),
            onSelected: (_) {}));
    expect(find.byIcon(Icons.map), findsOneWidget);
    expect(find.byIcon(Icons.check), findsNothing);
  });

  testWidgets('a tap anywhere on the chip picks it', (tester) async {
    var picks = 0;
    await _pump(
      tester,
      wrappingChoiceChip(
        label: '5',
        leading: const SizedBox.shrink(),
        selected: false,
        onSelected: (_) => picks++,
      ),
    );
    final chip = tester.getRect(find.byType(ChoiceChip));
    await tester.tapAt(chip.center);
    await tester.tapAt(chip.topLeft + const Offset(4, 4));
    await tester.tapAt(tester.getCenter(find.text('5')));
    expect(picks, 3);
  });
}
