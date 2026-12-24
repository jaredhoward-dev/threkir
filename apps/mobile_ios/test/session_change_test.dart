import 'package:flutter_test/flutter_test.dart';

import '../lib/session_change.dart';
import '../lib/session_pacing.dart';
import '../lib/session_steps.dart';

PacingStep _step(SessionItemKind kind,
        {String id = 'a', int? durationS = 10, SessionSide? side}) =>
    PacingStep(
        kind: kind, durationS: durationS, side: side, itemId: id, round: 1);

void main() {
  final steps = [
    _step(SessionItemKind.hold, side: SessionSide.left),
    _step(SessionItemKind.hold, side: SessionSide.right),
    _step(SessionItemKind.rest, id: 'r'),
    _step(SessionItemKind.reps,
        id: 'b', durationS: null, side: SessionSide.left),
    _step(SessionItemKind.reps,
        id: 'b', durationS: null, side: SessionSide.right),
    _step(SessionItemKind.flow, id: 'c'),
  ];
  SessionChange? change(SessionMoment? before, int index, PacingPhase phase) =>
      sessionChange(steps, before, (index: index, phase: phase));
  SessionMoment at(int index, PacingPhase phase) => (index: index, phase: phase);

  test('a clock that starts is a start, whatever came before it', () {
    for (final before in [
      PacingPhase.leadIn,
      PacingPhase.switching,
      PacingPhase.waiting,
    ]) {
      expect(change(at(1, before), 1, PacingPhase.running), SessionChange.start,
          reason: before.name);
    }
    expect(change(null, 0, PacingPhase.running), SessionChange.start);
    expect(change(at(2, PacingPhase.running), 3, PacingPhase.running),
        SessionChange.start,
        reason: 'straight out of a rest');
  });

  test('a rest step is a rest', () {
    expect(change(at(1, PacingPhase.running), 2, PacingPhase.running),
        SessionChange.rest);
    expect(change(null, 2, PacingPhase.running), SessionChange.rest);
  });

  test('a movement that ends into a wait or a lead-in is a rest too', () {
    for (final next in [PacingPhase.waiting, PacingPhase.leadIn]) {
      expect(change(at(4, PacingPhase.running), 5, next), SessionChange.rest,
          reason: next.name);
    }
  });

  test('a rest that ends into a wait for Start says so', () {
    expect(change(at(2, PacingPhase.running), 3, PacingPhase.waiting),
        SessionChange.start);
    expect(change(at(2, PacingPhase.running), 3, PacingPhase.leadIn), isNull,
        reason: 'the start follows in three seconds');
    expect(change(at(3, PacingPhase.waiting), 3, PacingPhase.waiting), isNull);
  });

  test('nothing to act on says nothing', () {
    expect(change(null, 0, PacingPhase.waiting), isNull);
    expect(change(null, 0, PacingPhase.leadIn), isNull);
    expect(change(at(0, PacingPhase.waiting), 0, PacingPhase.leadIn), isNull);
    expect(change(at(0, PacingPhase.running), 0, PacingPhase.running), isNull);
    expect(change(at(0, PacingPhase.running), 0, PacingPhase.leadIn), isNull,
        reason: 'Restart');
    expect(change(at(5, PacingPhase.running), 4, PacingPhase.waiting), isNull,
        reason: 'Back');
  });

  test('the switching pause is a switch, and so is the other side of reps', () {
    expect(change(at(0, PacingPhase.running), 1, PacingPhase.switching),
        SessionChange.switchSides);
    expect(change(at(3, PacingPhase.running), 4, PacingPhase.running),
        SessionChange.switchSides);
    expect(change(at(4, PacingPhase.running), 3, PacingPhase.running),
        SessionChange.start,
        reason: 'Back is not a switch');
  });

  test('the end of the last step is done', () {
    expect(change(at(5, PacingPhase.running), steps.length, PacingPhase.done),
        SessionChange.done);
  });

  test('each change has its own pattern', () {
    expect(SessionChange.values.map((c) => c.haptic.wireName).toList(),
        ['step_work', 'step_ease', 'switch_sides', 'workout_complete']);
  });

  test('a whole plan cues in order from the pacing machine', () {
    const config = PacingConfig(waitBetweenSteps: false);
    var state = startPacing(steps, 0, config);
    SessionMoment? last;
    final heard = <String>[];
    void see() {
      final now = (index: state.index, phase: state.phase);
      final c = sessionChange(steps, last, now);
      last = now;
      if (c != null) heard.add(c.name);
    }

    see();
    var ms = 0;
    while (state.phase != PacingPhase.done) {
      ms += 1000;
      state = !isTimedStep(steps[state.index])
          ? tapPacing(state, steps, PacingTap.done, ms, config)
          : tickPacing(state, steps, ms, config);
      see();
    }
    expect(heard, [
      'start',
      'switchSides',
      'start',
      'rest',
      'start',
      'switchSides',
      'rest',
      'start',
      'done',
    ]);
  });
}
