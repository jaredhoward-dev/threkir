/// expandSessionSteps — the session-plan analogue of the gym routine engine's
/// expand-once helper. Flattens a plan's blocks + items into the ordered list
/// of SessionSteps the editor preview, the read view, and (in P2) the
/// follow-along runner all consume.
///
/// Pure + deterministic + clock-free so both platforms render an identical step
/// list and the future runner is unit-testable without a timer.
///
/// Rules (session_planner.md § The expand-once helper):
///  - order: blocks ascending by `position`, each block's items ascending by
///    `position`; any blockless items (a flat plan) follow, ascending by
///    `position`. Ties broken by input order (a stable sort).
///  - a `perSide` item splits into two consecutive steps carrying the same
///    movementName/kind/duration/reps/cue/tempo, distinguished by `side`
///    (left then right); the read view localizes the side word (the engine
///    never bakes an English suffix into movementName — that would leak
///    untranslated English into a non-English UI).
///  - an item's `repeats` (invalid -> 1, capped at 20) does its work that many
///    times, every step carrying its 1-based `repeat` and the item's
///    `repeatCount`. With `perSide`, `sideOrder` alternate (the default) does
///    left then right in every repeat; halfway does every left repeat, then
///    every right.
///  - `restS` inserts a timed `rest` step between two repeats: after the right
///    side when alternating, between the repeats of one side when halfway.
///    None falls between two sides, where the runner has its switch pause, and
///    none trails the item. Its itemId is `<itemId>:rest`, its movementName
///    ''. A `rest` item has no repeats.
///  - each step carries cumulative time = sum of every prior step's
///    contribution plus its own; a `reps` step (or any step with no positive
///    duration) contributes 0 to the time estimate (the runner waits on a Done
///    tap). In an item with repeats, a timed step that starts on the other
///    side adds sessionSwitchS first. An item done once leaves its one switch
///    out, so a plan saved before repeats existed keeps its times.
///  - a block repeats its items `rounds` times (invalid -> 1, capped at 10);
///    every step carries its 1-based `round` and the block's `roundCount`
///    (blockless items are round 1 of 1).
///  - a block's `restBetweenS` inserts a timed `rest` step between
///    consecutive items of a round; `restBetweenRoundsS` (null -> falls back
///    to `restBetweenS`, 0 -> none) inserts one after the last item of every
///    round but the final one. No rest trails the block, and none is inserted
///    next to an explicit `rest` item. An inserted rest's itemId is
///    `<blockId>:rest` and its movementName is '' (the runner localizes it).
///  - itemId repeats across rounds and inserted rests, so every step also
///    carries a `key` unique within the expansion: `<itemId>:<round>[:<side>]`
///    for an item, `<blockId>:rest:<round>:<index of the item it follows>`
///    for an inserted rest. A repeat after the first appends `:<repeat>`, and
///    the rest after a repeat is `<itemId>:rest:<round>[:<side>]:<repeat>`.
///    Lists key on it, never on itemId.
///  - a `rest` item is never split into sides.
///  - adherence counts neither rest steps nor rest results.
///
/// Web twin: apps/web/src/lib/social/session_steps.ts — keep in lockstep
/// (same algorithm, edge cases, outputs, and test count).
library;

enum SessionItemKind { hold, reps, flow, rest }

enum SessionSideOrder { alternate, halfway }

SessionSideOrder sessionSideOrderFromString(String raw) =>
    raw == 'halfway' ? SessionSideOrder.halfway : SessionSideOrder.alternate;

const int maxSessionRounds = 10;
const int maxSessionRepeats = 20;

/// The runner's pause between two sides, in seconds.
const int sessionSwitchS = 3;

class SessionPlanItemInput {
  const SessionPlanItemInput({
    required this.id,
    required this.blockId,
    required this.position,
    required this.movementName,
    required this.kind,
    this.durationS,
    this.reps,
    this.perSide = false,
    this.tempo,
    this.cue,
    this.repeats = 1,
    this.restS,
    this.sideOrder = SessionSideOrder.alternate,
  });

  final String id;
  final String? blockId;
  final int position;
  final String movementName;
  final SessionItemKind kind;
  final int? durationS;
  final int? reps;
  final bool perSide;
  final String? tempo;
  final String? cue;
  final int repeats;
  final int? restS;
  final SessionSideOrder sideOrder;
}

class SessionPlanBlockInput {
  const SessionPlanBlockInput({
    required this.id,
    required this.position,
    this.name,
    this.rounds = 1,
    this.restBetweenS,
    this.restBetweenRoundsS,
  });

  final String id;
  final int position;
  final String? name;
  final int rounds;
  final int? restBetweenS;
  final int? restBetweenRoundsS;
}

class SessionPlanInput {
  const SessionPlanInput({required this.blocks, required this.items});

  final List<SessionPlanBlockInput> blocks;
  final List<SessionPlanItemInput> items;
}

enum SessionSide { left, right }

class SessionStep {
  const SessionStep({
    required this.key,
    required this.itemId,
    required this.movementName,
    required this.kind,
    required this.durationS,
    required this.reps,
    required this.tempo,
    required this.cue,
    required this.side,
    required this.cumulativeS,
    this.round = 1,
    this.roundCount = 1,
    this.repeat = 1,
    this.repeatCount = 1,
  });

  /// unique within the expansion: a list key (itemId repeats across rounds).
  final String key;
  final String itemId;
  final String movementName;
  final SessionItemKind kind;
  final int? durationS;
  final int? reps;
  final String? tempo;
  final String? cue;

  /// null for a non-per-side item, else SessionSide.left / right.
  final SessionSide? side;

  /// seconds elapsed at the end of this step (a no-duration step adds 0).
  final int cumulativeS;

  /// 1-based round of the block this step belongs to.
  final int round;

  /// how many rounds the step's block runs (1 for blockless items).
  final int roundCount;

  /// 1-based repeat of the item; a rest carries the repeat it follows.
  final int repeat;

  /// how many times the item is done in a round (1 for any other rest).
  final int repeatCount;
}

class ExpandedSession {
  const ExpandedSession({required this.steps, required this.totalS});

  final List<SessionStep> steps;
  final int totalS;
}

/// The positive-duration contribution of a step to the time estimate (else 0).
int _stepDurationS(int? durationS) {
  if (durationS == null || durationS <= 0) return 0;
  return durationS;
}

/// Stable ascending sort by `position`, ties broken by original index.
List<T> _byPosition<T>(List<T> rows, int Function(T) positionOf) {
  final indexed = <MapEntry<int, T>>[
    for (var i = 0; i < rows.length; i++) MapEntry(i, rows[i]),
  ];
  indexed.sort((a, b) {
    final byPos = positionOf(a.value).compareTo(positionOf(b.value));
    if (byPos != 0) return byPos;
    return a.key.compareTo(b.key);
  });
  return [for (final entry in indexed) entry.value];
}

int _clampCount(int n, int max) {
  if (n < 1) return 1;
  return n > max ? max : n;
}

ExpandedSession expandSessionSteps(SessionPlanInput plan) {
  final steps = <SessionStep>[];
  var cumulative = 0;

  void pushStep(
    SessionPlanItemInput item,
    SessionSide? side,
    int round,
    int roundCount,
    int repeat,
    int repeatCount,
  ) {
    cumulative += _stepDurationS(item.durationS);
    steps.add(
      SessionStep(
        key: '${item.id}:$round${side == null ? '' : ':${side.name}'}'
            '${repeat > 1 ? ':$repeat' : ''}',
        itemId: item.id,
        movementName: item.movementName,
        kind: item.kind,
        durationS: item.durationS,
        reps: item.reps,
        tempo: item.tempo,
        cue: item.cue,
        side: side,
        cumulativeS: cumulative,
        round: round,
        roundCount: roundCount,
        repeat: repeat,
        repeatCount: repeatCount,
      ),
    );
  }

  void pushItem(SessionPlanItemInput item, int round, int roundCount) {
    final isRest = item.kind == SessionItemKind.rest;
    final repeatCount =
        isRest ? 1 : _clampCount(item.repeats, maxSessionRepeats);
    final rest = _stepDurationS(item.restS);
    final halfway = item.sideOrder == SessionSideOrder.halfway;
    final sides = item.perSide && !isRest
        ? const <SessionSide?>[SessionSide.left, SessionSide.right]
        : const <SessionSide?>[null];
    final timed = item.kind != SessionItemKind.reps &&
        _stepDurationS(item.durationS) > 0;
    final switchS = repeatCount > 1 && timed ? sessionSwitchS : 0;

    final passes = <({SessionSide? side, int repeat})>[
      if (halfway)
        for (final side in sides)
          for (var repeat = 1; repeat <= repeatCount; repeat++)
            (side: side, repeat: repeat)
      else
        for (var repeat = 1; repeat <= repeatCount; repeat++)
          for (final side in sides) (side: side, repeat: repeat),
    ];

    for (final (i, pass) in passes.indexed) {
      final side = pass.side;
      final prev = i > 0 ? passes[i - 1] : null;
      if (prev != null && prev.repeat < pass.repeat && rest > 0) {
        cumulative += rest;
        steps.add(
          SessionStep(
            key: '${item.id}:rest:$round'
                '${halfway && side != null ? ':${side.name}' : ''}'
                ':${prev.repeat}',
            itemId: '${item.id}:rest',
            movementName: '',
            kind: SessionItemKind.rest,
            durationS: rest,
            reps: null,
            tempo: null,
            cue: null,
            side: null,
            cumulativeS: cumulative,
            round: round,
            roundCount: roundCount,
            repeat: prev.repeat,
            repeatCount: repeatCount,
          ),
        );
      } else if (prev != null && prev.side != side) {
        cumulative += switchS;
      }
      pushStep(item, side, round, roundCount, pass.repeat, repeatCount);
    }
  }

  void pushRest(
    String blockId,
    int afterIndex,
    int durationS,
    int round,
    int roundCount,
  ) {
    cumulative += durationS;
    steps.add(
      SessionStep(
        key: '$blockId:rest:$round:$afterIndex',
        itemId: '$blockId:rest',
        movementName: '',
        kind: SessionItemKind.rest,
        durationS: durationS,
        reps: null,
        tempo: null,
        cue: null,
        side: null,
        cumulativeS: cumulative,
        round: round,
        roundCount: roundCount,
      ),
    );
  }

  for (final block in _byPosition(plan.blocks, (b) => b.position)) {
    final items = _byPosition(
      plan.items.where((item) => item.blockId == block.id).toList(),
      (i) => i.position,
    );
    if (items.isEmpty) continue;
    final roundCount = _clampCount(block.rounds, maxSessionRounds);
    final restBetween = _stepDurationS(block.restBetweenS);
    final restBetweenRounds =
        _stepDurationS(block.restBetweenRoundsS ?? block.restBetweenS);
    for (var round = 1; round <= roundCount; round++) {
      for (var index = 0; index < items.length; index++) {
        final item = items[index];
        pushItem(item, round, roundCount);
        final lastInRound = index == items.length - 1;
        final gap = !lastInRound
            ? restBetween
            : round < roundCount
                ? restBetweenRounds
                : 0;
        final next = lastInRound ? items[0] : items[index + 1];
        if (gap > 0 &&
            item.kind != SessionItemKind.rest &&
            next.kind != SessionItemKind.rest) {
          pushRest(block.id, index, gap, round, roundCount);
        }
      }
    }
  }

  final blockless = _byPosition(
    plan.items.where((item) => item.blockId == null).toList(),
    (i) => i.position,
  );
  for (final item in blockless) {
    pushItem(item, 1, 1);
  }

  return ExpandedSession(steps: steps, totalS: cumulative);
}

enum SessionStepStatus { completed, skipped }

class SessionStepResult {
  const SessionStepResult({
    required this.itemId,
    required this.movementName,
    required this.kind,
    required this.side,
    this.round = 1,
    required this.targetDurationS,
    required this.actualDurationS,
    required this.status,
  });

  final String itemId;
  final String movementName;
  final SessionItemKind kind;
  final SessionSide? side;

  /// 1-based round of the step's block.
  final int round;
  final int? targetDurationS;
  final int? actualDurationS;
  final SessionStepStatus status;
}

enum SessionVerdict { completed, partial, abandoned }

class SessionAdherence {
  const SessionAdherence({
    required this.completedSteps,
    required this.totalSteps,
    required this.adherencePct,
    required this.verdict,
  });

  final int completedSteps;
  final int totalSteps;
  final double adherencePct;
  final SessionVerdict verdict;
}

SessionAdherence computeSessionAdherence(
  List<SessionStep> steps,
  List<SessionStepResult> results,
) {
  final counted = steps.where((s) => s.kind != SessionItemKind.rest).toList();
  final totalSteps = counted.length;
  final stepIds = counted.map((s) => s.itemId).toSet();
  final completedRaw = results
      .where((r) =>
          r.kind != SessionItemKind.rest &&
          r.status == SessionStepStatus.completed &&
          stepIds.contains(r.itemId))
      .length;
  final completedSteps = completedRaw > totalSteps ? totalSteps : completedRaw;
  final adherencePct = totalSteps == 0
      ? 0.0
      : (completedSteps / totalSteps).clamp(0.0, 1.0).toDouble();

  final SessionVerdict verdict;
  if (completedSteps == 0) {
    verdict = SessionVerdict.abandoned;
  } else if (adherencePct >= 0.8) {
    verdict = SessionVerdict.completed;
  } else {
    verdict = SessionVerdict.partial;
  }

  return SessionAdherence(
    completedSteps: completedSteps,
    totalSteps: totalSteps,
    adherencePct: adherencePct,
    verdict: verdict,
  );
}
