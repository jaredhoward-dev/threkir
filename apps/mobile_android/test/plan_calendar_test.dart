import 'dart:ui' show SemanticsAction;

import 'package:core_models/core_models.dart' hide Route;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ui_kit/ui_kit.dart';
import '../lib/l10n/date_format.dart';
import '../lib/l10n/gen/app_localizations.dart';
import '../lib/l10n/locale_support.dart' show localeToTag;
import '../lib/preferences.dart';
import '../lib/training.dart';
import '../lib/widgets/plan_calendar.dart';
import '../lib/widgets/plan_day_cell.dart';
import '../lib/workout_kind_color.dart';
import 'app_font.dart';
import 'worst_case_layout.dart' show expectNoOverflow;

/// The kind edge is a `foregroundDecoration` left border on the cell Container;
/// reading it back is how the mark's colour is pinned without a golden.
Color _kindEdgeColor(WidgetTester tester, Finder label) {
  final container = tester.widgetList<Container>(
    find.ancestor(of: label, matching: find.byType(Container)),
  ).firstWhere((c) => c.foregroundDecoration is BoxDecoration &&
      (c.foregroundDecoration as BoxDecoration).border != null);
  return ((container.foregroundDecoration as BoxDecoration).border as Border)
      .left
      .color;
}

/// Fails when a text in the calendar lost its end, or broke inside a word.
void _expectTextWhole(WidgetTester tester, String where) {
  for (final para in tester.renderObjectList<RenderParagraph>(find.descendant(
      of: find.byType(PlanCalendar), matching: find.byType(RichText)))) {
    final said = para.text.toPlainText();
    expect(para.didExceedMaxLines, isFalse, reason: '$where cut "$said"');
    for (final word in RegExp(r'\S+').allMatches(said)) {
      final lines = para
          .getBoxesForSelection(
              TextSelection(baseOffset: word.start, extentOffset: word.end))
          .map((b) => b.top.round())
          .toSet();
      expect(lines, hasLength(1),
          reason: '$where broke "${word[0]}" across lines');
    }
  }
}

PlanWorkoutRow _session(String id, DateTime day, String kind, double? metres) =>
    PlanWorkoutRow(
      id: id,
      weekId: 'w',
      scheduledDate: day,
      kind: kind,
      targetDistanceM: metres,
      manuallyCompleted: false,
    );

/// The calendar as the plan page lays it out: 16 dp from each screen edge.
Future<void> _pumpOnPhone(
  WidgetTester tester, {
  required double width,
  required double scale,
  Locale locale = const Locale('en'),
  DateTime? today,
  List<PlanWorkoutRow>? workouts,
  void Function(PlanWorkoutRow)? onSelect,
}) async {
  tester.view.physicalSize = Size(width, 4000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
    theme: AppTheme.light,
    locale: locale,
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
        child: PlanCalendar(
          startDate: DateTime(2026, 8, 3),
          endDate: DateTime(2026, 10, 11),
          today: today ?? DateTime(2026, 9, 16),
          workouts: workouts ?? _marathonPlan,
          onSelect: onSelect,
        ),
      ),
    ),
  ));
  await tester.pump();
}

final _marathonPlan = [
  _session('easy', DateTime(2026, 9, 1), 'easy', 6400),
  _session('recovery', DateTime(2026, 9, 2), 'recovery', 12500),
  _session('rest', DateTime(2026, 9, 3), 'rest', null),
  _session('walkrun', DateTime(2026, 9, 4), 'walk_run', 5000),
  _session('interval', DateTime(2026, 9, 9), 'interval', 9700),
  _session('tempo', DateTime(2026, 9, 18), 'tempo', 11200),
  _session('pace', DateTime(2026, 9, 22), 'marathon_pace', 22800),
  _session('long', DateTime(2026, 9, 27), 'long', 42195),
  _session('race', DateTime(2026, 10, 11), 'race', 42195),
];

void main() {
  setUpAll(loadAppFont);

  testWidgets('renders the start month with workout pills', (tester) async {
    // "Today" is the plan's first day, so the calendar opens on the start
    // month, where the TEMPO pill lives.
    final start = DateTime(2024, 4, 1);
    final end = DateTime(2024, 6, 30);
    final wo = PlanWorkoutRow(
      id: 'wo1',
      weekId: 'wk1',
      scheduledDate: DateTime(2024, 4, 15),
      kind: 'tempo',
      targetDistanceM: 10000,
      manuallyCompleted: false,
    );

    await tester.pumpWidget(MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(
        body: PlanCalendar(
          startDate: start,
          endDate: end,
          today: start,
          workouts: [wo],
        ),
      ),
    ));
    await tester.pump();

    // The kind label is uppercased in the cell.
    expect(find.text('TEMPO'), findsOneWidget);
    // Starting month opens to today (or first available month). Either way the
    // header text should match a real month string.
    expect(find.byIcon(Icons.chevron_left), findsOneWidget);
    expect(find.byIcon(Icons.chevron_right), findsOneWidget);
  });

  testWidgets('navigates between months via chevrons', (tester) async {
    final start = DateTime(2026, 1, 1);
    final end = DateTime(2026, 12, 31);
    await tester.pumpWidget(MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(
        body: PlanCalendar(
          startDate: start,
          endDate: end,
          today: start,
          workouts: const [],
        ),
      ),
    ));
    // The previous-month chevron should be enabled when the visible
    // month isn't the first one. For determinism, push next a few times
    // then back.
    await tester.tap(find.byIcon(Icons.chevron_right));
    await tester.pump();
    await tester.tap(find.byIcon(Icons.chevron_left));
    await tester.pump();
    // No assertion on text — the point is the buttons don't crash and
    // the widget rebuilds without throwing.
  });

  testWidgets('shows a tick on completed workouts', (tester) async {
    // Past-dated for the same wall-clock determinism reason as the
    // first test — see that comment.
    final start = DateTime(2024, 4, 1);
    final end = DateTime(2024, 4, 30);
    final wo = PlanWorkoutRow(
      id: 'wo1',
      weekId: 'wk1',
      scheduledDate: DateTime(2024, 4, 10),
      kind: 'long',
      targetDistanceM: 18000,
      completedRunId: 'run-1',
      manuallyCompleted: false,
    );
    await tester.pumpWidget(MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(
        body: PlanCalendar(
          startDate: start,
          endDate: end,
          today: start,
          workouts: [wo],
        ),
      ),
    ));
    await tester.pump();
    // The completed marker is the small filled tick icon.
    expect(find.byIcon(Icons.check_circle), findsOneWidget);
  });

  testWidgets('shows a tick on a manually-completed workout (no linked run)',
      (tester) async {
    final start = DateTime(2024, 4, 1);
    final end = DateTime(2024, 4, 30);
    final wo = PlanWorkoutRow(
      id: 'wo1',
      weekId: 'wk1',
      scheduledDate: DateTime(2024, 4, 10),
      kind: 'tempo',
      targetDistanceM: 8000,
      completedRunId: null,
      manuallyCompleted: true,
    );
    await tester.pumpWidget(MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(
        body: PlanCalendar(
          startDate: start,
          endDate: end,
          today: start,
          workouts: [wo],
        ),
      ),
    ));
    await tester.pump();
    expect(find.byIcon(Icons.check_circle), findsOneWidget);
  });

  testWidgets('month header survives a narrow width without overflowing',
      (tester) async {
    final start = DateTime(2024, 4, 1);
    final end = DateTime(2024, 4, 30);
    await tester.pumpWidget(MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(
        body: Center(
          child: SizedBox(
            width: 200,
            child: SingleChildScrollView(
              child: PlanCalendar(
                startDate: start,
                endDate: end,
                today: start,
                workouts: const [],
              ),
            ),
          ),
        ),
      ),
    ));
    await tester.pump();
    // The month title sits between two chevron buttons; at 200 it must wrap
    // or move above them instead of throwing a RenderFlex overflow (the
    // harness fails the test on one).
    expect(find.byIcon(Icons.chevron_left), findsOneWidget);
    expect(find.byIcon(Icons.chevron_right), findsOneWidget);
  });

  // Issue #666 round 12. The kind hue is a MARK on the cell edge; the kind
  // LABEL reads the `onSurface` text token, because the palette is measured to
  // 1.4.11's 3:1 and the label owes 1.4.3's 4.5:1.
  testWidgets('the kind hue paints the cell edge and never the label',
      (tester) async {
    final start = DateTime(2024, 4, 1);
    final end = DateTime(2024, 4, 30);
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(
        body: PlanCalendar(
          startDate: start,
          endDate: end,
          today: start,
          workouts: [
            PlanWorkoutRow(
              id: 'wo1',
              weekId: 'wk1',
              scheduledDate: DateTime(2024, 4, 15),
              kind: 'marathon_pace',
              targetDistanceM: 20000,
              manuallyCompleted: false,
            ),
          ],
        ),
      ),
    ));
    await tester.pump();

    final label = find.text('MARATHON PACE');
    expect(label, findsOneWidget);
    expect(
      _kindEdgeColor(tester, label),
      workoutKindMarkColor(AppTheme.light, WorkoutKind.marathonPace),
    );
    final style = tester.widget<Text>(label).style!;
    expect(style.color, AppTheme.light.colorScheme.onSurface);
    for (final c in ChartPalette.light.kinds) {
      expect(style.color, isNot(c));
    }
  });

  // A 0.55 opacity over the whole cell subtree drops `onSurfaceVariant` to
  // 2.582:1 on the light card, so a planned session that happens to fall in the
  // grid's leading or trailing week is not dimmed — only empty chrome cells are.
  testWidgets('an out-of-month cell carrying a workout is not dimmed',
      (tester) async {
    // April 2024 opens first; 2024-05-01 is a Wednesday, so it renders in the
    // April grid's trailing row while still inside the plan range.
    final start = DateTime(2024, 4, 1);
    final end = DateTime(2024, 5, 31);
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(
        body: PlanCalendar(
          startDate: start,
          endDate: end,
          today: start,
          workouts: [
            PlanWorkoutRow(
              id: 'wo1',
              weekId: 'wk1',
              scheduledDate: DateTime(2024, 5, 1),
              kind: 'tempo',
              targetDistanceM: 10000,
              manuallyCompleted: false,
            ),
          ],
        ),
      ),
    ));
    await tester.pump();

    final label = find.text('TEMPO');
    expect(label, findsOneWidget);
    expect(find.ancestor(of: label, matching: find.byType(Opacity)),
        findsNothing);
    // The dim still applies to the empty cells around it.
    expect(find.byType(Opacity), findsWidgets);
  });

  group('states, week start and clock', () {
    Future<void> pump(WidgetTester tester,
        {required DateTime today,
        String weekStartDay = 'monday',
        List<PlanWorkoutRow> workouts = const [],
        double width = 800}) async {
      tester.view.physicalSize = Size(width, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
        theme: AppTheme.light,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: SingleChildScrollView(
            child: PlanCalendar(
              key: ValueKey('$today/$weekStartDay'),
              startDate: DateTime(2026, 3, 2),
              endDate: DateTime(2026, 5, 31),
              workouts: workouts,
              today: today,
              weekStartDay: weekStartDay,
            ),
          ),
        ),
      ));
      await tester.pump();
    }

    String firstHeader(WidgetTester tester) {
      final row = find.ancestor(
          of: find.text('Mon'), matching: find.byType(Row)).first;
      return tester
          .widgetList<Text>(find.descendant(of: row, matching: find.byType(Text)))
          .first
          .data!;
    }

    testWidgets('the grid starts on Monday by default and on Sunday when the '
        'runner picked it', (tester) async {
      await pump(tester, today: DateTime(2026, 3, 10));
      expect(firstHeader(tester), 'Mon');
      await pump(tester, today: DateTime(2026, 3, 10), weekStartDay: 'sunday');
      expect(firstHeader(tester), 'Sun');
    });

    testWidgets('opens on the injected day, and on the race month once the '
        'plan is over', (tester) async {
      await pump(tester, today: DateTime(2026, 4, 20));
      expect(find.text('April 2026'), findsOneWidget);
      await pump(tester, today: DateTime(2026, 8, 1));
      expect(find.text('May 2026'), findsOneWidget);
    });

    testWidgets('a past open workout reads as missed, to sight and to a screen '
        'reader', (tester) async {
      await pump(tester, today: DateTime(2026, 3, 12), workouts: [
        PlanWorkoutRow(
          id: 'm',
          weekId: 'w',
          scheduledDate: DateTime(2026, 3, 10),
          kind: 'tempo',
          targetDistanceM: 8000,
          manuallyCompleted: false,
        ),
      ]);
      expect(find.byIcon(Icons.event_busy), findsOneWidget);
      expect(
        find.byWidgetPredicate((w) =>
            w is Semantics &&
            (w.properties.label ?? '').endsWith('Tempo, 8.0 km, missed')),
        findsOneWidget,
      );
    });

    testWidgets('below 600 dp a cell names its kind by abbreviation',
        (tester) async {
      await pump(tester, today: DateTime(2026, 3, 2), width: 360, workouts: [
        PlanWorkoutRow(
          id: 'i',
          weekId: 'w',
          scheduledDate: DateTime(2026, 3, 4),
          kind: 'interval',
          targetDistanceM: 9000,
          manuallyCompleted: false,
        ),
      ]);
      expect(find.text('INTERVALS'), findsNothing);
      expect(find.text('Int'), findsOneWidget);
    });
  });

  // The cell's Semantics excludes its InkWell, so the tap has to be on the
  // node itself: a screen reader's double-tap used to do nothing.
  testWidgets('a screen reader can open a workout from its cell',
      (tester) async {
    final handle = tester.ensureSemantics();
    PlanWorkoutRow? opened;
    final wo = PlanWorkoutRow(
      id: 'wo1',
      weekId: 'wk1',
      scheduledDate: DateTime(2024, 4, 15),
      kind: 'tempo',
      targetDistanceM: 10000,
      manuallyCompleted: false,
    );
    await tester.pumpWidget(MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(
        body: PlanCalendar(
          startDate: DateTime(2024, 4, 1),
          endDate: DateTime(2024, 6, 30),
          today: DateTime(2024, 4, 1),
          workouts: [wo],
          onSelect: (w) => opened = w,
        ),
      ),
    ));
    await tester.pump();

    final label = RegExp(r'Tempo, 10\.0 km');
    expect(
        tester
            .getSemantics(find.bySemanticsLabel(label))
            .getSemanticsData()
            .hasAction(SemanticsAction.tap),
        isTrue);
    tester.semantics.tap(find.semantics.byLabel(label));
    await tester.pump();
    expect(opened?.id, 'wo1');
    handle.dispose();
  });

  group('large text on a narrow phone', () {
    for (final miles in [false, true]) {
      for (final width in [320.0, 360.0]) {
        for (final locale in const [Locale('en'), Locale('de'), Locale('ja')]) {
          for (final scale in [1.0, 1.5, 2.0]) {
            final where = '${miles ? 'miles' : 'km'} at ${scale}x on '
                '${width.round()} dp [${locale.languageCode}]';
            testWidgets('every day reads whole, $where', (tester) async {
              SharedPreferences.setMockInitialValues({'use_miles': miles});
              final prefs = Preferences();
              await tester.runAsync(prefs.init);
              registerActivePreferences(prefs);
              addTearDown(() async {
                SharedPreferences.setMockInitialValues({});
                final km = Preferences();
                await km.init();
                registerActivePreferences(km);
              });
              await _pumpOnPhone(tester,
                  width: width, scale: scale, locale: locale);
              expectNoOverflow(tester, where);
              expect(find.text(miles ? '26 mi' : '42 km'), findsWidgets);
              _expectTextWhole(tester, where);
            });
          }
        }
      }
    }

    testWidgets('a month too large for columns lists its planned days and '
        'today, in order', (tester) async {
      await _pumpOnPhone(tester, width: 320, scale: 1.5);
      final cells = tester.widgetList<PlanDayCell>(find.byType(PlanDayCell));
      expect(cells.map((c) => c.header), [
        for (final d in [1, 2, 3, 4, 9, 16, 18, 22, 27])
          formatDowDateShort(DateTime(2026, 9, d), 'en'),
      ]);
      expect(cells.where((c) => c.isToday).map((c) => c.header),
          [formatDowDateShort(DateTime(2026, 9, 16), 'en')]);
      for (final cell in find.byType(PlanDayCell).evaluate()) {
        expect(cell.size!.width, closeTo(320 - 32 - 26, 2));
        expect(cell.size!.height, greaterThanOrEqualTo(48));
      }
      expect(find.text('MARATHON PACE'), findsOneWidget);
    });

    testWidgets('the list opens a day by tap and by screen reader, and changes '
        'month', (tester) async {
      final handle = tester.ensureSemantics();
      final opened = <String>[];
      await _pumpOnPhone(tester,
          width: 320, scale: 2, onSelect: (w) => opened.add(w.id));
      await tester.tap(find.byKey(const ValueKey('planDayCell-2026-09-27')));
      tester.semantics.tap(
          find.semantics.byLabel(RegExp(r'Sep 18: Tempo, 11\.2 km')));
      expect(opened, ['long', 'tempo']);

      await tester.tap(find.byTooltip('Next month'));
      await tester.pump();
      expect(find.text('October 2026'), findsOneWidget);
      expect(tester.widget<PlanDayCell>(find.byType(PlanDayCell)).header,
          formatDowDateShort(DateTime(2026, 10, 11), 'en'));
      await tester.tap(find.byTooltip('Previous month'));
      await tester.pump();
      expect(find.text('September 2026'), findsOneWidget);
      handle.dispose();
    });

    for (final width in [600.0, 640.0, 844.0]) {
      for (final scale in [1.0, 1.5, 2.0]) {
        testWidgets('a phone on its side cuts no kind, ${width.round()} dp at '
            '${scale}x', (tester) async {
          for (final locale in AppLocalizations.supportedLocales) {
            await _pumpOnPhone(tester,
                width: width, scale: scale, locale: locale);
            _expectTextWhole(tester, '$locale $width ${scale}x');
          }
        });
      }
    }

    testWidgets('a wide screen names a kind in full while it fits',
        (tester) async {
      await _pumpOnPhone(tester, width: 844, scale: 1);
      expect(find.text('MARATHON PACE'), findsOneWidget);
      expect(
          tester
              .widgetList<PlanDayCell>(find.byType(PlanDayCell))
              .map((c) => c.layout)
              .toSet(),
          {PlanDayLayout.fullKind});
    });

    testWidgets('a 320 dp phone lists a plan whose rest days it would cut',
        (tester) async {
      await _pumpOnPhone(tester, width: 320, scale: 1);
      expect(find.text('REST'), findsOneWidget);
    });

    testWidgets('a listed month with nothing planned still shows its days',
        (tester) async {
      await _pumpOnPhone(tester,
          width: 320, scale: 2, today: DateTime(2026, 8, 1));
      expect(find.text('August 2026'), findsOneWidget);
      // The plan starts on the 3rd.
      expect(find.byType(PlanDayCell), findsNWidgets(29));
    });

    testWidgets('at normal text the month stays seven columns from 360 dp',
        (tester) async {
      for (final width in [360.0, 390.0, 640.0, 844.0]) {
        for (final locale in AppLocalizations.supportedLocales) {
          await _pumpOnPhone(tester, width: width, scale: 1, locale: locale);
          expect(
              find.text(formatDow(DateTime(2026, 9, 7), localeToTag(locale))),
              findsOneWidget,
              reason: '$locale at $width');
          expect(tester.getSize(find.byType(PlanDayCell).first).width,
              lessThan(width / 7));
        }
      }
    });
  });
}
