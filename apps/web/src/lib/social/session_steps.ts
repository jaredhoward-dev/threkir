/**
 * expandSessionSteps — the session-plan analogue of the gym routine engine's
 * expand-once helper. Flattens a plan's blocks + items into the ordered list of
 * SessionSteps the editor preview, the read view, and (in P2) the follow-along
 * runner all consume.
 *
 * Pure + deterministic + clock-free so both platforms render an identical step
 * list and the future runner is unit-testable without a timer.
 *
 * Rules (session_planner.md § The expand-once helper):
 *  - order: blocks ascending by `position`, each block's items ascending by
 *    `position`; any blockless items (a flat plan) follow, ascending by
 *    `position`. Ties broken by input order (a stable sort).
 *  - a `per_side` item splits into two consecutive steps carrying the same
 *    movementName/kind/duration/reps/cue/tempo, distinguished by `side`
 *    ('left' then 'right'); the read view localizes the side word (the engine
 *    never bakes an English suffix into movementName — that would leak
 *    untranslated English into a non-English UI).
 *  - an item's `repeats` (missing/invalid -> 1, capped at 20) does its work
 *    that many times, every step carrying its 1-based `repeat` and the item's
 *    `repeatCount`. With `per_side`, `side_order` 'alternate' (the default)
 *    does left then right in every repeat; 'halfway' does every left repeat,
 *    then every right.
 *  - `rest_s` inserts a timed `rest` step between two repeats: after the right
 *    side when alternating, between the repeats of one side when halfway. None
 *    falls between two sides, where the runner has its switch pause, and none
 *    trails the item. Its itemId is `<itemId>:rest`, its movementName ''. A
 *    `rest` item has no repeats.
 *  - each step carries cumulative time = sum of every prior step's contribution
 *    plus its own; a `reps` step (or any step with no positive duration)
 *    contributes 0 to the time estimate (the runner waits on a Done tap). In
 *    an item with repeats, a timed step that starts on the other side adds
 *    SESSION_SWITCH_S first. An item done once leaves its one switch out, so a
 *    plan saved before repeats existed keeps its times.
 *  - a block repeats its items `rounds` times (missing/invalid -> 1, capped
 *    at 10); every step carries its 1-based `round` and the block's
 *    `roundCount` (blockless items are round 1 of 1).
 *  - a block's `rest_between_s` inserts a timed `rest` step between
 *    consecutive items of a round; `rest_between_rounds_s` (null -> falls
 *    back to `rest_between_s`, 0 -> none) inserts one after the last item of
 *    every round but the final one. No rest trails the block, and none is
 *    inserted next to an explicit `rest` item. An inserted rest's itemId is
 *    `<blockId>:rest` and its movementName is '' (the runner localizes it).
 *  - itemId repeats across rounds and inserted rests, so every step also
 *    carries a `key` unique within the expansion: `<itemId>:<round>[:<side>]`
 *    for an item, `<blockId>:rest:<round>:<index of the item it follows>`
 *    for an inserted rest. A repeat after the first appends `:<repeat>`, and
 *    the rest after a repeat is `<itemId>:rest:<round>[:<side>]:<repeat>`.
 *    Lists key on it, never on itemId.
 *  - a `rest` item is never split into sides.
 *  - adherence counts neither rest steps nor rest results.
 *
 * Dart twin: apps/mobile_android/lib/session_steps.dart — keep in lockstep
 * (same algorithm, edge cases, outputs, and test count).
 */

export type SessionItemKind = 'hold' | 'reps' | 'flow' | 'rest';

export type SessionSideOrder = 'alternate' | 'halfway';

export interface SessionPlanItemInput {
	id: string;
	block_id: string | null;
	position: number;
	movement_name: string;
	kind: SessionItemKind;
	duration_s: number | null;
	reps: number | null;
	per_side: boolean;
	tempo: string | null;
	cue: string | null;
	repeats: number;
	rest_s: number | null;
	side_order: SessionSideOrder;
}

export interface SessionPlanBlockInput {
	id: string;
	position: number;
	name: string | null;
	rounds?: number | null;
	rest_between_s?: number | null;
	rest_between_rounds_s?: number | null;
}

export const MAX_SESSION_ROUNDS = 10;
export const MAX_SESSION_REPEATS = 20;
/** The runner's pause between two sides, in seconds. */
export const SESSION_SWITCH_S = 3;

export interface SessionPlanInput {
	blocks: SessionPlanBlockInput[];
	items: SessionPlanItemInput[];
}

export interface SessionStep {
	/** unique within the expansion: a list key (itemId repeats across rounds). */
	key: string;
	itemId: string;
	movementName: string;
	kind: SessionItemKind;
	durationS: number | null;
	reps: number | null;
	tempo: string | null;
	cue: string | null;
	/** null for a non-per-side item, else 'left' | 'right'. */
	side: 'left' | 'right' | null;
	/** seconds elapsed at the end of this step (a no-duration step adds 0). */
	cumulativeS: number;
	/** 1-based round of the block this step belongs to. */
	round: number;
	/** how many rounds the step's block runs (1 for blockless items). */
	roundCount: number;
	/** 1-based repeat of the item; a rest carries the repeat it follows. */
	repeat: number;
	/** how many times the item is done in a round (1 for any other rest). */
	repeatCount: number;
}

export interface ExpandedSession {
	steps: SessionStep[];
	totalS: number;
}

/** The positive-duration contribution of a step to the time estimate (else 0). */
function stepDurationS(durationS: number | null): number {
	// Number.isFinite + Math.floor guard against NaN/Infinity/fractional inputs
	// only because TS numbers are floats; the int-native Dart twin's `int?`
	// can't carry those, so the guards have no Dart counterpart by design — not
	// parity drift.
	if (durationS === null || !Number.isFinite(durationS) || durationS <= 0) return 0;
	return Math.floor(durationS);
}

/** Stable ascending sort by `position`, ties broken by original index. */
function byPosition<T extends { position: number }>(rows: T[]): T[] {
	return rows
		.map((row, index) => ({ row, index }))
		.sort((a, b) => a.row.position - b.row.position || a.index - b.index)
		.map((wrapped) => wrapped.row);
}

function clampCount(n: number | null | undefined, max: number): number {
	if (n === null || n === undefined || !Number.isFinite(n) || n < 1) return 1;
	return Math.min(Math.floor(n), max);
}

export function expandSessionSteps(plan: SessionPlanInput): ExpandedSession {
	const steps: SessionStep[] = [];
	let cumulative = 0;

	const pushStep = (
		item: SessionPlanItemInput,
		side: 'left' | 'right' | null,
		round: number,
		roundCount: number,
		repeat: number,
		repeatCount: number
	) => {
		cumulative += stepDurationS(item.duration_s);
		steps.push({
			key: `${item.id}:${round}${side ? `:${side}` : ''}${repeat > 1 ? `:${repeat}` : ''}`,
			itemId: item.id,
			movementName: item.movement_name,
			kind: item.kind,
			durationS: item.duration_s,
			reps: item.reps,
			tempo: item.tempo,
			cue: item.cue,
			side,
			cumulativeS: cumulative,
			round,
			roundCount,
			repeat,
			repeatCount
		});
	};

	const pushItem = (item: SessionPlanItemInput, round: number, roundCount: number) => {
		const isRest = item.kind === 'rest';
		const repeatCount = isRest ? 1 : clampCount(item.repeats, MAX_SESSION_REPEATS);
		const rest = stepDurationS(item.rest_s ?? null);
		const halfway = item.side_order === 'halfway';
		const sides = item.per_side && !isRest ? (['left', 'right'] as const) : [null];
		const timed = item.kind !== 'reps' && stepDurationS(item.duration_s) > 0;
		const switchS = repeatCount > 1 && timed ? SESSION_SWITCH_S : 0;

		const passes: { side: 'left' | 'right' | null; repeat: number }[] = [];
		if (halfway) {
			for (const side of sides) {
				for (let repeat = 1; repeat <= repeatCount; repeat++) passes.push({ side, repeat });
			}
		} else {
			for (let repeat = 1; repeat <= repeatCount; repeat++) {
				for (const side of sides) passes.push({ side, repeat });
			}
		}

		passes.forEach(({ side, repeat }, i) => {
			const prev = i > 0 ? passes[i - 1] : null;
			if (prev !== null && prev.repeat < repeat && rest > 0) {
				cumulative += rest;
				steps.push({
					key: `${item.id}:rest:${round}${halfway && side ? `:${side}` : ''}:${prev.repeat}`,
					itemId: `${item.id}:rest`,
					movementName: '',
					kind: 'rest',
					durationS: rest,
					reps: null,
					tempo: null,
					cue: null,
					side: null,
					cumulativeS: cumulative,
					round,
					roundCount,
					repeat: prev.repeat,
					repeatCount
				});
			} else if (prev !== null && prev.side !== side) {
				cumulative += switchS;
			}
			pushStep(item, side, round, roundCount, repeat, repeatCount);
		});
	};

	const pushRest = (
		blockId: string,
		afterIndex: number,
		durationS: number,
		round: number,
		roundCount: number
	) => {
		cumulative += durationS;
		steps.push({
			key: `${blockId}:rest:${round}:${afterIndex}`,
			itemId: `${blockId}:rest`,
			movementName: '',
			kind: 'rest',
			durationS,
			reps: null,
			tempo: null,
			cue: null,
			side: null,
			cumulativeS: cumulative,
			round,
			roundCount,
			repeat: 1,
			repeatCount: 1
		});
	};

	for (const block of byPosition(plan.blocks)) {
		const items = byPosition(plan.items.filter((item) => item.block_id === block.id));
		if (items.length === 0) continue;
		const roundCount = clampCount(block.rounds, MAX_SESSION_ROUNDS);
		const restBetween = stepDurationS(block.rest_between_s ?? null);
		const restBetweenRounds = stepDurationS(
			block.rest_between_rounds_s ?? block.rest_between_s ?? null
		);
		for (let round = 1; round <= roundCount; round++) {
			items.forEach((item, index) => {
				pushItem(item, round, roundCount);
				const lastInRound = index === items.length - 1;
				const gap = !lastInRound ? restBetween : round < roundCount ? restBetweenRounds : 0;
				const next = lastInRound ? items[0] : items[index + 1];
				if (gap > 0 && item.kind !== 'rest' && next.kind !== 'rest') {
					pushRest(block.id, index, gap, round, roundCount);
				}
			});
		}
	}

	for (const item of byPosition(plan.items.filter((item) => item.block_id === null))) {
		pushItem(item, 1, 1);
	}

	return { steps, totalS: cumulative };
}

export interface SessionStepResult {
	itemId: string;
	movementName: string;
	kind: SessionItemKind;
	side: 'left' | 'right' | null;
	/** 1-based round of the step's block. */
	round: number;
	targetDurationS: number | null;
	actualDurationS: number | null;
	status: 'completed' | 'skipped';
}

export interface SessionAdherence {
	completedSteps: number;
	totalSteps: number;
	adherencePct: number;
	verdict: 'completed' | 'partial' | 'abandoned';
}

export function computeSessionAdherence(
	steps: SessionStep[],
	results: SessionStepResult[]
): SessionAdherence {
	const counted = steps.filter((s) => s.kind !== 'rest');
	const totalSteps = counted.length;
	const stepIds = new Set(counted.map((s) => s.itemId));
	const completedSteps = Math.min(
		results.filter((r) => r.kind !== 'rest' && r.status === 'completed' && stepIds.has(r.itemId))
			.length,
		totalSteps
	);
	const adherencePct = totalSteps === 0 ? 0 : Math.min(1, completedSteps / totalSteps);

	let verdict: SessionAdherence['verdict'];
	if (completedSteps === 0) verdict = 'abandoned';
	else if (adherencePct >= 0.8) verdict = 'completed';
	else verdict = 'partial';

	return { completedSteps, totalSteps, adherencePct, verdict };
}
