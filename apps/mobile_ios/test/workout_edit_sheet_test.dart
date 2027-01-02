import 'dart:async';
import 'dart:io';

import 'package:core_models/core_models.dart' hide Route;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;
import 'package:ui_kit/ui_kit.dart';
import '../lib/preferences.dart';
import '../lib/training.dart' show WorkoutKind;
import '../lib/training_service.dart';
import '../lib/l10n/gen/app_localizations.dart';
import '../lib/widgets/workout_edit_sheet.dart';
import 'app_font.dart';

class _FakeTraining extends TrainingService {
  ({
    String workoutId,
    String? kind,
    String? fromKind,
    PlanWorkoutTargets? targets,
    double? targetDistanceM,
    int? targetPaceSecPerKm,
    String? notes,
    PlanWorkoutRaceFields? race,
    PlanWorkoutRange? rpe,
    PlanWorkoutRange? hr,
    PlanWorkoutSteps? steps,
  })? lastUpdate;
  Object? errorToThrow;

  /// Holds the save open until completed, when set.
  Completer<void>? gate;

  @override
  Future<void> updateWorkout(
    String workoutId, {
    String? kind,
    String? fromKind,
    PlanWorkoutTargets? targets,
    String? notes,
    PlanWorkoutRaceFields? race,
    PlanWorkoutRange? rpe,
    PlanWorkoutRange? hr,
    PlanWorkoutSteps? steps,
  }) async {
    await gate?.future;
    if (errorToThrow != null) throw errorToThrow!;
    lastUpdate = (
      workoutId: workoutId,
      kind: kind,
      fromKind: fromKind,
      targets: targets,
      targetDistanceM: targets?.distanceM,
      targetPaceSecPerKm: targets?.paceSecPerKm,
      notes: notes,
      race: race,
      rpe: rpe,
      hr: hr,
      steps: steps,
    );
  }
}

PlanWorkoutRow _workout({
  String kind = 'tempo',
  double? targetDistanceM = 8000,
  int? targetPaceSecPerKm = 300,
  String? notes = 'Easy effort',
  int? targetDurationSeconds,
  String? raceName,
  String? racePriority,
  Object? structure,
}) =>
    PlanWorkoutRow(
      structure: structure,
      id: 'wo1',
      weekId: 'wk1',
      scheduledDate: DateTime(2026, 4, 25),
      kind: kind,
      targetDistanceM: targetDistanceM,
      targetPaceSecPerKm: targetPaceSecPerKm,
      notes: notes,
      targetDurationSeconds: targetDurationSeconds,
      raceName: raceName,
      racePriority: racePriority,
      manuallyCompleted: false,
    );

Future<bool?> _pumpSheet(
  WidgetTester tester,
  PlanWorkoutRow workout,
  _FakeTraining training, {
  bool hrPrescription = false,
}) async {
  bool? result;
  await tester.binding.setSurfaceSize(const Size(400, 700));
  await tester.pumpWidget(
    MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(
        body: Builder(
          builder: (ctx) => TextButton(
            onPressed: () async {
              result = await showWorkoutEditSheet(
                ctx,
                workout: workout,
                training: training,
                hrPrescription: hrPrescription,
              );
            },
            child: const Text('Open'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('Open'));
  await tester.pumpAndSettle();
  return result;
}

void main() {
  for (final (width, scale) in [
    (360.0, 1.0),
    (360.0, 1.5),
    (360.0, 2.0),
    (320.0, 1.0),
    (320.0, 1.5),
    (320.0, 2.0),
  ]) {
    testWidgets(
        'German labels and errors are shown whole on a $width dp phone at '
        '${scale}x text', (tester) async {
      await loadAppFont();
      tester.view.physicalSize = Size(width, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
        debugShowCheckedModeBanner: false,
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
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showWorkoutEditSheet(
                context,
                workout: _workout(
                    kind: 'race',
                    targetDistanceM: null,
                    targetPaceSecPerKm: null,
                    notes: null),
                training: _FakeTraining(),
                hrPrescription: true,
              ),
              child: const Text('Open'),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      const fields = [
        'workoutEditDistance',
        'workoutEditPace',
        'workoutEditRpeMin',
        'workoutEditRpeMax',
        'workoutEditHrMin',
        'workoutEditHrMax',
      ];
      Future<void> expectWhole(String when) async {
        for (final name in fields) {
          final field = find.byKey(Key(name), skipOffstage: false);
          await tester.ensureVisible(field);
          await tester.pumpAndSettle();
          for (final text in find
              .descendant(of: field, matching: find.byType(RichText))
              .evaluate()) {
            final paragraph = text.renderObject! as RenderParagraph;
            expect(paragraph.didExceedMaxLines, isFalse,
                reason: '$name $when: "${paragraph.text.toPlainText()}"');
          }
        }
      }

      await expectWhole('empty');
      for (final name in ['workoutEditDistance', 'workoutEditPace']) {
        await tester.enterText(
            find.byKey(Key(name), skipOffstage: false), 'x');
      }
      for (final name in ['workoutEditRpeMin', 'workoutEditHrMin']) {
        await tester.enterText(
            find.byKey(Key(name), skipOffstage: false), '999');
      }
      final l10n = AppLocalizations.of(tester.element(find.byType(AppBar)));
      await tester.ensureVisible(find.text(l10n.workoutEditSave));
      await tester.tap(find.text(l10n.workoutEditSave));
      await tester.pumpAndSettle();
      expect(find.text(l10n.workoutEditErrPace, skipOffstage: false),
          findsOneWidget);
      await expectWhole('refused');
    });
  }

  group('WorkoutEditSheet', () {
    testWidgets('pre-populates kind, distance, and notes from the workout',
        (tester) async {
      final training = _FakeTraining();
      await _pumpSheet(tester, _workout(), training);
      // Full-screen dialog presentation (was a bottom sheet).
      expect(find.byType(AppBar), findsOneWidget);
      expect(find.byTooltip('Close'), findsOneWidget);
      // Distance 8.0 km
      expect(find.text('8.0'), findsOneWidget);
      // Notes field
      expect(find.text('Easy effort'), findsOneWidget);
    });

    testWidgets('shows validation error for invalid pace format', (tester) async {
      final training = _FakeTraining();
      await _pumpSheet(tester, _workout(targetPaceSecPerKm: null), training);
      await tester.enterText(
        find.widgetWithText(TextField, 'e.g. 5:30'),
        'notapace',
      );
      await tester.ensureVisible(find.text('Save'));
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Pace must look like'), findsOneWidget);
    });

    testWidgets(
        'invalid distance + pace flag their own fields in ONE save attempt; '
        'editing clears each; save then proceeds (issue #666 U6)',
        (tester) async {
      final training = _FakeTraining();
      await _pumpSheet(
        tester,
        _workout(targetDistanceM: null, targetPaceSecPerKm: null, notes: ''),
        training,
      );
      final distanceField = find.widgetWithText(TextField, 'e.g. 8.0');
      final paceField = find.widgetWithText(TextField, 'e.g. 5:30');
      await tester.enterText(distanceField, 'abc');
      await tester.enterText(paceField, 'notapace');
      await tester.ensureVisible(find.text('Save'));
      await tester.tap(find.text('Save'));
      await tester.pump();

      expect(
          tester.widget<TextField>(distanceField).decoration?.errorText,
          'Enter a positive distance in km');
      expect(tester.widget<TextField>(paceField).decoration?.errorText,
          'Pace must look like 5:30');
      expect(training.lastUpdate, isNull);

      await tester.enterText(distanceField, '10');
      await tester.pump();
      expect(tester.widget<TextField>(distanceField).decoration?.errorText,
          isNull);
      expect(tester.widget<TextField>(paceField).decoration?.errorText,
          isNotNull);

      await tester.enterText(paceField, '5:00');
      await tester.pump();
      await tester.ensureVisible(find.text('Save'));
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(training.lastUpdate, isNotNull);
      expect(training.lastUpdate!.targetDistanceM, closeTo(10000, 1));
      expect(training.lastUpdate!.targetPaceSecPerKm, 300);
    });

    testWidgets('Close returns false and does not call updateWorkout',
        (tester) async {
      final training = _FakeTraining();
      await _pumpSheet(tester, _workout(), training);
      expect(find.text('Cancel'), findsNothing);
      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();
      expect(training.lastUpdate, isNull);
    });

    testWidgets('a save the backend never answers gives up and keeps the sheet',
        (tester) async {
      final training = _FakeTraining()..gate = Completer<void>();
      await _pumpSheet(tester, _workout(), training);
      await tester.ensureVisible(find.text('Save'));
      await tester.tap(find.text('Save'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 16));
      await tester.pump();
      final en = lookupAppLocalizations(const Locale('en'));
      expect(find.textContaining(en.workoutEditSaveError('').trim()),
          findsOneWidget);
      expect(find.text('Save'), findsOneWidget);
    });

    testWidgets('notes past the limit are refused and kept', (tester) async {
      final training = _FakeTraining();
      await _pumpSheet(
        tester,
        _workout(targetDistanceM: 10000, notes: 'old note'),
        training,
      );
      final long = 'n' * 501;
      final notes = find.widgetWithText(TextField, 'old note');
      await tester.ensureVisible(notes);
      await tester.enterText(notes, long);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Save'));
      await tester.tap(find.text('Save'));
      await tester.pump();
      await tester.pump();
      expect(training.lastUpdate, isNull);
      expect(find.text('Too long: 501/500. Shorten the text to continue.'),
          findsOneWidget);
      expect(find.text(long, skipOffstage: false), findsOneWidget);
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
    });

    testWidgets('Save calls updateWorkout with the edited values', (tester) async {
      final training = _FakeTraining();
      await _pumpSheet(
        tester,
        _workout(targetDistanceM: 10000, targetPaceSecPerKm: null, notes: ''),
        training,
      );
      // Edit the distance.
      await tester.enterText(
        find.widgetWithText(TextField, 'e.g. 8.0'),
        '12.0',
      );
      await tester.ensureVisible(find.text('Save'));
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(training.lastUpdate, isNotNull);
      expect(training.lastUpdate!.targetDistanceM, closeTo(12000, 1));
    });
  });

  group('WorkoutEditSheet — race fields', () {
    PlanWorkoutRow race() => _workout(
          kind: 'race',
          targetDistanceM: 56000,
          targetPaceSecPerKm: null,
          notes: '',
          targetDurationSeconds: 23400,
          raceName: 'Two Oceans Ultra',
          racePriority: 'B',
        );

    testWidgets('a non-race workout shows no race fields', (tester) async {
      await _pumpSheet(tester, _workout(), _FakeTraining());
      expect(find.byKey(const Key('workoutEditRaceName')), findsNothing);
      expect(find.byKey(const Key('workoutEditRacePriority')), findsNothing);
      expect(find.byKey(const Key('workoutEditRaceGoal')), findsNothing);
    });

    testWidgets('a race workout pre-populates its name, priority and goal time',
        (tester) async {
      await _pumpSheet(tester, race(), _FakeTraining());
      expect(find.widgetWithText(TextField, 'Two Oceans Ultra'),
          findsOneWidget);
      expect(find.text('B — tune-up race'), findsOneWidget);
      expect(find.textContaining('A B race is a tune-up you race properly'),
          findsOneWidget);
      expect(find.widgetWithText(TextField, '6:30:00'), findsOneWidget);
    });

    testWidgets('Save writes the edited race name, priority and goal time',
        (tester) async {
      final training = _FakeTraining();
      await _pumpSheet(tester, race(), training);
      await tester.ensureVisible(find.byKey(const Key('workoutEditRaceName')));
      await tester.enterText(
          find.byKey(const Key('workoutEditRaceName')), 'Two Oceans');
      await tester.ensureVisible(find.byKey(const Key('workoutEditRaceGoal')));
      await tester.enterText(
          find.byKey(const Key('workoutEditRaceGoal')), '6:15:00');
      await tester.ensureVisible(find.byKey(const Key('workoutEditRacePriority')));
      await tester.tap(find.byKey(const Key('workoutEditRacePriority')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('A — goal race').last);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Save'));
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      final race0 = training.lastUpdate!.race!;
      expect(race0.name, 'Two Oceans');
      expect(race0.priority, 'A');
      expect(race0.goalTimeSec, 22500);
    });

    testWidgets(
        'a sub-hour goal on a race with no distance survives an untouched save',
        (tester) async {
      final training = _FakeTraining();
      await _pumpSheet(
          tester,
          _workout(
            kind: 'race',
            targetDistanceM: null,
            targetPaceSecPerKm: null,
            targetDurationSeconds: 2700,
            raceName: 'Parkrun PB',
          ),
          training);
      expect(find.widgetWithText(TextField, '0:45:00'), findsOneWidget);
      await tester.ensureVisible(find.text('Save'));
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(training.lastUpdate!.race!.goalTimeSec, 2700);
    });

    for (final typed in ['45:00', '5:45']) {
      testWidgets('a two-part goal "$typed" is rejected, not unit-guessed',
          (tester) async {
        final training = _FakeTraining();
        await _pumpSheet(tester, race(), training);
        final goal = find.byKey(const Key('workoutEditRaceGoal'));
        await tester.ensureVisible(goal);
        await tester.enterText(goal, typed);
        await tester.ensureVisible(find.text('Save'));
        await tester.tap(find.text('Save'));
        await tester.pump();
        expect(tester.widget<TextField>(goal).decoration?.errorText,
            'Goal time must look like 6:30:00');
        expect(training.lastUpdate, isNull);
      });
    }

    testWidgets('changing a race to another kind reports it was a race',
        (tester) async {
      final training = _FakeTraining();
      await _pumpSheet(tester, race(), training);
      await tester.tap(find.byType(DropdownButtonFormField<WorkoutKind>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Long run').last);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Save'));
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(training.lastUpdate!.kind, 'long');
      expect(training.lastUpdate!.fromKind, 'race');
      expect(training.lastUpdate!.race, isNull);
    });

    testWidgets('choosing Automatic clears the priority', (tester) async {
      final training = _FakeTraining();
      await _pumpSheet(tester, race(), training);
      await tester.ensureVisible(find.byKey(const Key('workoutEditRacePriority')));
      await tester.tap(find.byKey(const Key('workoutEditRacePriority')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Automatic').last);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Save'));
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(training.lastUpdate!.race!.priority, isNull);
    });

    testWidgets('an unreadable goal time is flagged and nothing is saved',
        (tester) async {
      final training = _FakeTraining();
      await _pumpSheet(tester, race(), training);
      final goal = find.byKey(const Key('workoutEditRaceGoal'));
      await tester.ensureVisible(goal);
      await tester.enterText(goal, 'soon');
      await tester.ensureVisible(find.text('Save'));
      await tester.tap(find.text('Save'));
      await tester.pump();
      expect(tester.widget<TextField>(goal).decoration?.errorText,
          'Goal time must look like 6:30:00');
      expect(training.lastUpdate, isNull);
    });

    testWidgets('a non-race save sends no race fields', (tester) async {
      final training = _FakeTraining();
      await _pumpSheet(tester, _workout(), training);
      await tester.ensureVisible(find.text('Save'));
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(training.lastUpdate!.kind, 'tempo');
      expect(training.lastUpdate!.race, isNull);
    });
  });

  group('WorkoutEditSheet — discard guard', () {
    testWidgets('unedited form: Close pops with no discard confirm',
        (tester) async {
      final training = _FakeTraining();
      await _pumpSheet(tester, _workout(), training);
      await tester.tap(find.byTooltip('Close'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 800));
      expect(find.text('Discard changes?'), findsNothing);
      expect(find.byType(AppBar), findsNothing);
      expect(training.lastUpdate, isNull);
    });

    testWidgets(
        'edited form: system back shows the confirm; dialog Cancel keeps the edit',
        (tester) async {
      final training = _FakeTraining();
      await _pumpSheet(tester, _workout(), training);
      await tester.enterText(find.widgetWithText(TextField, '8.0'), '12.0');
      await tester.pump();

      await tester.binding.handlePopRoute();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('Discard changes?'), findsOneWidget);

      await tester.tap(find.descendant(
          of: find.byType(AlertDialog), matching: find.text('Cancel')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('Discard changes?'), findsNothing);
      expect(find.text('12.0'), findsOneWidget);
    });

    testWidgets(
        'edited form: the close button routes through the confirm; Discard pops without saving',
        (tester) async {
      final training = _FakeTraining();
      await _pumpSheet(tester, _workout(), training);
      await tester.enterText(find.widgetWithText(TextField, '8.0'), '12.0');
      await tester.pump();

      await tester.tap(find.byTooltip('Close'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('Discard changes?'), findsOneWidget);

      await tester.tap(find.descendant(
          of: find.byType(AlertDialog), matching: find.text('Discard')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 800));
      expect(find.byType(AppBar), findsNothing);
      expect(training.lastUpdate, isNull);
    });
  });

  group('WorkoutEditSheet — clearing, rest and units', () {
    Future<void> withUnit(bool miles) async {
      SharedPreferences.setMockInitialValues({'use_miles': miles});
      final prefs = Preferences();
      await prefs.init();
      registerActivePreferences(prefs);
    }

    tearDown(() async => withUnit(false));

    Future<void> save(WidgetTester tester) async {
      await tester.ensureVisible(find.text('Save'));
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
    }

    testWidgets('emptying distance and pace clears both targets',
        (tester) async {
      // A null used to mean "leave it", so an emptied field kept its target.
      final training = _FakeTraining();
      await _pumpSheet(tester, _workout(), training);
      await tester.enterText(
          find.byKey(const Key('workoutEditDistance')), '');
      await tester.enterText(find.byKey(const Key('workoutEditPace')), '');
      await save(tester);
      expect(training.lastUpdate!.targets, isNotNull);
      expect(training.lastUpdate!.targets!.distanceM, isNull);
      expect(training.lastUpdate!.targets!.paceSecPerKm, isNull);
      expect(
        planWorkoutPatch(targets: training.lastUpdate!.targets),
        {'target_distance_m': null, 'target_pace_sec_per_km': null},
      );
    });

    testWidgets('an untouched form re-saves the stored values exactly',
        (tester) async {
      final training = _FakeTraining();
      await _pumpSheet(
          tester, _workout(targetDistanceM: 8050, targetPaceSecPerKm: 301),
          training);
      await save(tester);
      expect(training.lastUpdate!.targetDistanceM, 8050);
      expect(training.lastUpdate!.targetPaceSecPerKm, 301);
    });

    testWidgets('switching to rest disables the targets and clears them',
        (tester) async {
      final training = _FakeTraining();
      await _pumpSheet(tester, _workout(), training);
      await tester.tap(find.text('Tempo'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Rest').last);
      await tester.pumpAndSettle();
      expect(
          tester
              .widget<TextField>(find.byKey(const Key('workoutEditDistance')))
              .enabled,
          isFalse);
      await save(tester);
      expect(training.lastUpdate!.kind, 'rest');
      final patch = planWorkoutPatch(
        kind: training.lastUpdate!.kind,
        targets: training.lastUpdate!.targets,
      );
      expect(patch['target_distance_m'], isNull);
      expect(patch['target_pace_sec_per_km'], isNull);
      expect(patch.containsKey('target_pace_tolerance_sec'), isTrue);
      expect(patch.containsKey('structure'), isTrue);
    });

    testWidgets('miles mode labels, shows and reads targets in miles',
        (tester) async {
      await tester.runAsync(() => withUnit(true));
      final training = _FakeTraining();
      // 8046.72 m = 5.0 mi; 300 s/km = 8:03/mi.
      await _pumpSheet(
          tester, _workout(targetDistanceM: 8046.72, targetPaceSecPerKm: 300),
          training);
      expect(find.text('Target distance (mi)'), findsOneWidget);
      expect(find.text('Target pace (mm:ss /mi)'), findsOneWidget);
      expect(find.text('5.0'), findsOneWidget);
      expect(find.text('8:03'), findsOneWidget);

      await tester.enterText(
          find.byKey(const Key('workoutEditDistance')), '10');
      await tester.enterText(find.byKey(const Key('workoutEditPace')), '8:00');
      await save(tester);
      expect(training.lastUpdate!.targetDistanceM, closeTo(16093.44, 0.01));
      // 480 s/mi / 1.609344 = 298.26 s/km.
      expect(training.lastUpdate!.targetPaceSecPerKm, 298);
    });

    group('effort and heart-rate targets (decisions § 2092)', () {
      Future<void> save(WidgetTester tester) async {
        await tester.ensureVisible(find.text('Save'));
        await tester.tap(find.text('Save'));
        await tester.pumpAndSettle();
      }

      testWidgets('an RPE range and a bpm cap are written as typed',
          (tester) async {
        final training = _FakeTraining();
        await _pumpSheet(tester, _workout(), training, hrPrescription: true);
        await tester.enterText(find.byKey(const Key('workoutEditRpeMin')), '3');
        await tester.enterText(find.byKey(const Key('workoutEditRpeMax')), '4');
        await tester.enterText(find.byKey(const Key('workoutEditHrMax')), '125');
        await save(tester);
        expect(training.lastUpdate?.rpe, (min: 3, max: 4));
        expect(training.lastUpdate?.hr, (min: null, max: 125));
      });

      testWidgets('a reversed or out-of-range RPE is refused in the field',
          (tester) async {
        final training = _FakeTraining();
        await _pumpSheet(tester, _workout(), training);
        await tester.enterText(find.byKey(const Key('workoutEditRpeMin')), '5');
        await tester.enterText(find.byKey(const Key('workoutEditRpeMax')), '4');
        await save(tester);
        expect(training.lastUpdate, isNull);
        expect(find.text("The first number can't be higher than the second."),
            findsOneWidget);

        await tester.enterText(find.byKey(const Key('workoutEditRpeMin')), '');
        await tester.enterText(find.byKey(const Key('workoutEditRpeMax')), '11');
        await save(tester);
        expect(training.lastUpdate, isNull);
        expect(find.text('Use whole numbers from 1 to 10.'), findsOneWidget);
      });

      for (final typed in ['NaN', '1e400', '-Infinity']) {
        testWidgets('a non-finite RPE "$typed" is refused in the field',
            (tester) async {
          final training = _FakeTraining();
          await _pumpSheet(tester, _workout(), training);
          await tester.enterText(
              find.byKey(const Key('workoutEditRpeMax')), typed);
          await save(tester);
          expect(training.lastUpdate, isNull);
          expect(find.text('Use whole numbers from 1 to 10.'), findsOneWidget);
        });
      }

      testWidgets(
          'with the gate off there is no bpm field and a stored bpm target is '
          'left alone', (tester) async {
        final training = _FakeTraining();
        await _pumpSheet(
          tester,
          PlanWorkoutRow(
            id: 'wo1',
            weekId: 'wk1',
            scheduledDate: DateTime(2026, 4, 25),
            kind: 'easy',
            targetDistanceM: 8000,
            targetHrMaxBpm: 130,
            manuallyCompleted: false,
          ),
          training,
        );
        expect(find.byKey(const Key('workoutEditHrMax')), findsNothing);
        await save(tester);
        expect(training.lastUpdate, isNotNull);
        expect(training.lastUpdate?.hr, isNull);
        expect(training.lastUpdate?.rpe, (min: null, max: null));
      });

      testWidgets(
          'a server refusal for want of consent says so, not a generic error',
          (tester) async {
        final training = _FakeTraining()
          ..errorToThrow = const PostgrestException(
              message: 'needs consent', code: '42501');
        await _pumpSheet(tester, _workout(), training, hrPrescription: true);
        await tester.enterText(find.byKey(const Key('workoutEditHrMax')), '125');
        await save(tester);
        expect(
            find.textContaining("needs the runner's health-data consent"),
            findsWidgets);
      });
    });
  });

  group('steps follow the kind and distance (decisions § 3111)', () {
    const tempo = {
      'warmup': {'distance_m': 1500, 'pace': 'easy'},
      'steady': {'distance_m': 5000, 'pace_sec_per_km': 270},
      'cooldown': {'distance_m': 1500, 'pace': 'easy'},
    };
    const reps = {
      'repeats': {'count': 6, 'duration_s': 180, 'recovery_duration_s': 120},
    };
    final notice = find.byKey(const Key('workoutEditClearsSteps'));

    Future<_FakeTraining> edit(
      WidgetTester tester,
      Object? structure, {
      String? distance,
      String? pace,
      String? kind,
      String fromKind = 'tempo',
    }) async {
      final training = _FakeTraining();
      await _pumpSheet(
          tester, _workout(kind: fromKind, structure: structure), training);
      if (pace != null) {
        await tester.enterText(find.byKey(const Key('workoutEditPace')), pace);
        await tester.pump();
      }
      if (distance != null) {
        await tester.enterText(
            find.byKey(const Key('workoutEditDistance')), distance);
        await tester.pump();
      }
      if (kind != null) {
        await tester.tap(find.text('Tempo'));
        await tester.pumpAndSettle();
        await tester.tap(find.text(kind).last);
        await tester.pumpAndSettle();
      }
      return training;
    }

    Future<void> saveForm(WidgetTester tester) async {
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
    }

    testWidgets('an unchanged kind and distance send no steps', (tester) async {
      final training = await edit(tester, reps);
      expect(notice, findsNothing);
      await saveForm(tester);
      expect(training.lastUpdate!.steps, isNull);
    });

    testWidgets('a new distance moves the steady part', (tester) async {
      final training = await edit(tester, tempo, distance: '10');
      expect(notice, findsNothing);
      await saveForm(tester);
      expect(training.lastUpdate!.steps!.value!.steady!['distance_m'], 7000);
    });

    testWidgets('a new distance on reps says the steps go, and clears them',
        (tester) async {
      final training = await edit(tester, reps, distance: '10');
      expect(notice, findsOneWidget);
      await saveForm(tester);
      expect(training.lastUpdate!.steps, (value: null));
    });

    testWidgets('a new pace moves the steady pace', (tester) async {
      final training = await edit(tester, tempo, pace: '4:40');
      expect(notice, findsNothing);
      await saveForm(tester);
      expect(training.lastUpdate!.targetPaceSecPerKm, 280);
      expect(training.lastUpdate!.steps!.value!.steady!['pace_sec_per_km'],
          280);
    });

    testWidgets('a new pace on reps beside a steady part clears them',
        (tester) async {
      final training = await edit(tester, {
        'steady': {'distance_m': 5000, 'pace_sec_per_km': 300},
        'repeats': {'count': 6, 'duration_s': 20},
      }, pace: '4:40');
      expect(notice, findsOneWidget);
      await saveForm(tester);
      expect(training.lastUpdate!.steps, (value: null));
    });

    testWidgets('a shorter long run says its finish is cut, and a longer one is quiet',
        (tester) async {
      final cut = find.byKey(const Key('workoutEditCutsSteps'));
      const finish = {
        'warmup': {'distance_m': 15000, 'pace': 'easy'},
        'steady': {'distance_m': 5000, 'pace_sec_per_km': 240},
      };
      final training = _FakeTraining();
      final workout = _workout(kind: 'long', structure: finish);
      await _pumpSheet(tester, workout, training);
      expect(cut, findsNothing);
      final field = find.byKey(const Key('workoutEditDistance'));
      await tester.enterText(field, '30');
      await tester.pump();
      expect(cut, findsNothing);
      await tester.enterText(field, '5');
      await tester.pump();
      expect(cut, findsOneWidget);
      expect(notice, findsNothing);
      await saveForm(tester);
      expect(training.lastUpdate!.steps!.value!.steady!['distance_m'],
          lessThan(5000));
    });

    testWidgets('a note edit on an easy run keeps its strides and says nothing',
        (tester) async {
      final training = _FakeTraining();
      await _pumpSheet(
          tester,
          _workout(kind: 'easy', structure: {
            'steady': {'distance_m': 6000},
            'repeats': {'count': 6, 'duration_s': 20},
          }),
          training);
      await tester.enterText(find.byType(TextField).last, 'Relaxed');
      await tester.pump();
      expect(notice, findsNothing);
      await saveForm(tester);
      expect(training.lastUpdate!.notes, 'Relaxed');
      expect(training.lastUpdate!.steps, isNull);
    });

    testWidgets('a new kind clears them', (tester) async {
      final training = await edit(tester, tempo, kind: 'Race');
      expect(notice, findsOneWidget);
      await saveForm(tester);
      expect(training.lastUpdate!.steps, (value: null));
    });

    testWidgets('broken steps are cleared by any save', (tester) async {
      final training = await edit(tester, [1, 2]);
      expect(notice, findsNothing);
      await saveForm(tester);
      expect(training.lastUpdate!.steps, (value: null));
    });
  });

  // Two plan surfaces spelled the unit out themselves; the one label for it is
  // UnitFormat.distanceLabel, so a change there reaches every field.
  test('plan editors name the distance unit through UnitFormat', () {
    for (final path in [
      'lib/widgets/workout_edit_sheet.dart',
      'lib/screens/plan_new_screen.dart',
    ]) {
      final src = File(path).readAsStringSync();
      expect(src, contains('UnitFormat.distanceLabel('), reason: path);
      expect(RegExp(r"\? 'mi' : 'km'|\? 'km' : 'mi'").hasMatch(src), isFalse,
          reason: '$path spells the unit label itself');
    }
  });
}
