import 'package:flutter_test/flutter_test.dart';

import '../lib/session_outline.dart';
import '../lib/session_pacing.dart';
import '../lib/session_steps.dart';

SessionPlanItemInput _item(
  String id,
  String? blockId,
  int position, {
  SessionItemKind kind = SessionItemKind.hold,
  int? durationS = 30,
  int? reps,
  bool perSide = false,
  String? name,
  int repeats = 1,
  int? restS,
}) =>
    SessionPlanItemInput(
      id: id,
      blockId: blockId,
      position: position,
      movementName: name ?? id.toUpperCase(),
      kind: kind,
      durationS: durationS,
      reps: reps,
      perSide: perSide,
      repeats: repeats,
      restS: restS,
    );

final _warmAndCircuit = SessionPlanInput(
  blocks: const [
    SessionPlanBlockInput(
        id: 'c',
        position: 1,
        name: 'Circuit',
        rounds: 2,
        restBetweenS: 15,
        restBetweenRoundsS: 60),
    SessionPlanBlockInput(id: 'w', position: 0, name: ' Warm-up '),
  ],
  items: [
    _item('b', 'w', 1, perSide: true),
    _item('a', 'w', 0),
    _item('s', 'c', 0),
    _item('p', 'c', 1, kind: SessionItemKind.reps, durationS: null, reps: 8),
  ],
);

PacingOutcome _done([int? actualS = 30]) =>
    PacingOutcome(PacingStatus.completed, actualS);
PacingOutcome _skip([int? actualS = 0]) =>
    PacingOutcome(PacingStatus.skipped, actualS);

SessionProgress _run(
        SessionPlanInput plan, List<PacingOutcome?> outcomes, int? current) =>
    sessionProgress(outlineSession(plan), expandSessionSteps(plan).steps,
        outcomes, current);

List<List<String>> _statuses(SessionProgress p) => [
      for (final b in p.blocks)
        [for (final m in b.movements) '${m.id}:${m.status.name}'],
    ];

List<Object?> _shape(SessionOutlineBlock b) =>
    [b.id, b.name, b.rounds, b.restBetweenS, b.restBetweenRoundsS, b.seconds];

void main() {
  test('an empty plan has no outline and no progress', () {
    const empty = SessionPlanInput(
        blocks: [SessionPlanBlockInput(id: 'b', position: 0, name: 'Empty')],
        items: []);
    expect(outlineSession(empty), isEmpty);
    expect(_run(empty, [], null).total, 0);
  });

  test('blocks come in running order with their rounds, rests and own time',
      () {
    final outline = outlineSession(_warmAndCircuit);
    expect(outline.map(_shape), [
      ['w', 'Warm-up', 1, 0, 0, 90],
      ['c', 'Circuit', 2, 15, 60, 150],
    ]);
    expect(outline.map((b) => [for (final i in b.items) i.id]), [
      ['a', 'b'],
      ['s', 'p'],
    ]);
  });

  test('items in no block come last under a null id', () {
    final outline = outlineSession(SessionPlanInput(
      blocks: const [SessionPlanBlockInput(id: 'w', position: 0, name: '')],
      items: [_item('x', null, 0), _item('a', 'w', 1)],
    ));
    expect(
        outline.map((b) => [
              b.id,
              b.name,
              [for (final i in b.items) i.id],
            ]),
        [
          [
            'w',
            null,
            ['a'],
          ],
          [
            null,
            null,
            ['x'],
          ],
        ]);
  });

  test('the rest between rounds falls back to the rest between movements', () {
    SessionOutlineBlock block(int rounds, int? restBetweenRoundsS) =>
        outlineSession(SessionPlanInput(blocks: [
          SessionPlanBlockInput(
              id: 'c',
              position: 0,
              rounds: rounds,
              restBetweenS: 20,
              restBetweenRoundsS: restBetweenRoundsS),
        ], items: [
          _item('a', 'c', 0),
        ])).single;
    final fallback = block(3, null);
    expect([fallback.restBetweenS, fallback.restBetweenRoundsS], [0, 20]);
    expect(block(3, 0).restBetweenRoundsS, 0);
    expect(block(1, 45).restBetweenRoundsS, 0);
  });

  test(
      'a movement is one item: sides and rounds are its steps, rests are not counted',
      () {
    final p = _run(_warmAndCircuit, [], 0);
    expect(p.total, 4);
    expect([
      for (final b in p.blocks)
        for (final m in b.movements) m.steps.length,
    ], [
      1,
      2,
      2,
      2,
    ]);
    expect(_statuses(p), [
      ['a:current', 'b:upcoming'],
      ['s:upcoming', 'p:upcoming'],
    ]);
    expect(p.currentNumber, 1);
    expect(p.notReached, 3);
  });

  test('completed, skipped and part-way movements each get their own status',
      () {
    // steps: a, b left, b right, s1, rest, p1, rest, s2, rest, p2
    final p = _run(_warmAndCircuit,
        [_skip(), _done(), _done(20), _done(), _done(15), _done(null)], 7);
    expect(_statuses(p), [
      ['a:skipped', 'b:done'],
      ['s:current', 'p:partial'],
    ]);
    expect([p.done, p.partial, p.skipped, p.notReached], [1, 1, 1, 0]);
    expect(p.currentNumber, 3);
    final b = p.blocks[0].movements[1];
    expect([b.actualS, b.plannedS], [50, 60]);
  });

  test('one side done and the other skipped is part-way, not done', () {
    final p = _run(
        SessionPlanInput(
            blocks: const [], items: [_item('a', null, 0, perSide: true)]),
        [_done(), _skip(4)],
        null);
    expect(p.blocks[0].movements[0].status, MovementStatus.partial);
    expect(p.blocks[0].movements[0].actualS, 34);
  });

  test(
      'on a rest the current movement is the next one, or the last when none follows',
      () {
    expect(_run(_warmAndCircuit, [], 4).currentNumber, 4);
    expect(_run(_warmAndCircuit, [], 6).currentNumber, 3);
    final p = _run(
        SessionPlanInput(blocks: const [], items: [
          _item('a', null, 0),
          _item('r', null, 1, kind: SessionItemKind.rest, name: ''),
        ]),
        [_done()],
        1);
    expect(p.total, 1);
    expect(p.currentNumber, 1);
  });

  test(
      'once the run has ended nothing is current and what was left is not reached',
      () {
    final p = _run(_warmAndCircuit, [_done(), _skip()], null);
    expect(_statuses(p), [
      ['a:done', 'b:skipped'],
      ['s:upcoming', 'p:upcoming'],
    ]);
    expect([p.currentNumber, p.done, p.skipped, p.notReached], [0, 1, 1, 2]);
  });

  test('a movement counted in reps has no seconds', () {
    final reps = _run(_warmAndCircuit, [], null).blocks[1].movements[1];
    expect([reps.plannedS, reps.actualS, reps.steps[0].step.reps], [0, 0, 8]);
  });

  test('a block of rests alone has an outline but no progress row', () {
    final plan = SessionPlanInput(
      blocks: const [
        SessionPlanBlockInput(id: 'r', position: 0, name: 'Breathe'),
      ],
      items: [
        _item('x', 'r', 0, kind: SessionItemKind.rest),
        _item('a', null, 1),
      ],
    );
    expect(outlineSession(plan), hasLength(2));
    expect(_statuses(_run(plan, [], 0)), [
      ['a:current'],
    ]);
  });

  test('a movement with repeats is one movement, its rests inside its time', () {
    final plan = SessionPlanInput(
      blocks: const [SessionPlanBlockInput(id: 'b', position: 0, name: 'Core')],
      items: [
        _item('a', 'b', 0, durationS: 10, repeats: 3, restS: 10),
        _item('c', 'b', 1),
      ],
    );
    final block = outlineSession(plan).single;
    expect(block.items.map((i) => i.id).toList(), ['a', 'c']);
    expect((block.restBetweenS, block.seconds), (0, 80));
    final resting = _run(plan, [_done(10)], 1);
    expect(_statuses(resting), [
      ['a:current', 'c:upcoming'],
    ]);
    expect(resting.total, 2);
    final after =
        _run(plan, [_done(10), _done(10), _done(10), _done(10), _skip()], 5);
    expect(_statuses(after), [
      ['a:partial', 'c:current'],
    ]);
    final first = after.blocks.first.movements.first;
    expect((first.completedSteps, first.plannedS, first.actualS), (2, 30, 20));
  });
}
