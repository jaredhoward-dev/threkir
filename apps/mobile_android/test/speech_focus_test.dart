import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_tts/flutter_tts.dart';

import '../lib/audio_cues.dart';
import '../lib/speech_focus.dart';
import '../lib/speech_queue.dart';

class _Engine extends FlutterTts {
  _Engine(this.calls);
  final List<String> calls;

  // The plugin sends [focus] on only when it runs on Android.
  @override
  Future<dynamic> speak(String text, {bool focus = false}) async {
    calls.add('speak $text, focus $focus');
    return 1;
  }
}

/// The runner's music stays lowered from the first cue waiting to the last
/// (issue #1636 § 9), read off the platform calls the cues make. What a music
/// app does with them is a phone's to show.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const tts = MethodChannel('flutter_tts');
  const focus = MethodChannel(SpeechFocus.channelName);
  late List<String> calls;
  var granted = true;

  TestDefaultBinaryMessenger messenger() =>
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  setUp(() {
    calls = [];
    granted = true;
    messenger().setMockMethodCallHandler(tts, (call) async {
      switch (call.method) {
        case 'autoStopSharedSession' || 'setSharedInstance':
          calls.add('${call.method} ${call.arguments}');
      }
      return 1;
    });
    messenger().setMockMethodCallHandler(focus, (call) async {
      calls.add(call.method);
      return call.method == 'hold' ? granted : null;
    });
  });

  tearDown(() {
    messenger().setMockMethodCallHandler(tts, null);
    messenger().setMockMethodCallHandler(focus, null);
  });

  /// The engine reports the utterance in flight finished.
  Future<void> spoken() async {
    await messenger().handlePlatformMessage('flutter_tts',
        tts.codec.encodeMethodCall(const MethodCall('speak.onComplete')), (_) {});
    await pumpEventQueue();
  }

  test('Android: one focus held from the first cue to the last, and given '
      'back once nothing is waiting', () async {
    final cues = AudioCues(
        tts: _Engine(calls),
        focus: (t) => SpeechFocus(t, isAndroid: true, isIOS: false));
    await cues.announceGuidedCue('one');
    await cues.announceGuidedCue('two');
    await cues.announceRouteCue(() => 'Turn left');
    await pumpEventQueue();
    expect(calls, ['hold', 'speak one, focus false']);
    await spoken();
    await spoken();
    expect(calls, [
      'hold',
      'speak one, focus false',
      'hold',
      'speak Turn left, focus false',
      'hold',
      'speak two, focus false',
    ], reason: 'never released while a cue waits');
    await spoken();
    expect(calls.last, 'release');
    expect(calls.where((c) => c == 'release'), hasLength(1));
  });

  test('Android: a focus the app was refused is left to the plugin to ask '
      'for', () async {
    granted = false;
    final cues = AudioCues(
        tts: _Engine(calls),
        focus: (t) => SpeechFocus(t, isAndroid: true, isIOS: false));
    await cues.announceGuidedCue('one');
    await pumpEventQueue();
    expect(calls, ['hold', 'speak one, focus true']);
  });

  test('a last cue dropped as out of date still gives the focus back',
      () async {
    final cues = AudioCues(
        tts: _Engine(calls),
        focus: (t) => SpeechFocus(t, isAndroid: true, isIOS: false));
    await cues.announceGuidedCue('one');
    await cues.announceRouteCue(() => null);
    await spoken();
    expect(calls, ['hold', 'speak one, focus false', 'release']);
  });

  test('iOS: the session stays open between cues and closes after the last',
      () async {
    final cues = AudioCues(
        tts: _Engine(calls),
        focus: (t) => SpeechFocus(t, isAndroid: false, isIOS: true));
    await cues.announceGuidedCue('one');
    await cues.announceGuidedCue('two');
    await spoken();
    expect(calls, [
      'autoStopSharedSession false',
      'speak one, focus true',
      'speak two, focus true',
    ]);
    await spoken();
    expect(calls.last, 'setSharedInstance false');
  });

  testWidgets('iOS: a completion the engine never reports still lets the music '
      'back up', (tester) async {
    final cues = AudioCues(
        tts: _Engine(calls),
        focus: (t) => SpeechFocus(t, isAndroid: false, isIOS: true));
    await cues.announceGuidedCue('one');
    await tester.pump();
    expect(calls.last, 'speak one, focus true');
    await tester.pump(SpeechQueue.budgetFor('one'));
    await tester.pump();
    expect(calls.last, 'setSharedInstance false');
  });

  testWidgets('iOS: a reported completion leaves no release behind to cut a '
      'later cue short', (tester) async {
    final cues = AudioCues(
        tts: _Engine(calls),
        focus: (t) => SpeechFocus(t, isAndroid: false, isIOS: true));
    await cues.announceGuidedCue('one');
    await tester.pump(const Duration(seconds: 2));
    await messenger().handlePlatformMessage('flutter_tts',
        tts.codec.encodeMethodCall(const MethodCall('speak.onComplete')), (_) {});
    await tester.pump();
    await cues.announceGuidedCue('two');
    await tester.pump();
    final before = calls.length;
    await tester.pump(const Duration(seconds: 3));
    expect(calls, hasLength(before), reason: 'the first cue\'s limit is gone');
    await cues.stop();
    await tester.pump();
  });

  test('stopping the voice mid-run gives the focus back', () async {
    final cues = AudioCues(
        tts: _Engine(calls),
        focus: (t) => SpeechFocus(t, isAndroid: true, isIOS: false));
    await cues.announceGuidedCue('one');
    await cues.announceGuidedCue('two');
    await cues.stop();
    await pumpEventQueue();
    expect(calls, ['hold', 'speak one, focus false', 'release']);
  });
}
