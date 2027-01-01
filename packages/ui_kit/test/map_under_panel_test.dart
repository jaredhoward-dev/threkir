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
  Widget? leadCard,
  Widget? otherCards,
  double beside = 0,
  double bottomClearance = 0,
  double? bandHeight,
  double? guide,
  double? held,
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
      leadCard: leadCard,
      otherCards: otherCards,
      bottomClearance: bottomClearance,
      guideBottom: (_, _, _) => guide,
      heldBottom: (_, _, _) => held,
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

  testWidgets('with no panel the foot is the system bar and the host\'s '
      'clearance', (tester) async {
    await _pump(tester, bottomClearance: 28);
    expect(_layout(tester).foot, _bar + 28);
  });

  testWidgets('cards taller than the room over the panel scroll under the '
      'status bar instead of running off the top', (tester) async {
    await _pump(tester,
        panel: const SizedBox(key: ValueKey('panel'), height: 400),
        cards: const Column(mainAxisSize: MainAxisSize.min, children: [
          SizedBox(height: 300, child: Text('first')),
          SizedBox(height: 60, child: Text('last')),
        ]));
    final cards =
        tester.getRect(find.byKey(const ValueKey('map-under-panel-cards')));
    const credit = 640 - 400 - _credit - MapControlSeat.gap;
    expect(cards.top, 24);
    expect(cards.bottom, credit);
    expect(_layout(tester).lift, credit - 24);
    expect(tester.getRect(find.text('first')).top, 24);
    await tester.drag(find.text('first'), const Offset(0, -400));
    await tester.pumpAndSettle();
    expect(tester.getRect(find.text('last')).bottom, lessThanOrEqualTo(credit));
  });

  testWidgets('where the cards do not fit, the lead card is whole without '
      'scrolling and the panel gives way to it', (tester) async {
    Future<void> pump(double panel) async {
      await _pump(tester,
          panel: SingleChildScrollView(
              child: SizedBox(key: const ValueKey('panel'), height: panel)),
          cards: const SizedBox(height: 300, child: Text('whole')),
          leadCard: const SizedBox(height: 100, child: Text('lead')),
          otherCards: const SizedBox(height: 60, child: Text('other')));
      await tester.pump();
      await tester.pump();
    }

    await pump(200);
    expect(find.text('whole'), findsOneWidget);
    expect(find.text('lead'), findsNothing);

    await pump(600);
    expect(find.text('whole'), findsNothing);
    final cards =
        tester.getRect(find.byKey(const ValueKey('map-under-panel-cards')));
    final lead = tester.getRect(find.text('lead'));
    expect(lead.top, greaterThanOrEqualTo(24));
    expect(lead.bottom, lessThanOrEqualTo(cards.bottom));
    final panel =
        tester.getRect(find.byKey(const ValueKey('map-under-panel-panel')));
    expect(panel.top, 24 + 100 + 48 + 16 + _credit + MapControlSeat.gap);

    await _pump(tester,
        panel: const SingleChildScrollView(child: SizedBox(height: 600)),
        cards: const SizedBox(height: 900),
        leadCard: const SizedBox(height: 900));
    await tester.pump();
    await tester.pump();
    expect(
        tester
            .getRect(find.byKey(const ValueKey('map-under-panel-panel')))
            .height,
        closeTo(640 * 0.55, 0.5),
        reason: 'the panel keeps its share of the page');
  });

  testWidgets('the cards change form to stay under the guide edge, and take '
      'the room where no form does', (tester) async {
    Future<Rect> pump({double? guide, double? held, double lead = 100}) async {
      await _pump(tester,
          panel: const SizedBox(key: ValueKey('panel'), height: 300),
          cards: const SizedBox(height: 180, child: Text('whole')),
          leadCard: SizedBox(height: lead, child: const Text('lead')),
          otherCards: const SizedBox(height: 60, child: Text('other')),
          guide: guide,
          held: held);
      await tester.pump();
      await tester.pump();
      return tester.getRect(find.byKey(const ValueKey('map-under-panel-cards')));
    }

    await pump();
    expect(find.text('whole'), findsOneWidget);

    final guided = await pump(guide: 170);
    expect(find.text('whole'), findsNothing);
    expect(guided.top, greaterThanOrEqualTo(170));
    final lead = tester.getRect(find.text('lead'));
    expect(lead.bottom, lessThanOrEqualTo(guided.bottom));

    await pump(guide: 260);
    expect(find.text('whole'), findsOneWidget,
        reason: 'the lead card does not fit under it either');

    final held = await pump(held: 260);
    expect(held.top, greaterThanOrEqualTo(260));
    expect(find.text('lead'), findsOneWidget,
        reason: 'smaller, and never gone');
    expect(find.text('whole'), findsNothing);
  });

  testWidgets('a tap beside a narrow card reaches the map', (tester) async {
    var taps = 0;
    await _pump(tester,
        map: (_, _) => GestureDetector(
            behavior: HitTestBehavior.opaque, onTap: () => taps++),
        cards: const Center(
            heightFactor: 1,
            child: ColoredBox(
                color: Colors.white, child: SizedBox(width: 80, height: 40))));
    final cards =
        tester.getRect(find.byKey(const ValueKey('map-under-panel-cards')));
    await tester.tapAt(cards.centerLeft + const Offset(8, 0));
    expect(taps, 1);
    await tester.tapAt(cards.center);
    expect(taps, 1);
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
    expect(_layout(tester).foot, _bar,
        reason: 'no panel yet, the countdown: the credit clears the bar');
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
