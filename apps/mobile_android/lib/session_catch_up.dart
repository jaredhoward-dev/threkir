/// Session catch-up — going back from the end summary to do a movement that was
/// skipped, not reached or only partly done, and then on with the session.
///
/// Pure and clock-free, over `session_pacing`: the player always plays a leg, an
/// ordered list of the plan's steps. The session itself is one leg; a catch-up
/// is a short second one. Pacing runs over the leg, so every rule about waits,
/// sides, repeats and double taps is `session_pacing`'s, unchanged.
///
/// Rules:
///  - the unit is a movement as the summary lists it: one item, with all its
///    sides, repeats and rounds. A catch-up plays only its steps that were not
///    completed, in plan order, so a movement done in two rounds of three plays
///    the third.
///  - between two of those steps it keeps the rest the plan has straight before
///    the second, and no other rest: none before the first or after the last.
///  - a rest in a catch-up is not recorded: the session's own rests are.
///  - a step's earlier outcome stands until the step is done or skipped again,
///    so leaving a catch-up half way keeps what was done and changes nothing
///    else, and Back inside one never turns a skip into a step not reached.
///  - a catch-up ends where it was opened: the session's place is kept, clock
///    included. When the catch-up settled the step the session was on, the
///    session moves on, entering the next step as a resume does.
///  - a session that goes on passes over the steps a catch-up already settled
///    (done or skipped), and a rest that leads to one. With none left, it is
///    over.
///
/// Web twin: apps/web/src/lib/social/session_catch_up.ts — keep in lockstep
/// (same algorithm, edge cases, outputs, and test count).
library;

import 'session_pacing.dart';
import 'session_resume.dart';
import 'session_steps.dart';

class SessionLeg {
  const SessionLeg({
    required this.order,
    required this.recorded,
    required this.session,
  });

  /// The plan's steps this leg plays, as indexes into the plan.
  final List<int> order;

  /// Every plan step's outcome when the leg began.
  final List<PacingOutcome?> recorded;

  /// The session a catch-up was opened from; null on the session itself.
  final ({List<int> order, PacingState pacing})? session;
}

/// [pacing] counts in the leg's order, not in the plan.
class SessionPlay {
  const SessionPlay(this.leg, this.pacing);
  final SessionLeg leg;
  final PacingState pacing;
}

List<T> _pick<T>(List<int> order, List<T> from) => [
      for (final i in order) from[i],
    ];

/// Whether the session has nothing left to do at step [i].
bool _settled(List<PacingStep> steps, List<PacingOutcome?> outcomes, int i) {
  if (steps[i].kind != SessionItemKind.rest) return outcomes[i] != null;
  for (var j = i + 1; j < steps.length; j++) {
    if (steps[j].kind != SessionItemKind.rest) return outcomes[j] != null;
  }
  return outcomes[i] != null;
}

List<int> _orderFrom(
  List<PacingStep> steps,
  List<PacingOutcome?> outcomes,
  int index,
) =>
    [
      for (var i = 0; i < steps.length; i++)
        if (i <= index || !_settled(steps, outcomes, i)) i,
    ];

/// The session from its first step.
SessionPlay beginSession(
  List<PacingStep> steps,
  int nowMs,
  PacingConfig config,
) =>
    SessionPlay(
      SessionLeg(
        order: [for (var i = 0; i < steps.length; i++) i],
        recorded: List<PacingOutcome?>.filled(steps.length, null),
        session: null,
      ),
      startPacing(steps, nowMs, config),
    );

/// The session at plan step [index], or at the next one not yet settled.
SessionPlay continueSession(
  List<PacingStep> steps,
  int index,
  List<PacingOutcome?> outcomes,
  int nowMs,
) {
  final order = _orderFrom(steps, outcomes, index);
  final moveOn = index >= steps.length || _settled(steps, outcomes, index);
  final at = index >= steps.length
      ? order.length
      : order.indexOf(index) + (moveOn ? 1 : 0);
  return SessionPlay(
    SessionLeg(order: order, recorded: List.of(outcomes), session: null),
    resumePacing(_pick(order, steps), at, _pick(order, outcomes), nowMs),
  );
}

/// The plan's outcomes as they stand now.
List<PacingOutcome?> playOutcomes(SessionPlay play, List<PacingStep> steps) {
  final leg = play.leg;
  final outcomes = List<PacingOutcome?>.of(leg.recorded);
  for (var at = 0; at < leg.order.length; at++) {
    final i = leg.order[at];
    final outcome = play.pacing.outcomes[at];
    if (leg.session == null) {
      outcomes[i] = outcome;
    } else if (outcome != null && steps[i].kind != SessionItemKind.rest) {
      outcomes[i] = outcome;
    }
  }
  return outcomes;
}

int _planIndex(List<PacingStep> steps, List<int> order, PacingState pacing) =>
    pacing.index < order.length ? order[pacing.index] : steps.length;

/// Where the player is, in the plan's own steps: what the record keeps.
({int index, CatchUpPlace? catchUp}) playPlace(
  SessionPlay play,
  List<PacingStep> steps,
) {
  final leg = play.leg;
  final session = leg.session;
  return (
    index: _planIndex(steps, leg.order, play.pacing),
    catchUp: session == null
        ? null
        : CatchUpPlace(
            order: leg.order,
            returnIndex: _planIndex(steps, session.order, session.pacing),
          ),
  );
}

/// The steps a catch-up of the movement plays; empty when it is done.
List<int> catchUpOrder(
  List<PacingStep> steps,
  List<PacingOutcome?> outcomes,
  String itemId,
) {
  final order = <int>[];
  for (var i = 0; i < steps.length; i++) {
    if (steps[i].itemId != itemId ||
        outcomes[i]?.status == PacingStatus.completed) {
      continue;
    }
    if (order.isNotEmpty && steps[i - 1].kind == SessionItemKind.rest) {
      order.add(i - 1);
    }
    order.add(i);
  }
  return order;
}

SessionPlay beginCatchUp(
  SessionPlay play,
  List<PacingStep> steps,
  String itemId,
  int nowMs,
  PacingConfig config,
) {
  final recorded = playOutcomes(play, steps);
  final order = catchUpOrder(steps, recorded, itemId);
  if (order.isEmpty) return play;
  return SessionPlay(
    SessionLeg(
      order: order,
      recorded: recorded,
      session: (order: play.leg.order, pacing: play.pacing),
    ),
    // Opening it was a tap, so a double tap's second half is ignored.
    startPacing(_pick(order, steps), nowMs, config).copyWith(lastTapMs: nowMs),
  );
}

/// Back into a catch-up the app was closed in the middle of.
SessionPlay resumeCatchUp(
  List<PacingStep> steps,
  int index,
  List<PacingOutcome?> outcomes,
  CatchUpPlace place,
  int nowMs,
) {
  final session = continueSession(steps, place.returnIndex, outcomes, nowMs);
  return SessionPlay(
    SessionLeg(
      order: place.order,
      recorded: List.of(outcomes),
      session: (order: session.leg.order, pacing: session.pacing),
    ),
    resumePacing(
      _pick(place.order, steps),
      place.order.indexOf(index),
      List<PacingOutcome?>.filled(place.order.length, null),
      nowMs,
    ),
  );
}

/// Back to the session, whether the catch-up ran out or was left half way.
SessionPlay endCatchUp(SessionPlay play, List<PacingStep> steps, int nowMs) {
  final session = play.leg.session;
  if (session == null) return play;
  final outcomes = playOutcomes(play, steps);
  final index = _planIndex(steps, session.order, session.pacing);
  if (index >= steps.length || _settled(steps, outcomes, index)) {
    return continueSession(steps, index, outcomes, nowMs);
  }
  final order = _orderFrom(steps, outcomes, index);
  return SessionPlay(
    SessionLeg(order: order, recorded: outcomes, session: null),
    session.pacing.copyWith(
      index: order.indexOf(index),
      phaseStartMs: nowMs,
      stepStartMs: nowMs,
      outcomes: _pick(order, outcomes),
    ),
  );
}
