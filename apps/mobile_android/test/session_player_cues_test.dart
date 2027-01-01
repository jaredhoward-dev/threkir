// The follow-along player's cues: they follow the app's voice and vibration
// settings, each change has its own vibration, a cue that throws never stops
// the timer, and what to do is on screen in words at a large text size.

import 'dart:io';

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wakelock_plus_platform_interface/wakelock_plus_platform_interface.dart';

import '../lib/l10n/gen/app_localizations.dart';
import '../lib/local_gym_store.dart';
import '../lib/preferences.dart';
import '../lib/run_haptics_bridge.dart';
import '../lib/screens/session_detail_screen.dart';
import 'hold_key.dart';

class _NoOpWakelock extends WakelockPlusPlatformInterface {
  bool _on = false;

  @override
  bool get isMock => true;

  @override
  Future<void> toggle({required bool enable}) async => _on = enable;

  @override
  Future<bool> get enabled async => _on;
}

SessionPlanItemRow _item(int position, String name, String kind,
        {bool perSide = false}) =>
    SessionPlanItemRow(
      id: 'i$position',
      planId: 'p1',
      position: position,
      movementName: name,
      kind: kind,
      durationS: 5,
      perSide: perSide,
      repeats: 1,
      sideOrder: 'alternate',
    );

/// A 5 s hold on each side, a 5 s rest, then a 5 s flow, with no waits.
class _Api extends ApiClient {
  _Api([this.items, this.wait = false]);

  final List<SessionPlanItemRow>? items;
  final bool wait;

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
          waitBetweenSteps: wait,
          fromClubTemplate: false,
          createdAt: DateTime.utc(2026, 1, 1),
          updatedAt: DateTime.utc(2026, 1, 1),
        ),
        blocks: const <SessionPlanBlockRow>[],
        items: items ??
            [
              _item(0, 'Bird dog', 'hold', perSide: true),
              _item(1, '', 'rest'),
              _item(2, 'Cat-Cow', 'flow'),
            ],
        isOfficial: false,
      );
}

const _tts = MethodChannel('flutter_tts');
const _haptics = MethodChannel(RunHapticsBridge.channelName);

/// The player opened on [_Api]'s plan, with its clock and both cue channels.
class _Player {
  _Player(this.tester, this.gym);

  final WidgetTester tester;
  final LocalGymStore gym;
  final List<String> spoken = [];
  final List<String> buzzed = [];
  int stops = 0;
  bool throwing = false;
  int _now = 1000000;

  Future<void> open(
      {double scale = 1,
      List<SessionPlanItemRow>? items,
      bool wait = false,
      Locale locale = const Locale('en')}) async {
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(_tts, (call) async {
      if (call.method == 'speak') {
        final args = call.arguments;
        spoken.add('${args is Map ? args['text'] : args}');
      }
      if (call.method == 'stop') stops++;
      if (throwing) throw PlatformException(code: 'no_engine');
      return 1;
    });
    messenger.setMockMethodCallHandler(_haptics, (call) async {
      buzzed.add('${call.arguments}');
      if (throwing) throw PlatformException(code: 'no_vibrator');
      return true;
    });
    final realClock = sessionRunnerClock;
    sessionRunnerClock = () => _now;
    addTearDown(() {
      sessionRunnerClock = realClock;
      messenger.setMockMethodCallHandler(_tts, null);
      messenger.setMockMethodCallHandler(_haptics, null);
    });
    await tester.pumpWidget(MaterialApp(
      locale: locale,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(scale)),
        child: child!,
      ),
      home: SessionDetailScreen(
          api: _Api(items, wait), gymStore: gym, planId: 'p1'),
    ));
    await tester.pumpAndSettle();
    await tester
        .tap(find.text(lookupAppLocalizations(locale).sessionRunStart));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }

  /// [count] seconds of the player's clock, each line said to its end.
  Future<void> seconds(int count) async {
    for (var i = 0; i < count; i++) {
      _now += 1000;
      await tester.pump(const Duration(milliseconds: 300));
      await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
          _tts.name,
          const StandardMethodCodec()
              .encodeMethodCall(const MethodCall('speak.onComplete')),
          (_) {});
      await tester.pump();
    }
  }

  /// [count] seconds, with the word the screen showed after each.
  Future<List<String>> phases(int count) async {
    final shown = <String>[];
    for (var i = 0; i < count; i++) {
      await seconds(1);
      shown.add(_phaseWords.firstWhere(showsPhase, orElse: () => ''));
    }
    return shown;
  }

  /// The clock moves [count] seconds in one step, as after a background.
  Future<void> jump(int count) async {
    _now += count * 1000;
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();
  }

  int said(String line) => spoken.where((s) => s == line).length;

  Finder get phase => find.byKey(const Key('session-phase'));

  bool showsPhase(String label) => find
      .descendant(of: phase, matching: find.text(label), matchRoot: true)
      .evaluate()
      .isNotEmpty;
}

const _phaseWords = ['Get ready', 'Hold', 'Rest', 'Switch sides', 'Go'];

/// A 5 s hold twice with a 5 s rest between, with or without a typed cue.
List<SessionPlanItemRow> _curlUp(String? cue) => [
      SessionPlanItemRow(
        id: 'i0',
        planId: 'p1',
        position: 0,
        movementName: 'Curl-up',
        kind: 'hold',
        durationS: 5,
        perSide: false,
        repeats: 2,
        restS: 5,
        sideOrder: 'alternate',
        cue: cue,
      ),
    ];

// Lead-in 3, hold 5, rest 5, hold 5, less the second that ends the session.
const _curlUpSeconds = 17;
const _curlUpPhases = [
  'Get ready', 'Get ready', 'Hold', //
  'Hold', 'Hold', 'Hold', 'Hold', 'Rest',
  'Rest', 'Rest', 'Rest', 'Rest', 'Hold',
  'Hold', 'Hold', 'Hold', 'Hold',
];
List<String> _curlUpLines(String? cue) => [
      'Curl-up',
      '3',
      '2',
      'Hold. Repeat 1 of 2. 5 seconds${cue == null ? '' : '. $cue'}',
      '3',
      '2',
      '1',
      'Rest. 5 seconds. Next: Curl-up. Repeat 2 of 2',
      '3',
      '2',
      '1',
      'Hold. Repeat 2 of 2. 5 seconds',
      '3',
      '2',
      '1',
    ];

// Lead-in 3, hold 5, switch 3, hold 5, rest 5, lead-in 3, flow 5.
const _planSeconds = 29;
const _planBuzzes = [
  'step_work',
  'switch_sides',
  'step_work',
  'step_ease',
  'step_work',
  'workout_complete',
];

void main() {
  late Preferences prefs;
  late Directory dir;
  late LocalGymStore gym;

  setUpAll(() => WakelockPlusPlatformInterface.instance = _NoOpWakelock());
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = Preferences();
    await prefs.init();
    registerActivePreferences(prefs);
    dir = Directory.systemTemp.createTempSync('session_player_cues');
    gym = LocalGymStore();
    await gym.init(overrideDirectory: dir);
  });
  tearDown(() {
    resetActivePreferencesForTest();
    dir.deleteSync(recursive: true);
  });

  testWidgets('both on: every line is said and every change buzzes',
      (tester) async {
    final player = _Player(tester, gym);
    await player.open();
    expect(player.buzzed, isEmpty, reason: 'the lead-in is not a start');
    await player.seconds(_planSeconds);
    expect(player.buzzed, _planBuzzes);
    expect(player.spoken, contains('Switch sides. Bird dog (Right)'));
    expect(player.spoken, contains('Rest. 5 seconds. Next: Cat-Cow'));
    expect(player.spoken.last, 'Session complete');
  });

  testWidgets('voice off: nothing is said, and each change has its own buzz',
      (tester) async {
    await prefs.setAudioCues(false);
    final player = _Player(tester, gym);
    await player.open();
    await player.seconds(3);
    expect(player.buzzed, ['step_work'], reason: 'start');
    await player.seconds(5);
    expect(player.buzzed.last, 'switch_sides');
    await player.seconds(8);
    expect(player.buzzed.last, 'step_ease', reason: 'rest');
    await player.seconds(13);
    expect(player.buzzed.last, 'workout_complete', reason: 'done');
    expect(player.buzzed, _planBuzzes);
    expect(player.spoken, isEmpty);
    expect(find.text('Session complete'), findsOneWidget);
  });

  testWidgets('vibration off: the voice goes on alone', (tester) async {
    await prefs.setHapticFeedback(false);
    final player = _Player(tester, gym);
    await player.open();
    await player.seconds(_planSeconds);
    expect(player.buzzed, isEmpty);
    expect(player.spoken.first, 'Bird dog (Left)');
    expect(player.spoken.last, 'Session complete');
  });

  testWidgets('both off: silent and still, and the screen still says it',
      (tester) async {
    await prefs.setAudioCues(false);
    await prefs.setHapticFeedback(false);
    final player = _Player(tester, gym);
    await player.open();
    await player.seconds(3);
    expect(player.showsPhase('Hold'), isTrue);
    await player.seconds(5);
    expect(player.showsPhase('Switch sides'), isTrue);
    await player.seconds(8);
    expect(player.showsPhase('Rest'), isTrue);
    await player.seconds(13);
    expect(find.text('Session complete'), findsOneWidget);
    expect(player.spoken, isEmpty);
    expect(player.buzzed, isEmpty);
  });

  testWidgets('a setting changed mid-session takes effect on the next cue',
      (tester) async {
    final player = _Player(tester, gym);
    await player.open();
    await player.seconds(3);
    expect(player.spoken, isNotEmpty);
    expect(player.buzzed, ['step_work']);

    await prefs.setAudioCues(false);
    await prefs.setHapticFeedback(false);
    player.spoken.clear();
    player.buzzed.clear();
    await player.seconds(8);
    expect(player.spoken, isEmpty);
    expect(player.buzzed, isEmpty);

    await prefs.setAudioCues(true);
    await prefs.setHapticFeedback(true);
    await player.seconds(5);
    expect(player.spoken, contains('Rest. 5 seconds. Next: Cat-Cow'));
    expect(player.buzzed, ['step_ease']);
    await player.seconds(13);
  });

  testWidgets('a voice and a vibration that both throw never stop the timer',
      (tester) async {
    final player = _Player(tester, gym)..throwing = true;
    await player.open();
    await player.seconds(_planSeconds);
    expect(player.buzzed, _planBuzzes, reason: 'each was still asked for');
    expect(player.spoken, isNotEmpty);
    expect(tester.takeException(), isNull);
    expect(find.text('Session complete'), findsOneWidget);
  });

  testWidgets('a pause and its resume are not a change', (tester) async {
    final player = _Player(tester, gym);
    await player.open();
    await player.seconds(4);
    expect(player.buzzed, ['step_work']);
    await tester.tap(find.widgetWithText(OutlinedButton, 'Pause'));
    await player.seconds(3);
    expect(player.showsPhase('Paused'), isTrue);
    await tester.tap(find.widgetWithText(OutlinedButton, 'Resume'));
    await tester.pump();
    expect(player.showsPhase('Hold'), isTrue);
    expect(player.buzzed, ['step_work']);
    await player.seconds(25);
  });

  testWidgets('the voice says the repeat, hold, rest and what is next',
      (tester) async {
    final player = _Player(tester, gym);
    await player.open(items: _curlUp(null));
    expect(await player.phases(_curlUpSeconds), _curlUpPhases);
    expect(player.spoken, _curlUpLines(null));
  });

  for (final locale in AppLocalizations.supportedLocales) {
    testWidgets('$locale: a rest between repeats says the one coming',
        (tester) async {
      final l10n = lookupAppLocalizations(locale);
      final player = _Player(tester, gym);
      await player.open(items: _curlUp(null), locale: locale);
      await player.seconds(_curlUpSeconds);
      final rests =
          player.spoken.where((s) => s.startsWith(l10n.sessionRest)).toList();
      expect(rests, hasLength(1));
      expect(rests.single, contains(l10n.sessionRunNext('Curl-up')));
      expect(rests.single, endsWith(l10n.sessionRunRepeat(2, 2)));
    });
  }

  testWidgets('voice off: a screen reader hears each phase with its repeat',
      (tester) async {
    await prefs.setAudioCues(false);
    final player = _Player(tester, gym);
    await player.open(items: _curlUp(null));
    await player.seconds(_curlUpSeconds);
    expect(tester.takeAnnouncements().map((a) => a.message), [
      'Get ready, Repeat 1 of 2',
      'Hold, Repeat 1 of 2',
      'Rest, Then Repeat 2 of 2',
      'Hold, Repeat 2 of 2',
    ]);
  });

  testWidgets('voice off: a movement done once is announced on its countdowns',
      (tester) async {
    await prefs.setAudioCues(false);
    final player = _Player(tester, gym);
    await player.open();
    await player.seconds(_planSeconds - 1);
    expect(tester.takeAnnouncements().map((a) => a.message),
        ['Get ready', 'Switch sides', 'Get ready']);
  });

  testWidgets('voice on: the screen reader is left out, not talked over',
      (tester) async {
    final player = _Player(tester, gym);
    await player.open(items: _curlUp(null));
    await player.seconds(_curlUpSeconds);
    expect(tester.takeAnnouncements(), isEmpty);
    expect(player.spoken, contains('Hold. Repeat 2 of 2. 5 seconds'));
  });

  testWidgets('a cue that names times and sides changes neither', (tester) async {
    const cue = 'Hold 30 seconds, rest 10, 3 times, then switch sides';
    final player = _Player(tester, gym);
    await player.open(items: _curlUp(cue));
    expect(await player.phases(_curlUpSeconds), _curlUpPhases,
        reason: 'the timing comes from the fields');
    expect(player.spoken, _curlUpLines(cue),
        reason: 'the cue is read out once and is no part of the structure');
    expect(player.buzzed, ['step_work', 'step_ease', 'step_work']);
  });

  testWidgets('a movement done from the summary is called like any other, and '
      'ends on the summary, not on a second "Session complete"', (tester) async {
    final player = _Player(tester, gym);
    await player.open(items: [
      _item(0, 'Bird dog', 'hold'),
      _item(1, 'Cat-Cow', 'flow'),
    ]);
    await player.seconds(1);
    await tester.tap(find.byKey(const Key('session-skip')));
    await player.seconds(9);
    expect(player.spoken.last, 'Session complete');
    player.spoken.clear();
    player.buzzed.clear();

    await tester.tap(find.byKey(const ValueKey('session-catch-up-i0')));
    await tester.pump();
    await player.seconds(9);
    expect(player.spoken.first, 'Bird dog');
    expect(player.spoken, contains('Hold. 5 seconds'));
    expect(player.spoken.last, 'Session summary');
    expect(player.said('Session complete'), 0);
    expect(player.buzzed, ['step_work', 'step_ease']);
    expect(find.text('Session complete'), findsOneWidget,
        reason: 'the page says so, now that nothing is left');
  });

  for (final throwing in [false, true]) {
    testWidgets(
        'ending early and leaving a movement half way cut the voice off'
        '${throwing ? ', and one that throws changes nothing' : ''}',
        (tester) async {
      final player = _Player(tester, gym);
      await player.open(items: [
        _item(0, 'Bird dog', 'hold'),
        _item(1, 'Cat-Cow', 'hold'),
        _item(2, 'Plank', 'hold'),
      ]);
      await player.seconds(13);
      expect(player.spoken, contains('Cat-Cow'));
      player.throwing = throwing;

      Future<void> cuts(Finder button) async {
        final before = player.stops;
        await tester.tap(button);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        expect(player.stops, greaterThan(before));
        expect(tester.takeException(), isNull);
      }

      await tester.tap(find.byTooltip('End session'));
      await tester.pumpAndSettle();
      await cuts(find.text('Review and save'));
      await tester.tap(find.byKey(const ValueKey('session-catch-up-i2')));
      await tester.pump(const Duration(milliseconds: 400));
      await cuts(find.byKey(const Key('session-catch-up-back')));
      player.throwing = false;
      player.spoken.clear();
      await tester.tap(find.byKey(const Key('session-summary-back')));
      await tester.pump();
      expect(player.spoken, ['Cat-Cow'],
          reason: 'five seconds is no longer what is left');
    });
  }

  testWidgets('voice off: a rest that ends into a wait for Start buzzes',
      (tester) async {
    await prefs.setAudioCues(false);
    final player = _Player(tester, gym);
    await player.open(wait: true, items: [
      for (final (i, kind) in ['hold', 'rest', 'flow'].indexed)
        SessionPlanItemRow(
          id: 'i$i',
          planId: 'p1',
          position: i,
          movementName: kind == 'rest' ? '' : 'Move $i',
          kind: kind,
          durationS: 5,
          perSide: false,
          repeats: 1,
          sideOrder: 'alternate',
        ),
    ]);
    await tester.tap(find.byKey(const Key('session-start-step')));
    await player.seconds(8);
    expect(player.buzzed, ['step_work', 'step_ease']);
    await player.seconds(5);
    expect(find.byKey(const Key('session-start-step')), findsOneWidget);
    expect(player.buzzed, ['step_work', 'step_ease', 'step_work'],
        reason: 'the rest is over and the player waits for Start');
    expect(player.spoken, isEmpty);
    await player.seconds(60);
    expect(find.byKey(const Key('session-start-step')), findsOneWidget);
    expect(player.buzzed, hasLength(3));
  });

  SessionPlanItemRow one(String kind, int durationS, {String? cue}) =>
      SessionPlanItemRow(
        id: 'i0',
        planId: 'p1',
        position: 0,
        movementName: kind == 'rest' ? '' : 'Plank',
        kind: kind,
        durationS: kind == 'reps' ? null : durationS,
        reps: kind == 'reps' ? 8 : null,
        perSide: false,
        repeats: 1,
        sideOrder: 'alternate',
        cue: cue,
      );

  testWidgets('the halfway call is off by default', (tester) async {
    expect(prefs.sessionHalfwayCall, isFalse);
    final player = _Player(tester, gym);
    await player.open(items: [one('hold', 30)]);
    await player.seconds(32);
    expect(player.said('Halfway'), 0);
  });

  testWidgets('halfway is said once, at the middle of a 30 s hold',
      (tester) async {
    await prefs.setSessionHalfwayCall(true);
    final player = _Player(tester, gym);
    await player.open(items: [one('hold', 30)]);
    await player.seconds(3 + 14);
    expect(player.said('Halfway'), 0);
    await player.seconds(1);
    expect(player.spoken.last, 'Halfway');
    await tester.tap(find.widgetWithText(OutlinedButton, 'Pause'));
    await player.seconds(3);
    await tester.tap(find.widgetWithText(OutlinedButton, 'Resume'));
    await player.seconds(14);
    expect(player.said('Halfway'), 1);
    expect(player.showsPhase('Hold'), isTrue, reason: 'one second is left');
  });

  testWidgets('halfway comes from the length, whatever the cue says',
      (tester) async {
    await prefs.setSessionHalfwayCall(true);
    final spoken = <List<String>>[];
    for (final cue in [null, 'Halfway at 5 seconds, hold 10 seconds']) {
      final player = _Player(tester, gym);
      await player.open(items: [one('hold', 30, cue: cue)]);
      await player.seconds(3 + 29);
      spoken.add([
        for (final line in player.spoken)
          cue == null ? line : line.replaceFirst('. $cue', ''),
      ]);
      expect(player.said('Halfway'), 1);
      expect(
          player.spoken.indexOf('Halfway'), player.spoken.indexOf('Hold. 30 seconds${cue == null ? '' : '. $cue'}') + 1,
          reason: 'nothing else is said before the middle');
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
    }
    expect(spoken[1], spoken[0]);
  });

  testWidgets('halfway is not said on a 20 s hold, a rest or a reps step',
      (tester) async {
    await prefs.setSessionHalfwayCall(true);
    for (final item in [one('hold', 20), one('rest', 30), one('reps', 0)]) {
      final player = _Player(tester, gym);
      await player.open(items: [item]);
      await player.seconds(28);
      expect(player.said('Halfway'), 0, reason: item.kind);
      expect(player.buzzed, isNotEmpty, reason: '${item.kind} played');
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
    }
  });

  testWidgets('halfway is not said with the voice off, or once its moment has gone',
      (tester) async {
    await prefs.setSessionHalfwayCall(true);
    await prefs.setAudioCues(false);
    var player = _Player(tester, gym);
    await player.open(items: [one('hold', 30)]);
    await player.seconds(3 + 29);
    expect(player.spoken, isEmpty);
    expect(player.showsPhase('Hold'), isTrue, reason: 'the timer is as it was');
    await tester.pumpWidget(const SizedBox());
    await tester.pump();

    await prefs.setAudioCues(true);
    player = _Player(tester, gym);
    await player.open(items: [one('hold', 30)]);
    await player.seconds(3 + 10);
    await player.jump(10);
    await player.seconds(5);
    expect(player.said('Halfway'), 0,
        reason: 'the clock came back past the middle');
  });

  testWidgets('a reps movement says the side when it changes', (tester) async {
    final player = _Player(tester, gym);
    await player.open(items: [
      const SessionPlanItemRow(
        id: 'i0',
        planId: 'p1',
        position: 0,
        movementName: 'Split squat',
        kind: 'reps',
        reps: 8,
        perSide: true,
        repeats: 2,
        sideOrder: 'halfway',
      ),
    ]);
    final done = find.byKey(const Key('session-done'));
    for (var i = 0; i < 3; i++) {
      await player.seconds(2);
      await tester.tap(done);
      await tester.pump();
    }
    await player.seconds(2);
    expect(player.spoken, [
      'Split squat (Left). Repeat 1 of 2',
      'Go. Repeat 2 of 2',
      'Split squat (Right). Repeat 1 of 2',
      'Go. Repeat 2 of 2',
    ]);
  });

  testWidgets('what to do is in words at 2x text on a 320 dp phone',
      (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final player = _Player(tester, gym);
    await player.open(scale: 2);

    void shows(String label) {
      expect(player.showsPhase(label), isTrue, reason: label);
      final text = tester.renderObject<RenderParagraph>(find
          .descendant(
              of: player.phase, matching: find.byType(RichText), matchRoot: true)
          .first);
      expect(text.didExceedMaxLines, isFalse, reason: label);
      final rect = tester.getRect(player.phase);
      expect(rect.left, greaterThanOrEqualTo(0), reason: label);
      expect(rect.right, lessThanOrEqualTo(320), reason: label);
      expect(rect.top, greaterThanOrEqualTo(0), reason: label);
      expect(rect.bottom,
          lessThanOrEqualTo(tester.getRect(find.byKey(const Key('session-done'))).top),
          reason: '$label is in sight above the buttons');
      expect(tester.takeException(), isNull, reason: label);
    }

    shows('Get ready');
    await player.seconds(3);
    shows('Hold');
    await player.seconds(5);
    shows('Switch sides');
    await player.seconds(3);
    shows('Hold');
    await player.seconds(5);
    shows('Rest');
    await player.seconds(8);
    shows('Go');
    await player.seconds(5);
  });

  SessionPlanItemRow step(int i, String kind) => SessionPlanItemRow(
        id: 'i$i',
        planId: 'p1',
        position: i,
        movementName: kind == 'rest' ? '' : 'Move $i',
        kind: kind,
        durationS: kind == 'reps' ? null : 5,
        reps: kind == 'reps' ? 8 : null,
        perSide: false,
        repeats: 1,
        sideOrder: 'alternate',
      );

  testWidgets('a step skipped while it is counted in is not told to start',
      (tester) async {
    final player = _Player(tester, gym);
    await player.open(items: [step(0, 'hold'), step(1, 'reps')]);
    await player.seconds(1);
    await tester.tap(find.byKey(const Key('session-skip')));
    await player.seconds(1);
    expect(player.spoken.last, 'Move 1');
  });

  bool holdsFocus(String key) => find
      .descendant(
          of: find.byKey(Key(key)),
          matching: find.byWidgetPredicate((w) =>
              w is Focus && (w.focusNode?.hasPrimaryFocus ?? false)))
      .evaluate()
      .isNotEmpty;

  testWidgets('Skip into a rest hands keyboard focus to End rest '
      '(decisions § 3485)', (tester) async {
    final player = _Player(tester, gym);
    await player.open(
        items: [step(0, 'reps'), step(1, 'rest'), step(2, 'reps')]);
    await player.jump(1);
    await focusButton(tester, find.text('Skip'));
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    await tester.pump();
    expect(find.byKey(const Key('session-skip')), findsNothing);
    expect(holdsFocus('session-done'), isTrue,
        reason: '${FocusManager.instance.primaryFocus}');
  });

  testWidgets('the main button keeps keyboard focus when Start turns into '
      'Done (decisions § 3485)', (tester) async {
    final player = _Player(tester, gym);
    await player.open(wait: true, items: [step(0, 'hold'), step(1, 'reps')]);
    await focusButton(
        tester,
        find.descendant(
            of: find.byKey(const Key('session-start-step')),
            matching: find.byType(Text)));
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    await tester.pump();
    expect(find.byKey(const Key('session-start-step')), findsNothing);
    expect(holdsFocus('session-done'), isTrue,
        reason: '${FocusManager.instance.primaryFocus}');
  });

  testWidgets('Pause going away with its step hands keyboard focus to the '
      'main button (decisions § 3485)', (tester) async {
    final player = _Player(tester, gym);
    await player.open(items: [step(0, 'hold'), step(1, 'reps')]);
    await player.seconds(4);
    await focusButton(tester, find.text('Pause'));
    await player.seconds(8);
    expect(find.text('Pause'), findsNothing);
    expect(holdsFocus('session-done'), isTrue,
        reason: '${FocusManager.instance.primaryFocus}');
  });

  testWidgets('a session with everything skipped is not called complete',
      (tester) async {
    final player = _Player(tester, gym);
    await player.open(items: [_item(0, 'Squat', 'reps'), _item(1, 'Lunge', 'reps')]);
    for (var i = 0; i < 2; i++) {
      await player.jump(1);
      await tester.tap(find.text('Skip'));
      await tester.pump();
    }
    expect(player.spoken.last, 'Session summary');
  });

  for (final button in ['Skip', 'Finish move']) {
    testWidgets('a held Enter on $button moves one step (decisions § 3466)',
        (tester) async {
      SessionPlanItemRow reps(int i, String name) => SessionPlanItemRow(
            id: 'i$i',
            planId: 'p1',
            position: i,
            movementName: name,
            kind: 'reps',
            reps: 8,
            perSide: false,
            repeats: 1,
            sideOrder: 'alternate',
          );
      final player = _Player(tester, gym);
      await player.open(items: [
        for (final (i, name) in ['Squat', 'Lunge', 'Bridge', 'Plank'].indexed)
          reps(i, name),
      ]);
      String current() => player.spoken
          .lastWhere((s) => RegExp('^(Squat|Lunge|Bridge|Plank)').hasMatch(s));
      expect(current(), startsWith('Squat'));

      await player.jump(1);
      await focusButton(tester, find.text(button));
      await holdKey(tester, LogicalKeyboardKey.enter,
          between: () => player.jump(1));
      expect(current(), startsWith('Lunge'));

      await player.jump(1);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(current(), startsWith('Bridge'));
    });
  }
}
