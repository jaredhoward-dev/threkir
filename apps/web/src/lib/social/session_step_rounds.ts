/**
 * groupSessionStepsByRound — splits an expanded step list into the runs a read
 * view shows under one "Round n of N" heading. Consecutive steps sharing a
 * `round` and `roundCount` form one group; a block that runs once has
 * `roundCount` 1 and gets no heading, so a plan without rounds reads as before.
 * Two adjacent blocks can only share both values when each runs once, because
 * a repeating block ends on its last round and the next one starts on round 1.
 * A rest between rounds belongs to the round it follows.
 *
 * Dart twin: apps/mobile_android/lib/session_step_rounds.dart — keep in
 * lockstep (same algorithm, edge cases, outputs, and test count).
 */

import type { SessionStep } from './session_steps';

export interface SessionRoundGroup {
	/** the first step's key: unique, so a list can key on it. */
	key: string;
	round: number;
	roundCount: number;
	/** true when the group sits under a "Round n of N" heading. */
	showHeading: boolean;
	steps: SessionStep[];
}

export function groupSessionStepsByRound(steps: SessionStep[]): SessionRoundGroup[] {
	const groups: SessionRoundGroup[] = [];
	for (const step of steps) {
		const last = groups[groups.length - 1];
		if (last && last.round === step.round && last.roundCount === step.roundCount) {
			last.steps.push(step);
		} else {
			groups.push({
				key: step.key,
				round: step.round,
				roundCount: step.roundCount,
				showHeading: step.roundCount > 1,
				steps: [step]
			});
		}
	}
	return groups;
}
