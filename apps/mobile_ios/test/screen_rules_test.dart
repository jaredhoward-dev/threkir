import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ui_kit/ui_kit.dart';

import 'screen_rules.dart';

class _FakeMap extends StatelessWidget {
  final bool ownControls;

  const _FakeMap({this.ownControls = false});

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        const Positioned.fill(child: ColoredBox(color: Color(0xFFB0C4B1))),
        if (ownControls)
          Positioned(
            right: 8,
            top: 8,
            child: Column(
              children: [
                IconButton(
                  onPressed: () {},
                  icon: const Icon(Icons.my_location),
                ),
                FloatingActionButton.small(
                  heroTag: null,
                  onPressed: () {},
                  child: const Icon(Icons.layers),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

const double _mapHeight = 240;

Future<void> _pumpPage(
  WidgetTester tester, {
  bool ownControls = false,
  List<Widget> overMap = const [],
  List<Widget> appBarActions = const [],
  List<Widget> belowMap = const [],
}) async {
  tester.view.physicalSize = const Size(400, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
    theme: AppTheme.light,
    home: Scaffold(
      appBar: AppBar(title: const Text('Page'), actions: appBarActions),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            height: _mapHeight,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                Positioned.fill(child: _FakeMap(ownControls: ownControls)),
                ...overMap,
              ],
            ),
          ),
          ...belowMap,
        ],
      ),
    ),
  ));
}

final Finder _map = find.byType(_FakeMap);

void main() {
  group('pageControlsOver', () {
    testWidgets('reports a labelled button floating over the map',
        (tester) async {
      final button = FilledButton(onPressed: () {}, child: const Text('Start'));
      await _pumpPage(tester,
          overMap: [Positioned(left: 16, bottom: 16, child: button)]);
      final over = pageControlsOver(tester, _map);
      expect(over, hasLength(1));
      expect(over.single, same(button));
    });

    testWidgets('reports an icon button, a floating action button and a chip',
        (tester) async {
      await _pumpPage(tester, overMap: [
        Positioned(
          left: 8,
          top: 8,
          child: IconButton(onPressed: () {}, icon: const Icon(Icons.close)),
        ),
        Positioned(
          right: 8,
          bottom: 8,
          child: FloatingActionButton(
            heroTag: null,
            onPressed: () {},
            child: const Icon(Icons.add),
          ),
        ),
        Positioned(
          left: 8,
          bottom: 8,
          child: ActionChip(label: const Text('Filters'), onPressed: () {}),
        ),
      ]);
      final over = pageControlsOver(tester, _map);
      expect(over, contains(isA<IconButton>()));
      expect(over, contains(isA<FloatingActionButton>()));
      expect(over, contains(isA<RawChip>()));
    });

    testWidgets('reports a button that only straddles the map\'s edge',
        (tester) async {
      await _pumpPage(tester, overMap: [
        Positioned(
          left: 16,
          top: _mapHeight - 10,
          child: OutlinedButton(onPressed: () {}, child: const Text('Share')),
        ),
      ]);
      final rect = tester.getRect(find.byType(OutlinedButton));
      final map = tester.getRect(_map);
      expect(rect.top, lessThan(map.bottom));
      expect(rect.bottom, greaterThan(map.bottom));
      expect(pageControlsOver(tester, _map), [isA<OutlinedButton>()]);
    });

    testWidgets('reports nothing for controls in the app bar and below the map',
        (tester) async {
      await _pumpPage(
        tester,
        appBarActions: [
          IconButton(onPressed: () {}, icon: const Icon(Icons.more_vert)),
        ],
        belowMap: [
          FilledButton(onPressed: () {}, child: const Text('Start')),
          OutlinedButton(onPressed: () {}, child: const Text('Share')),
          TextButton(onPressed: () {}, child: const Text('Rematch')),
          ActionChip(label: const Text('Trail'), onPressed: () {}),
        ],
      );
      expect(
          tester.getRect(find.byType(FilledButton)).top,
          greaterThanOrEqualTo(tester.getRect(_map).bottom),
          reason: 'the first control starts where the map ends');
      expect(find.byType(IconButton), findsOneWidget);
      expect(pageControlsOver(tester, _map), isEmpty);
    });

    testWidgets('leaves out the map\'s own controls', (tester) async {
      await _pumpPage(tester, ownControls: true);
      expect(find.descendant(of: _map, matching: find.byType(IconButton)),
          findsOneWidget);
      expect(
          find.descendant(
              of: _map, matching: find.byType(FloatingActionButton)),
          findsOneWidget);
      expect(pageControlsOver(tester, _map), isEmpty);
    });

    testWidgets('reports a page control beside the map\'s own controls',
        (tester) async {
      final button = TextButton(onPressed: () {}, child: const Text('Edit'));
      await _pumpPage(tester,
          ownControls: true,
          overMap: [Positioned(left: 16, top: 16, child: button)]);
      final over = pageControlsOver(tester, _map);
      expect(over, hasLength(1));
      expect(over.single, same(button));
    });
  });

  group('controlsOnMapBesidesTheStack', () {
    testWidgets('reports what a map draws that is not a round stack button',
        (tester) async {
      await _pumpPage(tester, ownControls: true);
      final on = controlsOnMapBesidesTheStack(tester, _map);
      expect(on, contains(isA<IconButton>()));
      expect(on, contains(isA<FloatingActionButton>()));
    });

    testWidgets('reports a labelled chip and leaves the round stack out',
        (tester) async {
      const map = ValueKey('map');
      await tester.pumpWidget(MaterialApp(
        theme: AppTheme.light,
        home: Scaffold(
          body: Stack(
            key: map,
            children: [
              Positioned(
                right: 16,
                bottom: 16,
                child: MapRoundButton(
                  icon: Icons.add,
                  label: 'Zoom in',
                  onPressed: () {},
                ),
              ),
              Positioned(
                left: 16,
                top: 16,
                child: ActionChip(
                    label: const Text('Look around'), onPressed: () {}),
              ),
            ],
          ),
        ),
      ));
      expect(find.byType(MapRoundButton), findsOneWidget);
      expect(controlsOnMapBesidesTheStack(tester, find.byKey(map)),
          [isA<RawChip>()]);
    });
  });

  group('filledPrimaries', () {
    testWidgets('leaves out a filled button in a dialog', (tester) async {
      await _pumpPage(tester);
      final context = tester.element(_map);
      showDialog<void>(
        context: context,
        builder: (_) => AlertDialog(
          content: const Text('Delete this run?'),
          actions: [
            FilledButton(onPressed: () {}, child: const Text('Delete')),
          ],
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(FilledButton), findsOneWidget);
      expect(filledPrimaries(tester), isEmpty);
    });

    for (final (name, theme) in [
      ('light', AppTheme.light),
      ('dark', AppTheme.dark),
    ]) {
      testWidgets('counts a plain filled button and never a tonal one, '
          'enabled or disabled ($name)', (tester) async {
        final enabled =
            FilledButton(onPressed: () {}, child: const Text('Start'));
        const disabled = FilledButton(onPressed: null, child: Text('Save'));
        await tester.pumpWidget(MaterialApp(
          theme: theme,
          home: Scaffold(
            body: Column(
              children: [
                enabled,
                disabled,
                FilledButton.tonal(
                    onPressed: () {}, child: const Text('Share')),
                const FilledButton.tonal(
                    onPressed: null, child: Text('Export')),
              ],
            ),
          ),
        ));
        expect(find.byWidgetPredicate((w) => w is FilledButton),
            findsNWidgets(4));
        expect(filledPrimaries(tester), [same(enabled), same(disabled)]);
      });
    }

    testWidgets('leaves out a filled button in a bottom sheet',
        (tester) async {
      await _pumpPage(tester);
      final context = tester.element(_map);
      showModalBottomSheet<void>(
        context: context,
        builder: (_) => Padding(
          padding: const EdgeInsets.all(16),
          child: FilledButton(onPressed: () {}, child: const Text('Save')),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(FilledButton), findsOneWidget);
      expect(filledPrimaries(tester), isEmpty);
    });
  });
}
