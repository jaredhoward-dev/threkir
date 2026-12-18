/// groupSessionStepsByRound — splits an expanded step list into the runs a
/// read view shows under one "Round n of N" heading. Consecutive steps sharing
/// a `round` and `roundCount` form one group; a block that runs once has
/// `roundCount` 1 and gets no heading, so a plan without rounds reads as
/// before. Two adjacent blocks can only share both values when each runs once,
/// because a repeating block ends on its last round and the next one starts on
/// round 1. A rest between rounds belongs to the round it follows.
///
/// Web twin: apps/web/src/lib/social/session_step_rounds.ts — keep in lockstep
/// (same algorithm, edge cases, outputs, and test count).
library;

import 'session_steps.dart';

class SessionRoundGroup {
  SessionRoundGroup({
    required this.key,
    required this.round,
    required this.roundCount,
    required this.showHeading,
    required this.steps,
  });

  /// the first step's key: unique, so a list can key on it.
  final String key;
  final int round;
  final int roundCount;

  /// true when the group sits under a "Round n of N" heading.
  final bool showHeading;
  final List<SessionStep> steps;
}

List<SessionRoundGroup> groupSessionStepsByRound(List<SessionStep> steps) {
  final groups = <SessionRoundGroup>[];
  for (final step in steps) {
    final last = groups.isEmpty ? null : groups.last;
    if (last != null &&
        last.round == step.round &&
        last.roundCount == step.roundCount) {
      last.steps.add(step);
    } else {
      groups.add(
        SessionRoundGroup(
          key: step.key,
          round: step.round,
          roundCount: step.roundCount,
          showHeading: step.roundCount > 1,
          steps: [step],
        ),
      );
    }
  }
  return groups;
}
