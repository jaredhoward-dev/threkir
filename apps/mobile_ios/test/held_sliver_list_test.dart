// ignore_for_file: avoid_relative_lib_imports
// HeldSliverList (decisions § 3671): the row being read stays put when rows
// above it change, without building the whole list above it to do so.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../lib/widgets/held_sliver_list.dart';

const _tall = 150.0;
const _short = 90.0;

class _Row extends StatefulWidget {
  final String id;
  final double height;
  final void Function() onInit;
  const _Row(this.id, this.height, this.onInit);

  @override
  State<_Row> createState() => _RowState();
}

class _RowState extends State<_Row> {
  @override
  void initState() {
    super.initState();
    widget.onInit();
  }

  @override
  Widget build(BuildContext context) =>
      SizedBox(height: widget.height, child: Text(widget.id));
}

void main() {
  final ids = [for (var i = 0; i < 300; i++) 'r$i'];
  late ScrollController scroll;
  late List<String> made;

  setUp(() {
    scroll = ScrollController();
    made = [];
  });
  tearDown(() => scroll.dispose());

  Future<void> show(WidgetTester tester, List<String> ids,
          [Set<String> compact = const {}]) =>
      tester.pumpWidget(MaterialApp(
        home: CustomScrollView(controller: scroll, slivers: [
          HeldSliverList(
            ids: ids,
            heads: 0,
            compact: compact,
            touched: () => false,
            itemBuilder: (_, i) => _Row(
                ids[i],
                compact.contains(ids[i]) ? _short : _tall,
                () => made.add(ids[i])),
          ),
        ]),
      ));

  /// Row 200 is cut off by the top edge; 201 is the first one whole.
  Future<double> readFarDown(WidgetTester tester) async {
    await show(tester, ids);
    scroll.jumpTo(200 * _tall + 40);
    await tester.pumpAndSettle();
    made.clear();
    return tester.getTopLeft(find.text('r201')).dy;
  }

  testWidgets('far down, a row that changes height near the reader builds '
      'nothing above', (tester) async {
    final y = await readFarDown(tester);
    await show(tester, ids, {'r200'});
    expect(tester.getTopLeft(find.text('r201')).dy, y);
    expect(made.length, lessThan(4));
    expect(made, isNot(contains('r200')), reason: 'it kept its state');
    // The rows above are where the shorter row leaves them.
    expect(scroll.offset, 200 * _tall + 40 - (_tall - _short));
  });

  testWidgets('far down, new rows at the front build a bounded number and '
      'the top is still reached', (tester) async {
    final y = await readFarDown(tester);
    await show(tester, ['new1', 'new2', ...ids]);
    expect(tester.getTopLeft(find.text('r201')).dy, y);
    expect(made.length, lessThanOrEqualTo(HeldSliverList.maxMeasured + 4));
    expect(scroll.offset, moreOrLessEquals(202 * _tall + 40, epsilon: 0.01));

    scroll.jumpTo(0);
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(find.text('new1')).dy, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('far down in rows of uneven height, the top is still reached by '
      'scrolling', (tester) async {
    final uneven = {for (var i = 0; i < 120; i++) 'r$i'};
    await show(tester, ids, uneven);
    scroll.jumpTo(200 * _tall);
    await tester.pumpAndSettle();
    final first = [
      for (var i = 0; i < 300; i++)
        if (find.text('r$i').evaluate().isNotEmpty) i,
    ].first;
    final y = tester.getTopLeft(find.text('r${first + 1}')).dy;
    await show(tester, ['new', ...ids], uneven);
    expect(tester.getTopLeft(find.text('r${first + 1}')).dy,
        moreOrLessEquals(y, epsilon: 0.01));
    for (var i = 0; i < 200 && scroll.offset > 0; i++) {
      scroll.jumpTo((scroll.offset - 400).clamp(0, double.infinity));
      await tester.pump();
    }
    expect(tester.getTopLeft(find.text('new')).dy, 0);
    expect(tester.getTopLeft(find.text('r0')).dy, _tall);
    expect(tester.takeException(), isNull);
  });
}
