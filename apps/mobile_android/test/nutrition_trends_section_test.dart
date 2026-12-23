// ignore_for_file: avoid_relative_lib_imports
import 'package:core_models/core_models.dart' show FoodEntry;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ui_kit/ui_kit.dart' show AppTheme, StatusPill;

import '../lib/diary_day.dart' show trailingDates;
import '../lib/l10n/gen/app_localizations.dart';
import '../lib/nutrition_targets.dart';
import '../lib/widgets/nutrition_trends_section.dart';
import 'app_font.dart';
import 'worst_case_layout.dart';

// 2026-12-22 is a Tuesday; the week runs from Wednesday the 16th.
const _today = '2026-12-22';
final _week = trailingDates(_today, 7);

const _targets = NutritionTargets(
    calories: 2650,
    baseCalories: 2150,
    exerciseKcal: 500,
    proteinG: 140,
    carbsG: 360,
    fatG: 75);

FoodEntry _food({
  double? kcal,
  double? protein,
  double? sodium,
  double? fiber,
  double? sugar,
  double? satFat,
  double? cholesterol,
}) =>
    FoodEntry(
      id: 'f',
      itemName: 'Food',
      calories: kcal,
      proteinG: protein,
      sodiumMg: sodium,
      fiberG: fiber,
      sugarG: sugar,
      saturatedFatG: satFat,
      cholesterolMg: cholesterol,
    );

NutritionTrendsSection _section({
  Map<String, List<FoodEntry>>? entries,
  Set<String>? known,
  Map<String, int>? goals,
  NutritionTargets? targets = _targets,
  int exerciseMinutes = 0,
  bool isToday = true,
}) =>
    NutritionTrendsSection(
      selected: _today,
      isToday: isToday,
      entriesByDay: entries ??
          {
            _today: [_food(kcal: 1000)]
          },
      knownDays: known ?? _week.toSet(),
      goals: goals ?? {for (final d in _week) d: 2000},
      targets: targets,
      exerciseMinutes: exerciseMinutes,
    );

final _full = {
  for (final (i, d) in _week.indexed)
    if (i != 2)
      d: [
        _food(
            kcal: 1700.0 + i * 260,
            protein: 100.0 + i * 15,
            sodium: 2500,
            fiber: 31,
            sugar: 62.5,
            satFat: 21.4,
            cholesterol: 310),
        if (i == 6) _food(kcal: 180),
      ],
};

final _variants = [
  _section(entries: _full, isToday: false),
  _section(entries: _full, known: {_today, _week.first}),
  _section(entries: _full, known: const {}, targets: null, goals: const {}),
  _section(entries: {
    _today: [_food(sodium: 650, sugar: 12.5)]
  }),
  _section(entries: const {}),
];

Future<void> _pump(WidgetTester tester, Widget section, {ThemeData? theme}) =>
    tester.pumpWidget(MaterialApp(
      theme: theme ?? AppTheme.light,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(body: SingleChildScrollView(child: section)),
    ));

List<SemanticsData> _days(WidgetTester tester) => [
      for (final n in find.semantics
          .byPredicate((n) => RegExp(r'^(Mon|Tue|Wed|Thu|Fri|Sat|Sun), Dec')
              .hasMatch(n.label))
          .evaluate())
        n.getSemanticsData(),
    ];

void main() {
  for (final (name, theme) in [
    ('light', AppTheme.light),
    ('dark', AppTheme.dark),
  ]) {
    worstCaseTestWidgets('Nutrients and trends, $name', (tester, locale) async {
      for (final section in _variants) {
        await tester.pumpWidget(worstCaseApp(
          locale: locale,
          theme: theme,
          home: Scaffold(
            body: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: section,
            ),
          ),
        ));
        await tester.pump();
        expectNoOverflow(tester, 'Nutrients and trends');
      }
    });
  }

  testWidgets('a day with no food draws nothing', (tester) async {
    await _pump(
        tester,
        _section(entries: {
          _week[3]: [_food(kcal: 900, sodium: 10)]
        }));
    expect(find.byType(Text), findsNothing);
  });

  testWidgets('a nutrient no food carries is left out', (tester) async {
    await _pump(
        tester,
        _section(entries: {
          _today: [_food(kcal: 200, sodium: 650)]
        }));
    expect(find.text('Nutrients and trends'), findsOneWidget);
    expect(find.text('650 / 2300 mg'), findsOneWidget);
    expect(find.text('1650 mg left'), findsOneWidget);
    expect(find.text('Fiber'), findsNothing);
    await _pump(tester, _section());
    expect(find.text('Nutrients'), findsNothing);
    expect(find.text('Last 7 days'), findsOneWidget);
  });

  testWidgets('a total some foods do not report is "at least", with no "left"',
      (tester) async {
    final handle = tester.ensureSemantics();
    await _pump(
        tester,
        _section(entries: {
          _today: [_food(kcal: 200, sodium: 650), _food(kcal: 180)]
        }));
    expect(find.text('at least 650 / 2300 mg'), findsOneWidget);
    expect(find.textContaining('mg left'), findsNothing);
    expect(find.text('No daily target'), findsNothing);
    final row =
        tester.getSemantics(find.text('at least 650 / 2300 mg')).label;
    expect(row, contains('Sodium\n'));
    expect(row, contains('at least 650 mg of 2300 mg'));
    expect(row, contains('1 of 2 logged items report Sodium'));
    handle.dispose();
  });

  testWidgets('a day not loaded claims only what its held food proves',
      (tester) async {
    await _pump(
        tester,
        _section(
          known: const {},
          entries: {
            _today: [_food(kcal: 200, sodium: 2400, fiber: 4, sugar: 9)]
          },
        ));
    expect(find.text('at least 2400 / 2300 mg'), findsOneWidget);
    expect(find.text('100 mg over'), findsOneWidget);
    expect(find.text('at least 4 / 30 g'), findsOneWidget);
    expect(find.textContaining(' left'), findsNothing);
    expect(find.text('No daily target'), findsNothing);
  });

  testWidgets('each day is read out, and only a loaded one can be empty',
      (tester) async {
    final handle = tester.ensureSemantics();
    await _pump(
        tester,
        _section(
          known: {_week[4], _week[5], _today},
          entries: {
            _week[1]: [_food(kcal: 900)],
            _week[5]: [_food(sodium: 5)],
            _today: [_food(kcal: 1200), _food()],
          },
          goals: {_week[1]: 2000, _today: 2650},
        ));
    expect([
      for (final d in _days(tester)) (d.label, d.value)
    ], [
      ('Wed, Dec 16', ''),
      ('Thu, Dec 17, at least 900 kcal', 'Daily goal: 2,000 kcal'),
      ('Fri, Dec 18', ''),
      ('Sat, Dec 19', ''),
      ('Sun, Dec 20, nothing logged', ''),
      ('Mon, Dec 21', ''),
      ('Tue, Dec 22, 1,200 kcal', 'Daily goal: 2,650 kcal'),
    ]);
    expect(find.text('?'), findsNWidgets(4));
    handle.dispose();
  });

  testWidgets('each day is measured against its own goal', (tester) async {
    await _pump(
        tester,
        _section(
          entries: {
            _week[5]: [_food(kcal: 1900)],
            _today: [_food(kcal: 2900)],
          },
          goals: {for (final d in _week) d: d == _today ? 3000 : 2000},
        ));
    // 100 under each day's own goal; against today's alone it would read 600.
    expect(find.text('100 under goal/day'), findsOneWidget);
    final lines = [
      for (final e in find.byType(Tooltip).evaluate())
        tester.getTopLeft(find.byWidget(e.widget)).dy,
    ];
    expect(lines, hasLength(7));
    expect(lines.take(6).toSet(), hasLength(1));
    expect(lines.last, lessThan(lines.first));
  });

  testWidgets('no week summary while a day is unread or lacks its goal',
      (tester) async {
    final entries = {
      _week[5]: [_food(kcal: 1900, protein: 150)],
      _today: [_food(kcal: 2300, protein: 20)],
    };
    await _pump(tester, _section(entries: entries));
    expect(find.text('100 over goal/day'), findsOneWidget);
    expect(find.text('Protein 1/2 days'), findsOneWidget);

    await _pump(tester,
        _section(entries: entries, known: {..._week}..remove(_week[0])));
    expect(find.byType(StatusPill), findsNothing);

    await _pump(tester, _section(entries: entries, goals: {_today: 2000}));
    expect(find.textContaining('goal/day'), findsNothing);
    expect(find.text('Protein 1/2 days'), findsOneWidget);

    await _pump(
        tester,
        _section(
            entries: entries, goals: {_week[5]: 2000, _today: 2000}));
    expect(find.text('100 over goal/day'), findsOneWidget,
        reason: 'a day with nothing logged is not compared, so needs no goal');
  });

  testWidgets('another day names the date its week ends on', (tester) async {
    await _pump(tester, _section(isToday: false));
    expect(find.text('7 days to Dec 22, 2026'), findsOneWidget);
  });

  testWidgets('its text has enough contrast in both themes', (tester) async {
    final handle = tester.ensureSemantics();
    for (final theme in [AppTheme.light, AppTheme.dark]) {
      await _pump(tester, _section(entries: _full), theme: theme);
      await tester.pumpAndSettle();
      await expectLater(tester, meetsGuideline(textContrastGuideline));
    }
    handle.dispose();
  });

  // Last: a loaded font stays for the rest of the file.
  testWidgets('no pill is cut short at 320 dp and 2x in any locale',
      (tester) async {
    await loadAppFont();
    useWorstCasePhone(tester);
    for (final locale in AppLocalizations.supportedLocales) {
      await tester.pumpWidget(worstCaseApp(
        locale: locale,
        home: Scaffold(
          body: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: _section(entries: _full),
          ),
        ),
      ));
      await tester.pump();
      for (final e in find
          .descendant(
              of: find.byType(StatusPill), matching: find.byType(RichText))
          .evaluate()) {
        final text = e.renderObject! as RenderParagraph;
        expect(text.didExceedMaxLines, isFalse,
            reason: '$locale: ${text.text.toPlainText()}');
      }
    }
  });
}
