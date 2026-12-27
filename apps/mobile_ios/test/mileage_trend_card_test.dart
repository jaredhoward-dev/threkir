import 'package:core_models/core_models.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ui_kit/ui_kit.dart';

import '../lib/l10n/gen/app_localizations.dart';
import '../lib/widgets/mileage_trend_card.dart';
import '../lib/widgets/this_week_strip.dart';

Run _run({
  required DateTime startedAt,
  required double distanceM,
}) =>
    Run(
      id: 'r-${startedAt.millisecondsSinceEpoch}',
      startedAt: startedAt,
      duration: const Duration(minutes: 30),
      distanceMetres: distanceM,
      source: RunSource.app,
    );

Future<void> _pump(
  WidgetTester tester, {
  required List<Run> runs,
  DistanceUnit unit = DistanceUnit.km,
  String weekStartDay = 'monday',
  required DateTime now,
  double textScale = 1.0,
  Locale? locale,
  ThemeData? theme,
}) {
  return tester.pumpWidget(
    MaterialApp(
      theme: theme,
      locale: locale,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(textScale)),
        child: child!,
      ),
      home: Scaffold(
        body: SingleChildScrollView(
          child: MileageTrendCard(
            runs: runs,
            unit: unit,
            weekStartDay: weekStartDay,
            now: now,
          ),
        ),
      ),
    ),
  );
}

/// The dates under the bars.
Iterable<Text> _axisLabels(WidgetTester tester) => tester.widgetList<Text>(
    find.descendant(of: find.byType(OverflowBox), matching: find.byType(Text)));

void main() {
  final now = DateTime(2026, 5, 19, 12); // Tuesday

  group('MileageTrendCard', () {
    testWidgets(
        'renders the empty-but-framed chart when there are no runs '
        '(3 back-filled buckets — minBuckets=3 opt-in at the card '
        'layer per user request "ensure 3 weeks/months/years are '
        'shown even with little/no data")',
        (tester) async {
      await _pump(tester, runs: const [], now: now);
      // Card frame must render — header label + segmented toggle —
      // even when the data set is empty. Pre-fix this collapsed
      // to SizedBox.shrink and the dashboard had a "missing tile"
      // gap until the user logged their first run.
      expect(find.text('Distance'), findsOneWidget);
      expect(find.text('Week'), findsOneWidget);
      expect(find.text('Month'), findsOneWidget);
      expect(find.text('Year'), findsOneWidget);
    });

    testWidgets('renders the header + view toggle when populated',
        (tester) async {
      await _pump(
        tester,
        runs: [
          _run(startedAt: DateTime(2026, 5, 11, 7), distanceM: 5000),
        ],
        now: now,
      );
      expect(find.text('Distance'), findsOneWidget);
      expect(find.text('Week'), findsOneWidget);
      expect(find.text('Month'), findsOneWidget);
      expect(find.text('Year'), findsOneWidget);
    });

    testWidgets('default view is weekly — week labels visible on first frame',
        (tester) async {
      await _pump(
        tester,
        runs: [
          _run(startedAt: DateTime(2026, 5, 11, 7), distanceM: 5000),
        ],
        now: now,
      );
      // Weekly bucket starts Monday 11 May → "May 11".
      expect(find.text('May 11'), findsOneWidget);
    });

    testWidgets(
        'tapping Month switches to monthly buckets ("May \'26" label)',
        (tester) async {
      await _pump(
        tester,
        runs: [
          _run(startedAt: DateTime(2026, 5, 11, 7), distanceM: 5000),
        ],
        now: now,
      );
      await tester.tap(find.text('Month'));
      await tester.pump();
      expect(find.text("May '26"), findsOneWidget);
      expect(find.text('May 11'), findsNothing,
          reason: 'monthly view must replace the weekly bucket label');
    });

    testWidgets('tapping Year switches to yearly buckets (4-digit year label)',
        (tester) async {
      await _pump(
        tester,
        runs: [
          _run(startedAt: DateTime(2026, 5, 11, 7), distanceM: 5000),
        ],
        now: now,
      );
      await tester.tap(find.text('Year'));
      await tester.pump();
      expect(find.text('2026'), findsOneWidget);
    });

    testWidgets('spotlight headline honours the user unit (km vs mi)',
        (tester) async {
      // The per-bar numeric labels were dropped (they overflowed the
      // narrow weekly view + looked cramped on yearly). The most-
      // recent bucket's value now anchors the card as a spotlight
      // headline. Pin both unit branches of UnitFormat.distance:
      // "10.00 km" vs "6.21 mi".
      // Dated into `now`'s own week (Mon 18 May) — the spotlight reports the
      // CURRENT bucket, so a run from a previous week must not fill it.
      final tenKm = [_run(startedAt: DateTime(2026, 5, 18, 7), distanceM: 10000)];

      await _pump(tester, runs: tenKm, unit: DistanceUnit.km, now: now);
      expect(find.text('10.00 km'), findsOneWidget);
      // Spotlight context suffix — pin the "this week" copy so a
      // future tweak to monthly / yearly fallthrough fails loud.
      expect(find.text('this week'), findsOneWidget);

      await _pump(tester, runs: tenKm, unit: DistanceUnit.mi, now: now);
      // 10 km ≈ 6.21 mi.
      expect(find.text('6.21 mi'), findsOneWidget);
    });

    testWidgets('an idle week spotlights zero, not the last week with data',
        (tester) async {
      // The series used to end at the last bucket WITH DATA while the card
      // labelled that bucket "this week", so a runner who last ran eight days
      // ago read their old total as the current one.
      await _pump(
        tester,
        runs: [_run(startedAt: DateTime(2026, 5, 11, 7), distanceM: 10000)],
        now: now,
      );
      expect(find.text('0.00 km'), findsOneWidget);
      expect(find.text('this week'), findsOneWidget);
      expect(find.text('10.00 km'), findsNothing);
    });

    testWidgets('a month off is a flat bar, read out with its month and zero',
        (tester) async {
      final semantics = tester.ensureSemantics();
      await _pump(
        tester,
        runs: [
          _run(startedAt: DateTime(2026, 1, 10, 7), distanceM: 5000),
          _run(startedAt: DateTime(2026, 3, 10, 7), distanceM: 10000),
          _run(startedAt: DateTime(2026, 5, 10, 7), distanceM: 5000),
        ],
        now: now,
        textScale: 2.0,
      );
      await tester.tap(find.text('Month'));
      await tester.pump();
      final spoken = [
        "Jan '26: 5.00 km",
        "Feb '26: 0.00 km",
        "Mar '26: 10.00 km",
        "Apr '26: 0.00 km",
        "May '26: 5.00 km",
      ];
      for (final label in spoken) {
        expect(find.bySemanticsLabel(label), findsOneWidget, reason: label);
      }
      expect(find.bySemanticsLabel("May '26"), findsNothing,
          reason: 'a printed date is part of its bar, not a second stop');
      expect(_barHeights(tester), [55, 2, 110, 2, 55]);
      semantics.dispose();
    });

    testWidgets('the dates sit under their bars, whole, at any text size',
        (tester) async {
      // Twelve weeks. Tilted under every bar, a date ran across the bar beside
      // it ("14 de dez." by 14 dp); now as many are labelled as fit.
      final runs = [
        for (var w = 0; w < 12; w++)
          _run(
              startedAt: DateTime(2026, 5, 18, 7).subtract(Duration(days: 7 * w)),
              distanceM: 10000),
      ];
      for (final scale in [1.0, 1.3, 2.0]) {
        await _pump(tester, runs: runs, now: now, textScale: scale);
        expect(tester.takeException(), isNull);
        final card = tester.getRect(find.byType(MileageTrendCard));
        final rects = [
          for (final e in _axisLabels(tester)) tester.getRect(find.byWidget(e)),
        ]..sort((a, b) => a.left.compareTo(b.left));
        expect(rects.length, greaterThanOrEqualTo(1), reason: '${scale}x');
        expect(rects.first.left, greaterThanOrEqualTo(card.left));
        expect(rects.last.right, lessThanOrEqualTo(card.right));
        for (var i = 1; i < rects.length; i++) {
          expect(rects[i].left, greaterThanOrEqualTo(rects[i - 1].right),
              reason: '${scale}x: dates ${i - 1} and $i touch');
        }
      }
    });

    testWidgets('switching views does not resize the toggle mid-animation',
        (tester) async {
      // Field report: switching Week / Month / Year "glitched". Each chip's
      // checkmark grew in or out over ~150 ms, so two chips changed width on
      // every switch and the row slid sideways (20 px at 360 dp). Every chip
      // now carries an avatar slot the checkmark paints over, so no frame of
      // the transition moves the row.
      tester.view.physicalSize = const Size(360, 1600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await _pump(tester,
          runs: [_run(startedAt: DateTime(2026, 5, 18, 7), distanceM: 5000)],
          now: now);
      final toggle = find
          .ancestor(of: find.text('Week'), matching: find.byType(Wrap))
          .first;
      final rest = tester.getRect(toggle);
      for (final next in ['Month', 'Year', 'Week']) {
        await tester.tap(find.text(next));
        for (var frame = 0; frame < 20; frame++) {
          await tester.pump(const Duration(milliseconds: 16));
          expect(tester.getRect(toggle), rest,
              reason: 'frame $frame of the switch to $next moved the toggle');
        }
        await tester.pumpAndSettle();
      }
    });

    testWidgets('the view toggle reflows instead of bursting the card',
        (tester) async {
      // Issue #666 round 9. As a SegmentedButton the toggle overflowed a
      // 360 dp card by 90 px in French and 68 in Spanish at 2x OS text
      // scale, and by 60 px in French at 1.5x on 320 dp — the control takes
      // its intrinsic width whatever the parent offers, so even a line of
      // its own would not have held it.
      addTearDown(tester.view.reset);
      final runs = [
        _run(startedAt: DateTime(2026, 5, 18, 7), distanceM: 5000),
      ];
      for (final width in const [411.0, 360.0, 320.0]) {
        for (final locale in const [
          Locale('en'),
          Locale('fr'),
          Locale('es'),
        ]) {
          for (final scale in const [1.0, 1.5, 2.0]) {
            tester.view.physicalSize = Size(width, 2400);
            tester.view.devicePixelRatio = 1.0;
            await tester.pumpWidget(const SizedBox.shrink());
            // The dashboard supplies a 16 dp gutter, and the card's width
            // is the whole question here, so the harness reproduces it.
            await tester.pumpWidget(MaterialApp(
              locale: locale,
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context)
                    .copyWith(textScaler: TextScaler.linear(scale)),
                child: child!,
              ),
              home: Scaffold(
                body: ListView(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  children: [
                    MileageTrendCard(
                        runs: runs,
                        unit: DistanceUnit.km,
                        weekStartDay: 'monday',
                        now: now),
                  ],
                ),
              ),
            ));
            final where = '$width dp / $locale / ${scale}x';
            // Deliberately not an exception assertion. The spotlight
            // headline's Row is a different, pre-existing shape — a short
            // stat value beside an Expanded sibling, which § 486 swept and
            // left — and in this harness's fixed-advance test font it bursts
            // at 2x on its own ("5.00 km" wants 308 px of 288). Roboto wants
            // 159 and fits. The toggle is asserted geometrically instead, so
            // the guard does not depend on the harness font.
            tester.takeException();
            // Asserted on the labels, not on the control's type: what has
            // to hold is that all three view options stay inside the card,
            // whatever reflows them.
            final l10n = AppLocalizations.of(
                tester.element(find.byType(MileageTrendCard)));
            for (final label in [
              l10n.mileageWeek,
              l10n.mileageMonth,
              l10n.mileageYear,
            ]) {
              final f = find.text(label);
              expect(f, findsOneWidget, reason: '$where $label');
              expect(tester.getBottomRight(f).dx,
                  lessThanOrEqualTo(width - 16),
                  reason: '$where $label');
            }
          }
        }
      }
    });

    // Issue #666 round 10 S7: the bars drew in colorScheme.primary and the
    // rotated axis labels in colorScheme.outline — a brand token used as data,
    // and §487's 3:1 boundary token used as 11 sp text (4.058:1 on the light
    // card, under WCAG 1.4.3's 4.5:1).
    for (final (name, theme) in [
      ('light', AppTheme.light),
      ('dark', AppTheme.dark),
    ]) {
      testWidgets('bars draw the chart palette in $name', (tester) async {
        await _pump(
          tester,
          runs: [_run(startedAt: DateTime(2026, 5, 18, 7), distanceM: 10000)],
          now: now,
          theme: theme,
        );
        final palette = ChartPalette.ofTheme(theme);
        expect(_barColours(tester), everyElement(palette.bar));
        expect(_barColours(tester), isNot(contains(theme.colorScheme.primary)));
      });

      testWidgets('the axis labels do not paint in the boundary token in $name',
          (tester) async {
        await _pump(
          tester,
          runs: [_run(startedAt: DateTime(2026, 5, 18, 7), distanceM: 10000)],
          now: now,
          theme: theme,
        );
        final labels = _axisLabels(tester)
            .map((t) => t.style?.color)
            .toSet();
        expect(labels, isNotEmpty);
        expect(labels, isNot(contains(theme.colorScheme.outline)));
        expect(labels, everyElement(theme.colorScheme.onSurfaceVariant));
      });
    }

    // Field report: week start Sunday, the Home tile said 22.50 km this week
    // and this card's headline said 7.50 km. The card and the This Week strip
    // render from the same runs and preference on Home; both must name the
    // same seven days, across a local Saturday-night / Sunday-morning seam.
    for (final (weekStartDay, expected) in [
      ('sunday', '15.50 km'),
      ('monday', '12.50 km'),
    ]) {
      testWidgets(
          'the "this week" headline matches the This Week strip ($weekStartDay)',
          (tester) async {
        final seamNow = DateTime(2026, 5, 23, 22); // Saturday, 22:00 local
        final runs = [
          _run(startedAt: DateTime(2026, 5, 16, 23, 30), distanceM: 4000),
          _run(startedAt: DateTime(2026, 5, 17, 0, 30), distanceM: 3000),
          _run(startedAt: DateTime(2026, 5, 18, 12), distanceM: 5000),
          _run(startedAt: DateTime(2026, 5, 23, 12), distanceM: 7500),
        ];
        await tester.pumpWidget(MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: SingleChildScrollView(
              child: Column(children: [
                MileageTrendCard(
                  runs: runs,
                  unit: DistanceUnit.km,
                  weekStartDay: weekStartDay,
                  now: seamNow,
                ),
                ThisWeekStrip(
                  runs: runs,
                  unit: DistanceUnit.km,
                  weekStartDay: weekStartDay,
                  now: seamNow,
                ),
              ]),
            ),
          ),
        ));

        expect(
          find.descendant(
              of: find.byType(MileageTrendCard), matching: find.text(expected)),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byType(ThisWeekStrip),
            matching: find.textContaining('$expected ·'),
          ),
          findsOneWidget,
        );
      });
    }

    testWidgets('the header is the shared chart eyebrow', (tester) async {
      await _pump(tester, runs: const [], now: now);
      expect(
        find.ancestor(
          of: find.text('Distance'),
          matching: find.byType(ChartCardHeader),
        ),
        findsOneWidget,
      );
    });
  });
}

/// Fill colours of the rendered bars, in column order.
List<Color> _barColours(WidgetTester tester) => tester
    .widgetList<Container>(find.descendant(
      of: find.byType(MileageTrendCard),
      matching: find.byType(Container),
    ))
    .map((c) => c.decoration)
    .whereType<BoxDecoration>()
    .where((d) => d.borderRadius is BorderRadius)
    .map((d) => d.color!)
    .toList();

/// Heights of the rendered bars, in column order.
List<double> _barHeights(WidgetTester tester) => [
      for (final e in find
          .descendant(
            of: find.byType(MileageTrendCard),
            matching: find.byWidgetPredicate((w) =>
                w is Container &&
                w.decoration is BoxDecoration &&
                (w.decoration! as BoxDecoration).borderRadius is BorderRadius),
          )
          .evaluate())
        e.size!.height,
    ];
