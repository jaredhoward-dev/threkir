/**
 * Session voice — what the follow-along player says, and when.
 *
 * Pure and clock-free. The player hands over the pacing state each time it
 * changes, with what the last call returned, and gets back the lines due now.
 * They come from the steps' own fields; a cue is read out and never parsed. A
 * line is parts, not words: `session_voice_words` words them in the reader's
 * language, and each player owns its voice (decisions § 3670).
 *
 * Rules:
 *  - a step that becomes current is said at once: its name and side, round,
 *    repeat, length, then its cue. A repeat is not told its cue again. One
 *    reached while running after its own movement opens with Hold or Go
 *    instead of the name, unless its side changed with no pause to say it in.
 *  - a lead-in or a change of sides has room for the name only; the rest of
 *    the line follows Hold or Go when the clock starts.
 *  - a rest says its length and what comes next, with the repeat coming.
 *  - a lead-in and the last three seconds of a timed step are counted, each
 *    number once.
 *  - Hold or Go belongs to the step that was counted in: a step skipped or
 *    slept past during its lead-in is not started.
 *  - a step's length is said only while it is what is left: a step joined part
 *    way through, with no memory of it, is said without.
 *  - a pause says nothing; what it interrupted goes on from where it was.
 *  - the end is the player's to name: the session complete, or the summary
 *    after one movement done again and after a session with nothing done.
 *
 * Dart twin: apps/mobile_android/lib/session_voice.dart — keep in lockstep;
 * both read fixtures/session_voice_cases.json.
 */

import { isRepeatStep, isTimedStep, type PacingPhase, type PacingState } from './session_pacing';
import type { SessionStep } from './session_steps';

export type VoicePart =
	| { say: 'hold' | 'go' | 'switchSides' | 'complete' | 'summary' }
	/** An empty name is a rest nobody named. */
	| { say: 'name' | 'next'; name: string; side: 'left' | 'right' | null }
	| { say: 'length'; seconds: number }
	| { say: 'round' | 'repeat'; n: number; total: number }
	| { say: 'cue'; text: string };

/** A line replaces whatever is being said; a count waits for it. */
export type VoiceLine = { parts: VoicePart[] } | { count: number };

export interface VoiceMemory {
	index: number;
	/** The phase last followed; a pause leaves the one it froze. */
	phase: PacingPhase;
	lastCount: number | null;
	/** What the countdown had no room for, said after Hold or Go. */
	owed: VoicePart[];
}

function nameOf(say: 'name' | 'next', step: SessionStep): VoicePart {
	return { say, name: step.movementName, side: step.side };
}

function startWord(step: SessionStep): VoicePart {
	return { say: step.kind === 'hold' ? 'hold' : 'go' };
}

function enterLine(
	steps: SessionStep[],
	index: number,
	phase: PacingPhase
): { parts: VoicePart[]; owed: VoicePart[] } {
	const step = steps[index];
	const length: VoicePart[] = isTimedStep(step)
		? [{ say: 'length', seconds: step.durationS as number }]
		: [];
	if (step.kind === 'rest') {
		const next = index + 1 < steps.length ? steps[index + 1] : null;
		const parts = [nameOf('name', step), ...length];
		if (next) parts.push(nameOf('next', next));
		if (next && step.repeatCount > 1) {
			parts.push({ say: 'repeat', n: next.repeat, total: next.repeatCount });
		}
		return { parts, owed: [] };
	}
	const repeat = isRepeatStep(steps, index);
	const details: VoicePart[] = [];
	if (step.roundCount > 1) details.push({ say: 'round', n: step.round, total: step.roundCount });
	if (step.repeatCount > 1) {
		details.push({ say: 'repeat', n: step.repeat, total: step.repeatCount });
	}
	details.push(...length);
	if (!repeat && step.cue) details.push({ say: 'cue', text: step.cue });
	if (phase === 'lead_in') return { parts: [nameOf('name', step)], owed: details };
	if (phase === 'switching') {
		return { parts: [{ say: 'switchSides' }, nameOf('name', step)], owed: details };
	}
	const prev = index > 0 ? steps[index - 1] : null;
	const knowsSide = prev === null || prev.side === step.side || prev.kind === 'rest';
	const opening =
		repeat && phase === 'running' && knowsSide ? startWord(step) : nameOf('name', step);
	return { parts: [opening, ...details], owed: [] };
}

export function sessionVoice(
	memory: VoiceMemory | null,
	steps: SessionStep[],
	state: PacingState,
	remainingS: number | null,
	ending: 'complete' | 'summary' = 'complete'
): { memory: VoiceMemory; lines: VoiceLine[] } {
	const { index } = state;
	const paused = state.phase === 'paused';
	const phase = paused ? (state.pausedFrom as PacingPhase) : state.phase;
	if (phase === 'done' || index >= steps.length) {
		const said = memory?.phase === 'done';
		return {
			memory: { index, phase: 'done', lastCount: null, owed: [] },
			lines: said ? [] : [{ parts: [{ say: ending }] }]
		};
	}
	const step = steps[index];
	const lines: VoiceLine[] = [];
	let next: VoiceMemory;
	if (memory === null || memory.index !== index) {
		const { parts, owed } = enterLine(steps, index, phase);
		const partWay = memory === null && phase === 'running' && remainingS !== step.durationS;
		lines.push({ parts: partWay ? parts.filter((part) => part.say !== 'length') : parts });
		next = { index, phase, lastCount: null, owed };
	} else if (paused || memory.phase === phase) {
		next = memory;
	} else {
		next = { ...memory, phase, lastCount: null };
		if (phase === 'running') {
			lines.push({ parts: [startWord(step), ...memory.owed] });
			next.owed = [];
		}
	}
	const counts =
		!paused &&
		remainingS !== null &&
		remainingS > 0 &&
		(phase === 'lead_in' || (phase === 'running' && isTimedStep(step) && remainingS <= 3));
	if (counts && remainingS !== next.lastCount) {
		lines.push({ count: remainingS as number });
		next = { ...next, lastCount: remainingS };
	}
	return { memory: next, lines };
}
