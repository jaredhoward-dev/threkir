/// Session voice — what the follow-along player says, and when.
///
/// Pure and clock-free. The player hands over the pacing state each time it
/// changes, with what the last call returned, and gets back the lines due now.
/// They come from the steps' own fields; a cue is read out and never parsed. A
/// line is parts, not words: `session_voice_words` words them in the reader's
/// language, and each player owns its voice (decisions § 3644).
///
/// Rules:
///  - a step that becomes current is said at once: its name and side, round,
///    repeat, length, then its cue. A repeat is not told its cue again. One
///    reached while running after its own movement opens with Hold or Go
///    instead of the name, unless its side changed with no pause to say it in.
///  - a lead-in or a change of sides has room for the name only; the rest of
///    the line follows Hold or Go when the clock starts.
///  - a rest says its length and what comes next, with the repeat coming.
///  - a lead-in and the last three seconds of a timed step are counted, each
///    number once.
///  - Hold or Go belongs to the step that was counted in: a step skipped or
///    slept past during its lead-in is not started.
///  - a step's length is said only while it is what is left: a step joined part
///    way through, with no memory of it, is said without.
///  - a pause says nothing; what it interrupted goes on from where it was.
///  - the end is the player's to name: the session complete, or the summary
///    after one movement done again and after a session with nothing done.
///
/// TypeScript twin: apps/web/src/lib/social/session_voice.ts — keep in
/// lockstep; both read fixtures/session_voice_cases.json.
library;

import 'session_pacing.dart';
import 'session_steps.dart';

sealed class VoicePart {
  const VoicePart();
}

enum VoiceWord { hold, go, switchSides, complete, summary }

class VoiceSay extends VoicePart {
  const VoiceSay(this.word);
  final VoiceWord word;
}

/// An empty name is a rest nobody named.
class VoiceName extends VoicePart {
  VoiceName(SessionStep step, {this.isNext = false})
      : name = step.movementName,
        side = step.side;
  final String name;
  final SessionSide? side;
  final bool isNext;
}

class VoiceLength extends VoicePart {
  const VoiceLength(this.seconds);
  final int seconds;
}

class VoiceRound extends VoicePart {
  const VoiceRound(this.n, this.total);
  final int n;
  final int total;
}

class VoiceRepeat extends VoicePart {
  const VoiceRepeat(this.n, this.total);
  final int n;
  final int total;
}

class VoiceCue extends VoicePart {
  const VoiceCue(this.text);
  final String text;
}

/// A sentence replaces whatever is being said; a count waits for it.
sealed class VoiceLine {
  const VoiceLine();
}

class VoiceSentence extends VoiceLine {
  const VoiceSentence(this.parts);
  final List<VoicePart> parts;
}

class VoiceCount extends VoiceLine {
  const VoiceCount(this.seconds);
  final int seconds;
}

class VoiceMemory {
  const VoiceMemory({
    required this.index,
    required this.phase,
    this.lastCount,
    this.owed = const [],
  });

  final int index;

  /// The phase last followed; a pause leaves the one it froze.
  final PacingPhase phase;
  final int? lastCount;

  /// What the countdown had no room for, said after Hold or Go.
  final List<VoicePart> owed;
}

VoicePart _startWord(SessionStep step) => VoiceSay(
    step.kind == SessionItemKind.hold ? VoiceWord.hold : VoiceWord.go);

({List<VoicePart> parts, List<VoicePart> owed}) _enterLine(
    List<SessionStep> steps,
    List<PacingStep> pacingSteps,
    int index,
    PacingPhase phase) {
  final step = steps[index];
  final length = [
    if (isTimedStep(pacingSteps[index])) VoiceLength(step.durationS!),
  ];
  if (step.kind == SessionItemKind.rest) {
    final next = index + 1 < steps.length ? steps[index + 1] : null;
    return (
      parts: [
        VoiceName(step),
        ...length,
        if (next != null) VoiceName(next, isNext: true),
        if (next != null && step.repeatCount > 1)
          VoiceRepeat(next.repeat, next.repeatCount),
      ],
      owed: const [],
    );
  }
  final repeat = isRepeatStep(pacingSteps, index);
  final cue = step.cue;
  final details = <VoicePart>[
    if (step.roundCount > 1) VoiceRound(step.round, step.roundCount),
    if (step.repeatCount > 1) VoiceRepeat(step.repeat, step.repeatCount),
    ...length,
    if (!repeat && cue != null && cue.isNotEmpty) VoiceCue(cue),
  ];
  if (phase == PacingPhase.leadIn) {
    return (parts: [VoiceName(step)], owed: details);
  }
  if (phase == PacingPhase.switching) {
    return (
      parts: [const VoiceSay(VoiceWord.switchSides), VoiceName(step)],
      owed: details,
    );
  }
  final prev = index > 0 ? steps[index - 1] : null;
  final knowsSide = prev == null ||
      prev.side == step.side ||
      prev.kind == SessionItemKind.rest;
  final opening = repeat && phase == PacingPhase.running && knowsSide
      ? _startWord(step)
      : VoiceName(step);
  return (parts: [opening, ...details], owed: const []);
}

/// [pacingSteps] is [steps] as `session_pacing` takes them, one for one.
({VoiceMemory memory, List<VoiceLine> lines}) sessionVoice(
    VoiceMemory? memory,
    List<SessionStep> steps,
    List<PacingStep> pacingSteps,
    PacingState state,
    int? remainingS,
    {VoiceWord ending = VoiceWord.complete}) {
  final index = state.index;
  final paused = state.phase == PacingPhase.paused;
  final phase = paused ? state.pausedFrom! : state.phase;
  if (phase == PacingPhase.done || index >= steps.length) {
    return (
      memory: VoiceMemory(index: index, phase: PacingPhase.done),
      lines: [
        if (memory?.phase != PacingPhase.done)
          VoiceSentence([VoiceSay(ending)]),
      ],
    );
  }
  final step = steps[index];
  final lines = <VoiceLine>[];
  VoiceMemory next;
  if (memory == null || memory.index != index) {
    final (:parts, :owed) = _enterLine(steps, pacingSteps, index, phase);
    final partWay = memory == null &&
        phase == PacingPhase.running &&
        remainingS != step.durationS;
    lines.add(VoiceSentence([
      for (final part in parts)
        if (!partWay || part is! VoiceLength) part,
    ]));
    next = VoiceMemory(index: index, phase: phase, owed: owed);
  } else if (paused || memory.phase == phase) {
    next = memory;
  } else {
    final starts = phase == PacingPhase.running;
    if (starts) lines.add(VoiceSentence([_startWord(step), ...memory.owed]));
    next = VoiceMemory(
        index: index, phase: phase, owed: starts ? const [] : memory.owed);
  }
  final counts = !paused &&
      remainingS != null &&
      remainingS > 0 &&
      (phase == PacingPhase.leadIn ||
          (phase == PacingPhase.running &&
              isTimedStep(pacingSteps[index]) &&
              remainingS <= 3));
  if (counts && remainingS != next.lastCount) {
    lines.add(VoiceCount(remainingS));
    next = VoiceMemory(
        index: next.index,
        phase: next.phase,
        lastCount: remainingS,
        owed: next.owed);
  }
  return (memory: next, lines: lines);
}
