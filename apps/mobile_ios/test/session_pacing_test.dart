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

  test('a double-tapped Skip skips one step, and quick deliberate Skips all count',
      () {
    final steps = [
      for (final id in ['a', 'b', 'c'])
        _step(kind: SessionItemKind.reps, durationS: null, itemId: id),
    ];
    var s =
        tapPacing(startPacing(steps, 0, _auto), steps, PacingTap.skip, 100, _auto);
    expect(s.index, 1);
    s = tapPacing(s, steps, PacingTap.skip, 399, _auto);
    expect(s.index, 1);
    expect(s.outcomes[1], isNull);
    s = tapPacing(s, steps, PacingTap.skip, 400, _auto);
    expect(s.index, 2);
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

  test('the next movement waits for Start however it is reached', () {
    final steps = [_step(durationS: 5), _step(itemId: 'b')];
    final running = tickPacing(
        tapPacing(startPacing(steps, 0, _wait), steps, PacingTap.start, 0,
            _wait),
        steps,
        4000,
        _wait);
    expect(running.phase, PacingPhase.running);
    expect(tickPacing(running, steps, 8000, _wait).phase, PacingPhase.waiting);
    for (final tap in [PacingTap.skip, PacingTap.done]) {
      final s = tapPacing(running, steps, tap, 5000, _wait);
      expect(s.index, 1);
      expect(s.phase, PacingPhase.waiting, reason: tap.name);
    }
    final unstarted = tapPacing(
        startPacing(steps, 0, _wait), steps, PacingTap.skip, 1000, _wait);
    expect(unstarted.phase, PacingPhase.waiting);
    final back = tapPacing(unstarted, steps, PacingTap.back, 3000, _wait);
    expect(back.index, 0);
    expect(back.phase, PacingPhase.waiting);
  });

  test('a rest starts by itself and the movement after it waits, skipped or not',
      () {
    final steps = [
      _step(durationS: 5),
      _step(kind: SessionItemKind.rest, durationS: 10, itemId: 'r'),
      _step(itemId: 'b'),
    ];
    final resting = tapPacing(
        startPacing(steps, 0, _wait), steps, PacingTap.skip, 1000, _wait);
    expect(resting.index, 1);
    expect(resting.phase, PacingPhase.running);
    expect(tickPacing(resting, steps, 11000, _wait).phase, PacingPhase.waiting);
    for (final tap in [PacingTap.skip, PacingTap.done]) {
      final s = tapPacing(resting, steps, tap, 3000, _wait);
      expect(s.index, 2);
      expect(s.phase, PacingPhase.waiting, reason: tap.name);
    }
  });

  test('skipping the left side goes to the switch pause', () {
    final steps = [
      _step(side: SessionSide.left),
      _step(side: SessionSide.right),
    ];
    final s = tapPacing(
        startPacing(steps, 0, _wait), steps, PacingTap.skip, 1000, _wait);
    expect(s.index, 1);
    expect(s.phase, PacingPhase.switching);
  });

  test('Restart leads in again without a wait', () {
    final steps = [_step()];
    final s = tickPacing(
        tapPacing(startPacing(steps, 0, _wait), steps, PacingTap.start, 0,
            _wait),
        steps,
        9000,
        _wait);
    expect(tapPacing(s, steps, PacingTap.restart, 9000, _wait).phase,
        PacingPhase.leadIn);
  });

  test('hold 10, rest 10, repeat runs through on one Start', () {
    final rest =
        _step(kind: SessionItemKind.rest, durationS: 10, itemId: 'r');
    PacingStep hold(int round) => _step(durationS: 10, round: round);
    final steps = [hold(1), rest, hold(2), rest, hold(3), _step(itemId: 'b')];
    var s = tapPacing(
        startPacing(steps, 0, _wait), steps, PacingTap.start, 0, _wait);
    s = tickPacing(s, steps, 13000, _wait);
    expect((s.index, s.phase), (1, PacingPhase.running));
    final early = tapPacing(s, steps, PacingTap.skip, 15000, _wait);
    expect((early.index, early.phase), (2, PacingPhase.leadIn));
    s = tickPacing(s, steps, 23000, _wait);
    expect((s.index, s.phase), (2, PacingPhase.running));
    s = tickPacing(s, steps, 53000, _wait);
    expect((s.index, s.phase), (5, PacingPhase.waiting));
  });

  test('a per-side repeat switches sides in both directions with no wait', () {
    PacingStep side(SessionSide which, int round) =>
        _step(durationS: 10, side: which, round: round);
    final steps = [
      side(SessionSide.left, 1),
      side(SessionSide.right, 1),
      side(SessionSide.left, 2),
      side(SessionSide.right, 2),
    ];
    var s = tapPacing(
        startPacing(steps, 0, _wait), steps, PacingTap.start, 0, _wait);
    s = tickPacing(s, steps, 13000, _wait);
    expect((s.index, s.phase), (1, PacingPhase.switching));
    s = tickPacing(s, steps, 26000, _wait);
    expect((s.index, s.phase), (2, PacingPhase.switching));
    expect(tickPacing(s, steps, 52000, _wait).phase, PacingPhase.done);
  });

  test(
      'a movement with repeats plays through on one Start, for as long as its estimate',
      () {
    for (final (perSide, sideOrder) in const [
      (false, SessionSideOrder.alternate),
      (true, SessionSideOrder.alternate),
      (true, SessionSideOrder.halfway),
    ]) {
      final expanded = expandSessionSteps(SessionPlanInput(
        blocks: const [],
        items: [
          SessionPlanItemInput(
            id: 'a',
            blockId: null,
            position: 0,
            movementName: 'Bird dog',
            kind: SessionItemKind.hold,
            durationS: 10,
            perSide: perSide,
            sideOrder: sideOrder,
            repeats: 3,
            restS: 10,
          ),
          const SessionPlanItemInput(
            id: 'b',
            blockId: null,
            position: 1,
            movementName: 'Bird dog',
            kind: SessionItemKind.hold,
            durationS: 10,
          ),
        ],
      ));
      final steps = expanded.steps.map(PacingStep.of).toList();
      final last = steps.length - 1;
      final endMs = (_wait.leadInS + expanded.totalS - 10) * 1000;
      var s = tapPacing(
          startPacing(steps, 0, _wait), steps, PacingTap.start, 0, _wait);
      final phases = <PacingPhase>{};
      for (var t = 0; t < endMs; t += 1000) {
        s = tickPacing(s, steps, t, _wait);
        phases.add(s.phase);
        expect(s.index < last && s.phase != PacingPhase.waiting, isTrue,
            reason: '${sideOrder.name} at $t');
      }
      expect(phases.contains(PacingPhase.switching), perSide);
      s = tickPacing(s, steps, endMs, _wait);
      expect((s.index, s.phase), (last, PacingPhase.waiting));
    }
  });

  test('leg swings, curl-up and bird dog need one Start per movement', () {
    SessionPlanItemInput item(String id, int position, int durationS,
            {bool perSide = false, int repeats = 1, int? restS}) =>
        SessionPlanItemInput(
          id: id,
          blockId: null,
          position: position,
          movementName: id,
          kind: SessionItemKind.hold,
          durationS: durationS,
          perSide: perSide,
          repeats: repeats,
          restS: restS,
        );
    final expanded = expandSessionSteps(SessionPlanInput(
      blocks: const [],
      items: [
        item('front', 0, 30, perSide: true),
        item('side', 1, 30, perSide: true),
        item('curl', 2, 10, repeats: 3, restS: 10),
        item('dog', 3, 10, perSide: true, repeats: 3),
      ],
    ));
    final steps = expanded.steps.map(PacingStep.of).toList();
    var s = startPacing(steps, 0, _wait);
    final startedOn = <String>[];
    for (var t = 0; s.phase != PacingPhase.done && t < 3600000; t += 1000) {
      s = tickPacing(s, steps, t, _wait);
      if (s.phase == PacingPhase.waiting) {
        startedOn.add(steps[s.index].itemId);
        s = tapPacing(s, steps, PacingTap.start, t, _wait);
      }
    }
    expect(s.phase, PacingPhase.done);
    expect(startedOn, ['front', 'side', 'curl', 'dog']);
  });

  test('an empty plan is done at once and ignores taps', () {
    final s = startPacing(const [], 0, _wait);
    expect(s.phase, PacingPhase.done);
    expect(tapPacing(s, const [], PacingTap.start, 1000, _wait).phase,
        PacingPhase.done);
    expect(pacingRemainingS(s, const [], 1000, _wait), isNull);
  });
}
