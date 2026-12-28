// The way to a movement's figure and how-to text from outside the session
// player: nothing while the gate is off or the movement has no drawing, a
// sheet with the figure and the text otherwise, and both hold on the
// narrowest phone in the light and dark themes at 1x and 2x text.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ui_kit/ui_kit.dart' show AppTheme;

import '../lib/exercise_demo_gate.dart';
import '../lib/exercise_demonstration.dart';
import '../lib/exercise_demos.dart';
import '../lib/gym_prs.dart' show normaliseExerciseName;
import '../lib/l10n/gen/app_localizations.dart';
import '../lib/widgets/exercise_catalogue_picker.dart';
import '../lib/widgets/gym_compose_sheet.dart' show GymCatalogueEntry;
import 'exercise_demo_fixture.dart';
import 'worst_case_layout.dart';

const _entry = Key('exercise-how-to-entry');
const _figure = Key('exercise-demo-figure');

GymCatalogueEntry _row(String id, String name, {String? authorId}) => (
      name: name,
      id: id,
      category: 'core',
      authorId: authorId,
      nameKey: normaliseExerciseName(name),
    );

Widget _app(Widget home, {ThemeData? theme, double scale = 1}) => MaterialApp(
      theme: theme ?? AppTheme.light,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(scale)),
        child: child!,
      ),
      home: home,
    );

double _contrast(Color a, Color b) {
  final la = a.computeLuminance(), lb = b.computeLuminance();
  return (la > lb ? la + 0.05 : lb + 0.05) / (la > lb ? lb + 0.05 : la + 0.05);
}

/// The colour the figure is actually drawn over: the nearest opaque Material
/// behind it (the sheet in the how-to, the page in the player).
Color _backdrop(WidgetTester tester) => tester
    .widgetList<Material>(find.ancestor(
        of: find.byKey(_figure), matching: find.byType(Material)))
    .map((m) => m.color)
    .firstWhere((c) => c != null && c.a == 1)!;

void _expectStrokesClear(WidgetTester tester, String where) {
  final p = _painter(tester);
  final behind = _backdrop(tester);
  for (final (tone, colour) in [
    ('ink', p.ink),
    ('muted', p.muted),
    ('accent', p.accent),
  ]) {
    expect(_contrast(colour, behind), greaterThanOrEqualTo(3.0),
        reason: '$tone on what is behind the figure, $where: '
            '${_contrast(colour, behind).toStringAsFixed(2)}');
  }
}

ExerciseDemoPainter _painter(WidgetTester tester) =>
    tester.widget<CustomPaint>(find.byKey(_figure)).painter!
        as ExerciseDemoPainter;

void main() {
  setUp(() {
    exerciseDemosGateValue.value = true;
    exerciseDemoBundleValue.value = ExerciseDemoBundle.parse(demoBundle());
  });
  tearDown(() {
    exerciseDemosGateValue.value = false;
    exerciseDemoBundleValue.value = ExerciseDemoBundle.empty;
  });

  group('the entry point', () {
    testWidgets('gate off: nothing is built', (tester) async {
      exerciseDemosGateValue.value = false;
      await tester.pumpWidget(
          _app(const Scaffold(body: ExerciseHowToEntry(name: 'Bird dog'))));
      expect(find.byKey(_entry), findsNothing);
      expect(find.byType(IconButton), findsNothing);
      expect(find.byKey(_figure), findsNothing);
      expect(tester.getSize(find.byType(ExerciseHowToEntry)), Size.zero);
    });

    testWidgets('gate on, bundle unread: nothing is built', (tester) async {
      exerciseDemoBundleValue.value = ExerciseDemoBundle.empty;
      await tester.pumpWidget(
          _app(const Scaffold(body: ExerciseHowToEntry(name: 'Bird dog'))));
      expect(find.byKey(_entry), findsNothing);
    });

    testWidgets('a movement with no drawing: nothing is built',
        (tester) async {
      await tester.pumpWidget(_app(
          const Scaffold(body: ExerciseHowToEntry(name: 'Hip Thrust'))));
      expect(find.byKey(_entry), findsNothing);
      expect(tester.getSize(find.byType(ExerciseHowToEntry)), Size.zero);
    });

    testWidgets('gate on and a match: a 48 dp button, and no figure until '
        'it is pressed', (tester) async {
      await tester.pumpWidget(_app(const Scaffold(
          body: Center(child: ExerciseHowToEntry(name: 'bird  DOG')))));
      expect(find.byKey(_entry), findsOneWidget);
      expect(find.byTooltip('How to do it'), findsOneWidget);
      expect(find.byKey(_figure), findsNothing);
      final size = tester.getSize(find.byKey(_entry));
      expect(size.width, greaterThanOrEqualTo(48));
      expect(size.height, greaterThanOrEqualTo(48));

      await tester.tap(find.byKey(_entry));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byKey(_figure), findsOneWidget);
      expect(find.bySemanticsLabel('A person doing bird-dog'), findsOneWidget);
      expect(find.text('Set up'), findsOneWidget);
      expect(find.text('Not yet checked by someone qualified'), findsOneWidget);
    });

    testWidgets('the gate going off takes the button away', (tester) async {
      await tester.pumpWidget(
          _app(const Scaffold(body: ExerciseHowToEntry(name: 'Bird dog'))));
      expect(find.byKey(_entry), findsOneWidget);
      exerciseDemosGateValue.value = false;
      await tester.pump();
      expect(find.byKey(_entry), findsNothing);
    });

    testWidgets('reduced motion: the sheet\'s figure holds the still pose',
        (tester) async {
      await tester.pumpWidget(MaterialApp(
        theme: AppTheme.light,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: true),
          child: child!,
        ),
        home: const Scaffold(body: ExerciseHowToEntry(name: 'Bird dog')),
      ));
      await tester.tap(find.byKey(_entry));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      final before = _painter(tester).position.value;
      await tester.pump(const Duration(milliseconds: 700));
      expect(_painter(tester).position.value, before);
      expect(before, 0.5);
      expect(tester.binding.hasScheduledFrame, isFalse);
    });
  });

  group('on a catalogue picker row', () {
    final catalogue = [_row('1', 'Bird dog'), _row('2', 'Hip Thrust')];

    testWidgets('gate off: the rows are as they were', (tester) async {
      exerciseDemosGateValue.value = false;
      await tester.pumpWidget(
          _app(ExerciseCataloguePickerScreen(catalogue: catalogue)));
      await tester.pump();
      expect(find.text('Bird dog'), findsOneWidget);
      expect(find.byKey(_entry), findsNothing);
      expect(find.byKey(_figure), findsNothing);
    });

    testWidgets('gate on: only the movement with a drawing gets the button, '
        'and no row draws a figure', (tester) async {
      await tester.pumpWidget(
          _app(ExerciseCataloguePickerScreen(catalogue: catalogue)));
      await tester.pump();
      expect(find.text('Hip Thrust'), findsOneWidget);
      expect(find.byKey(_entry), findsOneWidget);
      expect(find.byKey(_figure), findsNothing);
      expect(
          find.descendant(
              of: find.widgetWithText(ListTile, 'Bird dog'),
              matching: find.byKey(_entry)),
          findsOneWidget);
    });

    testWidgets('the button opens the how-to and does not pick the row',
        (tester) async {
      Object? picked = 'nothing';
      await tester.pumpWidget(_app(Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () async {
              picked = await Navigator.of(context).push<Object?>(
                MaterialPageRoute(
                    builder: (_) =>
                        ExerciseCataloguePickerScreen(catalogue: catalogue)),
              );
            },
            child: const Text('open'),
          ),
        ),
      )));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(_entry));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byKey(_figure), findsOneWidget);
      expect(picked, 'nothing');

      await tester.binding.handlePopRoute();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byKey(_figure), findsNothing);
      await tester.tap(find.text('Bird dog'));
      await tester.pumpAndSettle();
      expect(picked, isNot('nothing'));
    });

    worstCaseTestWidgets('Catalogue picker with the how-to button',
        (tester, locale) async {
      await tester.pumpWidget(worstCaseApp(
          locale: locale,
          home: ExerciseCataloguePickerScreen(catalogue: [
            _row('3', 'Bird-dog', authorId: 'me'),
            _row('2', 'Hip Thrust'),
          ])));
      await tester.pump();
      expect(
          find.descendant(
              of: find.widgetWithText(ListTile, 'Bird-dog'),
              matching: find.byType(Chip)),
          findsOneWidget);
      expect(
          find.descendant(
              of: find.widgetWithText(ListTile, 'Bird-dog'),
              matching: find.byKey(_entry)),
          findsOneWidget);
      expectChipLabelsWhole(tester);
    });
  });

  group('light, dark and 320 dp', () {
    final themes = {'light': AppTheme.light, 'dark': AppTheme.dark};

    test('the figure\'s strokes clear 3:1 on the surface in both themes', () {
      for (final MapEntry(key: name, value: theme) in themes.entries) {
        final scheme = theme.colorScheme;
        for (final (tone, colour) in [
          ('ink', scheme.onSurface),
          ('muted', scheme.outline),
          ('accent', scheme.primary),
        ]) {
          expect(_contrast(colour, scheme.surface), greaterThanOrEqualTo(3.0),
              reason: '$tone on the $name surface: '
                  '${_contrast(colour, scheme.surface).toStringAsFixed(2)}');
        }
      }
    });

    for (final MapEntry(key: name, value: theme) in themes.entries) {
      for (final scale in [1.0, 2.0]) {
        testWidgets('the sheet fits 320 dp, $name at ${scale}x: theme '
            'colours, no overflow, the last line reachable, back closes it',
            (tester) async {
          useWorstCasePhone(tester);
          await tester.pumpWidget(_app(
            const Scaffold(
                body: Center(child: ExerciseHowToEntry(name: 'Bird dog'))),
            theme: theme,
            scale: scale,
          ));
          expectNoOverflow(tester, 'entry, $name at ${scale}x');
          await tester.tap(find.byKey(_entry));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 400));
          expectNoOverflow(tester, 'how-to sheet, $name at ${scale}x');

          final scheme = theme.colorScheme;
          final p = _painter(tester);
          expect(p.ink, scheme.onSurface);
          expect(p.muted, scheme.outline);
          expect(p.accent, scheme.primary);
          expect(p.surface, scheme.surface);
          _expectStrokesClear(tester, 'sheet, $name');
          final figure = tester.getSize(find.byKey(_figure));
          expect(figure.width, lessThanOrEqualTo(320));
          expect(figure.height, greaterThan(60));

          final demo = exerciseDemoFor('Bird dog')!;
          final last = find.text(demo.howTo.sides);
          await tester.ensureVisible(last);
          await tester.pump();
          expectNoOverflow(tester, 'how-to sheet scrolled, $name at ${scale}x');
          final bottom = tester.getRect(last).bottom;
          expect(bottom, lessThanOrEqualTo(640 - 48),
              reason: 'the last line clears the navigation bar');

          await tester.binding.handlePopRoute();
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 400));
          expect(find.byKey(_figure), findsNothing);
          expect(find.byKey(_entry), findsOneWidget);
        });
      }
    }

    for (final MapEntry(key: name, value: theme) in themes.entries) {
      for (final scale in [1.0, 2.0]) {
        testWidgets('the session player\'s figure and button fit 320 dp, '
            '$name at ${scale}x', (tester) async {
          useWorstCasePhone(tester);
          final demo = exerciseDemoFor('Bird dog')!;
          await tester.pumpWidget(_app(
            Scaffold(
              body: Center(
                child: SizedBox(
                    height: 260, child: ExerciseDemonstration(demo: demo)),
              ),
            ),
            theme: theme,
            scale: scale,
          ));
          await tester.pump(const Duration(milliseconds: 100));
          expectNoOverflow(tester, 'figure, $name at ${scale}x');
          _expectStrokesClear(tester, 'player, $name');
          final button = find.byKey(const Key('exercise-demo-how-to'));
          expect(tester.getSize(button).height, greaterThanOrEqualTo(48));
          await tester.tap(button);
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 400));
          expectNoOverflow(tester, 'player how-to sheet, $name at ${scale}x');
          expect(find.text('Set up'), findsOneWidget);
        });
      }
    }
  });
}
