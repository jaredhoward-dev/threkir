import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show SystemChannels;
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:ui_kit/ui_kit.dart' show AppInsets, AppTheme, ProgressBar;

import '../lib/diary_day.dart' show trailingDates;
import '../lib/l10n/gen/app_localizations.dart';
import '../lib/widgets/nutrition_day_picker.dart';
import 'app_font.dart';
import 'worst_case_layout.dart';

typedef _Range = ({String from, String to});

// 2026-12-22 is a Tuesday.
final _now = DateTime(2026, 12, 22, 14);

final _pastDays = trailingDates('2026-12-31', 800).toSet();

class _Host extends StatefulWidget {
  const _Host({
    this.selected = '2026-12-22',
    this.latest,
    this.weekStartDay = 'sunday',
    this.calories = const {},
    this.goals,
    this.knownDays,
    this.now,
  });
  final String selected;
  final String? latest;
  final String weekStartDay;
  final Map<String, int> calories;
  final Map<String, int>? goals;
  final Set<String>? knownDays;
  final DateTime? now;

  @override
  State<_Host> createState() => _HostState();
}

class _HostState extends State<_Host> {
  late String selected = widget.selected;
  late DateTime now = widget.now ?? _now;
  late String weekStartDay = widget.weekStartDay;
  final picks = <String>[];
  final ranges = <_Range>[];

  void select(String iso) => setState(() => selected = iso);
  void startWeeksOn(String day) => setState(() => weekStartDay = day);
  void tick(DateTime at) => setState(() => now = at);

  @override
  Widget build(BuildContext context) => NutritionDayPicker(
    selected: selected,
    now: now,
    latest: widget.latest,
    weekStartDay: weekStartDay,
    caloriesByDay: widget.calories,
    goals: widget.goals ?? {for (final iso in _pastDays) iso: 2000},
    knownDays: widget.knownDays ?? _pastDays,
    onSelect: (iso) {
      picks.add(iso);
      select(iso);
    },
    // Rebuilds, as a host that loads the range does.
    onRangeShown: (range) => setState(() => ranges.add(range)),
  );
}

Widget _app(
  Widget body, {
  Locale locale = const Locale('en'),
  bool reduce = false,
  TextDirection? direction,
}) => MaterialApp(
  theme: AppTheme.light,
  locale: locale,
  localizationsDelegates: AppLocalizations.localizationsDelegates,
  supportedLocales: AppLocalizations.supportedLocales,
  builder: (context, child) => MediaQuery(
    data: MediaQuery.of(context).copyWith(disableAnimations: reduce),
    child: direction == null
        ? child!
        : Directionality(textDirection: direction, child: child!),
  ),
  home: Scaffold(body: body),
);

_HostState _host(WidgetTester tester) => tester.state(find.byType(_Host));

Finder _day(String label) => find.byWidgetPredicate(
  (w) => w is Semantics && w.properties.label == label,
);

final _dot = find.byWidgetPredicate((w) {
  final look = w is DecoratedBox ? w.decoration : null;
  return look is BoxDecoration && look.shape == BoxShape.circle;
});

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

  testWidgets("weeks start on the runner's day, whatever the locale", (
    tester,
  ) async {
    await tester.pumpWidget(_app(const _Host(weekStartDay: 'monday')));
    await tester.pumpAndSettle();
    expect(_host(tester).ranges, [(from: '2026-12-21', to: '2026-12-27')]);
    expect(
      tester.getCenter(find.text('Mon')).dx,
      lessThan(tester.getCenter(find.text('Sun')).dx),
    );
  });

  testWidgets('the setting arriving late keeps the selected day in view', (
    tester,
  ) async {
    await tester.pumpWidget(
      _app(const _Host(selected: '2026-12-13', weekStartDay: 'monday')),
    );
    await tester.pumpAndSettle();
    final host = _host(tester);
    expect(host.ranges.last, (from: '2026-12-07', to: '2026-12-13'));
    host.startWeeksOn('sunday');
    await tester.pumpAndSettle();
    expect(host.ranges.last, _lastWeek);
    expect(find.text('13').hitTestable(), findsOneWidget);
  });

  testWidgets('a week without the selected day says which days it holds', (
    tester,
  ) async {
    await tester.pumpWidget(_app(const _Host()));
    await tester.pumpAndSettle();
    expect(find.textContaining('–'), findsNothing);
    final top = tester.getTopLeft(find.byType(PageView));

    await tester.fling(find.byType(PageView), const Offset(300, 0), 1000);
    await tester.pumpAndSettle();
    expect(find.text('Dec 13 – Dec 19'), findsOneWidget);
    expect(find.text('Today, Dec 22'), findsOneWidget);
    expect(find.text('Today'), findsOneWidget);
    expect(
      tester.getTopLeft(find.byType(PageView)),
      top,
      reason: 'the strip moved under the finger',
    );

    for (var i = 0; i < 50; i++) {
      await tester.fling(find.byType(PageView), const Offset(300, 0), 1000);
      await tester.pumpAndSettle();
    }
    expect(find.text('Dec 28, 2025 – Jan 3, 2026'), findsOneWidget);
    await tester.fling(find.byType(PageView), const Offset(300, 0), 1000);
    await tester.pumpAndSettle();
    expect(find.text('Dec 21 – Dec 27, 2025'), findsOneWidget);

    await tester.tap(find.byTooltip('Show the month'));
    await tester.pumpAndSettle();
    expect(find.text('December 2025'), findsOneWidget);
    await tester.tap(find.byTooltip('Show the week'));
    await tester.pumpAndSettle();
    expect(find.text('22').hitTestable(), findsOneWidget);
    expect(find.textContaining('–'), findsNothing);
  });

  testWidgets('picking a day selects it, and Today comes back', (tester) async {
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

  testWidgets('a furthest day in the next week opens that week', (
    tester,
  ) async {
    await tester.pumpWidget(
      _app(
        _Host(
          selected: '2026-12-26',
          now: DateTime(2026, 12, 26, 9),
          latest: '2026-12-27',
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(_host(tester).ranges, [_thisWeek]);
    await tester.fling(find.byType(PageView), const Offset(-300, 0), 1000);
    await tester.pumpAndSettle();
    await tester.tap(find.text('27'));
    await tester.pumpAndSettle();
    expect(_host(tester).picks, ['2026-12-27']);
  });

  testWidgets('sliding shows older weeks without changing the day', (
    tester,
  ) async {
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
  }, tags: 'tz');

  testWidgets('weeks from before the clocks went forward keep their days', (
    tester,
  ) async {
    await tester.pumpWidget(
      _app(_Host(selected: '2026-07-15', now: DateTime(2026, 7, 15, 9))),
    );
    await tester.pumpAndSettle();
    final host = _host(tester);
    host.select('2026-02-11');
    await tester.pumpAndSettle();
    expect(host.ranges.last, (from: '2026-02-08', to: '2026-02-14'));
    await tester.fling(find.byType(PageView), const Offset(300, 0), 1000);
    await tester.pumpAndSettle();
    expect(host.ranges.last, (from: '2026-02-01', to: '2026-02-07'));
  }, tags: 'tz');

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
    expect(host.ranges, [
      _thisWeek,
      _lastWeek,
      (from: '2026-08-02', to: '2026-08-08'),
    ]);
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
    Future<TabController> pump(
      WidgetTester tester, {
      TextDirection? direction,
    }) async {
      await tester.pumpWidget(
        _app(
          const DefaultTabController(
            length: 3,
            initialIndex: 1,
            child: TabBarView(
              children: [
                Text('left tab'),
                Align(
                  alignment: Alignment.topCenter,
                  child: SingleChildScrollView(
                    child: Column(
                      children: [
                        _Host(),
                        SizedBox(height: 200, child: Text('x')),
                      ],
                    ),
                  ),
                ),
                Text('right tab'),
              ],
            ),
          ),
          direction: direction,
        ),
      );
      await tester.pumpAndSettle();
      return DefaultTabController.of(tester.element(find.byType(TabBarView)));
    }

    testWidgets('sliding the strip moves weeks and never the tab', (
      tester,
    ) async {
      final tabs = await pump(tester);
      final strip = find.descendant(
        of: find.byType(NutritionDayPicker),
        matching: find.byType(PageView),
      );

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

    testWidgets(
      'swiping anywhere on the open month moves months, not the tab',
      (tester) async {
        final tabs = await pump(tester);
        await tester.tap(find.byTooltip('Show the month'));
        await tester.pumpAndSettle();
        const months = [
          (from: '2026-12-01', to: '2026-12-31'),
          (from: '2026-11-01', to: '2026-11-30'),
          (from: '2026-10-01', to: '2026-10-31'),
          (from: '2026-09-01', to: '2026-09-30'),
        ];
        final host = _host(tester);
        final grid = find.descendant(
          of: find.byType(NutritionDayPicker),
          matching: find.byType(PageView),
        );
        final places = [
          grid,
          find.text('December 2026'),
          find.textContaining('The bar under a day'),
        ];

        for (final place in places) {
          await tester.fling(place, const Offset(-500, 0), 2000);
          await tester.pumpAndSettle();
          final slow = await tester.startGesture(tester.getCenter(place));
          for (var i = 0; i < 10; i++) {
            await slow.moveBy(const Offset(-35, 0));
            await tester.pump();
          }
          expect(tabs.offset, 0);
          await slow.up();
          await tester.pumpAndSettle();
          expect(tabs.index, 1);
          expect(host.ranges.last, months[0]);
        }

        await tester.fling(grid, const Offset(500, 0), 2000);
        await tester.pumpAndSettle();
        expect(host.ranges.last, months[1]);
        await tester.fling(
          find.text('November 2026'),
          const Offset(500, 0),
          2000,
        );
        await tester.pumpAndSettle();
        expect(host.ranges.last, months[2]);
        await tester.fling(
          find.textContaining('The bar under a day'),
          const Offset(500, 0),
          2000,
        );
        await tester.pumpAndSettle();
        expect(host.ranges.last, months[3]);
        await tester.fling(grid, const Offset(-500, 0), 2000);
        await tester.pumpAndSettle();
        expect(host.ranges.last, months[2]);
        expect(tabs.index, 1);
        expect(host.picks, isEmpty);
      },
    );

    testWidgets('right to left, both slide the other way', (tester) async {
      final tabs = await pump(tester, direction: TextDirection.rtl);
      final host = _host(tester);
      final pager = find.descendant(
        of: find.byType(NutritionDayPicker),
        matching: find.byType(PageView),
      );
      await tester.fling(pager, const Offset(500, 0), 2000);
      await tester.pumpAndSettle();
      expect(host.ranges, [_thisWeek]);
      await tester.fling(pager, const Offset(-500, 0), 2000);
      await tester.pumpAndSettle();
      expect(host.ranges.last, _lastWeek);

      await tester.tap(find.byTooltip('Show the month'));
      await tester.pumpAndSettle();
      await tester.fling(pager, const Offset(500, 0), 2000);
      await tester.pumpAndSettle();
      expect(host.ranges.last, (from: '2026-12-01', to: '2026-12-31'));
      await tester.fling(
        find.text('December 2026'),
        const Offset(-500, 0),
        2000,
      );
      await tester.pumpAndSettle();
      expect(host.ranges.last, (from: '2026-11-01', to: '2026-11-30'));
      expect(tabs.index, 1);
    });

    testWidgets('the same slide below the strip does move the tab', (
      tester,
    ) async {
      final tabs = await pump(tester);
      await tester.fling(find.text('x'), const Offset(-500, 0), 2000);
      await tester.pumpAndSettle();
      expect(tabs.index, 2);
    });
  });

  group('month', () {
    testWidgets('opens on the day, steps months, and picking closes it', (
      tester,
    ) async {
      await tester.pumpWidget(_app(const _Host()));
      await tester.tap(find.byTooltip('Show the month'));
      await tester.pumpAndSettle();
      final host = _host(tester);
      expect(host.ranges.last, (from: '2026-12-01', to: '2026-12-31'));
      expect(find.text('December 2026'), findsOneWidget);
      expect(find.textContaining('The bar under a day'), findsOneWidget);
      IconButton next() => tester.widget(
        find.ancestor(
          of: find.byIcon(Icons.chevron_right),
          matching: find.byType(IconButton),
        ),
      );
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

    testWidgets('a month across six weeks shows every day', (tester) async {
      await tester.pumpWidget(
        _app(const _Host(selected: '2026-08-05', weekStartDay: 'monday')),
      );
      await tester.tap(find.byTooltip('Show the month'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('31'));
      await tester.pumpAndSettle();
      expect(_host(tester).picks, ['2026-08-31']);
    });

    testWidgets('closing it without a pick returns to the week', (
      tester,
    ) async {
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

  group('marks', () {
    List<double?> bars(WidgetTester tester) => [
      for (final bar in tester.widgetList<ProgressBar>(
        find.byType(ProgressBar),
      ))
        bar.value,
    ];

    testWidgets("bars fill to the day's goal, stop there, and need food", (
      tester,
    ) async {
      await tester.pumpWidget(
        _app(
          const _Host(
            calories: {'2026-12-20': 1000, '2026-12-21': 3000, '2026-12-22': 0},
          ),
        ),
      );
      expect(bars(tester), [0.5, 1.0, 0.0]);
    });

    testWidgets('a rest day and an exercise day keep their own goals', (
      tester,
    ) async {
      await tester.pumpWidget(
        _app(
          const _Host(
            selected: '2026-12-20',
            calories: {'2026-12-20': 1500, '2026-12-21': 1500},
            goals: {'2026-12-20': 2000, '2026-12-21': 3000},
          ),
        ),
      );
      expect(bars(tester), [0.75, 0.5]);
      await tester.tap(find.text('21'));
      await tester.pumpAndSettle();
      expect(bars(tester), [0.75, 0.5]);
    });

    testWidgets('food without a goal is a dot, never a share of one', (
      tester,
    ) async {
      await tester.pumpWidget(
        _app(
          const _Host(
            calories: {'2026-12-20': 1000, '2026-12-21': 1000},
            goals: {'2026-12-21': 2000},
          ),
        ),
      );
      expect(bars(tester), [0.5]);
      final dot = _dot;
      expect(dot, findsOneWidget);
      expect(
        tester.getCenter(dot).dx,
        moreOrLessEquals(tester.getCenter(find.text('20')).dx, epsilon: 1),
      );
    });

    testWidgets('the key shows only in a month with a goal in it', (
      tester,
    ) async {
      await tester.pumpWidget(
        _app(
          const _Host(
            calories: {'2026-11-20': 1000, '2026-12-21': 1000},
            goals: {'2026-12-21': 2000},
          ),
        ),
      );
      final key = find.textContaining('The bar under a day');
      await tester.tap(find.byTooltip('Show the month'));
      await tester.pumpAndSettle();
      expect(key, findsOneWidget);
      await tester.tap(find.byTooltip('Previous month'));
      await tester.pumpAndSettle();
      expect(key, findsNothing);
      expect(_dot, findsOneWidget);
    });

    testWidgets('a day still loading is not called empty', (tester) async {
      await tester.pumpWidget(
        _app(
          const _Host(
            calories: {'2026-12-20': 1000, '2026-12-22': 500},
            knownDays: {'2026-12-22'},
          ),
        ),
      );
      expect(_day('Mon, Dec 21'), findsOneWidget);
      expect(_day('Sun, Dec 20'), findsOneWidget);
      expect(_day('Today, Dec 22, 500 kcal'), findsOneWidget);
      expect(_day('Wed, Dec 23, nothing logged'), findsOneWidget);
      expect(bars(tester), [0.25]);
    });
  });

  testWidgets('a screen reader hears the day, its food and its state', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    await tester.pumpWidget(_app(const _Host(calories: {'2026-12-22': 1050})));
    await tester.pumpAndSettle();
    expect(
      tester.getSemantics(_day('Today, Dec 22, 1,050 kcal')),
      isSemantics(
        isButton: true,
        isSelected: true,
        isEnabled: true,
        hasTapAction: true,
      ),
    );
    expect(
      tester.getSemantics(_day('Mon, Dec 21, nothing logged')),
      isSemantics(
        isButton: true,
        isSelected: false,
        isEnabled: true,
        hasTapAction: true,
      ),
    );
    expect(
      tester.getSemantics(_day('Wed, Dec 23, nothing logged')),
      isSemantics(
        isButton: true,
        hasEnabledState: true,
        isEnabled: false,
        hasTapAction: false,
      ),
    );
    handle.dispose();
  });

  testWidgets("a day's goal is read with it, and none is claimed without one", (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    await tester.pumpWidget(
      _app(
        const _Host(
          calories: {'2026-12-22': 1050},
          goals: {'2026-12-22': 2560, '2026-12-21': 2000, '2026-12-20': 0},
        ),
      ),
    );
    await tester.pumpAndSettle();
    String goal(String day) => tester.getSemantics(_day(day)).value;
    expect(goal('Today, Dec 22, 1,050 kcal'), 'Daily goal: 2,560 kcal');
    expect(goal('Mon, Dec 21, nothing logged'), 'Daily goal: 2,000 kcal');
    expect(goal('Sun, Dec 20, nothing logged'), isEmpty);
    expect(goal('Wed, Dec 23, nothing logged'), isEmpty);
    handle.dispose();
  });

  // Seven 48 dp days need 336 dp. The page's gutters leave the card 328 on a
  // 360 dp phone and 288 on a 320 dp one, so neither can reach it.
  testWidgets('a day is as wide as the page allows', (tester) async {
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    for (final (phone, least) in [(320.0, 40.0), (360.0, 45.7), (376.0, 48.0)]) {
      tester.view.physicalSize = Size(phone, 780);
      await tester.pumpWidget(
        _app(
          const SingleChildScrollView(
            padding: EdgeInsets.symmetric(horizontal: AppInsets.gutter),
            child: _Host(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final day = tester.getSize(_day('Today, Dec 22, nothing logged'));
      expect(day.width, greaterThanOrEqualTo(least), reason: '$phone dp');
      expect(day.height, greaterThanOrEqualTo(48), reason: '$phone dp');
    }
  });

  group('screen reader', () {
    late List<Map<Object?, Object?>> events;

    setUp(() => events = []);

    void listen(WidgetTester tester) {
      tester.binding.defaultBinaryMessenger
          .setMockDecodedMessageHandler<Object?>(SystemChannels.accessibility, (
            message,
          ) async {
            events.add(message! as Map<Object?, Object?>);
            return null;
          });
      addTearDown(
        () => tester.binding.defaultBinaryMessenger
            .setMockDecodedMessageHandler<Object?>(
              SystemChannels.accessibility,
              null,
            ),
      );
    }

    List<Object?> spoken() => [
      for (final e in events)
        if (e['type'] == 'announce') (e['data']! as Map)['message'],
    ];
    List<Object?> focused() => [
      for (final e in events)
        if (e['type'] == 'focus') e['nodeId'],
    ];
    Finder title(String text) =>
        find.ancestor(of: find.text(text), matching: find.byType(TextButton));
    bool holdsFocus(WidgetTester tester, String text) =>
        tester.widget<TextButton>(title(text)).focusNode!.hasPrimaryFocus;

    testWidgets('the date is one button that says what it opens', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(_app(const _Host()));
      await tester.pumpAndSettle();
      expect(
        tester.getSemantics(find.text('Today, Dec 22')),
        isSemantics(
          label: 'Today, Dec 22',
          tooltip: 'Show the month',
          isButton: true,
          hasExpandedState: true,
          isExpanded: false,
          hasTapAction: true,
        ),
      );
      await tester.tap(find.byTooltip('Show the month'));
      await tester.pumpAndSettle();
      expect(
        tester.getSemantics(find.text('Today, Dec 22')),
        isSemantics(
          label: 'Today, Dec 22',
          tooltip: 'Show the week',
          isButton: true,
          hasExpandedState: true,
          isExpanded: true,
          hasTapAction: true,
        ),
      );
      handle.dispose();
    });

    testWidgets('stepping months says the month', (tester) async {
      listen(tester);
      await tester.pumpWidget(_app(const _Host()));
      await tester.tap(find.byTooltip('Show the month'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Previous month'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Next month'));
      await tester.pumpAndSettle();
      expect(spoken(), ['November 2026', 'December 2026']);
    });

    testWidgets('a pick in the month says the day and focuses the date', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      listen(tester);
      await tester.pumpWidget(_app(const _Host()));
      await tester.tap(find.byTooltip('Show the month'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('11'));
      await tester.pumpAndSettle();
      expect(spoken(), ['Fri, Dec 11']);
      expect(focused(), [tester.getSemantics(find.text('Fri, Dec 11')).id]);
      expect(holdsFocus(tester, 'Fri, Dec 11'), isTrue);
      handle.dispose();
    });

    testWidgets('Today says the day and focuses the date', (tester) async {
      final handle = tester.ensureSemantics();
      listen(tester);
      await tester.pumpWidget(_app(const _Host(selected: '2026-12-21')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Today'));
      await tester.pumpAndSettle();
      expect(spoken(), ['Today, Dec 22']);
      expect(focused(), [tester.getSemantics(find.text('Today, Dec 22')).id]);
      expect(holdsFocus(tester, 'Today, Dec 22'), isTrue);
      handle.dispose();
    });

    testWidgets('the open month reads from the date to the key', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(
        _app(
          const _Host(selected: '2026-12-21', calories: {'2026-12-21': 1000}),
        ),
      );
      await tester.tap(find.byTooltip('Show the month'));
      await tester.pumpAndSettle();
      final read = [
        for (final data
            in tester.semantics.simulatedAccessibilityTraversal().map(
              (node) => node.getSemanticsData(),
            ))
          data.label.isEmpty ? data.tooltip : data.label,
      ];
      expect(read.take(6), [
        'Mon, Dec 21',
        'Today',
        'Previous month',
        'December 2026',
        'Next month',
        'Tue, Dec 1, nothing logged',
      ]);
      expect(read[read.length - 2], 'Thu, Dec 31, nothing logged');
      expect(read.last, startsWith('The bar under a day'));
      expect(read, hasLength(5 + 31 + 1));
      handle.dispose();
    });
  });

  group('worst case', () {
    worstCaseTestWidgets('Nutrition day picker', (tester, locale) async {
      await tester.runAsync(loadAppFont);
      await tester.pumpWidget(
        worstCaseApp(
          locale: locale,
          theme: AppTheme.dark,
          home: const Scaffold(
            body: SingleChildScrollView(
              padding: EdgeInsets.all(16),
              child: _Host(
                selected: '2025-12-30',
                calories: {'2025-12-30': 2100},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      void expectInsideCells(int count) {
        final cells = find.descendant(
          of: find.byType(NutritionDayPicker),
          matching: find.byWidgetPredicate(
            (w) => w is Semantics && w.properties.selected != null,
          ),
        );
        expect(cells, findsNWidgets(count));
        for (final cell in cells.evaluate()) {
          final box = tester.getRect(find.byWidget(cell.widget));
          expect(box.width, greaterThanOrEqualTo(39));
          expect(box.height, greaterThanOrEqualTo(48));
          final texts = find.descendant(
            of: find.byWidget(cell.widget),
            matching: find.byType(RichText),
          );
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
      final number = tester.widget<RichText>(
        find.descendant(of: find.text('30'), matching: find.byType(RichText)),
      );
      expect(
        number.textScaler.scale(number.text.style!.fontSize!),
        greaterThan(28),
      );

      await tester.tap(find.byIcon(Icons.expand_more));
      await tester.pumpAndSettle();
      expectInsideCells(31);

      await tester.tap(find.byIcon(Icons.expand_less));
      await tester.pumpAndSettle();
      await tester.fling(find.byType(PageView), const Offset(250, 0), 1000);
      await tester.pumpAndSettle();
      expectInsideCells(7);
    });

    testWidgets('one letter names the weekday only where three do not fit', (
      tester,
    ) async {
      useWorstCasePhone(tester);
      await tester.runAsync(loadAppFont);
      const body = Scaffold(body: _Host());
      await tester.pumpWidget(_app(const _Host()));
      expect(find.text('Wed'), findsOneWidget);
      await tester.pumpWidget(
        worstCaseApp(locale: const Locale('en'), home: body),
      );
      await tester.pumpAndSettle();
      expect(find.text('Wed'), findsNothing);
      expect(find.text('W'), findsOneWidget);
    });
  });
}
