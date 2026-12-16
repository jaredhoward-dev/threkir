import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../lib/widgets/entry_field_grid.dart';

Future<void> _pump(WidgetTester tester, List<EntryField> fields,
        {double width = 252, double scale = 1}) =>
    tester.pumpWidget(MaterialApp(
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(scale)),
        child: child!,
      ),
      home: Scaffold(
        body: SingleChildScrollView(
          child: SizedBox(width: width, child: EntryFieldGrid(fields: fields)),
        ),
      ),
    ));

EntryField _f(String label, [String text = '']) => (
      controller: TextEditingController(text: text),
      label: label,
      decimal: true,
    );

void main() {
  testWidgets('every name stays on its field, whole, once a value is typed',
      (tester) async {
    for (final scale in [1.0, 1.3, 2.0]) {
      for (final labels in [
        ['Reps', 'kg', 'RPE', 'Time (s)'],
        ['Ziel-Wiederholungen', 'Max. Wdh.', 'kg', 'Pause (s)', 'RPE'],
      ]) {
        // Roomy enough that even the test font's square glyphs fit one field
        // to a row; the app's own font is about half as wide.
        await _pump(tester, [for (final l in labels) _f(l, '102.5')],
            width: 720, scale: scale);
        expect(tester.takeException(), isNull);
        for (final l in labels) {
          final name = find.text(l);
          expect(name, findsOneWidget);
          final field = tester.getRect(find.widgetWithText(TextField, l));
          final text = tester.getRect(name);
          expect(text.left, greaterThanOrEqualTo(field.left));
          expect(text.right, lessThanOrEqualTo(field.right),
              reason: '"$l" is cut at ${scale}x');
        }
      }
    }
  });

  testWidgets('a short last row keeps the columns above it', (tester) async {
    await _pump(tester, [for (final l in ['A', 'B', 'C']) _f(l)], width: 160);
    final boxes = [
      for (final l in ['A', 'B', 'C'])
        tester.getRect(find.widgetWithText(TextField, l)),
    ];
    expect(boxes[2].top, greaterThan(boxes[0].top));
    expect(boxes[2].left, boxes[0].left);
    expect(boxes[2].width, boxes[0].width);
  });
}
