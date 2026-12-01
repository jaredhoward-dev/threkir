import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ui_kit/ui_kit.dart';

Future<void> _pump(WidgetTester tester, Widget child) => tester.pumpWidget(
      MaterialApp(home: Scaffold(body: child)),
    );

void main() {
  testWidgets('renders icon, title, body, and CTA', (tester) async {
    var taps = 0;
    await _pump(
      tester,
      EmptyState(
        icon: Icons.fitness_center,
        title: 'No workouts yet',
        body: 'Log your first session to see it here.',
        ctaLabel: 'Log workout',
        onCta: () => taps++,
      ),
    );
    expect(find.byIcon(Icons.fitness_center), findsOneWidget);
    expect(find.text('No workouts yet'), findsOneWidget);
    expect(find.text('Log your first session to see it here.'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, 'Log workout'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Log workout'));
    expect(taps, 1);
  });

  testWidgets('uses ErrorState proportions: icon 48, padding 32, '
      'titleMedium + bodySmall', (tester) async {
    await _pump(
      tester,
      const EmptyState(
        icon: Icons.restaurant,
        title: 'Nothing logged',
        body: 'Meals appear here.',
      ),
    );
    final context = tester.element(find.text('Nothing logged'));
    final theme = Theme.of(context);
    expect(tester.widget<Icon>(find.byIcon(Icons.restaurant)).size, 48);
    final padding = tester.widget<Padding>(
      find.ancestor(of: find.text('Nothing logged'),
          matching: find.byType(Padding)).first,
    );
    expect(padding.padding, const EdgeInsets.all(32));
    expect(tester.widget<Text>(find.text('Nothing logged')).style,
        theme.textTheme.titleMedium);
    expect(tester.widget<Text>(find.text('Meals appear here.')).style?.fontSize,
        theme.textTheme.bodySmall?.fontSize);
  });

  testWidgets('renders a footer below the CTA', (tester) async {
    await _pump(
      tester,
      EmptyState(
        icon: Icons.calendar_month,
        title: 'No plans yet',
        ctaLabel: 'New plan',
        onCta: () {},
        footer: const Text('Or start from a built-in plan'),
      ),
    );
    final cta = tester.getBottomLeft(find.widgetWithText(FilledButton, 'New plan'));
    final footer = tester.getTopLeft(find.text('Or start from a built-in plan'));
    expect(footer.dy, greaterThan(cta.dy));
  });

  testWidgets('omits body and CTA when not provided', (tester) async {
    await _pump(
      tester,
      const EmptyState(icon: Icons.flag_outlined, title: 'No races'),
    );
    expect(find.text('No races'), findsOneWidget);
    expect(find.byType(FilledButton), findsNothing);
    expect(find.byType(TextButton), findsNothing);
  });

  testWidgets('fills and centres under bounded height, scrollable for '
      'pull-to-refresh hosts', (tester) async {
    await _pump(
      tester,
      const EmptyState(icon: Icons.flag_outlined, title: 'Centred'),
    );
    expect(find.byType(SingleChildScrollView), findsOneWidget);
    final surface = tester.getRect(find.byType(EmptyState));
    final title = tester.getCenter(find.text('Centred'));
    expect((title.dy - surface.center.dy).abs(), lessThan(40));
  });

  testWidgets('renders without an inner scrollable under unbounded height',
      (tester) async {
    await _pump(
      tester,
      ListView(
        children: const [
          SizedBox(height: 100),
          EmptyState(icon: Icons.restaurant, title: 'Inline empty'),
        ],
      ),
    );
    expect(find.text('Inline empty'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(EmptyState),
        matching: find.byType(SingleChildScrollView),
      ),
      findsNothing,
    );
  });

  testWidgets('secondary actions sit under the CTA as text buttons, '
      'each wired to its own callback', (tester) async {
    final taps = <String>[];
    await _pump(
      tester,
      EmptyState(
        icon: Icons.directions_run,
        title: 'Welcome',
        ctaLabel: 'Record a run',
        onCta: () => taps.add('record'),
        secondaryActions: [
          EmptyStateAction(
              label: 'Import', icon: Icons.upload, onPressed: () => taps.add('import')),
          EmptyStateAction(
              label: 'Plan', icon: Icons.event, onPressed: () => taps.add('plan')),
        ],
      ),
    );
    expect(find.widgetWithText(FilledButton, 'Record a run'), findsOneWidget);
    expect(find.widgetWithText(TextButton, 'Import'), findsOneWidget);
    expect(find.widgetWithText(TextButton, 'Plan'), findsOneWidget);
    expect(tester.getTopLeft(find.text('Import')).dy,
        greaterThan(tester.getBottomLeft(find.text('Record a run')).dy));
    await tester.tap(find.text('Import'));
    await tester.tap(find.text('Plan'));
    await tester.tap(find.text('Record a run'));
    expect(taps, ['import', 'plan', 'record']);
  });

  testWidgets('inline is one short row with a small icon and no scrollable, '
      'even under bounded height', (tester) async {
    var taps = 0;
    await _pump(
      tester,
      Column(
        children: [
          EmptyState.inline(
            icon: Icons.emoji_events_outlined,
            title: 'No challenges joined',
            ctaLabel: 'Browse',
            onCta: () => taps++,
          ),
        ],
      ),
    );
    expect(tester.widget<Icon>(find.byIcon(Icons.emoji_events_outlined)).size, 20);
    expect(
      find.descendant(
          of: find.byType(EmptyState),
          matching: find.byType(SingleChildScrollView)),
      findsNothing,
    );
    expect(tester.getSize(find.byType(EmptyState)).height, lessThan(80));
    final context = tester.element(find.text('No challenges joined'));
    expect(tester.widget<Text>(find.text('No challenges joined')).style?.fontSize,
        Theme.of(context).textTheme.bodyMedium?.fontSize);
    await tester.tap(find.widgetWithText(TextButton, 'Browse'));
    expect(taps, 1);
  });

  testWidgets('inline wraps its action under long copy at 2x text on a '
      '320 dp row instead of overflowing', (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      home: MediaQuery(
        data: const MediaQueryData(
            size: Size(320, 640), textScaler: TextScaler.linear(2)),
        child: Scaffold(
          body: Column(children: [
            EmptyState.inline(
              icon: Icons.near_me,
              title: 'Aucun coureur à proximité pour le moment',
              body: 'Activez la découverte dans les paramètres.',
              ctaLabel: 'Paramètres',
              onCta: () {},
            ),
          ]),
        ),
      ),
    ));
    expect(tester.takeException(), isNull);
    expect(tester.getTopLeft(find.text('Paramètres')).dy,
        greaterThan(tester.getTopLeft(find.textContaining('Aucun')).dy));
  });

  testWidgets('ctaKey and an action key land on the drawn buttons',
      (tester) async {
    await _pump(
      tester,
      EmptyState(
        icon: Icons.directions_run,
        title: 'Welcome',
        ctaLabel: 'Record a run',
        onCta: () {},
        ctaKey: const Key('cta'),
        secondaryActions: [
          EmptyStateAction(
              key: const Key('import'),
              label: 'Import',
              icon: Icons.upload,
              onPressed: () {}),
        ],
      ),
    );
    expect(tester.widget(find.byKey(const Key('cta'))), isA<FilledButton>());
    expect(tester.widget(find.byKey(const Key('import'))), isA<TextButton>());
  });

  testWidgets('inline ctaKey lands on its text button', (tester) async {
    await _pump(
      tester,
      EmptyState.inline(
        icon: Icons.search_off,
        title: 'No matches',
        ctaLabel: 'Clear',
        onCta: () {},
        ctaKey: const Key('clear'),
      ),
    );
    expect(tester.widget(find.byKey(const Key('clear'))), isA<TextButton>());
  });
}
