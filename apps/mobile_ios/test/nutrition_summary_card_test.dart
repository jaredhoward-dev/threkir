// ignore_for_file: avoid_relative_lib_imports
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ui_kit/ui_kit.dart' show AppTheme, ProgressBar;

import '../lib/l10n/gen/app_localizations.dart';
import '../lib/l10n/locale_support.dart';
import '../lib/l10n/number_format.dart';
import '../lib/nutrition_targets.dart';
import '../lib/nutrition_totals.dart';
import '../lib/widgets/nutrition_summary_card.dart';
import 'app_font.dart';
import 'worst_case_layout.dart';

const _targets = NutritionTargets(
    calories: 2650,
    baseCalories: 2150,
    exerciseKcal: 500,
    proteinG: 140,
    carbsG: 360,
    fatG: 75);

MacroTotals _ate(int kcal, {int protein = 53, int fat = 34}) =>
    MacroTotals(calories: kcal, proteinG: protein, carbsG: 130, fatG: fat);

NutritionSummaryCard _card({
  MacroTotals? consumed,
  String? unknownMessage,
  NutritionTargets? targets = _targets,
  bool targetsKnown = true,
  bool isToday = true,
  bool expanded = false,
  ValueChanged<bool>? onExpandedChanged,
  VoidCallback? onOpenTargets,
  VoidCallback? onAddBodyMetrics,
}) =>
    NutritionSummaryCard(
      consumed: consumed,
      unknownMessage: unknownMessage,
      targets: targets,
      targetsKnown: targetsKnown,
      isToday: isToday,
      expanded: expanded,
      onExpandedChanged: onExpandedChanged ?? (_) {},
      onOpenTargets: onOpenTargets ?? () {},
      onAddBodyMetrics: onAddBodyMetrics,
    );

Future<void> _pump(WidgetTester tester, Widget card,
        {ThemeData? theme, Locale? locale}) =>
    tester.pumpWidget(MaterialApp(
      locale: locale,
      theme: theme ?? AppTheme.light,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(body: SingleChildScrollView(child: card)),
    ));

Finder _text(String s) => find.text(s, findRichText: true);

void main() {
  for (final (name, theme) in [
    ('light', AppTheme.light),
    ('dark', AppTheme.dark),
  ]) {
    worstCaseTestWidgets('Nutrition summary, $name', (tester, locale) async {
      for (final card in [
        _card(consumed: _ate(1050), expanded: true),
        _card(consumed: _ate(12770, protein: 150, fat: 190), expanded: true),
        _card(consumed: _ate(2650)),
        _card(
            consumed: _ate(1050),
            targets: null,
            expanded: true,
            onAddBodyMetrics: () {}),
        _card(unknownMessage: l10nFor(locale).commonLoading, expanded: true),
      ]) {
        await tester.pumpWidget(worstCaseApp(
          locale: locale,
          theme: theme,
          home: Scaffold(
            body: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: card,
            ),
          ),
        ));
        await tester.pump();
        expectNoOverflow(tester, 'Nutrition summary');
      }
    });
  }

  testWidgets('closed, it is the calories left, one bar and the toggle',
      (tester) async {
    bool? asked;
    await _pump(tester,
        _card(consumed: _ate(1050), onExpandedChanged: (v) => asked = v));
    expect(_text('1,600 kcal left'), findsOneWidget);
    expect(tester.widget<ProgressBar>(find.byType(ProgressBar)).value,
        closeTo(1050 / 2650, 0.001));
    expect(find.text('Protein'), findsNothing);
    expect(find.text('Targets'), findsNothing);
    expect(tester.getSize(find.byType(NutritionSummaryCard)).height,
        lessThanOrEqualTo(90));
    await tester.tap(find.text('Macros'));
    expect(asked, isTrue);
  });

  testWidgets('open, it shows each macro, the goal and the Targets link',
      (tester) async {
    bool? asked;
    var targets = 0;
    await _pump(
        tester,
        _card(
            consumed: _ate(1050),
            expanded: true,
            onExpandedChanged: (v) => asked = v,
            onOpenTargets: () => targets++));
    expect(find.text('1,050 / 2,650 kcal'), findsOneWidget);
    expect(find.text('53 / 140 g'), findsOneWidget);
    expect(find.text('130 / 360 g'), findsOneWidget);
    expect(find.text('34 / 75 g'), findsOneWidget);
    expect(find.byType(ProgressBar), findsNWidgets(4));
    expect(find.text('Goal 2,150 + 500 kcal burned today'), findsOneWidget);
    await tester.tap(find.text('Targets'));
    expect(targets, 1);
    await tester.tap(find.text('Macros'));
    expect(asked, isFalse);
  });

  for (final (tag, left, over, eaten, goal) in [
    ('en', '1,600 kcal left', '1,120 kcal over', '1,050 kcal eaten',
        'Goal 2,150 + 500 kcal burned today'),
    ('de', '1.600 kcal übrig', '1.120 kcal über dem Ziel',
        '1.050 kcal gegessen', 'Ziel 2.150 + 500 kcal heute verbrannt'),
    ('ja', '残り 1,600 kcal', '1,120 kcal 超過', '摂取 1,050 kcal',
        '目標 2,150 + 本日消費 500 kcal'),
  ]) {
    testWidgets('[$tag] each state is its own sentence, in its own order',
        (tester) async {
      final locale = Locale(tag);
      await _pump(tester, _card(consumed: _ate(1050), expanded: true),
          locale: locale);
      expect(_text(left), findsOneWidget);
      expect(find.text(goal), findsOneWidget);
      await _pump(tester, _card(consumed: _ate(3770)), locale: locale);
      expect(_text(over), findsOneWidget);
      await _pump(tester, _card(consumed: _ate(1050), targets: null),
          locale: locale);
      expect(_text(eaten), findsOneWidget);
    });
  }

  testWidgets('every locale groups the number and draws only it large',
      (tester) async {
    for (final locale in AppLocalizations.supportedLocales) {
      await _pump(tester, _card(consumed: _ate(1050)), locale: locale);
      final figure = formatInteger(1600, localeToTag(locale));
      expect(figure, isNot('1600'), reason: '$locale');
      final large = <String>[];
      tester
          .widget<RichText>(find.descendant(
              of: find.byKey(const Key('nutritionSummaryToggle')),
              matching: find.byWidgetPredicate((w) =>
                  w is RichText && w.text.toPlainText().contains(figure))))
          .text
          .visitChildren((span) {
        if (span is TextSpan && span.style?.fontWeight == FontWeight.w700) {
          large.add(span.text!);
        }
        return true;
      });
      expect(large, [figure], reason: '$locale');
    }
  });

  testWidgets('another day says that day, and no exercise says nothing',
      (tester) async {
    await _pump(
        tester, _card(consumed: _ate(1), isToday: false, expanded: true));
    expect(find.text('Goal 2,150 + 500 kcal burned that day'), findsOneWidget);
    await _pump(
        tester,
        _card(
            consumed: _ate(1),
            expanded: true,
            targets: const NutritionTargets(
                calories: 2150,
                baseCalories: 2150,
                exerciseKcal: 0,
                proteinG: 140,
                carbsG: 360,
                fatG: 75)));
    expect(find.textContaining('burned'), findsNothing);
  });

  testWidgets('over target is said in words and marked, not only coloured',
      (tester) async {
    await _pump(tester,
        _card(consumed: _ate(2770, protein: 150, fat: 90), expanded: true),
        theme: AppTheme.dark);
    expect(_text('120 kcal over'), findsOneWidget);
    expect(find.text('15 over target'), findsOneWidget);
    expect(find.byIcon(Icons.arrow_upward), findsNWidgets(2));
    expect(find.text('Target reached'), findsOneWidget);
    for (final bar
        in tester.widgetList<ProgressBar>(find.byType(ProgressBar))) {
      expect(bar.value, inInclusiveRange(0, 1));
    }
  });

  testWidgets('exactly on target says so', (tester) async {
    await _pump(tester, _card(consumed: _ate(2650)));
    expect(find.text('On target'), findsOneWidget);
    expect(find.byIcon(Icons.arrow_upward), findsNothing);
  });

  testWidgets('no targets: plain totals and the offer, closed or open, no bars',
      (tester) async {
    var added = 0;
    for (final expanded in [false, true]) {
      await _pump(
          tester,
          _card(
              consumed: _ate(1050),
              targets: null,
              expanded: expanded,
              onAddBodyMetrics: () => added++));
      expect(_text('1,050 kcal eaten'), findsOneWidget);
      expect(find.byType(ProgressBar), findsNothing);
      await tester.tap(find.text('Add body metrics'));
    }
    expect(added, 2);
    expect(find.text('53 g'), findsOneWidget);
  });

  testWidgets('targets not known yet: no offer', (tester) async {
    await _pump(
        tester,
        _card(
            consumed: _ate(1050),
            targets: null,
            targetsKnown: false,
            onAddBodyMetrics: () {}));
    expect(_text('1,050 kcal eaten'), findsOneWidget);
    expect(find.text('Add body metrics'), findsNothing);
  });

  testWidgets('a day not known yet prints no 0 and no empty bar',
      (tester) async {
    await _pump(tester, _card(unknownMessage: 'Loading…', expanded: true));
    expect(find.text('Loading…'), findsOneWidget);
    expect(find.text('— / 140 g'), findsOneWidget);
    expect(find.byType(ProgressBar), findsNothing);
    expect(find.textContaining(RegExp(r'^0\b'), findRichText: true),
        findsNothing);
    expect(find.textContaining('kcal left', findRichText: true), findsNothing);
  });

  testWidgets('the toggle reads its figure and its state, at 48 dp',
      (tester) async {
    final handle = tester.ensureSemantics();
    await _pump(tester,
        _card(consumed: _ate(1050), expanded: true, onAddBodyMetrics: () {}));
    expect(
      tester.getSemantics(find.byKey(const Key('nutritionSummaryToggle'))),
      isSemantics(
        label: '1,600 kcal left\nMacros',
        isButton: true,
        hasExpandedState: true,
        isExpanded: true,
        hasTapAction: true,
      ),
    );
    await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
    await expectLater(tester, meetsGuideline(textContrastGuideline));
    await _pump(tester, _card(consumed: _ate(1050)),
        locale: const Locale('ja'));
    expect(
      tester
          .getSemantics(find.byKey(const Key('nutritionSummaryToggle')))
          .label,
      startsWith('残り 1,600 kcal\n'),
    );
    handle.dispose();
  });

  testWidgets('a reader meets the lines in the order they are drawn',
      (tester) async {
    final handle = tester.ensureSemantics();
    List<String> traversal() => [
          for (final n in tester.semantics.simulatedAccessibilityTraversal())
            n.label,
        ];
    await _pump(tester, _card(consumed: _ate(1050), expanded: true));
    expect(traversal(), [
      '1,600 kcal left\nMacros',
      'Calories\n1,050 kcal of 2,650 kcal',
      'Protein\n53 g of 140 g',
      'Carbs\n130 g of 360 g',
      'Fat\n34 g of 75 g',
      'Goal 2,150 + 500 kcal burned today',
      'Targets',
    ]);
    await _pump(tester,
        _card(consumed: _ate(1050), targets: null, onAddBodyMetrics: () {}));
    expect(traversal(), [
      '1,050 kcal eaten\nMacros',
      'Add your height, weight, age and gender to see calorie + macro targets.',
      'Add body metrics',
    ]);
    handle.dispose();
  });

  testWidgets('an amount not known is spoken as such, not as a bare unit',
      (tester) async {
    final handle = tester.ensureSemantics();
    await _pump(tester,
        _card(unknownMessage: 'Loading…', targets: null, expanded: true));
    expect(find.text('— g'), findsNWidgets(3));
    expect(find.bySemanticsLabel('Protein\nLoading…'), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp('—')), findsNothing);
    handle.dispose();
  });

  // Last: a loaded font stays for the file, and the contrast guideline above
  // samples the bar's track instead of Manrope's thinner strokes.
  testWidgets('German over target keeps its words whole beside the toggle',
      (tester) async {
    await loadAppFont();
    useWorstCasePhone(tester);
    for (final scale in [1.0, 2.0]) {
      await tester.pumpWidget(MaterialApp(
        theme: AppTheme.light,
        locale: const Locale('de'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(scale)),
          child: child!,
        ),
        home: Scaffold(
          body: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: _card(consumed: _ate(3770)),
          ),
        ),
      ));
      final headline = tester.getRect(_text('1.120 kcal über dem Ziel'));
      final toggle = tester.getRect(
          find.text(l10nFor(const Locale('de')).nutritionMacrosToggle));
      expect(headline.overlaps(toggle), isFalse, reason: '${scale}x');
      expect(headline.right, lessThanOrEqualTo(288), reason: '${scale}x');
      expect(toggle.right, lessThanOrEqualTo(288), reason: '${scale}x');
      expectNoOverflow(tester, 'German over target at ${scale}x');
    }
  });
}
