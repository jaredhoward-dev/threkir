// A rest on the session player shows the figure of the movement that comes
// next, under "Then <movement>", so the reader can see what to set up for
// before it starts.

import 'dart:io';

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wakelock_plus_platform_interface/wakelock_plus_platform_interface.dart';

import '../lib/exercise_demo_gate.dart';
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

/// [first] held for 30 s, a 20 s rest, then [second] held for 30 s.
class _Api extends ApiClient {
  _Api(this.first, this.second);

  final String first;
  final String second;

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
          for (final (i, name) in [first, '', second].indexed)
            SessionPlanItemRow(
              id: 'i$i',
              planId: 'p1',
              position: i,
              movementName: name,
              kind: i == 1 ? 'rest' : 'hold',
              durationS: i == 1 ? 20 : 30,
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
final _stepName = find.byKey(const Key('session-step-name'));

late LocalGymStore _gym;

/// The player's clock, moved by hand: a tap inside its double-tap window is
/// swallowed, and the real clock barely moves between two taps of a test.
int _now = 1000000;

Future<void> _openPlayer(
    WidgetTester tester, String first, String second) async {
  final messenger = tester.binding.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(_tts, (_) async => 1);
  messenger.setMockMethodCallHandler(_haptics, (_) async => true);
  final realClock = sessionRunnerClock;
  sessionRunnerClock = () => _now;
  addTearDown(() {
    sessionRunnerClock = realClock;
    messenger.setMockMethodCallHandler(_tts, null);
    messenger.setMockMethodCallHandler(_haptics, null);
  });
  await tester.pumpWidget(MaterialApp(
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: SessionDetailScreen(
        api: _Api(first, second), gymStore: _gym, planId: 'p1'),
  ));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Start session'));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
  expect(_stepName, findsOneWidget);
}

Future<void> _tap(WidgetTester tester, String key) async {
  await tester.ensureVisible(find.byKey(Key(key)));
  await tester.pump();
  _now += 2000;
  await tester.tap(find.byKey(Key(key)));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
}

Future<void> _closePlayer(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump();
}

String _shownName(WidgetTester tester) => tester.widget<Text>(_stepName).data!;

/// The how-to id of the figure on screen, or null when there is none.
String? _shownDemo(WidgetTester tester) {
  final shown = find.byType(ExerciseDemonstration);
  if (shown.evaluate().isEmpty) return null;
  return tester.widget<ExerciseDemonstration>(shown).demo.howTo.id;
}

void main() {
  setUpAll(() => WakelockPlusPlatformInterface.instance = _NoOpWakelock());
  late Directory dir;
  setUp(() async {
    dir = Directory.systemTemp.createTempSync('exercise_demo_rest_step');
    _gym = LocalGymStore();
    await _gym.init(overrideDirectory: dir);
    SharedPreferences.setMockInitialValues({});
    final prefs = Preferences();
    await prefs.init();
    registerActivePreferences(prefs);
    exerciseDemosGateValue.value = true;
    exerciseDemoBundleValue.value = ExerciseDemoBundle.parse(demoBundle(
      movements: {
        'squat': poseFile('squat'),
        'bird-dog': poseFile('bird-dog'),
      },
      howto: {
        'squat': howToFile('squat', demo: 'squat', names: ['Squats']),
        'bird-dog':
            howToFile('bird-dog', demo: 'bird-dog', names: ['Bird dog']),
      },
    ));
  });
  tearDown(() {
    resetActivePreferencesForTest();
    dir.deleteSync(recursive: true);
    exerciseDemosGateValue.value = false;
    exerciseDemoBundleValue.value = ExerciseDemoBundle.empty;
  });

  testWidgets('a rest shows the next movement\'s figure, not the last one\'s',
      (tester) async {
    await _openPlayer(tester, 'Squats', 'Bird dog');
    expect(_shownName(tester), 'Squats');
    expect(_shownDemo(tester), 'squat');

    await _tap(tester, 'session-skip');
    final rest = _shownName(tester);
    expect(rest, isNot('Squats'));
    expect(rest, isNot('Bird dog'));
    expect(find.text('Then Bird dog'), findsOneWidget);
    expect(_shownDemo(tester), 'bird-dog');
    expect(_figure, findsOneWidget);
    expect(tester.getBottomLeft(_figure).dy,
        lessThanOrEqualTo(tester.getTopLeft(_stepName).dy));
    expect(tester.takeException(), isNull);

    await _tap(tester, 'session-done');
    expect(_shownName(tester), 'Bird dog');
    expect(find.text('Then Bird dog'), findsNothing);
    expect(_shownDemo(tester), 'bird-dog');
    await _closePlayer(tester);
  });

  testWidgets('a rest before a movement with no figure shows none',
      (tester) async {
    await _openPlayer(tester, 'Squats', 'Dead bug');
    expect(_shownDemo(tester), 'squat');

    await _tap(tester, 'session-skip');
    expect(find.text('Then Dead bug'), findsOneWidget);
    expect(_shownDemo(tester), isNull);
    expect(_figure, findsNothing);
    await _closePlayer(tester);
  });

  testWidgets('a rest after a movement with no figure shows the next one\'s',
      (tester) async {
    await _openPlayer(tester, 'Dead bug', 'Bird dog');
    expect(_shownDemo(tester), isNull);

    await _tap(tester, 'session-skip');
    expect(find.text('Then Bird dog'), findsOneWidget);
    expect(_shownDemo(tester), 'bird-dog');
    await _closePlayer(tester);
  });

  testWidgets('gate off: a rest shows no figure', (tester) async {
    exerciseDemosGateValue.value = false;
    await _openPlayer(tester, 'Squats', 'Bird dog');
    await _tap(tester, 'session-skip');
    expect(find.text('Then Bird dog'), findsOneWidget);
    expect(_shownDemo(tester), isNull);
    await _closePlayer(tester);
  });
}
