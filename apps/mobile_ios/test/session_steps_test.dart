import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import '../lib/session_steps.dart';

SessionPlanItemInput _item({
  String id = 'i',
  String? blockId,
  int position = 0,
  String movementName = 'Pose',
  SessionItemKind kind = SessionItemKind.hold,
  int? durationS = 30,
  int? reps,
  bool perSide = false,
  String? tempo,
  String? cue,
  int repeats = 1,
  int? restS,
}) {
  return SessionPlanItemInput(
    id: id,
    blockId: blockId,
    position: position,
    movementName: movementName,
    kind: kind,
    durationS: durationS,
    reps: reps,
    perSide: perSide,
    tempo: tempo,
    cue: cue,
    repeats: repeats,
    restS: restS,
  );
}

/// The case table web's session_steps.test.ts reads too.
final Map<String, dynamic> _cases =
    jsonDecode(File('../../fixtures/session_steps_cases.json').readAsStringSync())
        as Map<String, dynamic>;

SessionPlanItemInput _itemOf(Map<String, dynamic> j) => SessionPlanItemInput(
      id: j['id'] as String? ?? 'i',
      blockId: j['block_id'] as String?,
      position: j['position'] as int? ?? 0,
      movementName: j['movement_name'] as String? ?? 'Pose',
      kind: SessionItemKind.values.byName(j['kind'] as String),
      durationS: j['duration_s'] as int?,
      reps: j['reps'] as int?,
      perSide: j['per_side'] as bool,
      tempo: j['tempo'] as String?,
      cue: j['cue'] as String?,
      repeats: j['repeats'] as int? ?? 1,
      restS: j['rest_s'] as int?,
      sideOrder:
          sessionSideOrderFromString(j['side_order'] as String? ?? 'alternate'),
    );

SessionPlanBlockInput _blockOf(Map<String, dynamic> j) => SessionPlanBlockInput(
      id: j['id'] as String,
      position: j['position'] as int,
      name: j['name'] as String?,
      rounds: j['rounds'] as int? ?? 1,
      restBetweenS: j['rest_between_s'] as int?,
      restBetweenRoundsS: j['rest_between_rounds_s'] as int?,
    );

Map<String, Object?> _wire(SessionStep s) => {
      'key': s.key,
      'itemId': s.itemId,
      'movementName': s.movementName,
      'kind': s.kind.name,
      'durationS': s.durationS,
      'reps': s.reps,
      'tempo': s.tempo,
      'cue': s.cue,
      'side': s.side?.name,
      'cumulativeS': s.cumulativeS,
      'round': s.round,
      'roundCount': s.roundCount,
    };

void main() {
  test('block flatten: blocks in position order, items in position order within',
      () {
    final plan = SessionPlanInput(
      blocks: const [
        SessionPlanBlockInput(id: 'b2', position: 2, name: 'Standing'),
        SessionPlanBlockInput(id: 'b1', position: 1, name: 'Warm-up'),
      ],
      items: [
        _item(
            id: 'b2i1',
            blockId: 'b2',
            position: 1,
            movementName: 'Warrior II',
            durationS: 60),
        _item(
            id: 'b1i2',
            blockId: 'b1',
            position: 2,
            movementName: 'Cat-Cow',
            durationS: 20),
        _item(
            id: 'b1i1',
            blockId: 'b1',
            position: 1,
            movementName: 'Child',
            durationS: 30),
      ],
    );
    final out = expandSessionSteps(plan);
    expect(out.steps.map((s) => s.movementName).toList(),
        ['Child', 'Cat-Cow', 'Warrior II']);
    expect(out.steps.map((s) => s.cumulativeS).toList(), [30, 50, 110]);
    expect(out.totalS, 110);
  });

  test('per-side split: a perSide item becomes consecutive Left then Right steps',
      () {
    final plan = SessionPlanInput(
      blocks: const [],
      items: [
        _item(
            id: 'lunge',
            movementName: 'Low Lunge',
            durationS: 45,
            perSide: true),
      ],
    );
    final out = expandSessionSteps(plan);
    expect(out.steps.length, 2);
    expect(out.steps.map((s) => s.movementName).toList(),
        ['Low Lunge', 'Low Lunge']);
    expect(out.steps.map((s) => s.side).toList(),
        [SessionSide.left, SessionSide.right]);
    expect(out.steps.map((s) => s.cumulativeS).toList(), [45, 90]);
    expect(out.totalS, 90);
  });

  test('reps step with no duration contributes 0 to the time estimate', () {
    final plan = SessionPlanInput(
      blocks: const [],
      items: [
        _item(
            id: 'hold',
            movementName: 'Plank',
            kind: SessionItemKind.hold,
            durationS: 60),
        _item(
            id: 'roll',
            position: 1,
            movementName: 'Roll-Up',
            kind: SessionItemKind.reps,
            durationS: null,
            reps: 10),
        _item(
            id: 'flow',
            position: 2,
            movementName: 'Vinyasa',
            kind: SessionItemKind.flow,
            durationS: 15),
      ],
    );
    final out = expandSessionSteps(plan);
    expect(out.steps.map((s) => s.cumulativeS).toList(), [60, 60, 75]);
    expect(out.steps[1].reps, 10);
    expect(out.steps[1].durationS, null);
    expect(out.totalS, 75);
  });

  test('empty plan: no blocks, no items -> no steps, zero total', () {
    final out = expandSessionSteps(
        const SessionPlanInput(blocks: [], items: []));
    expect(out.steps, isEmpty);
    expect(out.totalS, 0);
  });

  test('single item: one non-per-side hold -> one step', () {
    final out = expandSessionSteps(
      SessionPlanInput(
        blocks: const [],
        items: [
          _item(
              id: 'savasana',
              movementName: 'Savasana',
              durationS: 300,
              cue: 'Soften'),
        ],
      ),
    );
    expect(out.steps.length, 1);
    expect(out.steps[0].movementName, 'Savasana');
    expect(out.steps[0].side, null);
    expect(out.steps[0].cue, 'Soften');
    expect(out.steps[0].cumulativeS, 300);
    expect(out.totalS, 300);
  });

  test('rounds: a block repeats its items, each step carrying round and roundCount',
      () {
    final out = expandSessionSteps(
      SessionPlanInput(
        blocks: const [
          SessionPlanBlockInput(
              id: 'b', position: 0, name: 'Circuit', rounds: 2),
        ],
        items: [
          _item(
              id: 'a',
              blockId: 'b',
              position: 0,
              movementName: 'Squat',
              durationS: 45),
          _item(
              id: 'c',
              blockId: 'b',
              position: 1,
              movementName: 'Plank',
              durationS: 30),
        ],
      ),
    );
    expect(out.steps.map((s) => s.movementName).toList(),
        ['Squat', 'Plank', 'Squat', 'Plank']);
    expect(out.steps.map((s) => s.round).toList(), [1, 1, 2, 2]);
    expect(out.steps.map((s) => s.roundCount).toList(), [2, 2, 2, 2]);
    expect(out.steps.map((s) => s.cumulativeS).toList(), [45, 75, 120, 150]);
    expect(out.totalS, 150);
  });

  test('rests: between items and between rounds, none trailing the block', () {
    final out = expandSessionSteps(
      SessionPlanInput(
        blocks: const [
          SessionPlanBlockInput(
            id: 'b',
            position: 0,
            name: 'Circuit',
            rounds: 2,
            restBetweenS: 15,
            restBetweenRoundsS: 60,
          ),
        ],
        items: [
          _item(
              id: 'a',
              blockId: 'b',
              position: 0,
              movementName: 'Squat',
              durationS: 45),
          _item(
              id: 'c',
              blockId: 'b',
              position: 1,
              movementName: 'Plank',
              durationS: 30),
        ],
      ),
    );
    expect(out.steps.map((s) => s.kind).toList(), [
      SessionItemKind.hold,
      SessionItemKind.rest,
      SessionItemKind.hold,
      SessionItemKind.rest,
      SessionItemKind.hold,
      SessionItemKind.rest,
      SessionItemKind.hold,
    ]);
    expect(out.steps.map((s) => s.durationS).toList(),
        [45, 15, 30, 60, 45, 15, 30]);
    expect(out.steps.map((s) => s.round).toList(), [1, 1, 1, 1, 2, 2, 2]);
    expect(out.steps[1].itemId, 'b:rest');
    expect(out.steps[1].movementName, '');
    expect(out.totalS, 240);
  });

  test(
      'keys: a 2-round block with rests and a per-side item gives every step a unique key',
      () {
    final out = expandSessionSteps(
      SessionPlanInput(
        blocks: const [
          SessionPlanBlockInput(
              id: 'b', position: 0, rounds: 2, restBetweenS: 15),
        ],
        items: [
          _item(
              id: 'a',
              blockId: 'b',
              position: 0,
              durationS: 30,
              perSide: true),
          _item(id: 'c', blockId: 'b', position: 1, durationS: 30),
          _item(id: 'd', blockId: 'b', position: 2, durationS: 30),
        ],
      ),
    );
    final keys = out.steps.map((s) => s.key).toList();
    expect(keys.toSet().length, keys.length);
    expect(keys, [
      'a:1:left',
      'a:1:right',
      'b:rest:1:0',
      'c:1',
      'b:rest:1:1',
      'd:1',
      'b:rest:1:2',
      'a:2:left',
      'a:2:right',
      'b:rest:2:0',
      'c:2',
      'b:rest:2:1',
      'd:2',
    ]);
    expect(out.steps.map((s) => s.itemId).toSet().length,
        lessThan(keys.length));
  });

  test(
      'rests: rest between rounds falls back to rest between items; 0 means none',
      () {
    final fallback = expandSessionSteps(
      SessionPlanInput(
        blocks: const [
          SessionPlanBlockInput(
              id: 'b', position: 0, rounds: 2, restBetweenS: 10),
        ],
        items: [_item(id: 'a', blockId: 'b', durationS: 20)],
      ),
    );
    expect(fallback.steps.map((s) => s.durationS).toList(), [20, 10, 20]);
    final none = expandSessionSteps(
      SessionPlanInput(
        blocks: const [
          SessionPlanBlockInput(
            id: 'b',
            position: 0,
            rounds: 2,
            restBetweenS: 10,
            restBetweenRoundsS: 0,
          ),
        ],
        items: [_item(id: 'a', blockId: 'b', durationS: 20)],
      ),
    );
    expect(none.steps.map((s) => s.durationS).toList(), [20, 20]);
  });

  test(
      'rest items: never split, never doubled by an inserted rest; rounds clamp to 1..10',
      () {
    final out = expandSessionSteps(
      SessionPlanInput(
        blocks: const [
          SessionPlanBlockInput(
              id: 'b', position: 0, rounds: 0, restBetweenS: 15),
        ],
        items: [
          _item(
              id: 'a',
              blockId: 'b',
              position: 0,
              durationS: 40,
              perSide: true),
          _item(
            id: 'r',
            blockId: 'b',
            position: 1,
            movementName: 'Breathe',
            kind: SessionItemKind.rest,
            durationS: 30,
            perSide: true,
          ),
          _item(id: 'c', blockId: 'b', position: 2, durationS: 20),
        ],
      ),
    );
    expect(out.steps.map((s) => [s.itemId, s.side]).toList(), [
      ['a', SessionSide.left],
      ['a', SessionSide.right],
      ['r', null],
      ['c', null],
    ]);
    expect(out.steps[0].roundCount, 1);
    final capped = expandSessionSteps(
      SessionPlanInput(
        blocks: const [
          SessionPlanBlockInput(id: 'b', position: 0, rounds: 25),
        ],
        items: [_item(id: 'a', blockId: 'b', durationS: 5)],
      ),
    );
    expect(capped.steps.length, 10);
    expect(capped.steps[9].round, 10);
  });

  SessionStep _step({
    String itemId = 'i',
    String movementName = 'Pose',
    SessionItemKind kind = SessionItemKind.hold,
    int? durationS = 30,
    int? reps,
    String? tempo,
    String? cue,
    SessionSide? side,
    int cumulativeS = 30,
    int round = 1,
    int roundCount = 1,
  }) {
    return SessionStep(
      key: '$itemId:$round',
      itemId: itemId,
      movementName: movementName,
      kind: kind,
      durationS: durationS,
      reps: reps,
      tempo: tempo,
      cue: cue,
      side: side,
      cumulativeS: cumulativeS,
      round: round,
      roundCount: roundCount,
    );
  }

  SessionStepResult _result({
    String itemId = 'i',
    String movementName = 'Pose',
    SessionItemKind kind = SessionItemKind.hold,
    SessionSide? side,
    int round = 1,
    int? targetDurationS = 30,
    int? actualDurationS = 30,
    SessionStepStatus status = SessionStepStatus.completed,
  }) {
    return SessionStepResult(
      itemId: itemId,
      movementName: movementName,
      kind: kind,
      side: side,
      round: round,
      targetDurationS: targetDurationS,
      actualDurationS: actualDurationS,
      status: status,
    );
  }

  test('adherence: all steps completed -> completed verdict, pct 1.0', () {
    final steps = [
      _step(itemId: 'a'),
      _step(itemId: 'b'),
      _step(itemId: 'c'),
    ];
    final results = [
      _result(itemId: 'a'),
      _result(itemId: 'b'),
      _result(itemId: 'c'),
    ];
    final out = computeSessionAdherence(steps, results);
    expect(out.completedSteps, 3);
    expect(out.totalSteps, 3);
    expect(out.adherencePct, 1.0);
    expect(out.verdict, SessionVerdict.completed);
  });

  test('adherence: zero completed -> abandoned verdict', () {
    final steps = [_step(itemId: 'a'), _step(itemId: 'b')];
    final results = [
      _result(
          itemId: 'a',
          status: SessionStepStatus.skipped,
          actualDurationS: null),
      _result(
          itemId: 'b',
          status: SessionStepStatus.skipped,
          actualDurationS: null),
    ];
    final out = computeSessionAdherence(steps, results);
    expect(out.completedSteps, 0);
    expect(out.adherencePct, 0.0);
    expect(out.verdict, SessionVerdict.abandoned);
  });

  test('adherence: 80% boundary -> completed verdict', () {
    final steps = ['a', 'b', 'c', 'd', 'e']
        .map((id) => _step(itemId: id))
        .toList();
    final results = [
      _result(itemId: 'a'),
      _result(itemId: 'b'),
      _result(itemId: 'c'),
      _result(itemId: 'd'),
      _result(
          itemId: 'e',
          status: SessionStepStatus.skipped,
          actualDurationS: null),
    ];
    final out = computeSessionAdherence(steps, results);
    expect(out.completedSteps, 4);
    expect(out.adherencePct, 0.8);
    expect(out.verdict, SessionVerdict.completed);
  });

  test('adherence: below 80% -> partial verdict', () {
    final steps =
        ['a', 'b', 'c', 'd'].map((id) => _step(itemId: id)).toList();
    final results = [
      _result(itemId: 'a'),
      _result(itemId: 'b'),
      _result(
          itemId: 'c',
          status: SessionStepStatus.skipped,
          actualDurationS: null),
      _result(
          itemId: 'd',
          status: SessionStepStatus.skipped,
          actualDurationS: null),
    ];
    final out = computeSessionAdherence(steps, results);
    expect(out.completedSteps, 2);
    expect(out.adherencePct, 0.5);
    expect(out.verdict, SessionVerdict.partial);
  });

  test('adherence: a skipped step counts toward total but not completed', () {
    final steps = [_step(itemId: 'a'), _step(itemId: 'b')];
    final results = [
      _result(itemId: 'a'),
      _result(
          itemId: 'b',
          status: SessionStepStatus.skipped,
          actualDurationS: null),
    ];
    final out = computeSessionAdherence(steps, results);
    expect(out.totalSteps, 2);
    expect(out.completedSteps, 1);
    expect(out.adherencePct, 0.5);
    expect(out.verdict, SessionVerdict.partial);
  });

  test('adherence: more completed results than steps clamps to 1.0', () {
    final steps = [_step(itemId: 'a'), _step(itemId: 'b')];
    final results = [
      _result(itemId: 'a'),
      _result(itemId: 'a'),
      _result(itemId: 'b'),
    ];
    final out = computeSessionAdherence(steps, results);
    expect(out.totalSteps, 2);
    expect(out.completedSteps, 2);
    expect(out.adherencePct, 1.0);
    expect(out.verdict, SessionVerdict.completed);
  });

  test('adherence: results with itemIds not matching any step are ignored', () {
    final steps = [_step(itemId: 'a'), _step(itemId: 'b')];
    final results = [
      _result(itemId: 'a'),
      _result(itemId: 'ghost'),
      _result(itemId: 'phantom'),
    ];
    final out = computeSessionAdherence(steps, results);
    expect(out.totalSteps, 2);
    expect(out.completedSteps, 1);
    expect(out.adherencePct, 0.5);
    expect(out.verdict, SessionVerdict.partial);
  });

  test('adherence: rest steps and rest results are not counted', () {
    final steps = [
      _step(itemId: 'a'),
      _step(itemId: 'b:rest', kind: SessionItemKind.rest, durationS: 15),
      _step(itemId: 'c'),
    ];
    final results = [
      _result(itemId: 'a'),
      _result(itemId: 'b:rest', kind: SessionItemKind.rest),
      _result(
          itemId: 'c',
          status: SessionStepStatus.skipped,
          actualDurationS: null),
    ];
    final out = computeSessionAdherence(steps, results);
    expect(out.totalSteps, 2);
    expect(out.completedSteps, 1);
    expect(out.adherencePct, 0.5);
    expect(out.verdict, SessionVerdict.partial);
  });

  test('a plan saved before items had repeats keeps exactly its old steps', () {
    final columns = (_cases['columns'] as List).cast<String>();
    final unchanged =
        (_cases['unchanged'] as List).cast<Map<String, dynamic>>();
    expect(unchanged.length, greaterThan(30));
    for (final c in unchanged) {
      final plan = c['plan'] as Map<String, dynamic>;
      final out = expandSessionSteps(SessionPlanInput(
        blocks: [
          for (final b in plan['blocks'] as List)
            _blockOf(b as Map<String, dynamic>),
        ],
        items: [
          for (final i in plan['items'] as List)
            _itemOf(i as Map<String, dynamic>),
        ],
      ));
      expect([
        for (final s in out.steps.map(_wire)) [for (final k in columns) s[k]],
      ], c['steps']);
      expect(out.totalS, c['totalS']);
      expect(out.steps.every((s) => s.repeat == 1 && s.repeatCount == 1), isTrue);
    }
  });

  test("a movement's time and steps: repeats, rests and side switches", () {
    for (final c in (_cases['repeats'] as List).cast<Map<String, dynamic>>()) {
      final out = expandSessionSteps(SessionPlanInput(
        blocks: const [],
        items: [_itemOf(c['item'] as Map<String, dynamic>)],
      ));
      expect([
        for (final s in out.steps)
          [s.key, s.side?.name, s.durationS, s.cumulativeS, s.repeat],
      ], c['steps'], reason: c['name'] as String);
      expect(out.totalS, c['totalS'], reason: c['name'] as String);
    }
  });

  test('repeats: clamped to 1..20, inside a circuit, every key unique', () {
    int count(int repeats) => expandSessionSteps(SessionPlanInput(
          blocks: const [],
          items: [_item(repeats: repeats)],
        )).steps.length;
    expect([0, -3, 1, 20, 21].map(count).toList(), [1, 1, 1, 20, 20]);

    final out = expandSessionSteps(SessionPlanInput(
      blocks: const [
        SessionPlanBlockInput(id: 'b', position: 0, rounds: 2, restBetweenS: 15),
      ],
      items: [
        _item(id: 'a', blockId: 'b', repeats: 3, restS: 10, perSide: true),
        _item(id: 'c', blockId: 'b', position: 1),
      ],
    ));
    final keys = out.steps.map((s) => s.key).toList();
    expect(keys.toSet().length, keys.length);
    expect([
      for (final s in out.steps)
        if (s.kind == SessionItemKind.rest && s.round == 1) s.itemId,
    ], ['a:rest', 'a:rest', 'b:rest', 'b:rest']);
    expect(out.steps.every((s) => s.roundCount == 2), isTrue);
  });
}
