import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:ui_kit/ui_kit.dart' show AppTheme, ProgressBar;

import '../lib/l10n/gen/app_localizations.dart';
import '../lib/widgets/nutrition_day_picker.dart';
import 'app_font.dart';
import 'worst_case_layout.dart';

typedef _Range = ({String from, String to});

// 2026-12-22 is a Tuesday. English starts its weeks on Sunday, German on Monday.
final _now = DateTime(2026, 12, 22, 14);

class _Host extends StatefulWidget {
  const _Host({
    super.key,
    this.selected = '2026-12-22',
    this.latest,
    this.calories = const {},
    this.goal = 2000,
    this.now,
  });
  final String selected;
  final String? latest;
  final Map<String, int> calories;
  final int? goal;
  final DateTime? now;

  @override
  State<_Host> createState() => _HostState();
}

class _HostState extends State<_Host> {
  late String selected = widget.selected;
  late DateTime now = widget.now ?? _now;
  final picks = <String>[];
  final ranges = <_Range>[];

  void select(String iso) => setState(() => selected = iso);
  void tick(DateTime at) => setState(() => now = at);

  @override
  Widget build(BuildContext context) => NutritionDayPicker(
        selected: selected,
        now: now,
        latest: widget.latest,
        caloriesByDay: widget.calories,
        goal: widget.goal,
        onSelect: (iso) {
          picks.add(iso);
          select(iso);
        },
        // Rebuilds, as a host that loads the range does.
        onRangeShown: (range) => setState(() => ranges.add(range)),
      );
}

Widget _app(Widget body,
        {Locale locale = const Locale('en'), bool reduce = false}) =>
    MaterialApp(
      theme: AppTheme.light,
      locale: locale,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(disableAnimations: reduce),
        child: child!,
      ),
      home: Scaffold(body: body),
    );

_HostState _host(WidgetTester tester) => tester.state(find.byType(_Host));

Finder _day(String label) => find.byWidgetPredicate(
    (w) => w is Semantics && w.properties.label == label);

const _thisWeek = (from: '2026-12-20', to: '2026-12-26');
const _lastWeek = (from: '2026-12-13', to: '2026-12-19');

void main() {
  setUpAll(initializeDateFormatting);

  testWidgets('names the day and shows its week', (tester) async {
    await tester.pumpWidget(_app(const _Host()));
    await tester.pumpAndSettle();
    expect(find.text('Today, Dec 22'), findsOneWidget);
    expect(find.text('Today'), findsNothing);
    expect(find.text('Sun'), findsOneWidget);
    for (var d = 20; d <= 26; d++) {
      expect(find.text('$d'), findsOneWidget);
    }
    expect(_host(tester).ranges, [_thisWeek]);
  });

  testWidgets('weeks start on the day the locale starts them', (tester) async {
    await tester.pumpWidget(_app(const _Host(), locale: const Locale('de')));
    await tester.pumpAndSettle();
    expect(_host(tester).ranges, [(from: '2026-12-21', to: '2026-12-27')]);
  });

  testWidgets('picking a day selects it, and Today comes back',
      (tester) async {
    await tester.pumpWidget(_app(const _Host()));
    await tester.tap(find.text('21'));
    await tester.pumpAndSettle();
    expect(_host(tester).picks, ['2026-12-21']);
    expect(find.text('Mon, Dec 21'), findsOneWidget);
    await tester.tap(find.text('Today'));
    await tester.pumpAndSettle();
    expect(_host(tester).picks.last, '2026-12-22');
    expect(find.text('Today'), findsNothing);
  });

  testWidgets('days after the furthest one cannot be picked', (tester) async {
    await tester.pumpWidget(_app(const _Host(latest: '2026-12-23')));
    await tester.tap(find.text('24'));
    await tester.pump();
    expect(_host(tester).picks, isEmpty);
    await tester.tap(find.text('23'));
    await tester.pump();
    expect(_host(tester).picks, ['2026-12-23']);
  });

  testWidgets('a furthest day in the next week opens that week',
      (tester) async {
    await tester.pumpWidget(_app(_Host(
      selected: '2026-12-26',
      now: DateTime(2026, 12, 26, 9),
      latest: '2026-12-27',
    )));
    await tester.pumpAndSettle();
    expect(_host(tester).ranges, [_thisWeek]);
    await tester.fling(find.byType(PageView), const Offset(-300, 0), 1000);
    await tester.pumpAndSettle();
    await tester.tap(find.text('27'));
    await tester.pumpAndSettle();
    expect(_host(tester).picks, ['2026-12-27']);
  });

  testWidgets('sliding shows older weeks without changing the day',
      (tester) async {
    await tester.pumpWidget(_app(const _Host()));
    for (var i = 0; i < 60; i++) {
      await tester.fling(find.byType(PageView), const Offset(300, 0), 1000);
      await tester.pumpAndSettle();
    }
    final host = _host(tester);
    expect(host.ranges, hasLength(61));
    expect(host.ranges[1], _lastWeek);
    // Sixty weeks back crosses both clock changes and still starts on Sunday.
    expect(host.ranges.last, (from: '2025-10-26', to: '2025-11-01'));
    expect(host.picks, isEmpty);
    await tester.tap(find.text('Today'));
    await tester.pumpAndSettle();
    expect(host.ranges.last, _thisWeek);
  });

  testWidgets('a day chosen elsewhere slides its week in', (tester) async {
    await tester.pumpWidget(_app(const _Host()));
    await tester.pumpAndSettle();
    final host = _host(tester);
    host.select('2026-12-17');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(tester.binding.hasScheduledFrame, isTrue);
    await tester.pumpAndSettle();
    expect(find.text('17').hitTestable(), findsOneWidget);
    host.select('2026-08-05');
    await tester.pumpAndSettle();
    expect(find.text('Wed, Aug 5'), findsOneWidget);
    expect(host.ranges,
        [_thisWeek, _lastWeek, (from: '2026-08-02', to: '2026-08-08')]);
  });

  testWidgets('reduced motion goes straight to the week', (tester) async {
    await tester.pumpWidget(_app(const _Host(), reduce: true));
    await tester.pumpAndSettle();
    _host(tester).select('2026-12-17');
    await tester.pump();
    await tester.pump();
    final pages = tester.widget<PageView>(find.byType(PageView)).controller!;
    expect(pages.page, 1);
  });

  testWidgets('a new week arriving keeps the week on screen', (tester) async {
    await tester.pumpWidget(_app(const _Host(selected: '2026-12-17')));
    await tester.pumpAndSettle();
    _host(tester).tick(DateTime(2026, 12, 27, 0, 1));
    await tester.pumpAndSettle();
    expect(find.text('17').hitTestable(), findsOneWidget);
    await tester.tap(find.text('Today'));
    await tester.pumpAndSettle();
    expect(_host(tester).picks, ['2026-12-27']);
    expect(find.text('Today, Dec 27'), findsOneWidget);
  });

  group('inside a tab view', () {
    Future<TabController> pump(WidgetTester tester) async {
      await tester.pumpWidget(_app(const DefaultTabController(
        length: 3,
        initialIndex: 1,
        child: TabBarView(children: [
          Text('left tab'),
          Align(
            alignment: Alignment.topCenter,
            child: SingleChildScrollView(
              child: Column(
                  children: [_Host(), SizedBox(height: 200, child: Text('x'))]),
            ),
          ),
          Text('right tab'),
        ]),
      )));
      await tester.pumpAndSettle();
      return DefaultTabController.of(tester.element(find.byType(TabBarView)));
    }

    testWidgets('sliding the strip moves weeks and never the tab',
        (tester) async {
      final tabs = await pump(tester);
      final strip = find.descendant(
          of: find.byType(NutritionDayPicker), matching: find.byType(PageView));

      await tester.fling(strip, const Offset(-500, 0), 2000);
      await tester.pumpAndSettle();
      expect(tabs.index, 1);
      expect(_host(tester).ranges, [_thisWeek]);

      final slow = await tester.startGesture(tester.getCenter(strip));
      for (var i = 0; i < 10; i++) {
        await slow.moveBy(const Offset(-35, 0));
        await tester.pump();
      }
      expect(tabs.offset, 0);
      await slow.up();
      await tester.pumpAndSettle();
      expect(tabs.index, 1);

      await tester.fling(strip, const Offset(500, 0), 2000);
      await tester.pumpAndSettle();
      expect(tabs.index, 1);
      expect(_host(tester).ranges, [_thisWeek, _lastWeek]);
    });

    testWidgets('the same slide below the strip does move the tab',
        (tester) async {
      final tabs = await pump(tester);
      await tester.fling(find.text('x'), const Offset(-500, 0), 2000);
      await tester.pumpAndSettle();
      expect(tabs.index, 2);
    });
  });

  group('month', () {
    testWidgets('opens on the day, steps months, and picking closes it',
        (tester) async {
      await tester.pumpWidget(_app(const _Host()));
      await tester.tap(find.byTooltip('Show the month'));
      await tester.pumpAndSettle();
      final host = _host(tester);
      expect(host.ranges.last, (from: '2026-12-01', to: '2026-12-31'));
      expect(find.text('December 2026'), findsOneWidget);
      expect(find.textContaining('The bar under a day'), findsOneWidget);
      IconButton next() => tester.widget(find.ancestor(
          of: find.byIcon(Icons.chevron_right),
          matching: find.byType(IconButton)));
      expect(next().onPressed, isNull);

      await tester.tap(find.byTooltip('Previous month'));
      await tester.pumpAndSettle();
      expect(host.ranges.last, (from: '2026-11-01', to: '2026-11-30'));
      expect(next().onPressed, isNotNull);

      await tester.tap(find.text('11'));
      await tester.pumpAndSettle();
      expect(host.picks, ['2026-11-11']);
      expect(find.text('November 2026'), findsNothing);
      expect(find.text('Wed, Nov 11'), findsOneWidget);
      expect(host.ranges.last, (from: '2026-11-08', to: '2026-11-14'));
    });

    testWidgets('days sit under their own weekday', (tester) async {
      await tester.pumpWidget(_app(const _Host()));
      await tester.tap(find.byTooltip('Show the month'));
      await tester.pumpAndSettle();
      double x(String text) => tester.getCenter(find.text(text)).dx;
      // 1 December 2026 is a Tuesday.
      for (final d in ['1', '8', '22', '29']) {
        expect(x(d), moreOrLessEquals(x('Tue'), epsilon: 1));
      }
      expect(x('6'), moreOrLessEquals(x('Sun'), epsilon: 1));
      expect(x('5'), moreOrLessEquals(x('Sat'), epsilon: 1));
    });

    testWidgets('closing it without a pick returns to the week',
        (tester) async {
      await tester.pumpWidget(_app(const _Host()));
      await tester.tap(find.byTooltip('Show the month'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Previous month'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Show the week'));
      await tester.pumpAndSettle();
      expect(_host(tester).picks, isEmpty);
      expect(_host(tester).ranges.last, _thisWeek);
    });
  });

  testWidgets('bars fill to the goal, stop there, and need food',
      (tester) async {
    const calories = {
      '2026-12-20': 1000,
      '2026-12-21': 3000,
      '2026-12-22': 0,
    };
    List<double?> bars() => [
          for (final bar
              in tester.widgetList<ProgressBar>(find.byType(ProgressBar)))
            bar.value
        ];
    await tester.pumpWidget(_app(const _Host(calories: calories)));
    expect(bars(), [0.5, 1.0, 0.0]);
    await tester.pumpWidget(
        _app(const _Host(key: ValueKey(1), calories: calories, goal: null)));
    expect(bars(), [1.0, 1.0, 1.0]);
  });

  testWidgets('a screen reader hears the day, its food and its state',
      (tester) async {
    final handle = tester.ensureSemantics();
    await tester
        .pumpWidget(_app(const _Host(calories: {'2026-12-22': 1050})));
    await tester.pumpAndSettle();
    expect(
        tester.getSemantics(_day('Today, Dec 22, 1,050 kcal')),
        isSemantics(
            isButton: true,
            isSelected: true,
            isEnabled: true,
            hasTapAction: true));
    expect(
        tester.getSemantics(_day('Mon, Dec 21, nothing logged')),
        isSemantics(
            isButton: true,
            isSelected: false,
            isEnabled: true,
            hasTapAction: true));
    expect(
        tester.getSemantics(_day('Wed, Dec 23, nothing logged')),
        isSemantics(
            isButton: true,
            hasEnabledState: true,
            isEnabled: false,
            hasTapAction: false));
    handle.dispose();
  });

  group('worst case', () {
    worstCaseTestWidgets('Nutrition day picker', (tester, locale) async {
      await tester.runAsync(loadAppFont);
      await tester.pumpWidget(worstCaseApp(
        locale: locale,
        theme: AppTheme.dark,
        home: const Scaffold(
          body: SingleChildScrollView(
            padding: EdgeInsets.all(16),
            child: _Host(
                selected: '2025-12-30', calories: {'2025-12-30': 2100}),
          ),
        ),
      ));
      await tester.pumpAndSettle();

      void expectInsideCells(int count) {
        final cells = find.descendant(
            of: find.byType(NutritionDayPicker),
            matching: find.byWidgetPredicate((w) =>
                w is Semantics && w.properties.selected != null));
        expect(cells, findsNWidgets(count));
        for (final cell in cells.evaluate()) {
          final box = tester.getRect(find.byWidget(cell.widget));
          expect(box.width, greaterThanOrEqualTo(39));
          expect(box.height, greaterThanOrEqualTo(48));
          final texts = find.descendant(
              of: find.byWidget(cell.widget), matching: find.byType(RichText));
          for (final text in texts.evaluate()) {
            final painter = TextPainter(
              text: (text.widget as RichText).text,
              textDirection: TextDirection.ltr,
              textScaler: (text.widget as RichText).textScaler,
            )..layout();
            expect(painter.width, lessThanOrEqualTo(box.width));
            painter.dispose();
            final rect = tester.getRect(find.byWidget(text.widget));
            expect(rect.top, greaterThanOrEqualTo(box.top));
            expect(rect.bottom, lessThanOrEqualTo(box.bottom));
          }
        }
      }

      expectInsideCells(7);
      final number = tester.widget<RichText>(find.descendant(
          of: find.text('30'), matching: find.byType(RichText)));
      expect(number.textScaler.scale(number.text.style!.fontSize!),
          greaterThan(28));

      await tester.tap(find.byIcon(Icons.expand_more));
      await tester.pumpAndSettle();
      expectInsideCells(31);
    });

    testWidgets('one letter names the weekday only where three do not fit',
        (tester) async {
      useWorstCasePhone(tester);
      await tester.runAsync(loadAppFont);
      const body = Scaffold(body: _Host());
      await tester.pumpWidget(_app(const _Host()));
      expect(find.text('Wed'), findsOneWidget);
      await tester.pumpWidget(
          worstCaseApp(locale: const Locale('en'), home: body));
      await tester.pumpAndSettle();
      expect(find.text('Wed'), findsNothing);
      expect(find.text('W'), findsOneWidget);
    });
  });
}
