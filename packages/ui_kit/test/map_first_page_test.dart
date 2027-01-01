import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ui_kit/ui_kit.dart';

const _bar = 48.0;
const _size = Size(320, 640);

/// A phone with a 3-button bar at the bottom, or in landscape a side bar at
/// the right.
Future<void> _pump(
  WidgetTester tester,
  Widget page, {
  Size size = _size,
  FakeViewPadding inset = const FakeViewPadding(bottom: _bar),
  double textScale = 1,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  tester.view.viewPadding = inset;
  tester.view.padding = inset;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
    theme: AppTheme.light,
    home: MediaQuery.withClampedTextScaling(
      minScaleFactor: textScale,
      maxScaleFactor: textScale,
      child: page,
    ),
  ));
  await tester.pump();
}

const _map = ColoredBox(key: ValueKey('map'), color: Colors.green);

Widget _locate() => FloatingActionButton.small(
      heroTag: null,
      onPressed: () {},
      child: const Icon(Icons.my_location),
    );

void main() {
  testWidgets('with nothing below the map the controls stand on the nav bar',
      (tester) async {
    await _pump(
      tester,
      MapFirstPage(
        appBar: AppBar(title: const Text('Map')),
        map: _map,
        controls: [_locate()],
        footer: FilledButton(onPressed: () {}, child: const Text('Mode')),
        attribution: const Text('credit'),
      ),
      textScale: 2,
    );
    expect(tester.getRect(find.byKey(const ValueKey('map'))).bottom,
        _size.height, reason: 'the map runs edge to edge');
    expect(tester.getRect(find.text('credit')).bottom,
        lessThanOrEqualTo(_size.height - _bar));
    final mode = tester.getRect(find.widgetWithText(FilledButton, 'Mode'));
    final locate = tester.getRect(find.byType(FloatingActionButton));
    expect(locate.bottom, lessThanOrEqualTo(mode.top),
        reason: 'the map controls sit above the footer, never on it');
    expect(tester.takeException(), isNull);
  });

  testWidgets('a pinned panel ends above the nav bar and the controls sit '
      'above the panel', (tester) async {
    await _pump(
      tester,
      MapFirstPage(
        appBar: AppBar(title: const Text('Map')),
        map: _map,
        controls: [_locate()],
        panel: Row(children: [
          const Expanded(child: Text('3 zones')),
          TextButton(onPressed: () {}, child: const Text('Clear all')),
        ]),
      ),
      textScale: 2,
    );
    final clear = tester.getRect(find.widgetWithText(TextButton, 'Clear all'));
    expect(clear.bottom, lessThanOrEqualTo(_size.height - _bar));
    final locate = tester.getRect(find.byType(FloatingActionButton));
    final panel = tester.getRect(find.byKey(const ValueKey('map-first-panel')));
    expect(locate.bottom, lessThanOrEqualTo(panel.top),
        reason: 'IK-3: Locate me covered Clear all');
    expect(find.widgetWithText(TextButton, 'Clear all').hitTestable(),
        findsOneWidget);
  });

  testWidgets('a panel taller than the page scrolls instead of overflowing',
      (tester) async {
    await _pump(
      tester,
      MapFirstPage(
        appBar: AppBar(title: const Text('Map')),
        map: _map,
        panel: Column(children: [
          for (var i = 0; i < 40; i++) Text('stat $i'),
        ]),
      ),
      textScale: 2,
    );
    expect(tester.takeException(), isNull);
    final panel = tester.getRect(find.byKey(const ValueKey('map-first-panel')));
    expect(panel.height, lessThanOrEqualTo(0.6 * (_size.height - 56) + 1));
    expect(panel.bottom, _size.height,
        reason: "the panel's surface runs on under the bar");
    expect(
        tester
            .getRect(find.descendant(
                of: find.byKey(const ValueKey('map-first-panel')),
                matching: find.byType(SingleChildScrollView)))
            .bottom,
        lessThanOrEqualTo(_size.height - _bar + 0.01),
        reason: 'at rest, no line of the panel is drawn under the nav bar');
    await tester.dragUntilVisible(find.text('stat 39'),
        find.byType(SingleChildScrollView), const Offset(0, -200));
    expect(tester.getRect(find.text('stat 39')).bottom,
        lessThanOrEqualTo(_size.height - _bar + 0.01));
  });

  testWidgets('a tall header and a tall panel share the page and the map '
      'keeps the rest', (tester) async {
    await _pump(
      tester,
      MapFirstPage(
        appBar: AppBar(title: const Text('Map')),
        map: _map,
        header: Column(children: [
          for (var i = 0; i < 30; i++) Text('hint $i'),
        ]),
        panel: Column(children: [
          for (var i = 0; i < 30; i++) Text('stat $i'),
        ]),
      ),
      textScale: 2,
    );
    expect(tester.takeException(), isNull);
    const page = 640 - 56.0;
    final map = tester.getRect(find.byKey(const ValueKey('map')));
    expect(map.height, greaterThanOrEqualTo(0.4 * page - 1));
    expect(
        tester.getRect(find.byKey(const ValueKey('map-first-header'))).height,
        lessThanOrEqualTo(0.3 * page + 1));
  });

  testWidgets('the sheet ends its list above the nav bar and the controls '
      'ride its top edge', (tester) async {
    await _pump(
      tester,
      MapFirstPage(
        appBar: AppBar(title: const Text('Map')),
        map: _map,
        controls: [_locate()],
        attribution: const Text('credit'),
        sheet: MapFirstSheet(
          initialSize: 0.3,
          slivers: [
            SliverList.list(children: [
              for (var i = 0; i < 30; i++)
                ListTile(title: Text('row $i'), onTap: () {}),
            ]),
          ],
        ),
      ),
    );
    final sheet = tester.getRect(find
        .descendant(
            of: find.byKey(const ValueKey('map-first-sheet')),
            matching: find.byType(Material))
        .first);
    expect(tester.getRect(find.text('credit')).bottom,
        lessThanOrEqualTo(sheet.top + 0.5),
        reason: 'the credit rides above the sheet, not under it');
    expect(tester.getRect(find.byType(FloatingActionButton)).bottom,
        lessThanOrEqualTo(sheet.top));

    // Raise the sheet and scroll to the end: the last row clears the bar.
    await tester.drag(find.text('row 0'), const Offset(0, -400));
    await tester.pumpAndSettle();
    await tester.dragUntilVisible(find.text('row 29'),
        find.byType(CustomScrollView), const Offset(0, -300));
    await tester.pumpAndSettle();
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -600));
    await tester.pumpAndSettle();
    expect(tester.getRect(find.text('row 29')).bottom,
        lessThanOrEqualTo(_size.height - _bar));
    // Raised past the ride limit, the controls step aside.
    expect(find.byType(FloatingActionButton).hitTestable(), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('at rest, no row of the sheet is drawn under the nav bar '
      '(issue #1631 rule 1)', (tester) async {
    await _pump(
      tester,
      MapFirstPage(
        appBar: AppBar(title: const Text('Map')),
        map: _map,
        sheet: MapFirstSheet(
          initialSize: 0.4,
          slivers: [
            SliverList.list(children: [
              for (var i = 0; i < 30; i++)
                ListTile(title: Text('row $i'), onTap: () {}),
            ]),
          ],
        ),
      ),
    );
    final barTop = _size.height - _bar;
    for (var i = 0; i < 30; i++) {
      final row = find.text('row $i').hitTestable();
      if (row.evaluate().isEmpty) continue;
      expect(tester.getRect(row).top, lessThan(barTop),
          reason: 'row $i is drawn under the nav bar');
    }
    // The bar's strip is the sheet's own surface, not the map.
    final sheet = tester.getRect(find
        .descendant(
            of: find.byKey(const ValueKey('map-first-sheet')),
            matching: find.byType(Material))
        .first);
    expect(sheet.bottom, _size.height);
    expect(
        find.text('row 0').hitTestable().evaluate().isNotEmpty, isTrue);
    expect(tester.getRect(find.byType(CustomScrollView)).bottom,
        lessThanOrEqualTo(barTop));
  });

  testWidgets('with semantics on, the sheet lays out without a semantics '
      'assertion', (tester) async {
    final semantics = tester.ensureSemantics();
    await _pump(
      tester,
      MapFirstPage(
        appBar: AppBar(title: const Text('Map')),
        map: _map,
        controls: [_locate()],
        sheet: MapFirstSheet(
          slivers: [
            SliverList.list(children: [
              for (var i = 0; i < 5; i++) ListTile(title: Text('row $i')),
            ]),
          ],
        ),
      ),
    );
    await tester.drag(find.text('row 0'), const Offset(0, -200));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    semantics.dispose();
  });

  testWidgets('hosted, it draws no Scaffold and clears what the host covers',
      (tester) async {
    await _pump(
      tester,
      Scaffold(
        body: MapFirstPage(
          map: _map,
          bottomClearance: 28,
          controls: [_locate()],
          attribution: const Text('credit'),
        ),
      ),
      inset: FakeViewPadding.zero,
    );
    expect(find.byType(Scaffold), findsOneWidget);
    expect(tester.getRect(find.text('credit')).bottom,
        lessThanOrEqualTo(_size.height - 28));
  });

  testWidgets('landscape: everything but the map clears a side nav bar',
      (tester) async {
    const landscape = Size(640, 320);
    await _pump(
      tester,
      MapFirstPage(
        appBar: AppBar(title: const Text('Map')),
        map: _map,
        header: const Text('header', textAlign: TextAlign.end),
        overlays: const [
          Align(alignment: Alignment.centerRight, child: Text('pill')),
        ],
        controls: [_locate()],
        panel: Row(children: [
          const Expanded(child: Text('3 zones')),
          TextButton(onPressed: () {}, child: const Text('Clear all')),
        ]),
      ),
      size: landscape,
      inset: const FakeViewPadding(right: _bar),
    );
    final edge = landscape.width - _bar;
    expect(tester.getRect(find.byKey(const ValueKey('map'))).right,
        landscape.width, reason: 'the map stays full-bleed');
    for (final f in [
      find.byType(FloatingActionButton),
      find.widgetWithText(TextButton, 'Clear all'),
      find.text('pill'),
      find.text('header'),
    ]) {
      expect(tester.getRect(f).right, lessThanOrEqualTo(edge));
    }
  });

  testWidgets('a sheet with a side width stands at the map\'s start edge, '
      'the stack beside it on the bar', (tester) async {
    const screen = Size(844, 390);
    const bars = FakeViewPadding(left: 47, right: 47, bottom: 21);
    EdgeInsets? chrome;
    Widget page(double side) => MapFirstPage(
          appBar: AppBar(title: const Text('Map')),
          map: Builder(builder: (context) {
            chrome = MapChromeInsets.of(context);
            return _map;
          }),
          controls: [_locate()],
          attribution: const Text('credit'),
          sheet: MapFirstSheet(
            sideWidth: (_) => side,
            sideHeader: const SizedBox(
                key: ValueKey('side-header'), height: 48),
            slivers: [
              SliverList.list(children: [
                for (var i = 0; i < 40; i++)
                  SizedBox(height: 40, child: Text('row $i')),
              ]),
            ],
          ),
        );
    await _pump(tester, page(400), size: screen, inset: bars);
    final surface = find.descendant(
        of: find.byKey(const ValueKey('map-first-sheet')),
        matching: find.byType(Material));
    final sheet = tester.getRect(surface.first);
    expect(sheet, const Rect.fromLTRB(0, 56, 400, 390));
    const header = ValueKey('side-header');
    expect(tester.getRect(find.byKey(header)),
        const Rect.fromLTRB(47, 56, 400, 104));
    expect(tester.getRect(find.byKey(const ValueKey('map'))),
        const Rect.fromLTRB(400 - AppRadius.xl, 56, 844, 390),
        reason: 'the map is the part in sight, and the sheet\'s round corners');
    expect(chrome, const EdgeInsets.fromLTRB(AppRadius.xl, 0, 47, 21));
    expect(tester.getTopLeft(find.text('row 0')).dx, 47,
        reason: 'clear of the cutout');
    final credit = tester.getRect(find.text('credit'));
    expect(credit.left, greaterThanOrEqualTo(400));
    expect(credit.bottom, 390 - 21);
    expect(tester.getRect(find.byType(FloatingActionButton)).right,
        844 - 47 - MapControlSeat.end);

    await tester.scrollUntilVisible(find.text('row 39'), 200,
        scrollable: find.descendant(
            of: find.byKey(const ValueKey('map-first-sheet')),
            matching: find.byType(Scrollable)));
    expect(tester.getRect(find.text('row 39')).bottom,
        lessThanOrEqualTo(390 - 21));
    expect(tester.getRect(surface.first), sheet,
        reason: 'its list scrolls; the sheet does not move');

    await _pump(tester, page(0), size: screen, inset: bars);
    expect(find.byKey(header), findsNothing);
    expect(tester.getRect(surface.first).width, 844);
    expect(tester.takeException(), isNull);
  });

  for (final direction in TextDirection.values) {
    testWidgets('beside a sheet, controls too many for one column under the '
        'top bar go on in a second, ${direction.name}', (tester) async {
      tester.view.physicalSize = const Size(640, 260);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
        home: Directionality(
          textDirection: direction,
          child: MapFirstPage(
            appBar: AppBar(toolbarHeight: 56),
            map: _map,
            topBar: const SizedBox(key: ValueKey('bar'), height: 60),
            controls: [
              for (final label in const ['a', 'b', 'c'])
                MapRoundButton(
                    icon: Icons.add, label: label, onPressed: () {}),
            ],
            attribution: const SizedBox(height: 20),
            sheet: MapFirstSheet(sideWidth: (_) => 320, slivers: const []),
          ),
        ),
      ));
      await tester.pump();
      final bar = tester.getRect(find.byKey(const ValueKey('bar')));
      final [a, b, c] = [
        for (final l in const ['a', 'b', 'c']) tester.getRect(find.byTooltip(l)),
      ];
      expect(b.top, greaterThanOrEqualTo(bar.bottom));
      expect(b.left, c.left);
      expect(a.bottom, c.bottom);
      final ltr = direction == TextDirection.ltr;
      expect(ltr ? c.left - a.right : a.left - c.right, MapControlSeat.gap);
      expect(ltr ? 640 - c.right : c.left, MapControlSeat.end);
      for (final l in const ['a', 'b', 'c']) {
        expect(find.byTooltip(l).hitTestable(), findsOneWidget);
      }
    });
  }

  for (final panel in const [null, SizedBox(height: 150)]) {
    testWidgets('on a map too low for one column of controls every one is '
        'whole and takes a tap, '
        '${panel == null ? 'nothing below' : 'above a panel'}', (tester) async {
      await _pump(
        tester,
        size: Size(320, panel == null ? 250 : 360),
        MapFirstPage(
          appBar: AppBar(toolbarHeight: 56),
          map: _map,
          controls: [
            for (final label in const ['a', 'b', 'c'])
              MapRoundButton(icon: Icons.add, label: label, onPressed: () {}),
          ],
          attribution: const SizedBox(height: 20),
          panel: panel,
        ),
      );
      final map = tester.getRect(find.byKey(const ValueKey('map')));
      for (final label in const ['a', 'b', 'c']) {
        final control = tester.getRect(find.byTooltip(label));
        expect(control.top, greaterThanOrEqualTo(map.top), reason: label);
        expect(find.byTooltip(label).hitTestable(), findsOneWidget);
      }
    });
  }

  for (final direction in TextDirection.values) {
    testWidgets('beside a sheet only the credit keeps clear of a docked button, '
        'at its side, ${direction.name}', (tester) async {
      tester.view.physicalSize = const Size(640, 260);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      Widget page(double side) => MaterialApp(
            home: Directionality(
              textDirection: direction,
              child: Scaffold(
                body: MapFirstPage(
                  map: _map,
                  bottomClearance: 28,
                  bottomClearanceSpan: (left: 292, right: 348),
                  controls: [
                    MapRoundButton(
                        icon: Icons.add, label: 'a', onPressed: () {}),
                  ],
                  attribution:
                      const SizedBox(key: ValueKey('credit'), height: 20),
                  sheet: MapFirstSheet(
                      sideWidth: (_) => side, slivers: const []),
                ),
              ),
            ),
          );
      await tester.pumpWidget(page(320));
      await tester.pump();
      final credit = tester.getRect(find.byKey(const ValueKey('credit')));
      expect(credit.bottom, 260);
      final ltr = direction == TextDirection.ltr;
      expect(ltr ? credit.left : credit.right,
          ltr ? 348 + MapControlSeat.gap : 292 - MapControlSeat.gap);
      expect(tester.getRect(find.byTooltip('a')).bottom,
          credit.top - MapControlSeat.gap);

      await tester.pumpWidget(page(0));
      await tester.pump();
      expect(tester.getRect(find.byKey(const ValueKey('credit'))).width, 640);
    });
  }

  testWidgets('a lower limit brings a raised sheet down, and its controls '
      'back', (tester) async {
    final controller = DraggableScrollableController();
    addTearDown(controller.dispose);
    Widget page(double max) => MapFirstPage(
          appBar: AppBar(title: const Text('Map')),
          map: _map,
          controls: [_locate()],
          sheet: MapFirstSheet(
            controller: controller,
            maxSize: max,
            slivers: const [SliverToBoxAdapter(child: SizedBox(height: 900))],
          ),
        );
    await _pump(tester, page(0.85));
    controller.jumpTo(0.85);
    await tester.pumpAndSettle();
    expect(find.byType(FloatingActionButton).hitTestable(), findsNothing);

    await _pump(tester, page(0.5));
    await tester.pumpAndSettle();
    final sheet = tester.getRect(find
        .descendant(
            of: find.byKey(const ValueKey('map-first-sheet')),
            matching: find.byType(Material))
        .first);
    expect(sheet.top, closeTo(56 + (_size.height - 56) / 2, 0.5));
    final locate = find.byType(FloatingActionButton).hitTestable();
    expect(locate, findsOneWidget);
    expect(sheet.top - tester.getRect(locate).bottom, lessThan(24));
  });

  testWidgets('landscape: the sheet content clears a side nav bar',
      (tester) async {
    const landscape = Size(640, 320);
    await _pump(
      tester,
      MapFirstPage(
        appBar: AppBar(title: const Text('Map')),
        map: _map,
        sheet: MapFirstSheet(
          initialSize: 0.5,
          slivers: [
            SliverToBoxAdapter(
              child: Align(
                alignment: Alignment.centerLeft,
                child: IconButton(
                    onPressed: () {}, icon: const Icon(Icons.star)),
              ),
            ),
          ],
        ),
      ),
      size: landscape,
      inset: const FakeViewPadding(left: _bar),
    );
    expect(tester.getRect(find.byType(IconButton)).left,
        greaterThanOrEqualTo(_bar));
  });

  // decisions § 2610 (UX critique of PR #1468): a hub tab's control row lies
  // over the top of the map, and at 2x the map's control stack ran up under
  // it, a button half covered. The sheet keeps below the covered top, and
  // the stack keeps the controls that fit, nearest the thumb first.
  testWidgets('under a covered top the sheet keeps below it and the controls '
      'that do not fit are not drawn', (tester) async {
    const covered = 200.0;
    await _pump(
      tester,
      Scaffold(
        body: Builder(
          builder: (context) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
                padding: MediaQuery.paddingOf(context)
                    .copyWith(top: covered)),
            child: MapFirstPage(
              map: _map,
              controls: [
                for (final label in ['first', 'second', 'third', 'nearest'])
                  ElevatedButton(
                      key: ValueKey(label),
                      onPressed: () {},
                      child: Text(label)),
              ],
              sheet: MapFirstSheet(
                initialSize: 0.6,
                minSize: 0.2,
                maxSize: 0.85,
                slivers: [
                  SliverList.list(children: [
                    for (var i = 0; i < 20; i++)
                      SizedBox(height: 48, child: Text('row $i')),
                  ]),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    final sheetTop = tester
        .getRect(find
            .descendant(
                of: find.byKey(const ValueKey('map-first-sheet')),
                matching: find.byType(Material))
            .first)
        .top;
    expect(sheetTop, greaterThan(covered));
    expect(tester.getRect(find.byKey(const ValueKey('nearest'))).bottom,
        lessThanOrEqualTo(sheetTop));
    expect(find.byKey(const ValueKey('nearest')).hitTestable(), findsOneWidget,
        reason: 'the control nearest the thumb always shows');
    for (final label in ['first', 'second', 'third', 'nearest']) {
      final b = find.byKey(ValueKey(label));
      if (b.hitTestable().evaluate().isEmpty) continue;
      expect(tester.getRect(b).top, greaterThanOrEqualTo(covered),
          reason: '$label is drawn whole below what covers the map');
    }
    expect(find.byKey(const ValueKey('first')).hitTestable(), findsNothing,
        reason: 'one that does not fit is not drawn under the cover');
  });

  // A map that draws its own buttons and credit (the app's LiveRunMap) runs
  // edge to edge, so it is told what of the bars it stands on and nothing
  // the page's own panel or sheet already covers.
  group('MapChromeInsets', () {
    EdgeInsets chromeOf(WidgetTester tester) => MapChromeInsets.of(
        tester.element(find.byKey(const ValueKey('map'))));

    testWidgets('with nothing below the map, the bottom bar and the host\'s '
        'cover', (tester) async {
      await _pump(
        tester,
        Scaffold(body: MapFirstPage(map: _map, bottomClearance: 28)),
      );
      expect(chromeOf(tester), const EdgeInsets.only(bottom: _bar + 28));
    });

    testWidgets('above a pinned panel, no bottom', (tester) async {
      await _pump(
        tester,
        MapFirstPage(
          appBar: AppBar(title: const Text('Map')),
          map: _map,
          panel: const Text('panel'),
        ),
      );
      expect(chromeOf(tester), EdgeInsets.zero);
    });

    // The sheet lies over the map's foot, so the map's own stack and credit
    // ride its top edge as the page's floating controls do, and stop where
    // those step aside (the idle Run page's Look around map, issue #1630).
    testWidgets('over a sheet, the sheet as it is dragged, up to where the '
        'controls stop riding', (tester) async {
      final sheet = DraggableScrollableController();
      addTearDown(sheet.dispose);
      await _pump(
        tester,
        MapFirstPage(
          appBar: AppBar(title: const Text('Map')),
          map: _map,
          sheet: MapFirstSheet(
            controller: sheet,
            initialSize: 0.2,
            minSize: 0.2,
            slivers: const [SliverToBoxAdapter(child: Text('row'))],
          ),
        ),
      );
      final height = tester.getRect(find.byKey(const ValueKey('map'))).height;
      expect(chromeOf(tester).bottom, closeTo(0.2 * height, 0.01));
      expect(chromeOf(tester).left, 0);
      sheet.jumpTo(0.5);
      await tester.pump();
      expect(chromeOf(tester).bottom, closeTo(0.5 * height, 0.01));
      sheet.jumpTo(0.8);
      await tester.pump();
      expect(chromeOf(tester).bottom, closeTo(0.6 * height, 0.01),
          reason: 'above 0.6 the sheet has the page and covers the chrome');
    });

    testWidgets('landscape: the side bar the map is drawn under',
        (tester) async {
      await _pump(
        tester,
        MapFirstPage(
          appBar: AppBar(title: const Text('Map')),
          map: _map,
          panel: const Text('panel'),
        ),
        size: const Size(640, 320),
        inset: const FakeViewPadding(left: _bar),
      );
      expect(chromeOf(tester), const EdgeInsets.only(left: _bar));
    });

    testWidgets('outside a map-first page, none', (tester) async {
      await _pump(tester, const Scaffold(body: _map));
      expect(chromeOf(tester), EdgeInsets.zero);
    });
  });

  // Look around threw its map away when the courses landed: the map had one
  // wrapper without a sheet and another with one.
  testWidgets('a sheet arriving late keeps the same map', (tester) async {
    _Counted.inits = 0;
    Widget page({required bool sheet}) => MaterialApp(
          home: MapFirstPage(
            appBar: AppBar(),
            map: const _Counted(),
            sheet: sheet ? const MapFirstSheet(slivers: []) : null,
          ),
        );
    await tester.pumpWidget(page(sheet: false));
    await tester.pumpWidget(page(sheet: true));
    await tester.pump();
    await tester.pumpWidget(page(sheet: false));
    expect(_Counted.inits, 1);
  });

  group('MapSheetController', () {
    late MapSheetController sheet;
    Future<void> pump(WidgetTester tester) async {
      sheet = MapSheetController();
      addTearDown(sheet.dispose);
      await tester.pumpWidget(MaterialApp(
        home: MapFirstPage(
          appBar: AppBar(),
          map: const SizedBox.expand(),
          sheet: MapFirstSheet(
            controller: sheet,
            initialSize: 0.2,
            minSize: 0.2,
            slivers: [SliverList.list(children: const [SizedBox(height: 900)])],
          ),
        ),
      ));
    }

    testWidgets('covers where it is going, and settles back', (tester) async {
      await pump(tester);
      final before = sheet.coveredPx;
      sheet.raiseTo(0.5, reduceMotion: false);
      expect(sheet.coveredPx, closeTo(before * 2.5, 0.5),
          reason: 'a frame made with the pick clears the raised sheet');
      await tester.pumpAndSettle();
      expect(sheet.size, closeTo(0.5, 0.001));
      sheet.settle(reduceMotion: false);
      await tester.pumpAndSettle();
      expect(sheet.size, closeTo(0.2, 0.001));
    });

    group('beside the map', () {
      const upright = Size(390, 844);
      const turned = Size(844, 390);

      Future<void> show(
        WidgetTester tester,
        Size size, {
        TextDirection direction = TextDirection.ltr,
        double keyboard = 0,
      }) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        tester.view.viewInsets = FakeViewPadding(bottom: keyboard);
        addTearDown(tester.view.reset);
        await tester.pumpWidget(MaterialApp(
          home: Directionality(
            textDirection: direction,
            child: MapFirstPage(
              appBar: AppBar(),
              map: const ColoredBox(
                  key: ValueKey('map'), color: Color(0xFF00FF00)),
              sheet: MapFirstSheet(
                controller: sheet,
                initialSize: 0.2,
                minSize: 0.2,
                sideWidth: (map) =>
                    map.maxWidth > map.maxHeight && map.maxHeight < 480
                        ? map.maxWidth / 2
                        : 0,
                slivers: [
                  SliverList.list(children: [
                    for (var i = 0; i < 40; i++)
                      SizedBox(height: 40, child: Text('row $i')),
                  ]),
                ],
              ),
            ),
          ),
        ));
        await tester.pump();
      }

      setUp(() => sheet = MapSheetController());
      tearDown(() => sheet.dispose());

      testWidgets('it covers nothing of the foot, and a raise shows the top '
          'of the list', (tester) async {
        await show(tester, turned);
        expect(sheet.beside, isTrue);
        await tester.drag(find.text('row 2'), const Offset(0, -400));
        await tester.pump();
        expect(find.text('row 0').hitTestable(), findsNothing);
        sheet.raiseTo(0.5, reduceMotion: true);
        await tester.pump();
        expect(sheet.coveredPx, 0);
        expect(find.text('row 0').hitTestable(), findsOneWidget);
      });

      testWidgets('right to left it stands at the right, the map in the rest',
          (tester) async {
        await show(tester, turned, direction: TextDirection.rtl);
        final map = tester.getRect(find.byKey(const ValueKey('map')));
        expect((map.left, map.right), (0, 422 + AppRadius.xl));
      });

      testWidgets('a raised sheet turned on its side and back opens raised, '
          'and settles to its rest', (tester) async {
        await show(tester, upright);
        sheet.raiseTo(0.5, reduceMotion: false);
        // Turned before the raise has finished.
        await tester.pump(const Duration(milliseconds: 40));
        await show(tester, turned);
        expect(sheet.coveredPx, 0);
        await show(tester, upright);
        expect(sheet.size, closeTo(0.5, 0.001));
        sheet.settle(reduceMotion: true);
        await tester.pump();
        expect(sheet.size, closeTo(0.2, 0.001));
      });

      testWidgets('one raised while beside opens raised over the foot; one '
          'settled there, or lowered by hand before, does not', (tester) async {
        await show(tester, turned);
        sheet.raiseTo(0.5, reduceMotion: true);
        await show(tester, upright);
        expect(sheet.size, closeTo(0.5, 0.001));

        await show(tester, turned);
        sheet.settle(reduceMotion: true);
        await show(tester, upright);
        expect(sheet.size, closeTo(0.2, 0.001));

        sheet.raiseTo(0.5, reduceMotion: true);
        sheet.jumpTo(0.2);
        await show(tester, turned);
        await show(tester, upright);
        expect(sheet.size, closeTo(0.2, 0.001));
      });

      testWidgets('a keyboard over a tablet\'s map does not turn the sheet',
          (tester) async {
        await show(tester, const Size(1280, 800));
        expect(sheet.beside, isFalse);
        await show(tester, const Size(1280, 800), keyboard: 400);
        expect(sheet.beside, isFalse);
      });
    });

    testWidgets('a sheet the reader has moved since stays', (tester) async {
      await pump(tester);
      sheet.raiseTo(0.5, reduceMotion: true);
      await tester.pump();
      sheet.jumpTo(0.7);
      await tester.pump();
      sheet.settle(reduceMotion: true);
      await tester.pump();
      expect(sheet.size, closeTo(0.7, 0.001));
    });
  });
}

class _Counted extends StatefulWidget {
  const _Counted();
  static int inits = 0;
  @override
  State<_Counted> createState() => _CountedState();
}

class _CountedState extends State<_Counted> {
  @override
  void initState() {
    super.initState();
    _Counted.inits++;
  }

  @override
  Widget build(BuildContext context) => const SizedBox.expand();
}
