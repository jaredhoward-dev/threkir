import 'package:flutter_test/flutter_test.dart';

import '../lib/session_step_rounds.dart';
import '../lib/session_steps.dart';

// Mirrors web's session_step_rounds.test.ts, case for case.
void main() {
  SessionPlanItemInput item(
    String id,
    String? blockId,
    int position,
    String name,
  ) => SessionPlanItemInput(
    id: id,
    blockId: blockId,
    position: position,
    movementName: name,
    kind: SessionItemKind.reps,
    reps: 10,
  );

  List<Map<String, Object>> summary(SessionPlanInput plan) =>
      groupSessionStepsByRound(expandSessionSteps(plan).steps)
          .map(
            (g) => {
              'round': g.round,
              'roundCount': g.roundCount,
              'showHeading': g.showHeading,
              'keys': g.steps.map((s) => s.key).toList(),
            },
          )
          .toList();

  test('an empty plan has no groups', () {
    expect(groupSessionStepsByRound(const []), isEmpty);
  });

  test('a plan without rounds is one group with no heading', () {
    final groups = summary(
      SessionPlanInput(
        blocks: const [
          SessionPlanBlockInput(id: 'b1', position: 0, name: 'Warm-up'),
          SessionPlanBlockInput(id: 'b2', position: 1, name: 'Main'),
        ],
        items: [
          item('a', 'b1', 0, 'Squat'),
          item('b', 'b2', 0, 'Lunge'),
          item('c', null, 0, 'Plank'),
        ],
      ),
    );
    expect(groups, [
      {
        'round': 1,
        'roundCount': 1,
        'showHeading': false,
        'keys': ['a:1', 'b:1', 'c:1'],
      },
    ]);
  });

  test(
    'a repeating block gives one headed group per round, rests in the round they follow',
    () {
      final groups = summary(
        SessionPlanInput(
          blocks: const [
            SessionPlanBlockInput(
              id: 'b1',
              position: 0,
              name: 'Circuit',
              rounds: 2,
              restBetweenS: 30,
            ),
          ],
          items: [item('a', 'b1', 0, 'Squat'), item('b', 'b1', 1, 'Lunge')],
        ),
      );
      expect(groups, [
        {
          'round': 1,
          'roundCount': 2,
          'showHeading': true,
          'keys': ['a:1', 'b1:rest:1:0', 'b:1', 'b1:rest:1:1'],
        },
        {
          'round': 2,
          'roundCount': 2,
          'showHeading': true,
          'keys': ['a:2', 'b1:rest:2:0', 'b:2'],
        },
      ]);
    },
  );

  test('single-round blocks around a repeating one stay unheaded', () {
    final groups = summary(
      SessionPlanInput(
        blocks: const [
          SessionPlanBlockInput(id: 'w', position: 0, name: 'Warm-up'),
          SessionPlanBlockInput(
            id: 'c',
            position: 1,
            name: 'Circuit',
            rounds: 2,
          ),
          SessionPlanBlockInput(id: 'd', position: 2, name: 'Cool-down'),
        ],
        items: [
          item('a', 'w', 0, 'Walk'),
          item('b', 'c', 0, 'Squat'),
          item('e', 'd', 0, 'Stretch'),
        ],
      ),
    );
    expect(groups, [
      {
        'round': 1,
        'roundCount': 1,
        'showHeading': false,
        'keys': ['a:1'],
      },
      {
        'round': 1,
        'roundCount': 2,
        'showHeading': true,
        'keys': ['b:1'],
      },
      {
        'round': 2,
        'roundCount': 2,
        'showHeading': true,
        'keys': ['b:2'],
      },
      {
        'round': 1,
        'roundCount': 1,
        'showHeading': false,
        'keys': ['e:1'],
      },
    ]);
  });

  test('two repeating blocks in a row split at the block boundary', () {
    final groups = summary(
      SessionPlanInput(
        blocks: const [
          SessionPlanBlockInput(id: 'x', position: 0, name: 'A', rounds: 2),
          SessionPlanBlockInput(id: 'y', position: 1, name: 'B', rounds: 2),
        ],
        items: [item('a', 'x', 0, 'Squat'), item('b', 'y', 0, 'Lunge')],
      ),
    );
    expect(groups.map((g) => g['keys']).toList(), [
      ['a:1'],
      ['a:2'],
      ['b:1'],
      ['b:2'],
    ]);
  });

  test('each group keys on its first step', () {
    final steps = expandSessionSteps(
      SessionPlanInput(
        blocks: const [SessionPlanBlockInput(id: 'b1', position: 0, rounds: 3)],
        items: [item('a', 'b1', 0, 'Squat')],
      ),
    ).steps;
    expect(groupSessionStepsByRound(steps).map((g) => g.key).toList(), [
      'a:1',
      'a:2',
      'a:3',
    ]);
  });
}
