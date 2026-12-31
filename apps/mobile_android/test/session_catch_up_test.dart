import 'package:flutter_test/flutter_test.dart';
import '../lib/session_catch_up.dart';
import '../lib/session_outline.dart';
import '../lib/session_pacing.dart';
import '../lib/session_resume.dart';
import '../lib/session_steps.dart';

const _wait = defaultPacing;

SessionPlanItemInput _item(
  String id, {
  int position = 0,
  String? blockId,
  SessionItemKind kind = SessionItemKind.reps,
  int? durationS,
  int? reps = 10,
  bool perSide = false,
  int repeats = 1,
  int? restS,
}) =>
    SessionPlanItemInput(
      id: id,
      blockId: blockId,
      position: position,
      movementName: id.toUpperCase(),
      kind: kind,
      durationS: durationS,
      reps: reps,
      perSide: perSide,
      repeats: repeats,
      restS: restS,
    );

SessionPlanItemInput _hold(
  String id, {
  int position = 0,
  bool perSide = false,
  int repeats = 1,
  int? restS,
}) =>
    _item(id,
        position: position,
        kind: SessionItemKind.hold,
        durationS: 30,
        reps: null,
        perSide: perSide,
        repeats: repeats,
        restS: restS);

SessionPlanItemInput _at(SessionPlanItemInput it, int position,
        [String? blockId]) =>
    SessionPlanItemInput(
      id: it.id,
      blockId: blockId,
      position: position,
      movementName: it.movementName,
      kind: it.kind,
      durationS: it.durationS,
      reps: it.reps,
      perSide: it.perSide,
      repeats: it.repeats,
      restS: it.restS,
    );

/// A plan's steps, as the player reads them and as pacing does.
class _Steps {
  _Steps(this.all) : pacing = [for (final s in all) PacingStep.of(s)];
  final List<SessionStep> all;
  final List<PacingStep> pacing;

  int get length => all.length;
  List<PacingOutcome?> get none => List.filled(all.length, null);
  List<String> keys(List<int> order) => [for (final i in order) all[i].key];
}

_Steps _flat(List<SessionPlanItemInput> items) =>
    _Steps(expandSessionSteps(SessionPlanInput(blocks: const [], items: [
      for (final (i, it) in items.indexed) _at(it, i),
    ])).steps);

_Steps _rounds(int n, List<SessionPlanItemInput> items,
        {int? restBetweenS, int? restBetweenRoundsS}) =>
    _Steps(expandSessionSteps(SessionPlanInput(blocks: [
      SessionPlanBlockInput(
        id: 'k',
        position: 0,
        rounds: n,
        restBetweenS: restBetweenS,
        restBetweenRoundsS: restBetweenRoundsS,
      ),
    ], items: [
      for (final (i, it) in items.indexed) _at(it, i, 'k'),
    ])).steps);

PacingOutcome _done([int? actualS]) =>
    PacingOutcome(PacingStatus.completed, actualS);
PacingOutcome _skipped([int? actualS]) =>
    PacingOutcome(PacingStatus.skipped, actualS);

int _clock = 0;

List<PacingStep> _leg(SessionPlay play, _Steps steps) =>
    [for (final i in play.leg.order) steps.pacing[i]];

SessionPlay _tap(SessionPlay play, _Steps steps, PacingTap kind) {
  _clock += 1000;
  return SessionPlay(play.leg,
      tapPacing(play.pacing, _leg(play, steps), kind, _clock, _wait));
}

SessionPlay _tick(SessionPlay play, _Steps steps, int seconds) {
  _clock += seconds * 1000;
  return SessionPlay(
      play.leg, tickPacing(play.pacing, _leg(play, steps), _clock, _wait));
}

/// A session with these outcomes, standing at [index].
SessionPlay _standing(_Steps steps, int index, List<PacingOutcome?> outcomes) =>
    continueSession(
        steps.pacing,
        index,
        [
          for (var i = 0; i < steps.length; i++)
            i < outcomes.length ? outcomes[i] : null,
        ],
        _clock);

SessionPlay _open(SessionPlay play, _Steps steps, String id) =>
    beginCatchUp(play, steps.pacing, id, _clock, _wait);

SessionPlay _end(SessionPlay play, _Steps steps) =>
    endCatchUp(play, steps.pacing, _clock);

List<PacingOutcome?> _outcomes(SessionPlay play, _Steps steps) =>
    playOutcomes(play, steps.pacing);

void _expectPlace(SessionPlay play, _Steps steps, int index,
    {List<int>? order, int? returnIndex}) {
  final place = playPlace(play, steps.pacing);
  expect(place.index, index);
  expect(place.catchUp?.order, order);
  expect(place.catchUp?.returnIndex, returnIndex);
}

void main() {
  test('a session plays every step of the plan in order', () {
    final steps = _flat([_item('a'), _hold('b')]);
    final play = beginSession(steps.pacing, 0, _wait);
    expect(play.leg.order, [0, 1]);
    _expectPlace(play, steps, 0);
    final next = _tap(play, steps, PacingTap.done);
    expect(_outcomes(next, steps), [_done(), null]);
    _expectPlace(next, steps, 1);
  });

  test(
      'a skipped movement is done from a finished session, and the session is still over',
      () {
    final steps = _flat([_item('a'), _item('b'), _item('c')]);
    var play =
        _open(_standing(steps, 3, [_done(), _skipped(), _done()]), steps, 'b');
    _expectPlace(play, steps, 1, order: [1], returnIndex: 3);
    play = _tap(play, steps, PacingTap.done);
    expect(play.pacing.phase, PacingPhase.done);
    play = _end(play, steps);
    expect(play.pacing.phase, PacingPhase.done);
    _expectPlace(play, steps, 3);
    expect(_outcomes(play, steps), [_done(), _done(), _done()]);
  });

  test(
      'the movement counts as done, with its real time, in the summary, the results and the adherence',
      () {
    final input = SessionPlanInput(blocks: const [], items: [
      _hold('a', position: 0),
      _hold('b', position: 1),
    ]);
    final steps = _Steps(expandSessionSteps(input).steps);
    var play = _open(_standing(steps, 2, [_done(30), _skipped(0)]), steps, 'b');
    play = _tick(_tap(play, steps, PacingTap.start), steps, 33);
    play = _end(play, steps);
    final outcomes = _outcomes(play, steps);
    final progress =
        sessionProgress(outlineSession(input), steps.all, outcomes, null);
    expect(progress.done, 2);
    expect(progress.blocks[0].movements[1].actualS, 30);
    final results = resumeResults(steps.all, outcomes);
    expect([
      for (final r in results) [r.key, r.status.name, r.actualDurationS],
    ], [
      ['a:1', 'completed', 30],
      ['b:1', 'completed', 30],
    ]);
    expect(
      computeSessionAdherence(
          steps.all, [for (final r in results) r.toStepResult()]).verdict,
      SessionVerdict.completed,
    );
  });

  test('skipping it again leaves it skipped, and it can be done after that',
      () {
    final steps = _flat([_item('a'), _item('b')]);
    var play = _open(_standing(steps, 2, [_done(), _skipped()]), steps, 'b');
    play = _end(_tap(play, steps, PacingTap.skip), steps);
    expect(_outcomes(play, steps), [_done(), _skipped()]);
    play = _end(_tap(_open(play, steps, 'b'), steps, PacingTap.done), steps);
    expect(_outcomes(play, steps), [_done(), _done()]);
  });

  test('both sides are played with the switch pause between them', () {
    final steps = _flat([_item('a'), _hold('b', perSide: true)]);
    var play = _open(
        _standing(steps, 3, [_done(), _skipped(0), _skipped(0)]), steps, 'b');
    expect(steps.keys(play.leg.order), ['b:1:left', 'b:1:right']);
    expect(play.pacing.phase, PacingPhase.waiting);
    play = _tick(_tap(play, steps, PacingTap.start), steps, 33);
    expect(play.pacing.phase, PacingPhase.switching);
  });

  test('repeats keep the rest between them and gain none at either end', () {
    final steps =
        _flat([_item('a'), _hold('b', repeats: 3, restS: 10), _item('c')]);
    final order = catchUpOrder(steps.pacing, steps.none, 'b');
    expect(steps.keys(order),
        ['b:1', 'b:rest:1:1', 'b:1:2', 'b:rest:1:2', 'b:1:3']);
  });

  test('only the part not done is played', () {
    final steps = _flat([_hold('b', perSide: true, repeats: 2, restS: 10)]);
    List<String> left(List<PacingOutcome?> outcomes) =>
        steps.keys(catchUpOrder(steps.pacing, outcomes, 'b'));
    expect(steps.keys([for (var i = 0; i < steps.length; i++) i]), [
      'b:1:left',
      'b:1:right',
      'b:rest:1:1',
      'b:1:left:2',
      'b:1:right:2',
    ]);
    expect(left([_done(30), _skipped(0), _done(10), _done(30), null]),
        ['b:1:right', 'b:1:right:2']);
    expect(left([_done(30), _skipped(0), _done(10), null, null]),
        ['b:1:right', 'b:rest:1:1', 'b:1:left:2', 'b:1:right:2']);
    expect(left(List.filled(steps.length, _done())), isEmpty);
  });

  test(
      'a movement in several rounds plays the rounds it missed, resting as the plan does before each',
      () {
    final steps = _rounds(3, [_item('a'), _item('b')],
        restBetweenS: 5, restBetweenRoundsS: 20);
    expect(steps.keys(catchUpOrder(steps.pacing, steps.none, 'a')),
        ['a:1', 'k:rest:1:1', 'a:2', 'k:rest:2:1', 'a:3']);
    final outcomes = [
      for (final s in steps.all) s.key == 'a:1' ? _done() : null,
    ];
    expect(steps.keys(catchUpOrder(steps.pacing, outcomes, 'a')),
        ['a:2', 'k:rest:2:1', 'a:3']);
    final bare = _rounds(2, [_item('a'), _item('b')]);
    expect(bare.keys(catchUpOrder(bare.pacing, bare.none, 'a')),
        ['a:1', 'a:2']);
  });

  test('a rest in a catch-up is not recorded', () {
    final steps = _flat([_hold('b', repeats: 2, restS: 10)]);
    var play = _open(
        _standing(steps, 3, [_skipped(0), _done(10), _skipped(0)]),
        steps,
        'b');
    play = _tick(_tap(play, steps, PacingTap.start), steps, 35);
    expect(playPlace(play, steps.pacing).index, 1);
    play = _tap(play, steps, PacingTap.done);
    expect(_outcomes(play, steps), [_done(30), _done(10), _skipped(0)]);
  });

  test('leaving half way keeps what was done and leaves the rest as it was',
      () {
    final steps = _flat([_item('a'), _item('b', perSide: true), _item('c')]);
    final play = _tap(
        _open(_standing(steps, 4, [_done(), _skipped(), _skipped(), _done()]),
            steps, 'b'),
        steps,
        PacingTap.done);
    final back = _end(play, steps);
    expect(_outcomes(back, steps), [_done(), _done(), _skipped(), _done()]);
    expect(catchUpOrder(steps.pacing, _outcomes(back, steps), 'b'), [2]);
  });

  test(
      'Back inside a catch-up does not turn a skip into a step not reached',
      () {
    final steps = _flat([_item('b', perSide: true)]);
    var play =
        _open(_standing(steps, 2, [_skipped(), _skipped()]), steps, 'b');
    play = _tap(_tap(play, steps, PacingTap.done), steps, PacingTap.back);
    expect(_outcomes(_end(play, steps), steps), [_skipped(), _skipped()]);
  });

  test('a double tap on opening it does not start the clock', () {
    final steps = _flat([_hold('a')]);
    final play = _open(_standing(steps, 1, [_skipped(0)]), steps, 'a');
    PacingPhase startAfter(int ms) => tapPacing(play.pacing, steps.pacing,
            PacingTap.start, _clock + ms, _wait)
        .phase;
    expect(startAfter(300), PacingPhase.waiting);
    expect(startAfter(800), PacingPhase.leadIn);
  });

  test('a movement already done opens nothing', () {
    final steps = _flat([_item('a')]);
    final play = _standing(steps, 1, [_done()]);
    expect(_open(play, steps, 'a'), same(play));
  });

  test('a session ended early gets its place and its stopped clock back', () {
    final steps = _flat([_item('a'), _hold('b'), _item('c')]);
    var play = _tap(
        _tap(beginSession(steps.pacing, _clock, _wait), steps, PacingTap.skip),
        steps,
        PacingTap.start);
    play = _tap(_tick(play, steps, 13), steps, PacingTap.pause);
    final elapsed = play.pacing.pausedElapsedMs;
    expect(elapsed, greaterThanOrEqualTo(10000));
    play = _end(_tap(_open(play, steps, 'a'), steps, PacingTap.done), steps);
    expect(play.pacing.phase, PacingPhase.paused);
    expect(play.pacing.pausedElapsedMs, elapsed);
    _expectPlace(play, steps, 1);
    expect(_outcomes(play, steps), [_done(), null, null]);
  });

  test(
      'a session that goes on passes over a movement already caught up, and the rest before it',
      () {
    final steps =
        _rounds(1, [_item('a'), _item('b'), _item('c')], restBetweenS: 5);
    expect(steps.keys([for (var i = 0; i < steps.length; i++) i]),
        ['a:1', 'k:rest:1:0', 'b:1', 'k:rest:1:1', 'c:1']);
    var play = _end(
        _tap(_open(beginSession(steps.pacing, _clock, _wait), steps, 'b'),
            steps, PacingTap.done),
        steps);
    expect(steps.keys(play.leg.order), ['a:1', 'k:rest:1:1', 'c:1']);
    play = _tap(play, steps, PacingTap.done);
    _expectPlace(play, steps, 3);
    play = _tap(_tap(play, steps, PacingTap.done), steps, PacingTap.done);
    expect(play.pacing.phase, PacingPhase.done);
    expect(
      [for (final o in _outcomes(play, steps)) o?.status.name],
      ['completed', null, 'completed', 'completed', 'completed'],
    );
  });

  test(
      'catching up the movement the session was on moves it to the next one, waiting',
      () {
    final steps = _flat([_item('a'), _hold('b')]);
    final play = _end(
        _tap(_open(beginSession(steps.pacing, _clock, _wait), steps, 'a'),
            steps, PacingTap.done),
        steps);
    _expectPlace(play, steps, 1);
    expect(play.pacing.phase, PacingPhase.waiting);
  });

  test('a session with nothing left to reach is over', () {
    final steps = _flat([_item('a'), _item('b')]);
    var play = _standing(steps, 1, [_done()]);
    play = _end(_tap(_open(play, steps, 'b'), steps, PacingTap.skip), steps);
    expect(play.pacing.phase, PacingPhase.done);
    _expectPlace(play, steps, 2);
  });

  test(
      'closed in the middle of a catch-up, it comes back to the same step and then to the session',
      () {
    final steps = _flat([_item('a'), _hold('b', perSide: true), _item('c')]);
    var play = _open(
        _standing(steps, 3, [_done(), _skipped(0), _skipped(0)]), steps, 'b');
    play = _tick(_tap(play, steps, PacingTap.start), steps, 33);
    final place = playPlace(play, steps.pacing);
    expect(place.index, 2);
    var back = resumeCatchUp(steps.pacing, place.index, _outcomes(play, steps),
        place.catchUp!, _clock);
    _expectPlace(back, steps, 2, order: [1, 2], returnIndex: 3);
    expect(back.pacing.phase, PacingPhase.waiting);
    back = _end(_tick(_tap(back, steps, PacingTap.start), steps, 33), steps);
    _expectPlace(back, steps, 3);
    expect(_outcomes(back, steps), [_done(), _done(30), _done(30), null]);
  });
}
