/// Session outline — a plan as the reader thinks of it: blocks of movements,
/// and how far a run has got through them. The saved plan page draws the
/// outline; the runner's progress strip and the end summary draw the progress.
///
/// Rules:
///  - blocks in the order [expandSessionSteps] runs them, blockless items last
///    as a block with a null id; a block with no items is left out.
///  - a block's `seconds` is its own share of the plan's time, rounds and
///    inserted rests included.
///  - a movement is one item, however many steps (sides, rounds) it runs as.
///    A rest, inserted or written by hand, is never a movement, and a block of
///    rests alone has no progress row.
///  - on a rest, the current movement is the one coming next, or the last one
///    when none is.
///  - a movement's status, first match wins: `current` (the run is on it),
///    `done` (every step completed), `partial` (some step completed),
///    `skipped` (a step skipped, none completed), else `upcoming`.
///
/// Web twin: apps/web/src/lib/social/session_outline.ts — keep in lockstep
/// (same algorithm, edge cases, outputs, and test count).
library;

import 'dart:math' as math;

import 'session_pacing.dart';
import 'session_steps.dart';

class SessionOutlineBlock {
  const SessionOutlineBlock({
    required this.id,
    required this.name,
    required this.rounds,
    required this.restBetweenS,
    required this.restBetweenRoundsS,
    required this.seconds,
    required this.items,
  });

  /// null for the items that sit in no block.
  final String? id;
  final String? name;
  final int rounds;

  /// rest between two movements of a round, 0 when there is none.
  final int restBetweenS;

  /// rest between two rounds, 0 when there is none or only one round.
  final int restBetweenRoundsS;
  final int seconds;
  final List<SessionPlanItemInput> items;
}

enum MovementStatus { done, partial, skipped, current, upcoming }

class MovementStep {
  const MovementStep({required this.step, required this.outcome});

  final SessionStep step;
  final PacingOutcome? outcome;
}

class MovementProgress {
  const MovementProgress({
    required this.id,
    required this.name,
    required this.status,
    required this.steps,
    required this.completedSteps,
    required this.plannedS,
    required this.actualS,
  });

  final String id;
  final String name;
  final MovementStatus status;
  final List<MovementStep> steps;
  final int completedSteps;

  /// 0 for a movement counted in reps.
  final int plannedS;
  final int actualS;
}

class SessionProgressBlock {
  const SessionProgressBlock({
    required this.id,
    required this.name,
    required this.movements,
  });

  final String? id;
  final String? name;
  final List<MovementProgress> movements;
}

class SessionProgress {
  const SessionProgress({
    required this.blocks,
    required this.total,
    required this.currentNumber,
    required this.done,
    required this.partial,
    required this.skipped,
    required this.notReached,
  });

  final List<SessionProgressBlock> blocks;
  final int total;

  /// 1-based position of the current movement, 0 when the run is over.
  final int currentNumber;
  final int done;
  final int partial;
  final int skipped;
  final int notReached;
}

List<SessionOutlineBlock> outlineSession(SessionPlanInput plan) {
  final outline = <SessionOutlineBlock>[];
  final blocks = [for (final (i, b) in plan.blocks.indexed) (index: i, block: b)]
    ..sort((a, b) {
      final byPosition = a.block.position.compareTo(b.block.position);
      return byPosition != 0 ? byPosition : a.index.compareTo(b.index);
    });

  void add(SessionPlanBlockInput? block) {
    final mine = [
      for (final item in plan.items)
        if (item.blockId == block?.id) item,
    ];
    final expanded = expandSessionSteps(SessionPlanInput(
      blocks: [?block],
      items: mine,
    ));
    if (expanded.steps.isEmpty) return;
    final byId = {for (final item in mine) item.id: item};
    final items = <SessionPlanItemInput>[];
    for (final step in expanded.steps) {
      final item = byId[step.itemId];
      if (item != null && !items.contains(item)) items.add(item);
    }
    final rounds = expanded.steps.first.roundCount;
    final between = math.max(0, block?.restBetweenS ?? 0);
    final betweenRounds = math.max(0, block?.restBetweenRoundsS ?? between);
    final name = block?.name?.trim() ?? '';
    outline.add(SessionOutlineBlock(
      id: block?.id,
      name: name.isEmpty ? null : name,
      rounds: rounds,
      restBetweenS: items.length > 1 ? between : 0,
      restBetweenRoundsS: rounds > 1 ? betweenRounds : 0,
      seconds: expanded.totalS,
      items: items,
    ));
  }

  for (final entry in blocks) {
    add(entry.block);
  }
  add(null);
  return outline;
}

String? _currentItemId(List<SessionStep> steps, int index) {
  for (var i = index; i < steps.length; i++) {
    if (steps[i].kind != SessionItemKind.rest) return steps[i].itemId;
  }
  for (var i = math.min(index, steps.length) - 1; i >= 0; i--) {
    if (steps[i].kind != SessionItemKind.rest) return steps[i].itemId;
  }
  return null;
}

/// [currentIndex] is the step the run is on, or null once it has ended.
SessionProgress sessionProgress(
  List<SessionOutlineBlock> outline,
  List<SessionStep> steps,
  List<PacingOutcome?> outcomes,
  int? currentIndex,
) {
  final current =
      currentIndex == null ? null : _currentItemId(steps, currentIndex);
  final stepsByItem = <String, List<MovementStep>>{};
  for (final (i, step) in steps.indexed) {
    (stepsByItem[step.itemId] ??= []).add(MovementStep(
      step: step,
      outcome: i < outcomes.length ? outcomes[i] : null,
    ));
  }

  final blocks = <SessionProgressBlock>[];
  var total = 0, currentNumber = 0;
  var done = 0, partial = 0, skippedCount = 0, notReached = 0;
  for (final block in outline) {
    final movements = <MovementProgress>[];
    for (final item in block.items) {
      if (item.kind == SessionItemKind.rest) continue;
      final mine = stepsByItem[item.id] ?? const <MovementStep>[];
      final completed = mine
          .where((s) => s.outcome?.status == PacingStatus.completed)
          .length;
      final skipped =
          mine.any((s) => s.outcome?.status == PacingStatus.skipped);
      total++;
      final MovementStatus status;
      if (item.id == current) {
        status = MovementStatus.current;
        currentNumber = total;
      } else if (completed > 0 && completed == mine.length) {
        status = MovementStatus.done;
        done++;
      } else if (completed > 0) {
        status = MovementStatus.partial;
        partial++;
      } else if (skipped) {
        status = MovementStatus.skipped;
        skippedCount++;
      } else {
        status = MovementStatus.upcoming;
        notReached++;
      }
      final timed = item.kind != SessionItemKind.reps;
      movements.add(MovementProgress(
        id: item.id,
        name: item.movementName,
        status: status,
        steps: mine,
        completedSteps: completed,
        plannedS: timed
            ? mine.fold(0, (sum, s) => sum + math.max(0, s.step.durationS ?? 0))
            : 0,
        actualS: timed
            ? mine.fold(0, (sum, s) => sum + (s.outcome?.actualS ?? 0))
            : 0,
      ));
    }
    if (movements.isNotEmpty) {
      blocks.add(SessionProgressBlock(
          id: block.id, name: block.name, movements: movements));
    }
  }
  return SessionProgress(
    blocks: blocks,
    total: total,
    currentNumber: currentNumber,
    done: done,
    partial: partial,
    skipped: skippedCount,
    notReached: notReached,
  );
}
