import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ui_kit/ui_kit.dart';

const _bar = 48.0;
const _credit = 20.0;

class _Map extends StatefulWidget {
  const _Map(this.layout);
  final MapPanelLayout layout;

  @override
  State<_Map> createState() => _MapState();
}

class _MapState extends State<_Map> {
  @override
  Widget build(BuildContext context) =>
      const ColoredBox(color: Colors.green, child: SizedBox.expand());
}

double _base(BuildContext context, double mapWidth) =>
    _credit + MapControlSeat.gap;

double _room(BuildContext context, double mapWidth, double top) =>
    top + 48 + _base(context, mapWidth);

Future<void> _pump(
  WidgetTester tester, {
  Size size = const Size(320, 640),
  FakeViewPadding inset = const FakeViewPadding(top: 24, bottom: _bar),
  Widget Function(BuildContext, MapPanelLayout)? map,
  Widget? panel,
  Widget? cards,
  double beside = 0,
  double bottomClearance = 0,
  double? bandHeight,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  tester.view.viewPadding = inset;
  tester.view.padding = inset;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
    home: MapUnderPanel(
      map: map ?? (_, layout) => _Map(layout),
      seatBase: _base,
      seatRoom: _room,
      panel: panel,
      panelWidth: (_) => beside,
      cards: cards,
      bottomClearance: bottomClearance,
      topBand: bandHeight == null
          ? null
          : (context, layout, onBottom) => Positioned(
                top: 0,
                left: 0,
                right: layout.end,
                child: ReportSize(
                  onSize: (size) => onBottom(size.height),
                  child: SizedBox(height: bandHeight),
                ),
              ),
    ),
  ));
  await tester.pump();
  await tester.pump();
}

MapPanelLayout _layout(WidgetTester tester) =>
    tester.widget<_Map>(find.byType(_Map)).layout;

const _panel = SizedBox(
    key: ValueKey('panel'), height: 200, width: double.infinity);
const _cards = SizedBox(key: ValueKey('cards'), height: 60);

void main() {
  testWidgets('along the foot the map is told the panel\'s measured height, '
      'and the cards stand on it above the credit', (tester) async {
    await _pump(tester, panel: _panel, cards: _cards);
    final layout = _layout(tester);
    expect(layout.foot, 200);
    expect(layout.end, 0);
    expect(layout.lift, 60);
    expect(layout.top, 24, reason: 'the status bar, with no band over it');
    expect(tester.getSize(find.byType(_Map)), const Size(320, 640),
        reason: 'the map runs on under the panel');
    expect(tester.getRect(find.byKey(const ValueKey('panel'))).bottom, 640);
    expect(tester.getRect(find.byKey(const ValueKey('cards'))).bottom,
        640 - 200 - _credit - MapControlSeat.gap);
  });

  testWidgets('beside the map the foot is the system bar and the host\'s '
      'clearance, and the cards keep to the map', (tester) async {
    await _pump(tester,
        size: const Size(800, 400),
        panel: _panel,
        cards: _cards,
        beside: 320,
        bottomClearance: 28);
    final layout = _layout(tester);
    expect(layout.foot, _bar + 28);
    expect(layout.end, 320);
    expect(tester.getRect(find.byKey(const ValueKey('panel'))).left, 480);
    final cards = tester.getRect(find.byKey(const ValueKey('cards')));
    expect(cards.right, lessThanOrEqualTo(480));
    expect(cards.bottom,
        400 - _bar - 28 - _credit - MapControlSeat.gap);
  });

  testWidgets('a panel taller than the page leaves the map its credit and a '
      'row of controls', (tester) async {
    await _pump(tester,
        panel: const SizedBox(key: ValueKey('panel'), height: 2000));
    expect(tester.getRect(find.byKey(const ValueKey('panel'))).top,
        24 + 48 + _credit + MapControlSeat.gap);
    expect(_layout(tester).foot, 640 - 24 - 48 - _credit - MapControlSeat.gap);
  });

  testWidgets('the top band is measured, and gives the map its room back '
      'when it goes', (tester) async {
    await _pump(tester, panel: _panel, bandHeight: 90);
    expect(_layout(tester).top, 90);
    await _pump(tester, panel: _panel);
    expect(_layout(tester).top, 24);
  });

  testWidgets('one map element through every change of the parts over it, and '
      'no lift left behind by cards that went', (tester) async {
    await _pump(tester);
    expect(_layout(tester).foot, 0, reason: 'no panel yet: the countdown');
    final state = tester.state(find.byType(_Map));
    await _pump(tester, panel: _panel, cards: _cards, bandHeight: 90);
    expect(_layout(tester).lift, 60);
    await _pump(tester, panel: _panel, bandHeight: 90);
    expect(_layout(tester).lift, 0);
    await _pump(tester,
        size: const Size(800, 400), panel: _panel, beside: 320);
    expect(tester.state(find.byType(_Map)), same(state));
  });

  testWidgets('the panel keeps its state while cards come and go beside it',
      (tester) async {
    const field = Material(child: TextField());
    await _pump(tester, panel: field);
    final state = tester.state(find.byType(TextField));
    await _pump(tester, panel: field, cards: _cards, bandHeight: 90);
    expect(tester.state(find.byType(TextField)), same(state));
  });

  testWidgets('a map that throws is replaced alone: the panel still takes its '
      'tap', (tester) async {
    var stops = 0;
    final thrown = <Object>[];
    final report = FlutterError.onError;
    FlutterError.onError = (details) => thrown.add(details.exception);
    try {
      await _pump(
        tester,
        map: (_, _) => throw StateError('no tiles'),
        panel:
            FilledButton(onPressed: () => stops++, child: const Text('Stop')),
      );
    } finally {
      FlutterError.onError = report;
    }
    expect(thrown, isNotEmpty);
    expect(thrown, everyElement(isA<StateError>()));
    await tester.tap(find.text('Stop'));
    expect(stops, 1);
  });
}
