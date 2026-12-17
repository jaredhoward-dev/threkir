import 'package:flutter_test/flutter_test.dart';

import '../lib/speech_queue.dart';

/// Issue #1636 § 9: turn and off-route cues go first, expire, and work out
/// what they say when they are spoken.
void main() {
  late List<String> spoken;
  late DateTime now;
  late SpeechQueue queue;

  setUp(() {
    spoken = [];
    now = DateTime(2026, 12, 16, 9);
    queue = SpeechQueue(
      speak: (text) async => spoken.add(text),
      now: () => now,
    );
  });

  test('one utterance at a time, the next when the engine reports done', () {
    queue.add(() => 'one');
    queue.add(() => 'two');
    queue.add(() => 'three');
    expect(spoken, ['one']);
    queue.done();
    expect(spoken, ['one', 'two']);
    queue.done();
    queue.done();
    expect(spoken, ['one', 'two', 'three']);
    expect(queue.isEmpty, isTrue);
  });

  test('a turn goes ahead of the split it arrived behind, and turns keep '
      'their own order', () {
    queue.add(() => 'split 1');
    queue.add(() => 'split 2');
    queue.add(() => 'pace');
    queue.add(() => 'turn left', first: true);
    queue.add(() => 'off route', first: true);
    for (var i = 0; i < 5; i++) {
      queue.done();
    }
    expect(spoken, ['split 1', 'turn left', 'off route', 'split 2', 'pace']);
  });

  test('a cue is worded when it is spoken, not when it was queued', () {
    var distance = 120;
    queue.add(() => 'split');
    queue.add(() => 'In $distance metres, turn left', first: true);
    distance = 40;
    queue.done();
    expect(spoken.last, 'In 40 metres, turn left');
  });

  test('a cue that no longer applies is dropped and the next is spoken', () {
    var passed = false;
    queue.add(() => 'split');
    queue.add(() => passed ? null : 'turn left', first: true);
    queue.add(() => 'pace');
    passed = true;
    queue.done();
    expect(spoken, ['split', 'pace']);
  });

  test('a cue that waited too long is never spoken', () {
    queue.add(() => 'a long guided line');
    queue.add(() => 'turn left', first: true, keepFor: const Duration(seconds: 20));
    queue.add(() => 'pace');
    now = now.add(const Duration(seconds: 21));
    queue.done();
    expect(spoken, ['a long guided line', 'pace']);
  });

  test('a completion the engine never reports does not silence the run: the '
      'next cue to arrive after the utterance\'s time is spoken', () {
    queue.add(() => 'one');
    queue.add(() => 'two');
    now = now.add(const Duration(seconds: 1));
    queue.add(() => 'three');
    expect(spoken, ['one']);
    now = now.add(SpeechQueue.budgetFor('one'));
    queue.add(() => 'four');
    expect(spoken, ['one', 'two']);
  });

  test('an engine that fails frees the queue for the next cue', () async {
    var fail = true;
    final failing = SpeechQueue(
      speak: (text) async {
        if (fail) throw StateError('engine is gone');
        spoken.add(text);
      },
      now: () => now,
    );
    failing.add(() => 'one');
    failing.add(() => 'two');
    fail = false;
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);
    expect(spoken, ['two']);
  });

  test('a cue whose wording throws is skipped', () {
    queue.add(() => throw StateError('no route'));
    queue.add(() => 'pace');
    expect(spoken, ['pace']);
  });

  test('clear drops what is waiting', () {
    queue.add(() => 'one');
    queue.add(() => 'two');
    queue.clear();
    queue.done();
    expect(spoken, ['one']);
    expect(queue.isEmpty, isTrue);
  });
}
