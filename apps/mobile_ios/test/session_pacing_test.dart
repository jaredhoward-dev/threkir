import 'package:flutter_test/flutter_test.dart';
import '../lib/session_pacing.dart';
import '../lib/session_steps.dart';

PacingStep _step({
  SessionItemKind kind = SessionItemKind.hold,
  int? durationS = 30,
  SessionSide? side,
  String itemId = 'a',
  int round = 1,
}) =>
    PacingStep(
      kind: kind,
      durationS: durationS,
      side: side,
      itemId: itemId,
      round: round,
    );

const _wait = defaultPacing;
final _auto = defaultPacing.copyWith(waitBetweenSteps: false);

void main() {
  test('the first timed step waits for Start when waitBetweenSteps', () {
    final steps = [_step()];
    final s = startPacing(steps, 0, _wait);
    expect(s.phase, PacingPhase.waiting);
    expect(pacingRemainingS(s, steps, 5000, _wait), isNull);
    expect(tickPacing(s, steps, 60000, _wait).phase, PacingPhase.waiting);
  });

  test('the first timed step leads in when waitBetweenSteps is off', () {
    final steps = [_step()];
    final s = startPacing(steps, 0, _auto);
    expect(s.phase, PacingPhase.leadIn);
    expect(pacingRemainingS(s, steps, 0, _auto), 3);
    expect(pacingRemainingS(s, steps, 2100, _auto), 1);
  });

  test('Start runs a 3 s lead-in, then the step clock', () {
    final steps = [_step(durationS: 10)];
    var s = tapPacing(
        startPacing(steps, 0, _wait), steps, PacingTap.start, 1000, _wait);
    expect(s.phase, PacingPhase.leadIn);
    s = tickPacing(s, steps, 4000, _wait);
    expect(s.phase, PacingPhase.running);
    expect(s.phaseStartMs, 4000);
    expect(pacingRemainingS(s, steps, 4000, _wait), 10);
  });

  test('a phase ends at its boundary, not at the late tick', () {
    final steps = [_step(durationS: 10), _step(itemId: 'b', durationS: 10)];
    var s = startPacing(steps, 0, _auto);
    s = tickPacing(s, steps, 13500, _auto);
    expect(s.index, 1);
    expect(s.phase, PacingPhase.leadIn);
    expect(s.phaseStartMs, 13000);
    expect(s.outcomes[0], const PacingOutcome(PacingStatus.completed, 10));
  });

  test('a timed step that ends waits on the next step when waitBetweenSteps',
      () {
    final steps = [_step(durationS: 5), _step(itemId: 'b')];
    var s =
        tapPacing(startPacing(steps, 0, _wait), steps, PacingTap.start, 0, _wait);
    s = tickPacing(s, steps, 8000, _wait);
    expect(s.index, 1);
    expect(s.phase, PacingPhase.waiting);
  });

  test('the right side of a per-side item gets a switch pause, not a wait', () {
    final steps = [
      _step(durationS: 5, side: SessionSide.left),
      _step(durationS: 5, side: SessionSide.right),
    ];
    var s =
        tapPacing(startPacing(steps, 0, _wait), steps, PacingTap.start, 0, _wait);
    s = tickPacing(s, steps, 8000, _wait);
    expect(s.phase, PacingPhase.switching);
    expect(pacingRemainingS(s, steps, 9000, _wait), 2);
    s = tickPacing(s, steps, 11000, _wait);
    expect(s.phase, PacingPhase.running);
    expect(pacingRemainingS(s, steps, 11000, _wait), 5);
  });

  test('a switch pause of 0 goes straight to the right side', () {
    final cfg = _wait.copyWith(switchS: 0);
    final steps = [
      _step(durationS: 5, side: SessionSide.left),
      _step(durationS: 5, side: SessionSide.right),
    ];
    var s = tapPacing(startPacing(steps, 0, cfg), steps, PacingTap.start, 0, cfg);
    s = tickPacing(s, steps, 8000, cfg);
    expect(s.phase, PacingPhase.running);
    expect(s.phaseStartMs, 8000);
  });

  test('rest and reps steps run at once, and a reps step has no deadline', () {
    final steps = [
      _step(kind: SessionItemKind.rest, durationS: 5),
      _step(kind: SessionItemKind.reps, durationS: null),
    ];
    var s = startPacing(steps, 0, _wait);
    expect(s.phase, PacingPhase.running);
    s = tickPacing(s, steps, 5000, _wait);
    expect(s.index, 1);
    expect(s.phase, PacingPhase.running);
    expect(pacingRemainingS(s, steps, 600000, _wait), isNull);
    expect(tickPacing(s, steps, 600000, _wait).index, 1);
  });

  test('a second tap within the guard window is ignored', () {
    final steps = [_step()];
    var s = tapPacing(
        startPacing(steps, 0, _wait), steps, PacingTap.start, 1000, _wait);
    s = tapPacing(s, steps, PacingTap.pause, 1500, _wait);
    expect(s.phase, PacingPhase.leadIn);
    s = tapPacing(s, steps, PacingTap.pause, 1700, _wait);
    expect(s.phase, PacingPhase.paused);
  });

  test(
      'a Done right after a step becomes current is ignored, and so is a Pause after a Done',
      () {
    final steps = [
      _step(kind: SessionItemKind.reps, durationS: null),
      _step(itemId: 'b'),
      _step(itemId: 'c'),
    ];
    var s =
        tapPacing(startPacing(steps, 0, _auto), steps, PacingTap.done, 1000, _auto);
    expect(s.index, 1);
    s = tapPacing(s, steps, PacingTap.pause, 1200, _auto);
    expect(s.phase, PacingPhase.leadIn);
    s = tapPacing(s, steps, PacingTap.done, 1300, _auto);
    expect(s.index, 1);
    expect(s.outcomes[1], isNull);
    s = tapPacing(s, steps, PacingTap.done, 1800, _auto);
    expect(s.index, 2);
    expect(s.outcomes[1], const PacingOutcome(PacingStatus.skipped, 0));
  });

  test('a Done just after a step ends on its own lands on nothing', () {
    final cfg = _auto.copyWith(leadInS: 0);
    final steps = [_step(durationS: 5), _step(itemId: 'b')];
    var s =
        tapPacing(startPacing(steps, 0, cfg), steps, PacingTap.done, 5300, cfg);
    expect(s.index, 1);
    expect(s.outcomes[0], const PacingOutcome(PacingStatus.completed, 5));
    expect(s.outcomes[1], isNull);
    s = tapPacing(s, steps, PacingTap.done, 5800, cfg);
    expect(s.outcomes[1], const PacingOutcome(PacingStatus.completed, 1));
  });

  test('Done on a timed step whose clock never ran records skipped', () {
    final one = [_step()];
    var s =
        tapPacing(startPacing(one, 0, _wait), one, PacingTap.done, 1000, _wait);
    expect(s.outcomes[0], const PacingOutcome(PacingStatus.skipped, 0));
    s = tapPacing(startPacing(one, 0, _auto), one, PacingTap.done, 1000, _auto);
    expect(s.outcomes[0], const PacingOutcome(PacingStatus.skipped, 0));
    final sides = [
      _step(durationS: 5, side: SessionSide.left),
      _step(durationS: 5, side: SessionSide.right),
    ];
    s = tapPacing(
        startPacing(sides, 0, _wait), sides, PacingTap.start, 0, _wait);
    s = tickPacing(s, sides, 8500, _wait);
    expect(s.phase, PacingPhase.switching);
    s = tapPacing(s, sides, PacingTap.done, 9000, _wait);
    expect(s.outcomes[0], const PacingOutcome(PacingStatus.completed, 5));
    expect(s.outcomes[1], const PacingOutcome(PacingStatus.skipped, 0));
  });

  test('pause freezes the clock and resume picks it up', () {
    final steps = [_step(durationS: 10)];
    final cfg = _auto.copyWith(leadInS: 0);
    var s = startPacing(steps, 0, cfg);
    s = tapPacing(s, steps, PacingTap.pause, 4000, cfg);
    expect(s.phase, PacingPhase.paused);
    expect(pacingRemainingS(s, steps, 50000, cfg), 6);
    s = tapPacing(s, steps, PacingTap.pause, 50000, cfg);
    expect(s.phase, PacingPhase.running);
    expect(pacingRemainingS(s, steps, 50000, cfg), 6);
    s = tickPacing(s, steps, 56000, cfg);
    expect(s.phase, PacingPhase.done);
  });

  test('waiting and a reps step cannot be paused', () {
    final steps = [_step()];
    final s = tapPacing(
        startPacing(steps, 0, _wait), steps, PacingTap.pause, 1000, _wait);
    expect(s.phase, PacingPhase.waiting);
    final reps = [_step(kind: SessionItemKind.reps, durationS: null)];
    expect(
      tapPacing(startPacing(reps, 0, _wait), reps, PacingTap.pause, 1000, _wait)
          .phase,
      PacingPhase.running,
    );
  });

  test('Skip records skipped, never completed, and leads in the next step', () {
    final steps = [_step(durationS: 10), _step(itemId: 'b')];
    var s = startPacing(steps, 0, _auto.copyWith(leadInS: 0));
    s = tapPacing(s, steps, PacingTap.skip, 4000, _auto);
    expect(s.outcomes[0], const PacingOutcome(PacingStatus.skipped, 4));
    expect(s.index, 1);
    expect(s.phase, PacingPhase.leadIn);
  });

  test('Done records completed with the seconds actually run', () {
    final steps = [
      _step(durationS: 30),
      _step(kind: SessionItemKind.reps, durationS: null, itemId: 'b'),
    ];
    var s = startPacing(steps, 0, _auto.copyWith(leadInS: 0));
    s = tapPacing(s, steps, PacingTap.done, 12400, _auto);
    expect(s.outcomes[0], const PacingOutcome(PacingStatus.completed, 12));
    s = tapPacing(s, steps, PacingTap.done, 20000, _auto);
    expect(s.outcomes[1], const PacingOutcome(PacingStatus.completed, null));
    expect(s.phase, PacingPhase.done);
  });

  test('Back past the threshold restarts the current step', () {
    final steps = [_step(itemId: 'a'), _step(itemId: 'b')];
    var s =
        tapPacing(startPacing(steps, 0, _auto), steps, PacingTap.skip, 1000, _auto);
    s = tickPacing(s, steps, 9000, _auto);
    expect(s.phase, PacingPhase.running);
    s = tapPacing(s, steps, PacingTap.back, 9000, _auto);
    expect(s.index, 1);
    expect(s.phase, PacingPhase.leadIn);
    expect(s.phaseStartMs, 9000);
    expect(s.outcomes[0], const PacingOutcome(PacingStatus.skipped, 0));
  });

  test(
      'Back at the start of a step goes to the previous one and clears its outcome',
      () {
    final steps = [_step(itemId: 'a'), _step(itemId: 'b')];
    var s =
        tapPacing(startPacing(steps, 0, _auto), steps, PacingTap.skip, 1000, _auto);
    s = tapPacing(s, steps, PacingTap.back, 2000, _auto);
    expect(s.index, 0);
    expect(s.phase, PacingPhase.leadIn);
    expect(s.outcomes[0], isNull);
  });

  test('Back on the first step restarts it', () {
    final steps = [_step()];
    final s = tapPacing(
        startPacing(steps, 0, _wait), steps, PacingTap.back, 1000, _wait);
    expect(s.index, 0);
    expect(s.phase, PacingPhase.leadIn);
  });

  test('Restart puts the current step back to its lead-in', () {
    final steps = [_step(durationS: 30)];
    var s = startPacing(steps, 0, _auto.copyWith(leadInS: 0));
    s = tapPacing(s, steps, PacingTap.restart, 20000, _auto);
    expect(s.phase, PacingPhase.leadIn);
    expect(s.phaseStartMs, 20000);
    expect(s.outcomes[0], isNull);
  });

  test('an empty plan is done at once and ignores taps', () {
    final s = startPacing(const [], 0, _wait);
    expect(s.phase, PacingPhase.done);
    expect(tapPacing(s, const [], PacingTap.start, 1000, _wait).phase,
        PacingPhase.done);
    expect(pacingRemainingS(s, const [], 1000, _wait), isNull);
  });
}
