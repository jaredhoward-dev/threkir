import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ui_kit/ui_kit.dart';

const _size = Size(360, 720);
const _map = ColoredBox(key: ValueKey('map'), color: Colors.green);

Future<void> _pump(WidgetTester tester, Widget page,
    {double textScale = 1}) async {
  tester.view.physicalSize = _size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
    theme: AppTheme.light,
    home: MediaQuery.withClampedTextScaling(
      minScaleFactor: textScale,
      maxScaleFactor: textScale,
      child: Scaffold(body: page),
    ),
  ));
  await tester.pump();
}

MapBrowsePage _page({
  String query = '',
  int filtersCount = 0,
  Widget? card,
  Widget? leading,
  List<String> rows = const ['Oak loop', 'Birch park'],
  VoidCallback? onSearch,
  VoidCallback? onFilters,
  FutureOr<void> Function()? onLocate,
  VoidCallback? onClearQuery,
}) =>
    MapBrowsePage(
      map: _map,
      leading: leading,
      query: query,
      searchLabel: 'Search routes',
      layerSummary: 'Routes · Park courses',
      onSearch: onSearch ?? () {},
      clearQueryLabel: onClearQuery == null ? null : 'Clear search',
      onClearQuery: onClearQuery,
      filtersLabel: 'Filters',
      filtersCount: filtersCount,
      onFilters: onFilters ?? () {},
      locateLabel: 'My location',
      onLocate: onLocate ?? () {},
      zoomInLabel: 'Zoom in',
      onZoomIn: () {},
      zoomOutLabel: 'Zoom out',
      onZoomOut: () {},
      searchKey: const ValueKey('explore-search'),
      filtersKey: const ValueKey('explore-filters'),
      locateKey: const ValueKey('explore-locate'),
      sheet: MapBrowseSheet(
        countLabel: '${rows.length} in view',
        card: card,
        slivers: [
          SliverList.list(children: [for (final r in rows) ListTile(title: Text(r))]),
        ],
      ),
    );

void main() {
  testWidgets(
      'the search bar names the layers on, the Filters badge counts, and the '
      'controls float on the map\'s top edge', (tester) async {
    var searched = 0;
    var filtered = 0;
    var located = 0;
    await _pump(
      tester,
      _page(
        filtersCount: 2,
        leading: const ColoredBox(
            key: ValueKey('routes-view-menu'),
            color: Colors.red,
            child: SizedBox(width: 48, height: 48)),
        onSearch: () => searched++,
        onFilters: () => filtered++,
        onLocate: () => located++,
      ),
    );
    expect(find.byType(MapFirstPage), findsOneWidget);
    expect(find.text('Search routes'), findsOneWidget);
    expect(find.text('Routes · Park courses'), findsOneWidget,
        reason: 'on the bar only: the peek does not repeat it');
    expect(find.text('2'), findsOneWidget, reason: 'the badge');
    expect(find.text('2 in view'), findsOneWidget);
    expect(find.byType(TextField), findsNothing);

    final map = tester.getRect(find.byKey(const ValueKey('map')));
    for (final key in ['routes-view-menu', 'explore-search', 'explore-filters']) {
      final r = tester.getRect(find.byKey(ValueKey(key)).hitTestable().first);
      expect(map.contains(r.center), isTrue, reason: key);
      expect(r.top - map.top, lessThan(64), reason: '$key on the top edge');
    }

    await tester.tap(find.byKey(const ValueKey('explore-search')));
    await tester.tap(find.byKey(const ValueKey('explore-filters')));
    await tester.tap(find.byKey(const ValueKey('explore-locate')));
    expect((searched, filtered, located), (1, 1, 1));
  });

  testWidgets('a query replaces the search label, and no badge shows at zero',
      (tester) async {
    await _pump(tester, _page(query: 'oak'));
    expect(find.text('oak'), findsOneWidget);
    expect(find.text('Search routes'), findsNothing);
    expect(find.text('0'), findsNothing);
  });

  testWidgets(
      'a bar holding a query ends in a clear button of its own, beside the '
      'search tap; with no query there is none', (tester) async {
    var searched = 0;
    var cleared = 0;
    await _pump(
      tester,
      _page(
        query: 'belle isle',
        onSearch: () => searched++,
        onClearQuery: () => cleared++,
      ),
    );
    final clear = find.byKey(const ValueKey('map-browse-clear'));
    expect(clear, findsOneWidget);
    expect(find.byTooltip('Clear search'), findsOneWidget);
    expect(tester.getSize(clear).width, greaterThanOrEqualTo(48));
    expect(tester.getSize(clear).height, greaterThanOrEqualTo(48));
    await tester.tap(clear);
    expect((searched, cleared), (0, 1));
    await tester.tap(find.byKey(const ValueKey('map-browse-query')));
    expect((searched, cleared), (1, 1));

    await _pump(tester, _page(onClearQuery: () => cleared++));
    expect(clear, findsNothing);
  });

  testWidgets('a selected card takes the sheet from the count and the list',
      (tester) async {
    await _pump(tester,
        _page(card: const Text('Oak loop card', key: ValueKey('card'))));
    expect(find.byKey(const ValueKey('card')), findsOneWidget);
    expect(find.text('2 in view'), findsNothing);
    expect(find.text('Birch park'), findsNothing);
  });

  testWidgets('at 2x on a narrow phone the bar still fits between the edges',
      (tester) async {
    await _pump(
      tester,
      _page(
        filtersCount: 3,
        leading: const ColoredBox(
            key: ValueKey('routes-view-menu'),
            color: Colors.red,
            child: SizedBox(width: 96, height: 48)),
      ),
      textScale: 2,
    );
    for (final key in ['routes-view-menu', 'explore-search', 'explore-filters']) {
      final r = tester.getRect(find.byKey(ValueKey(key)).hitTestable().first);
      expect(r.left, greaterThanOrEqualTo(0), reason: key);
      expect(r.right, lessThanOrEqualTo(_size.width), reason: key);
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('a leading widget that would crowd the search bar is capped, so '
      'the bar keeps its least width', (tester) async {
    await _pump(
      tester,
      _page(
        leading: const ColoredBox(
            key: ValueKey('routes-view-menu'),
            color: Colors.red,
            child: SizedBox(width: 400, height: 48)),
      ),
    );
    final menu = tester.getRect(find.byKey(const ValueKey('routes-view-menu')));
    final search = tester.getRect(find.byKey(const ValueKey('explore-search')));
    final filters = tester.getRect(find.byKey(const ValueKey('explore-filters')));
    final row = _size.width - 2 * AppInsets.gutter;
    expect(menu.width,
        closeTo(
            row -
                filters.width -
                AppSpace.sm -
                AppSpace.xs -
                MapBrowsePage.minSearchWidth,
            1));
    expect(filters.left - search.right, AppSpace.sm,
        reason: 'the bar and Filters never touch');
    expect(search.width, closeTo(MapBrowsePage.minSearchWidth, 1));
    expect(filters.right, lessThanOrEqualTo(_size.width));
    expect(tester.takeException(), isNull);
  });

  // The peek was 18% of the map with the nav bar taken out of it, so its
  // text was cut on a small phone, at larger text and in landscape.
  for (final (size, bar) in const [
    (Size(360, 780), 48.0),
    (Size(360, 640), 48.0),
    (Size(412, 915), 48.0),
    (Size(412, 915), 0.0),
    (Size(800, 360), 0.0),
  ]) {
    for (final scale in const [1.0, 1.3, 2.0]) {
      testWidgets(
          'the collapsed sheet shows its count whole above a $bar dp bar '
          'at ${size.width}x${size.height}, text $scale', (tester) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        tester.view.viewPadding = FakeViewPadding(bottom: bar);
        tester.view.padding = FakeViewPadding(bottom: bar);
        addTearDown(tester.view.reset);
        await tester.pumpWidget(MaterialApp(
          theme: AppTheme.light,
          home: MediaQuery.withClampedTextScaling(
            minScaleFactor: scale,
            maxScaleFactor: scale,
            child: Scaffold(body: _page()),
          ),
        ));
        await tester.pump();
        await tester.pump();
        final sheet = find.byKey(const ValueKey('map-first-sheet'));
        expect(
            find.descendant(
                of: sheet, matching: find.text('Routes · Park courses')),
            findsNothing,
            reason: 'the search bar names the layers');
        final count =
            find.descendant(of: sheet, matching: find.text('2 in view'));
        final gap = size.height - bar - tester.getRect(count).bottom;
        expect(gap, inInclusiveRange(12, 24),
            reason: 'clear of the bar, with no dead space');
        final locate = find.byKey(const ValueKey('explore-locate'));
        if (locate.hitTestable().evaluate().isNotEmpty) {
          expect(tester.getRect(locate).bottom,
              lessThan(tester.getRect(find.text('2 in view')).top));
        }
        expect(tester.takeException(), isNull);
      });
    }
  }

  testWidgets('Locate spins and takes no second tap until it answers; Filters, '
      'which opens a sheet, never does', (tester) async {
    final fix = Completer<void>();
    final sheet = Completer<void>();
    var locates = 0;
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light,
      home: Scaffold(
        body: _page(
          onLocate: () {
            locates++;
            return fix.future;
          },
          onFilters: () => sheet.future,
        ),
      ),
    ));
    await tester.pump();
    final busy = find.byKey(const ValueKey('map-round-button-busy'));
    await tester.tap(find.byKey(const ValueKey('explore-filters')));
    await tester.pump();
    expect(busy, findsNothing);

    final locate = find.byKey(const ValueKey('explore-locate'));
    await tester.tap(locate);
    await tester.pump();
    expect(find.descendant(of: locate, matching: busy), findsOneWidget);
    await tester.tap(locate, warnIfMissed: false);
    expect(locates, 1);

    fix.complete();
    await tester.pump();
    await tester.pump();
    expect(busy, findsNothing);
    await tester.tap(locate);
    expect(locates, 2);
  });

  testWidgets('MapLayersSection flips one layer at a time', (tester) async {
    final changes = <(String, bool)>[];
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light,
      home: Scaffold(
        body: MapLayersSection(
          title: 'Layers',
          layers: const [
            MapLayerSwitch(id: 'routes', label: 'Routes', on: true),
            MapLayerSwitch(id: 'heat', label: 'Heat', on: false),
          ],
          onChanged: (id, on) => changes.add((id, on)),
        ),
      ),
    ));
    await tester.tap(find.byKey(const ValueKey('map-layer-heat')));
    await tester.tap(find.byKey(const ValueKey('map-layer-routes')));
    expect(changes, [('heat', true), ('routes', false)]);
    expect(find.text('Layers'), findsOneWidget);
  });

  testWidgets("a layer's switch carries its colour as a dot and its one-line "
      'note under the label', (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light,
      home: Scaffold(
        body: MapLayersSection(
          title: 'Layers',
          layers: const [
            MapLayerSwitch(
              id: 'races',
              label: 'Races',
              on: true,
              note: 'Upcoming races with a location',
              colour: Color(0xFF6D28D9),
            ),
            MapLayerSwitch(id: 'heat', label: 'Heat', on: false),
          ],
          onChanged: (_, _) {},
        ),
      ),
    ));
    expect(find.text('Races'), findsOneWidget);
    expect(find.text('Upcoming races with a location'), findsOneWidget);
    final dot = tester.widget<Container>(
        find.byKey(const ValueKey('map-layer-colour-races')));
    expect((dot.decoration! as BoxDecoration).color, const Color(0xFF6D28D9));
    expect(find.byKey(const ValueKey('map-layer-colour-heat')), findsNothing);
  });

  testWidgets('ReaderPlaceDot is a fixed-size blue dot in a halo, whatever the '
      'text scale', (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light,
      home: MediaQuery.withClampedTextScaling(
        minScaleFactor: 2,
        maxScaleFactor: 2,
        child: const Scaffold(
          body: Center(child: ReaderPlaceDot(key: ValueKey('reader'))),
        ),
      ),
    ));
    final halo = tester.getSize(find.byKey(const ValueKey('reader')));
    expect(halo, const Size(24, 24));
    final dot = tester.widget<Container>(find.descendant(
        of: find.byKey(const ValueKey('reader')), matching: find.byType(Container)));
    expect(dot.constraints?.maxWidth, 14);
    expect((dot.decoration as BoxDecoration).color, ReaderPlaceDot.dotColour);
    expect((dot.decoration as BoxDecoration).shape, BoxShape.circle);
  });

  testWidgets('a MapRoundButton\'s count covers no more of its icon at large '
      'text, and the button stays 48 dp', (tester) async {
    Future<double> covered(double scale) async {
      await _pump(
        tester,
        Center(
          child: MapRoundButton(
            icon: Icons.tune,
            label: 'Filters',
            count: 12,
            onPressed: () {},
          ),
        ),
        textScale: scale,
      );
      expect(tester.getSize(find.byType(MapRoundButton)), const Size(48, 48));
      final pill = tester.getRect(find
          .ancestor(of: find.text('12'), matching: find.byType(Container))
          .first);
      return pill.bottom - tester.getRect(find.byIcon(Icons.tune)).top;
    }

    final ordinary = await covered(1);
    for (final scale in [1.3, 2.0, 3.0]) {
      expect(await covered(scale), lessThanOrEqualTo(ordinary + 1),
          reason: '${scale}x');
    }
  });

  testWidgets('a MapRoundButton given selected is a toggle: toggled state for '
      'a screen reader, the selected icon when on, still 48 dp', (tester) async {
    Future<void> pump({required bool? selected}) => tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light,
            home: Scaffold(
              body: Center(
                child: MapRoundButton(
                  key: const ValueKey('toggle'),
                  icon: Icons.explore,
                  selectedIcon: Icons.navigation,
                  label: 'Heading up',
                  selected: selected,
                  onPressed: () {},
                ),
              ),
            ),
          ),
        );
    final handle = tester.ensureSemantics();

    await pump(selected: true);
    expect(find.byIcon(Icons.navigation), findsOneWidget);
    expect(find.byIcon(Icons.explore), findsNothing);
    expect(tester.getSemantics(find.byKey(const ValueKey('toggle'))),
        containsSemantics(
            hasToggledState: true,
            isToggled: true,
            isButton: true,
            tooltip: 'Heading up'));
    expect(tester.getSize(find.byType(IconButton)).height,
        greaterThanOrEqualTo(48));

    await pump(selected: false);
    expect(find.byIcon(Icons.explore), findsOneWidget);
    expect(tester.getSemantics(find.byKey(const ValueKey('toggle'))),
        containsSemantics(hasToggledState: true, isToggled: false));

    await pump(selected: null);
    expect(tester.getSemantics(find.byKey(const ValueKey('toggle'))),
        isNot(containsSemantics(hasToggledState: true)));
    handle.dispose();
  });
}
