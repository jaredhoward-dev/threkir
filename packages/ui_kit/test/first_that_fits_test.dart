import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ui_kit/ui_kit.dart';

void main() {
  Widget form(String name, double height, [VoidCallback? onTap]) => SizedBox(
      height: height, child: GestureDetector(onTap: onTap, child: Text(name)));

  Future<void> pump(WidgetTester tester, double room,
          {double spare = 0, VoidCallback? onWhole}) =>
      tester.pumpWidget(MaterialApp(
        home: Align(
          alignment: Alignment.topLeft,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: room),
            child: FirstThatFits(spare: spare, children: [
              form('whole', 200, onWhole),
              form('line', 50),
              form('least', 30),
            ]),
          ),
        ),
      ));

  testWidgets('shows the fullest form the room holds', (tester) async {
    for (final (room, shown, height) in const [
      (300.0, 'whole', 200.0),
      (199.0, 'line', 50.0),
      (49.0, 'least', 30.0),
      (10.0, 'least', 10.0),
    ]) {
      await pump(tester, room);
      for (final name in const ['whole', 'line', 'least']) {
        expect(find.text(name), name == shown ? findsOneWidget : findsNothing,
            reason: '$name in $room');
      }
      expect(tester.getSize(find.byType(FirstThatFits)).height, height);
    }
  });

  testWidgets('every form but the last leaves the spare height free',
      (tester) async {
    await pump(tester, 220, spare: 30);
    expect(find.text('line'), findsOneWidget);
    await pump(tester, 40, spare: 30);
    expect(find.text('least'), findsOneWidget);
  });

  testWidgets('a form not shown takes no tap and is not read out',
      (tester) async {
    final semantics = tester.ensureSemantics();
    var taps = 0;
    await pump(tester, 100, onWhole: () => taps++);
    await tester.tapAt(const Offset(10, 10));
    expect(taps, 0);
    expect(find.bySemanticsLabel('whole'), findsNothing);
    expect(find.bySemanticsLabel('line'), findsOneWidget);
    semantics.dispose();
  });
}
