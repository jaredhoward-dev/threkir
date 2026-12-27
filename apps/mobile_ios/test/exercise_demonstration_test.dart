// The exercise demonstration on the session player: the figure shows for a
// matched movement while the gate is on and otherwise the player is as it
// was, reduced motion holds one pose, and the how-to text fits a small phone
// at a large text size.

import 'dart:io';
import 'dart:ui';

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wakelock_plus_platform_interface/wakelock_plus_platform_interface.dart';

import '../lib/exercise_demo_gate.dart';
import '../lib/exercise_demo_pose.dart';
import '../lib/exercise_demonstration.dart';
import '../lib/exercise_demos.dart';
import '../lib/l10n/gen/app_localizations.dart';
import '../lib/local_gym_store.dart';
import '../lib/preferences.dart';
import '../lib/run_haptics_bridge.dart';
import '../lib/screens/session_detail_screen.dart';
import 'exercise_demo_fixture.dart';

class _NoOpWakelock extends WakelockPlusPlatformInterface {
  bool _on = false;

  @override
  bool get isMock => true;

  @override
  Future<void> toggle({required bool enable}) async => _on = enable;

  @override
  Future<bool> get enabled async => _on;
}

/// One 30 s hold named [movement].
class _Api extends ApiClient {
  _Api(this.movement);

  final String movement;

  @override
  String? get userId => 'me';

  @override
  Future<({
    SessionPlanRow plan,
    List<SessionPlanBlockRow> blocks,
    List<SessionPlanItemRow> items,
    bool isOfficial,
  })?> fetchSessionPlan(String id) async => (
        plan: SessionPlanRow(
          id: id,
          authorId: 'me',
          title: 'Floor',
          isPublic: false,
          waitBetweenSteps: false,
          fromClubTemplate: false,
          createdAt: DateTime.utc(2026, 1, 1),
          updatedAt: DateTime.utc(2026, 1, 1),
        ),
        blocks: const <SessionPlanBlockRow>[],
        items: [
          SessionPlanItemRow(
            id: 'i0',
            planId: 'p1',
            position: 0,
            movementName: movement,
            kind: 'hold',
            durationS: 30,
            perSide: false,
            repeats: 1,
            sideOrder: 'alternate',
          ),
        ],
        isOfficial: false,
      );
}

const _tts = MethodChannel('flutter_tts');
const _haptics = MethodChannel(RunHapticsBridge.channelName);

final _figure = find.byKey(const Key('exercise-demo-figure'));
final _howTo = find.byKey(const Key('exercise-demo-how-to'));

Widget _app(Widget home, {double scale = 1, bool still = false}) => MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          textScaler: TextScaler.linear(scale),
          disableAnimations: still,
        ),
        child: child!,
      ),
      home: home,
    );

Future<void> _closePlayer(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump();
}

late LocalGymStore _gym;

Future<void> _openPlayer(WidgetTester tester, String movement,
    {double scale = 1}) async {
  final messenger = tester.binding.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(_tts, (_) async => 1);
  messenger.setMockMethodCallHandler(_haptics, (_) async => true);
  addTearDown(() {
    messenger.setMockMethodCallHandler(_tts, null);
    messenger.setMockMethodCallHandler(_haptics, null);
  });
  await tester.pumpWidget(_app(
      SessionDetailScreen(
          api: _Api(movement), gymStore: _gym, planId: 'p1'),
      scale: scale));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Start session'));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
  expect(find.byKey(const Key('session-step-name')), findsOneWidget);
}

void main() {
  final demo = ExerciseDemoBundle.parse(demoBundle()).match('Bird dog')!;

  setUpAll(() => WakelockPlusPlatformInterface.instance = _NoOpWakelock());
  late Directory dir;
  setUp(() async {
    dir = Directory.systemTemp.createTempSync('exercise_demonstration');
    _gym = LocalGymStore();
    await _gym.init(overrideDirectory: dir);
    SharedPreferences.setMockInitialValues({});
    final prefs = Preferences();
    await prefs.init();
    registerActivePreferences(prefs);
    exerciseDemosGateValue.value = true;
    exerciseDemoBundleValue.value = ExerciseDemoBundle.parse(demoBundle());
  });
  tearDown(() {
    resetActivePreferencesForTest();
    dir.deleteSync(recursive: true);
    exerciseDemosGateValue.value = false;
    exerciseDemoBundleValue.value = ExerciseDemoBundle.empty;
  });

  group('on the session player', () {
    testWidgets('gate on and the name matches: the figure is above the name',
        (tester) async {
      final semantics = tester.ensureSemantics();
      await _openPlayer(tester, 'bird  DOG');
      expect(_figure, findsOneWidget);
      expect(
          tester.getBottomLeft(_figure).dy,
          lessThanOrEqualTo(tester
              .getTopLeft(find.byKey(const Key('session-step-name')))
              .dy));
      expect(find.bySemanticsLabel('A person doing bird-dog'), findsOneWidget);
      final size = tester.getSize(_figure);
      expect(size.width / size.height, closeTo(320 / 200, 0.01));
      expect(tester.takeException(), isNull);
      semantics.dispose();
      await _closePlayer(tester);
    });

    testWidgets('no match: the player is as it was', (tester) async {
      await _openPlayer(tester, 'Dead bug');
      expect(_figure, findsNothing);
      expect(_howTo, findsNothing);
      final unmatched =
          tester.getTopLeft(find.byKey(const Key('session-step-name'))).dy;

      exerciseDemosGateValue.value = false;
      await _closePlayer(tester);
      await _openPlayer(tester, 'Dead bug');
      expect(tester.getTopLeft(find.byKey(const Key('session-step-name'))).dy,
          unmatched,
          reason: 'no box is left where the figure would be');
      await _closePlayer(tester);
    });

    testWidgets('gate off: nothing, though the name matches', (tester) async {
      exerciseDemosGateValue.value = false;
      await _openPlayer(tester, 'Bird dog');
      expect(_figure, findsNothing);
      expect(_howTo, findsNothing);
      await _closePlayer(tester);
    });

    testWidgets('a demonstration that throws leaves the player running',
        (tester) async {
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(_tts, (_) async => 1);
      messenger.setMockMethodCallHandler(_haptics, (_) async => true);
      addTearDown(() {
        messenger.setMockMethodCallHandler(_tts, null);
        messenger.setMockMethodCallHandler(_haptics, null);
      });
      await tester.pumpWidget(_app(SessionDetailScreen(
        api: _Api('Bird dog'),
        gymStore: _gym,
        planId: 'p1',
        demonstration: (_, _) => throw StateError('bad drawing'),
      )));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Start session'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byKey(const Key('session-step-name')), findsOneWidget);
      expect(tester.takeException(), isNull);
      await _closePlayer(tester);
    });

    testWidgets('2x text on a 320 dp phone: the player and the how-to fit',
        (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await _openPlayer(tester, 'Bird dog', scale: 2);
      expect(tester.takeException(), isNull);
      expect(_figure, findsOneWidget);

      await tester.ensureVisible(_howTo);
      await tester.pump();
      await tester.tap(_howTo);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(tester.takeException(), isNull);
      expect(find.text('Set up'), findsOneWidget);
      expect(find.byKey(const Key('exercise-demo-not-reviewed')),
          findsOneWidget);
      final right = tester.getRect(find.text(demo.howTo.setup)).right;
      expect(right, lessThanOrEqualTo(320));
      await _closePlayer(tester);
    });
  });

  group('the figure', () {
    Widget figure({bool still = false}) => _app(
          Scaffold(
            body: ExerciseDemoFigure(
              movement: demo.movement,
              label: demo.howTo.figureLabel,
            ),
          ),
          still: still,
        );

    ExerciseDemoPainter painter(WidgetTester tester) =>
        tester.widget<CustomPaint>(_figure).painter! as ExerciseDemoPainter;

    testWidgets('loops over the movement\'s duration', (tester) async {
      await tester.pumpWidget(figure());
      expect(SchedulerBinding.instance.transientCallbackCount, 1);
      expect(painter(tester).position.value, 0);
      await tester.pump(const Duration(milliseconds: 1000));
      expect(painter(tester).position.value, closeTo(0.25, 1e-9));
      await tester.pump(const Duration(milliseconds: 4000));
      expect(painter(tester).position.value, closeTo(0.25, 1e-9));
    });

    testWidgets('reduced motion: the still pose, and no ticker',
        (tester) async {
      await tester.pumpWidget(figure(still: true));
      expect(SchedulerBinding.instance.transientCallbackCount, 0);
      expect(painter(tester).position.value, demo.movement.stillAt);
      await tester.pump(const Duration(seconds: 2));
      expect(painter(tester).position.value, demo.movement.stillAt);
      expect(tester.binding.hasScheduledFrame, isFalse);

      await tester.pumpWidget(figure());
      expect(SchedulerBinding.instance.transientCallbackCount, 1,
          reason: 'motion allowed again starts the loop');
      await tester.pumpWidget(figure(still: true));
      expect(SchedulerBinding.instance.transientCallbackCount, 0);
    });

    testWidgets('iOS Reduce Motion alone: the still pose, and no ticker',
        (tester) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(reduceMotion: true);
      addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
      await tester.pumpWidget(figure());
      expect(MediaQuery.disableAnimationsOf(tester.element(_figure)), isFalse);
      expect(SchedulerBinding.instance.transientCallbackCount, 0);
      expect(painter(tester).position.value, demo.movement.stillAt);
      await tester.pump(const Duration(seconds: 2));
      expect(painter(tester).position.value, demo.movement.stillAt);

      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures();
      await tester.pump();
      expect(SchedulerBinding.instance.transientCallbackCount, 1,
          reason: 'turned off while on screen, the loop starts');

      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(reduceMotion: true);
      await tester.pump();
      expect(SchedulerBinding.instance.transientCallbackCount, 0,
          reason: 'turned on while on screen, the loop stops');
      expect(painter(tester).position.value, demo.movement.stillAt);
    });

    test('a drawing that throws leaves the canvas as it found it', () {
      final json = poseFile('squat');
      final movement = DemoMovement.fromJson(json);
      movement.keyframes.first.angles.remove('head');
      final recorder = PictureRecorder();
      final canvas = Canvas(recorder);
      final before = canvas.getSaveCount();
      ExerciseDemoPainter(
        movement: movement,
        position: const AlwaysStoppedAnimation(0),
        ink: const Color.from(alpha: 1, red: 0, green: 0, blue: 0),
        muted: const Color.from(alpha: 1, red: 0, green: 0, blue: 0),
        accent: const Color.from(alpha: 1, red: 0, green: 0, blue: 0),
        surface: const Color.from(alpha: 1, red: 0, green: 0, blue: 0),
      ).paint(canvas, const Size(320, 200));
      expect(canvas.getSaveCount(), before);
      recorder.endRecording().dispose();
    });

    testWidgets('draws in the theme\'s colours, light and dark',
        (tester) async {
      for (final theme in [ThemeData.light(), ThemeData.dark()]) {
        await tester.pumpWidget(MaterialApp(
          theme: theme,
          home: MediaQuery(
            data: const MediaQueryData(disableAnimations: true),
            child: ExerciseDemoFigure(
              movement: demo.movement,
              label: demo.howTo.figureLabel,
            ),
          ),
        ));
        await tester.pump(const Duration(milliseconds: 300));
        final p = painter(tester);
        expect(p.ink, theme.colorScheme.onSurface);
        expect(p.muted, theme.colorScheme.outline);
        expect(p.accent, theme.colorScheme.primary);
        expect(p.surface, theme.colorScheme.surface);
        expect(tester.takeException(), isNull);
      }
    });
  });

  group('the how-to text', () {
    testWidgets('every part under its heading, steps numbered', (tester) async {
      await tester.pumpWidget(_app(Scaffold(
        body: SingleChildScrollView(child: ExerciseHowToText(howTo: demo.howTo)),
      )));
      for (final heading in [
        'Set up',
        'Steps',
        'You should feel',
        'Avoid',
        'Easier',
        'Sides',
        'Not yet checked by someone qualified',
      ]) {
        expect(find.text(heading), findsOneWidget, reason: heading);
      }
      expect(find.text('1.'), findsOneWidget);
      expect(find.text('2.'), findsOneWidget);
      for (final text in [
        demo.howTo.setup,
        ...demo.howTo.steps,
        demo.howTo.feel,
        demo.howTo.avoid,
        demo.howTo.easier,
        demo.howTo.sides,
      ]) {
        expect(find.text(text), findsOneWidget, reason: text);
      }
    });

    testWidgets('checked by someone qualified: the line is gone',
        (tester) async {
      final checked = ExerciseDemoBundle.parse(demoBundle(howto: {
        'squat': howToFile('squat',
            demo: 'squat',
            names: ['Squats'],
            reviewed: {'by': 'A physiotherapist', 'on': '2027-01-10'}),
      })).match('Squats')!;
      await tester.pumpWidget(_app(Scaffold(
        body:
            SingleChildScrollView(child: ExerciseHowToText(howTo: checked.howTo)),
      )));
      expect(find.byKey(const Key('exercise-demo-not-reviewed')), findsNothing);
      expect(find.text('Set up'), findsOneWidget);
    });
  });
}
