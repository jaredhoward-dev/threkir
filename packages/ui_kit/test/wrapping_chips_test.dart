import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ui_kit/ui_kit.dart';

const _long = 'Solicitud: los administradores aprueban';
const _glyph = Icon(Icons.map, size: 18);

Future<void> _pump(
  WidgetTester tester,
  WidgetBuilder chip, {
  double scale = 1,
}) async {
  await tester.pumpWidget(MaterialApp(
    theme: AppTheme.light,
    home: MediaQuery(
      data: MediaQueryData(
        size: const Size(320, 1600),
        textScaler: TextScaler.linear(scale),
      ),
      child: Scaffold(
        body: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: 320,
            child: Wrap(children: [Builder(builder: chip)]),
          ),
        ),
      ),
    ),
  ));
  await tester.pumpAndSettle();
}

final _chip = find.byWidgetPredicate((w) => w is RawChip);

/// The drawn chip, without the padding that fills its tap target.
Size _drawn(WidgetTester tester) => tester.getSize(
    find.descendant(of: _chip, matching: find.byType(Material)).first);

void _expectWhole(WidgetTester tester, String label, {required String reason}) {
  final name = tester.renderObject<RenderParagraph>(find.descendant(
      of: find.text(label), matching: find.byType(RichText)));
  final whole = TextPainter(
    text: name.text,
    textDirection: name.textDirection,
    textScaler: name.textScaler,
  )..layout(maxWidth: name.size.width);
  expect(name.didExceedMaxLines, isFalse, reason: reason);
  expect(name.size.height, greaterThanOrEqualTo(whole.height - 0.5),
      reason: reason);
  whole.dispose();
  final chip = tester.getRect(_chip);
  expect(chip.right, lessThanOrEqualTo(320), reason: reason);
  expect(chip.height, greaterThanOrEqualTo(48), reason: reason);
  expect(chip.width, greaterThanOrEqualTo(48), reason: reason);
  expect(tester.takeException(), isNull, reason: reason);
}

/// Each kind as Material draws it and as ui_kit does, by the same words.
typedef _Pair = (
  Widget Function(String label) material,
  Widget Function(BuildContext context, String label) ours,
);

Map<String, _Pair> _pairs() => {
      for (final selected in [false, true]) ...{
        'filter, selected: $selected': (
          (label) => FilterChip(
              label: Text(label), selected: selected, onSelected: (_) {}),
          (_, label) => wrappingFilterChip(
              label: label, selected: selected, onSelected: (_) {}),
        ),
        'filter with a glyph, selected: $selected': (
          (label) => FilterChip(
              avatar: _glyph,
              showCheckmark: false,
              label: Text(label),
              selected: selected,
              onSelected: (_) {}),
          (_, label) => wrappingFilterChip(
              leading: _glyph,
              label: label,
              selected: selected,
              onSelected: (_) {}),
        ),
      },
      'filter, off limits': (
        (label) => FilterChip(label: Text(label), onSelected: null),
        (_, label) =>
            wrappingFilterChip(label: label, selected: false, onSelected: null),
      ),
      'action': (
        (label) => ActionChip(label: Text(label), onPressed: () {}),
        (_, label) => wrappingActionChip(label: label, onPressed: () {}),
      ),
      'action with a glyph': (
        (label) =>
            ActionChip(avatar: _glyph, label: Text(label), onPressed: () {}),
        (_, label) => wrappingActionChip(
            leading: _glyph, label: label, onPressed: () {}),
      ),
      'action that opens a list': (
        (label) => ActionChip(
              avatar: _glyph,
              label: Row(mainAxisSize: MainAxisSize.min, children: [
                Text(label),
                const Icon(Icons.expand_more, size: 18),
              ]),
              onPressed: () {},
            ),
        (_, label) => wrappingActionChip(
              leading: _glyph,
              label: label,
              trailing: const Icon(Icons.expand_more, size: 18),
              onPressed: () {},
            ),
      ),
      'plain': (
        (label) => Chip(label: Text(label)),
        (context, label) => wrappingChip(context, label: label),
      ),
      'plain with a glyph': (
        (label) => Chip(avatar: _glyph, label: Text(label)),
        (context, label) =>
            wrappingChip(context, leading: _glyph, label: label),
      ),
      'plain with a remove button': (
        (label) => Chip(label: Text(label), onDeleted: () {}),
        (context, label) =>
            wrappingChip(context, label: label, onDeleted: () {}),
      ),
      'input': (
        (label) => InputChip(
              label: Text(label),
              selected: true,
              showCheckmark: false,
              onPressed: () {},
              onDeleted: () {},
              deleteButtonTooltipMessage: 'Remove',
            ),
        (context, label) => wrappingInputChip(
              context,
              label: label,
              onPressed: () {},
              onDeleted: () {},
              deleteTooltip: 'Remove',
            ),
      ),
    };

void main() {
  for (final MapEntry(key: kind, value: (material, ours)) in _pairs().entries) {
    testWidgets('$kind: on one line it is what Material draws',
        (tester) async {
      final handle = tester.ensureSemantics();
      await _pump(tester, (_) => material('Weekly'));
      final size = _drawn(tester);
      final words = tester.getRect(find.text('Weekly'));
      final heard = tester.getSemantics(_chip).getSemanticsData();

      await _pump(tester, (context) => ours(context, 'Weekly'));
      expect(_drawn(tester).width, closeTo(size.width, 0.5));
      expect(_drawn(tester).height, closeTo(size.height, 0.5));
      expect(tester.getRect(find.text('Weekly')).left,
          closeTo(words.left, 0.5));
      final now = tester.getSemantics(_chip).getSemanticsData();
      expect(now.label, heard.label);
      expect(now.actions, heard.actions);
      expect(now.flagsCollection, heard.flagsCollection);
      handle.dispose();
    });

    testWidgets('$kind: a name wider than the phone is shown whole',
        (tester) async {
      for (final scale in [1.0, 1.3, 2.0, 3.0]) {
        await _pump(tester, (context) => ours(context, _long), scale: scale);
        _expectWhole(tester, _long, reason: '${scale}x');
      }
    });
  }

  testWidgets('a plain InputChip cuts that name, which is why this exists',
      (tester) async {
    await _pump(
      tester,
      (_) => InputChip(
          label: const Text(_long), selected: true, onDeleted: () {}),
      scale: 2,
    );
    final name = tester.renderObject<RenderParagraph>(find.descendant(
        of: find.text(_long), matching: find.byType(RichText)));
    expect(name.size.height, lessThan(100));
  });

  group('the remove button', () {
    for (final scale in [1.0, 2.0]) {
      testWidgets('at ${scale}x stands where Material puts it on one line',
          (tester) async {
        final (material, ours) = _pairs()['input']!;
        await _pump(tester, (_) => material('Weekly'), scale: scale);
        final size = _drawn(tester);
        final x = tester.getCenter(find.byIcon(Icons.clear));
        await _pump(tester, (context) => ours(context, 'Weekly'),
            scale: scale);
        expect(_drawn(tester).width, closeTo(size.width, 0.5));
        expect(_drawn(tester).height, closeTo(size.height, 0.5));
        expect(
            (tester.getCenter(find.byIcon(Icons.clear)) - x).distance,
            lessThan(0.5));
      });

      for (final label in ['Weekly', _long]) {
        testWidgets('at ${scale}x "$label" is removed by its x and opened by '
            'its words', (tester) async {
          var removed = 0;
          var opened = 0;
          await _pump(
            tester,
            (context) => wrappingInputChip(
              context,
              label: label,
              onPressed: () => opened++,
              onDeleted: () => removed++,
              deleteTooltip: 'Remove',
            ),
            scale: scale,
          );
          final x = tester.getCenter(find.byIcon(Icons.clear));
          final words = tester.getRect(find.text(label));
          expect(x.dx, greaterThan(words.right));
          await tester.tapAt(x);
          await tester.pump();
          expect((removed, opened), (1, 0));
          final chip = tester.getRect(_chip);
          await tester.tapAt(Offset(chip.right - 4, chip.top + 2));
          await tester.pump();
          expect((removed, opened), (2, 0));
          await tester.tapAt(words.centerLeft + const Offset(4, 0));
          await tester.pump();
          expect((removed, opened), (2, 1));
          expect(find.byTooltip('Remove'), findsOneWidget);
        });
      }
    }
  });

  group('the remove button takes 48 dp', () {
    // Material draws a 1 dp border around the part of a chip that takes taps.
    const border = 1.0;
    final kinds = <String,
        Widget Function(BuildContext, String, VoidCallback, VoidCallback)>{
      'input': (context, label, remove, open) => wrappingInputChip(
            context,
            label: label,
            onPressed: open,
            onDeleted: remove,
            deleteTooltip: 'Remove',
          ),
      'plain': (context, label, remove, _) =>
          wrappingChip(context, label: label, onDeleted: remove),
    };
    for (final MapEntry(key: kind, value: build) in kinds.entries) {
      for (final scale in [1.0, 1.3, 1.6, 2.0, 3.0]) {
        for (final label in ['Weekly', _long]) {
          testWidgets('$kind, "$label" at ${scale}x', (tester) async {
            var removed = 0;
            await _pump(
              tester,
              (context) => build(context, label, () => removed++, () {}),
              scale: scale,
            );
            final chip = tester.getRect(_chip);
            for (final y in [chip.top + 1, chip.center.dy, chip.bottom - 1]) {
              removed = 0;
              await tester.tapAt(Offset(chip.right - border - 47.5, y));
              await tester.pump();
              await tester.tapAt(Offset(chip.right - border - 0.5, y));
              await tester.pump();
              expect(removed, 2, reason: 'at $y');
            }
          });
        }
      }
    }

    testWidgets('and no more than that at ordinary text', (tester) async {
      final calls = <String>[];
      await _pump(
          tester,
          (context) => kinds['input']!(context, 'Weekly',
              () => calls.add('remove'), () => calls.add('open')));
      final chip = tester.getRect(_chip);
      await tester.tapAt(chip.centerRight - const Offset(border + 49, 0));
      await tester.pump();
      expect(calls, ['open']);
    });

    testWidgets('and leaves the words of a short chip in reach',
        (tester) async {
      final calls = <String>[];
      await _pump(
          tester,
          (context) => kinds['input']!(context, 'K',
              () => calls.add('remove'), () => calls.add('open')));
      final chip = tester.getRect(_chip);
      expect(chip.width, lessThan(80));
      await tester.tapAt(chip.centerLeft + const Offset(24, 0));
      await tester.pump();
      await tester.tapAt(chip.centerRight - const Offset(34, 0));
      await tester.pump();
      expect(calls, ['open', 'remove']);
    });

    testWidgets('right to left, at the other end', (tester) async {
      Widget rtl(Widget Function(BuildContext) chip) => Directionality(
          textDirection: TextDirection.rtl, child: Builder(builder: chip));
      await _pump(
          tester,
          (_) => rtl((_) => InputChip(
              label: const Text('Weekly'),
              selected: true,
              showCheckmark: false,
              onDeleted: () {})));
      double fromLeft(Finder f) =>
          tester.getCenter(f).dx - tester.getRect(_chip).left;
      final (x, words) =
          (fromLeft(find.byIcon(Icons.clear)), fromLeft(find.text('Weekly')));

      var removed = 0;
      await _pump(
          tester,
          (_) => rtl((context) =>
              kinds['input']!(context, 'Weekly', () => removed++, () {})));
      expect(fromLeft(find.byIcon(Icons.clear)), closeTo(x, 0.5));
      expect(fromLeft(find.text('Weekly')), closeTo(words, 0.5));
      await tester.tapAt(
          tester.getRect(_chip).centerLeft + const Offset(border + 47.5, 0));
      await tester.pump();
      expect(removed, 1);
    });
  });

  testWidgets('a plain chip keeps its density and label style',
      (tester) async {
    const small = TextStyle(fontSize: 12, height: 1.33);
    await _pump(
        tester,
        (_) => const Chip(
            label: Text('Weekly'),
            labelStyle: small,
            visualDensity: VisualDensity.compact));
    final size = _drawn(tester);
    final words = tester.getRect(find.text('Weekly'));
    await _pump(
        tester,
        (context) => wrappingChip(context,
            label: 'Weekly',
            labelStyle: small,
            visualDensity: VisualDensity.compact));
    expect(_drawn(tester).width, closeTo(size.width, 0.5));
    expect(_drawn(tester).height, closeTo(size.height, 0.5));
    expect(tester.getRect(find.text('Weekly')).center.dy,
        closeTo(words.center.dy, 0.5));
  });

  testWidgets('a filter chip shows a check when on, or keeps its own glyph',
      (tester) async {
    await _pump(
        tester,
        (_) => wrappingFilterChip(
            label: 'One', selected: true, onSelected: (_) {}));
    expect(find.byIcon(Icons.check), findsOneWidget);
    await _pump(
        tester,
        (_) => wrappingFilterChip(
            label: 'One',
            leading: _glyph,
            selected: true,
            onSelected: (_) {}));
    expect(find.byIcon(Icons.check), findsNothing);
    expect(find.byIcon(Icons.map), findsOneWidget);
  });

  testWidgets('an action chip keeps its tooltip and its label style',
      (tester) async {
    await _pump(
        tester,
        (_) => wrappingActionChip(
            label: 'One',
            tooltip: 'Pick one',
            labelStyle: const TextStyle(fontSize: 12, color: Colors.red),
            onPressed: () {}));
    expect(find.byTooltip('Pick one'), findsOneWidget);
    final style = tester
        .renderObject<RenderParagraph>(find.descendant(
            of: find.text('One'), matching: find.byType(RichText)))
        .text
        .style!;
    expect(style.fontSize, 12);
    expect(style.color, Colors.red);
  });
}
