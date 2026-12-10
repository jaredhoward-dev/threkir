import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ui_kit/ui_kit.dart';

/// The shared overflow menu (issue #1561): one or two actions are labelled
/// buttons, a real menu's rows carry a tinted icon tile and a line saying
/// what each does, destructive rows sit last, and the ⋮ stays highlighted
/// while its menu is open.
void main() {
  AppBarAction action(
    String label, {
    String? description,
    bool destructive = false,
    bool menuOnly = false,
    VoidCallback? onPressed,
  }) =>
      AppBarAction(
        key: Key('a-$label'),
        icon: const Icon(Icons.add),
        label: label,
        description: description,
        destructive: destructive,
        menuOnly: menuOnly,
        onPressed: onPressed ?? () {},
      );

  group('fitsAsLabelledButtons', () {
    test('one plain action fits', () {
      expect(fitsAsLabelledButtons([action('a')]), isTrue);
    });

    test('none, two, a destructive or a menu-only action do not', () {
      expect(fitsAsLabelledButtons(const []), isFalse);
      expect(fitsAsLabelledButtons([action('a'), action('b')]), isFalse,
          reason: 'two go behind the three dots, as on Today');
      expect(fitsAsLabelledButtons([action('a', destructive: true)]),
          isFalse,
          reason: 'a destructive action is never a visible button');
      expect(fitsAsLabelledButtons([action('a', menuOnly: true)]), isFalse);
    });
  });

  test('a menu puts destructive actions last, in the order given otherwise',
      () {
    final ordered = appMenuOrder([
      action('Delete', destructive: true),
      action('Rename'),
      action('Report', destructive: true),
      action('Share'),
    ]);
    expect([for (final a in ordered) a.label],
        ['Rename', 'Share', 'Delete', 'Report']);
  });

  Widget host(Widget child, {double width = 400, double textScale = 1}) =>
      MaterialApp(
        theme: AppTheme.light,
        home: MediaQuery(
          data: MediaQueryData(
            size: Size(width, 640),
            textScaler: TextScaler.linear(textScale),
          ),
          child: Scaffold(
            appBar: AppBar(actions: [child]),
            body: const SizedBox(),
          ),
        ),
      );

  testWidgets('each row shows its label, its description and an icon tile',
      (tester) async {
    await tester.pumpWidget(host(AppMenuButton(
      key: const Key('more'),
      actions: [
        action('Add past run', description: 'A run you did without the app'),
        action('Import runs', description: 'Strava, Garmin, Health or GPX'),
        action('Delete', destructive: true),
      ],
    )));
    await tester.tap(find.byKey(const Key('more')));
    await tester.pumpAndSettle();
    expect(find.text('A run you did without the app'), findsOneWidget);
    expect(find.text('Strava, Garmin, Health or GPX'), findsOneWidget);
    expect(find.byType(AppMenuRow), findsNWidgets(3));
    expect(find.byType(PopupMenuDivider), findsOneWidget,
        reason: 'the destructive row is set apart');
    final deleteTop = tester.getTopLeft(find.text('Delete')).dy;
    final importTop = tester.getTopLeft(find.text('Import runs')).dy;
    expect(deleteTop, greaterThan(importTop));

    final danger = AppTheme.light.extension<AppSemanticColors>()!.danger;
    final deleteText = tester.widget<Text>(find.text('Delete'));
    expect(deleteText.style?.color, danger);
  });

  testWidgets('picking a row runs its action and closes the menu',
      (tester) async {
    var picked = 0;
    await tester.pumpWidget(host(AppMenuButton(
      key: const Key('more'),
      actions: [
        action('One', onPressed: () => picked++),
        action('Two'),
        action('Three'),
      ],
    )));
    await tester.tap(find.byKey(const Key('more')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('a-One')));
    await tester.pumpAndSettle();
    expect(picked, 1);
    expect(find.byType(AppMenuRow), findsNothing);
  });

  testWidgets('the button is highlighted while its menu is open',
      (tester) async {
    await tester.pumpWidget(host(AppMenuButton(
      key: const Key('more'),
      actions: [action('One'), action('Two'), action('Three')],
    )));
    PopupMenuButton<int> button() =>
        tester.widget<PopupMenuButton<int>>(find.byType(PopupMenuButton<int>));
    expect(button().style, isNull);

    await tester.tap(find.byKey(const Key('more')));
    await tester.pumpAndSettle();
    expect(button().style, isNotNull);
    final primary = AppTheme.light.colorScheme.primary;
    expect(button().style!.side?.resolve({})?.color, primary);

    // Dismiss by tapping the barrier, inside the 800 x 600 test view.
    await tester.tapAt(const Offset(10, 300));
    await tester.pumpAndSettle();
    expect(find.byType(AppMenuRow), findsNothing);
    expect(button().style, isNull, reason: 'closing the menu lets it go');
  });

  testWidgets('a disabled action is a disabled row', (tester) async {
    await tester.pumpWidget(host(AppMenuButton(
      key: const Key('more'),
      actions: [
        AppBarAction(
          key: const Key('off'),
          icon: const Icon(Icons.add),
          label: 'Off',
          onPressed: null,
        ),
        action('Two'),
        action('Three'),
      ],
    )));
    await tester.tap(find.byKey(const Key('more')));
    await tester.pumpAndSettle();
    expect(
      tester.widget<PopupMenuItem<int>>(find.byKey(const Key('off'))).enabled,
      isFalse,
    );
  });

  testWidgets('a long row wraps on a 320 dp phone at twice the text size',
      (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(host(
      AppMenuButton(
        key: const Key('more'),
        actions: [
          action('Import runs from another app',
              description: 'Strava, Garmin, Health Connect or GPX files'),
          action('Add a run you did without the app'),
          action('Delete everything', destructive: true),
        ],
      ),
      width: 320,
      textScale: 2,
    ));
    await tester.tap(find.byKey(const Key('more')));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  group('labelledButtonsFit', () {
    Future<bool> fits(WidgetTester tester, List<AppBarAction> actions,
        {double width = 328, double textScale = 1}) async {
      late bool result;
      await tester.pumpWidget(MaterialApp(
        theme: AppTheme.light,
        home: MediaQuery(
          data: MediaQueryData(textScaler: TextScaler.linear(textScale)),
          child: Builder(builder: (context) {
            result = labelledButtonsFit(context, actions, width);
            return const SizedBox();
          }),
        ),
      ));
      return result;
    }

    testWidgets('one short label fits at normal text, two go to the menu',
        (tester) async {
      expect(await fits(tester, [action('Add')]), isTrue);
      expect(await fits(tester, [action('Add'), action('Import')]), isFalse);
    });

    testWidgets('a label that would wrap sends it to the menu',
        (tester) async {
      expect(
          await fits(tester, [
            action('Vergangenen Lauf hinzufügen und danach importieren'),
          ], width: 200),
          isFalse);
    });

    testWidgets('past the text-scale ceiling they go to the menu',
        (tester) async {
      expect(
          await fits(tester, [action('Add')],
              width: 600, textScale: LabelledActionButtons.maxTextScale + 0.5),
          isFalse);
    });

    testWidgets('a destructive action is never a button', (tester) async {
      expect(await fits(tester, [action('Delete', destructive: true)]),
          isFalse);
    });
  });

  group('LabelledActionButtons', () {
    testWidgets('two actions share the width as labelled buttons',
        (tester) async {
      var tapped = '';
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: LabelledActionButtons(actions: [
            action('Add past run', onPressed: () => tapped = 'add'),
            action('Import runs'),
          ]),
        ),
      ));
      expect(find.byType(OutlinedButton), findsNWidgets(2));
      final a = tester.getSize(find.byKey(const Key('a-Add past run')));
      final b = tester.getSize(find.byKey(const Key('a-Import runs')));
      expect(a.width, closeTo(b.width, 0.5));
      await tester.tap(find.byKey(const Key('a-Add past run')));
      expect(tapped, 'add');
    });

    testWidgets('labels wrap rather than overflow on a 320 dp phone at twice '
        'the text size', (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(
            size: Size(320, 640),
            textScaler: TextScaler.linear(2),
          ),
          child: Scaffold(
            body: LabelledActionButtons(actions: [
              action('Add past run from your memory'),
              action('Import runs from another app'),
            ]),
          ),
        ),
      ));
      expect(tester.takeException(), isNull);
    });
  });
}
