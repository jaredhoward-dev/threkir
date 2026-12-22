/**
 * Session outline — a plan as the reader thinks of it: blocks of movements,
 * and how far a run has got through them. The saved plan page draws the
 * outline; the runner's progress strip and the end summary draw the progress.
 *
 * Rules:
 *  - blocks in the order `expandSessionSteps` runs them, blockless items last
 *    as a block with a null id; a block with no items is left out.
 *  - a block's `seconds` is its own share of the plan's time, rounds and
 *    inserted rests included.
 *  - a movement is one item, however many steps (sides, rounds) it runs as.
 *    A rest, inserted or written by hand, is never a movement, and a block of
 *    rests alone has no progress row.
 *  - on a rest, the current movement is the one coming next, or the last one
 *    when none is.
 *  - a movement's status, first match wins: `current` (the run is on it),
 *    `done` (every step completed), `partial` (some step completed),
 *    `skipped` (a step skipped, none completed), else `upcoming`.
 *
 * Dart twin: apps/mobile_android/lib/session_outline.dart — keep in lockstep
 * (same algorithm, edge cases, outputs, and test count).
 */

import type { PacingOutcome } from './session_pacing';
import {
	expandSessionSteps,
	type SessionPlanInput,
	type SessionPlanItemInput,
	type SessionStep
} from './session_steps';

export interface SessionOutlineBlock {
	/** null for the items that sit in no block. */
	id: string | null;
	name: string | null;
	rounds: number;
	/** rest between two movements of a round, 0 when there is none. */
	restBetweenS: number;
	/** rest between two rounds, 0 when there is none or only one round. */
	restBetweenRoundsS: number;
	seconds: number;
	items: SessionPlanItemInput[];
}

export type MovementStatus = 'done' | 'partial' | 'skipped' | 'current' | 'upcoming';

export interface MovementStep {
	step: SessionStep;
	outcome: PacingOutcome | null;
}

export interface MovementProgress {
	id: string;
	name: string;
	status: MovementStatus;
	steps: MovementStep[];
	completedSteps: number;
	/** 0 for a movement counted in reps. */
	plannedS: number;
	actualS: number;
}

export interface SessionProgressBlock {
	id: string | null;
	name: string | null;
	movements: MovementProgress[];
}

export interface SessionProgress {
	blocks: SessionProgressBlock[];
	total: number;
	/** 1-based position of the current movement, 0 when the run is over. */
	currentNumber: number;
	done: number;
	partial: number;
	skipped: number;
	notReached: number;
}

export function outlineSession(plan: SessionPlanInput): SessionOutlineBlock[] {
	const outline: SessionOutlineBlock[] = [];
	const blocks = plan.blocks
		.map((block, index) => ({ block, index }))
		.sort((a, b) => a.block.position - b.block.position || a.index - b.index);

	const add = (blockId: string | null) => {
		const block = plan.blocks.find((b) => b.id === blockId) ?? null;
		const mine = plan.items.filter((item) => item.block_id === blockId);
		const { steps, totalS } = expandSessionSteps({ blocks: block ? [block] : [], items: mine });
		if (steps.length === 0) return;
		const byId = new Map(mine.map((item) => [item.id, item]));
		const items: SessionPlanItemInput[] = [];
		for (const step of steps) {
			const item = byId.get(step.itemId);
			if (item && !items.includes(item)) items.push(item);
		}
		const rounds = steps[0].roundCount;
		const between = Math.max(0, block?.rest_between_s ?? 0);
		const betweenRounds = Math.max(0, block?.rest_between_rounds_s ?? between);
		outline.push({
			id: blockId,
			name: block?.name?.trim() || null,
			rounds,
			restBetweenS: items.length > 1 ? between : 0,
			restBetweenRoundsS: rounds > 1 ? betweenRounds : 0,
			seconds: totalS,
			items
		});
	};

	for (const { block } of blocks) add(block.id);
	add(null);
	return outline;
}

function currentItemId(steps: SessionStep[], index: number): string | null {
	for (let i = index; i < steps.length; i++) if (steps[i].kind !== 'rest') return steps[i].itemId;
	for (let i = Math.min(index, steps.length) - 1; i >= 0; i--) {
		if (steps[i].kind !== 'rest') return steps[i].itemId;
	}
	return null;
}

/** `currentIndex` is the step the run is on, or null once it has ended. */
export function sessionProgress(
	outline: SessionOutlineBlock[],
	steps: SessionStep[],
	outcomes: (PacingOutcome | null)[],
	currentIndex: number | null
): SessionProgress {
	const current = currentIndex === null ? null : currentItemId(steps, currentIndex);
	const stepsByItem = new Map<string, MovementStep[]>();
	steps.forEach((step, i) => {
		const mine = stepsByItem.get(step.itemId) ?? [];
		mine.push({ step, outcome: outcomes[i] ?? null });
		stepsByItem.set(step.itemId, mine);
	});

	const progress: SessionProgress = {
		blocks: [],
		total: 0,
		currentNumber: 0,
		done: 0,
		partial: 0,
		skipped: 0,
		notReached: 0
	};
	for (const block of outline) {
		const movements: MovementProgress[] = [];
		for (const item of block.items) {
			if (item.kind === 'rest') continue;
			const mine = stepsByItem.get(item.id) ?? [];
			const completed = mine.filter((s) => s.outcome?.status === 'completed').length;
			const skipped = mine.some((s) => s.outcome?.status === 'skipped');
			progress.total++;
			let status: MovementStatus;
			if (item.id === current) {
				status = 'current';
				progress.currentNumber = progress.total;
			} else if (completed > 0 && completed === mine.length) {
				status = 'done';
				progress.done++;
			} else if (completed > 0) {
				status = 'partial';
				progress.partial++;
			} else if (skipped) {
				status = 'skipped';
				progress.skipped++;
			} else {
				status = 'upcoming';
				progress.notReached++;
			}
			const timed = item.kind !== 'reps';
			movements.push({
				id: item.id,
				name: item.movement_name,
				status,
				steps: mine,
				completedSteps: completed,
				plannedS: timed ? mine.reduce((sum, s) => sum + Math.max(0, s.step.durationS ?? 0), 0) : 0,
				actualS: timed ? mine.reduce((sum, s) => sum + (s.outcome?.actualS ?? 0), 0) : 0
			});
		}
		if (movements.length > 0) progress.blocks.push({ id: block.id, name: block.name, movements });
	}
	return progress;
}
