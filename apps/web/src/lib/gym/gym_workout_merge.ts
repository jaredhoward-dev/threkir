/// One workout edited on two devices (decisions § 3420). Twin of
/// packages/core_models/lib/src/gym_workout_merge.dart, which says why each
/// rule is what it is; keep algorithm, outputs and test cases in lockstep.

import { normaliseExerciseName } from './gym_prs.ts';
import { hasSessionDraft, isJsonObject } from './gym_session_draft.ts';
import type { GymSetType, JsonObject } from '#lib/types.ts';

export interface MergeSet {
	exercise_name: string;
	reps?: number | null;
	weight_kg?: number | null;
	rpe?: number | null;
	set_type?: GymSetType | null;
	duration_s?: number | null;
	exercise_id?: string | null;
}

export interface GymWorkoutCopy {
	row: {
		title: string | null;
		duration_s: number | null;
		notes: string | null;
		is_public: boolean;
		metadata: JsonObject | null;
	};
	sets: readonly MergeSet[];
}

/** A save as it was sent, with the id it carried (decisions § 3533). */
export type GymSaveSent = GymWorkoutCopy & { saveId?: string | null };

export interface GymMerge {
	copy: GymWorkoutCopy;
	keptBoth: boolean;
}

type SetField = 'reps' | 'weight_kg' | 'duration_s' | 'rpe' | 'set_type';
const EFFORT: readonly SetField[] = ['reps', 'weight_kg', 'duration_s'];
const GROUPS: readonly (readonly SetField[])[] = [EFFORT, ['rpe'], ['set_type']];
const COLUMNS = ['title', 'duration_s', 'notes', 'is_public'] as const;

const key = (s: MergeSet) => normaliseExerciseName(s.exercise_name);

/** Columns round what the phone sends: `weight_kg` to 0.01, `rpe` to 0.1. */
function sameFields(fields: readonly SetField[], a: MergeSet, b: MergeSet): boolean {
	return fields.every((f) => {
		if (f === 'set_type') return (a.set_type ?? 'working') === (b.set_type ?? 'working');
		const x = a[f] ?? null;
		const y = b[f] ?? null;
		if (x === null || y === null) return x === y;
		return Math.abs(x - y) <= (f === 'weight_kg' ? 0.006 : f === 'rpe' ? 0.06 : 0);
	});
}

export function sameGymSet(a: MergeSet, b: MergeSet): boolean {
	return key(a) === key(b) && GROUPS.every((g) => sameFields(g, a, b));
}

export function sameGymSets(a: readonly MergeSet[], b: readonly MergeSet[]): boolean {
	return a.length === b.length && a.every((s, i) => sameGymSet(s, b[i]));
}

/** Written alike too: the name's spelling and the exercise it is bound to. */
function sameSpelling(a: MergeSet, b: MergeSet): boolean {
	return (
		a.exercise_name.trim() === b.exercise_name.trim() &&
		(a.exercise_id ?? null) === (b.exercise_id ?? null)
	);
}

function sameValue(a: unknown, b: unknown): boolean {
	if (Array.isArray(a) && Array.isArray(b)) {
		return a.length === b.length && a.every((v, i) => sameValue(v, b[i]));
	}
	if (isJsonObject(a) && isJsonObject(b)) {
		const keys = Object.keys(a);
		return (
			keys.length === Object.keys(b).length &&
			keys.every((k) => Object.hasOwn(b, k) && sameValue(a[k], b[k]))
		);
	}
	return (a ?? null) === (b ?? null);
}

/** The columns `to` changes of `from`, as an update of the row. */
export function gymWorkoutPatch(from: GymWorkoutCopy, to: GymWorkoutCopy): JsonObject {
	const out: JsonObject = {};
	for (const f of COLUMNS) if (!sameValue(from.row[f], to.row[f])) out[f] = to.row[f];
	const bag = to.row.metadata ?? {};
	if (!sameValue(from.row.metadata ?? {}, bag)) out.metadata = bag;
	return out;
}

/** Whether there is nothing to save between two set lists. */
export function identicalGymSets(a: readonly MergeSet[], b: readonly MergeSet[]): boolean {
	return sameGymSets(a, b) && a.every((s, i) => sameSpelling(s, b[i]));
}

export function identicalGymWorkout(a: GymWorkoutCopy, b: GymWorkoutCopy): boolean {
	return identicalGymSets(a.sets, b.sets) && Object.keys(gymWorkoutPatch(a, b)).length === 0;
}

const MOVE = 1000;

function align(
	base: readonly MergeSet[],
	other: readonly MergeSet[],
): { at: (MergeSet | null)[]; added: MergeSet[][] } {
	const n = base.length;
	const m = other.length;
	const change = (i: number, j: number) =>
		key(base[i]) !== key(other[j]) ? 3 * MOVE : sameGymSet(base[i], other[j]) ? 0 : MOVE + 1;
	const cost = Array.from({ length: n + 1 }, () => new Array<number>(m + 1).fill(0));
	for (let i = n; i >= 0; i--) {
		for (let j = m; j >= 0; j--) {
			cost[i][j] =
				i === n
					? (m - j) * MOVE
					: j === m
						? (n - i) * MOVE
						: Math.min(change(i, j) + cost[i + 1][j + 1], MOVE + cost[i + 1][j], MOVE + cost[i][j + 1]);
		}
	}
	const at: (MergeSet | null)[] = [];
	const added: MergeSet[][] = cost.map(() => []);
	let i = 0;
	let j = 0;
	while (i < n || j < m) {
		if (i < n && j < m && cost[i][j] === change(i, j) + cost[i + 1][j + 1]) {
			at.push(other[j++]);
			i++;
		} else if (i < n && cost[i][j] === MOVE + cost[i + 1][j]) {
			at.push(null);
			i++;
		} else added[i].push(other[j++]);
	}
	return { at, added };
}

export function mergeGymSets(
	base: readonly MergeSet[],
	local: readonly MergeSet[],
	server: readonly MergeSet[],
): { sets: MergeSet[]; keptBoth: boolean } {
	const mine = align(base, local);
	const theirs = align(base, server);
	const out: MergeSet[] = [];
	let keptBoth = false;
	const like = (gaps: MergeSet[][], s: MergeSet) => gaps.flat().filter((x) => sameGymSet(x, s)).length;

	const addNew = (gap: number) => {
		const start = out.length;
		const unmatched = [...theirs.added[gap]];
		if (unmatched.length === 0) {
			out.push(...mine.added[gap]);
			return;
		}
		out.push(...unmatched);
		for (const s of mine.added[gap]) {
			const twin = unmatched.findIndex((t) => sameGymSet(t, s));
			if (twin >= 0) {
				unmatched.splice(twin, 1);
				continue;
			}
			let after = out.findLastIndex((o) => key(o) === key(s));
			if (after < 0 || after < start - 1) after = out.length - 1;
			out.splice(after + 1, 0, s);
		}
	};

	let spare = { mine: 0, theirs: 0 };
	base.forEach((was, i) => {
		addNew(i);
		const here = mine.at[i];
		const there = theirs.at[i];
		if (i === 0 || !sameGymSet(base[i - 1], was)) {
			spare = { mine: 0, theirs: 0 };
			for (let j = i; j < base.length && sameGymSet(base[j], was); j++) {
				const a = mine.at[j];
				const b = theirs.at[j];
				if (!a || !b) continue;
				if (!sameGymSet(was, a)) spare.mine++;
				if (!sameGymSet(was, b)) spare.theirs++;
			}
		}
		if (!here || !there) {
			const left = here ?? there;
			if (!left) {
				keptBoth ||= like(theirs.added, was) > like(mine.added, was);
				return;
			}
			if (sameGymSet(was, left) && spare[here ? 'mine' : 'theirs']-- <= 0) return;
			out.push(left);
			keptBoth = true;
		} else if (sameGymSet(was, here)) out.push(spelled(was, here, there, there));
		else if (sameGymSet(was, there)) out.push(spelled(was, here, there, here));
		else if (sameGymSet(here, there)) out.push(spelled(was, here, there, there));
		else {
			const one = mergeSet(was, here, there);
			if (one) out.push(spelled(was, here, there, one));
			else {
				out.push(there, here);
				keptBoth = true;
			}
		}
	});
	addNew(base.length);
	return { sets: out, keptBoth };
}

function spelled(was: MergeSet, here: MergeSet, there: MergeSet, out: MergeSet): MergeSet {
	const name = was.exercise_name.trim() === here.exercise_name.trim() ? there : here;
	const bound = (was.exercise_id ?? null) === (here.exercise_id ?? null) ? there : here;
	return { ...out, exercise_name: name.exercise_name, exercise_id: bound.exercise_id ?? null };
}

function mergeSet(was: MergeSet, here: MergeSet, there: MergeSet): MergeSet | null {
	let out = { ...there };
	for (const g of GROUPS) {
		if (sameFields(g, was, here)) continue;
		if (!sameFields(g, was, there) && !sameFields(g, here, there)) return null;
		out = { ...out, ...Object.fromEntries(g.map((f) => [f, here[f]])) };
	}
	return out;
}

const GAP = '\n\n';

/** `text` with `now` in place of `was`, where that is one of its paragraphs or several in a row. */
function noteWith(text: string, was: string, now: string): string | null {
	const at = `${GAP}${text}${GAP}`.indexOf(`${GAP}${was}${GAP}`);
	return at < 0 ? null : (text.slice(0, at) + now + text.slice(at + was.length)).trim();
}

/** Two rewritings of one note, the account's text first when both have to stay. */
function mergeNotes(was: string, here: string, there: string): { notes: string; keptBoth: boolean } {
	const one = was ? (noteWith(there, was, here) ?? noteWith(here, was, there)) : null;
	if (one !== null) return { notes: one, keptBoth: false };
	if (!here || (there && noteWith(there, here, '') !== null)) return { notes: there, keptBoth: true };
	if (!there || noteWith(here, there, '') !== null) return { notes: here, keptBoth: true };
	return { notes: there + GAP + here, keptBoth: true };
}

export function mergeGymWorkout(
	base: GymWorkoutCopy | null,
	local: GymWorkoutCopy,
	server: GymWorkoutCopy,
): GymMerge {
	const torn = server.sets.length === 0 && base !== null && base.sets.length > 0;
	const merged = mergeGymSets(base?.sets ?? [], local.sets, torn ? base.sets : server.sets);
	const from = base ?? server;
	const pick = <K extends (typeof COLUMNS)[number]>(f: K): GymWorkoutCopy['row'][K] =>
		sameValue(from.row[f], local.row[f]) ? server.row[f] : local.row[f];
	const clash = (f: 'title' | 'duration_s' | 'notes') =>
		!sameValue(local.row[f], server.row[f]) &&
		(base
			? !sameValue(base.row[f], local.row[f]) && !sameValue(base.row[f], server.row[f])
			: local.row[f] !== null && server.row[f] !== null);
	let title = pick('title');
	let notes = pick('notes');
	let said = false;
	if (clash('title')) {
		title = local.row.title ?? server.row.title;
		said = true;
	}
	if (clash('notes')) {
		const both = mergeNotes(base?.row.notes ?? '', local.row.notes ?? '', server.row.notes ?? '');
		notes = both.notes || null;
		said ||= both.keptBoth;
	}
	const was = from.row.metadata ?? {};
	const here = local.row.metadata ?? {};
	const there = server.row.metadata ?? {};
	let bag: JsonObject = { ...there };
	let duration = pick('duration_s');
	const open = hasSessionDraft;
	if (clash('duration_s') && !open(was) && !open(here) && !open(there)) {
		duration = local.row.duration_s ?? server.row.duration_s;
		said = true;
	}
	if (!open(there) && (open(here) || open(was))) duration = server.row.duration_s;
	else {
		for (const k of new Set([...Object.keys(was), ...Object.keys(here)])) {
			const has = Object.hasOwn(here, k);
			if (Object.hasOwn(was, k) === has && sameValue(was[k], here[k])) continue;
			if (has) bag[k] = here[k];
			else if (base) delete bag[k];
		}
		if (!open(here) || !open(there)) delete bag.gym_session_draft;
	}
	return {
		copy: {
			row: {
				title,
				duration_s: duration,
				notes,
				is_public: pick('is_public'),
				metadata: bag,
			},
			sets: merged.sets,
		},
		keptBoth:
			said ||
			(base
				? merged.keptBoth
				: merged.sets.length > server.sets.length && merged.sets.length > local.sets.length),
	};
}

/** Whether `next` drops or changes a set of `base`, rather than only adding. */
export function takesFromGymSets(base: readonly MergeSet[], next: readonly MergeSet[]): boolean {
	return align(base, next).at.some((s, i) => !s || !sameGymSet(base[i], s));
}

export function sentGymBase(
	from: GymWorkoutCopy,
	unanswered: readonly GymSaveSent[],
	held: GymWorkoutCopy,
	landed: readonly string[] | null = null,
): { base: GymWorkoutCopy; unsure: boolean } {
	const stored = unanswered.find((c) => c.saveId && landed?.includes(c.saveId));
	if (stored) return { base: stored, unsure: false };
	const sent = landed ? unanswered.filter((c) => !c.saveId) : unanswered;
	const last = sent.at(-1);
	if (!last) return { base: from, unsure: false };
	if (identicalGymWorkout(last, held)) return { base: last, unsure: false };
	const newest = [...sent].reverse();

	const reads = newest.map((c) => {
		const { at, added } = align(from.sets, c.sets);
		const left = [...held.sets];
		const take = (s: MergeSet) => {
			const i = left.findIndex((l) => sameGymSet(l, s));
			if (i >= 0) left.splice(i, 1);
			return i >= 0;
		};
		const kept = at.map((s, i) => s !== null && sameGymSet(from.sets[i], s));
		at.forEach((s, i) => kept[i] && take(s!));
		let shown = 0;
		let missing = 0;
		const sets: MergeSet[] = [];
		const own = (s: MergeSet) => {
			if (take(s)) {
				shown++;
				sets.push(s);
			} else missing++;
		};
		added.forEach((gap, i) => {
			gap.forEach(own);
			const s = at[i];
			if (s && kept[i]) sets.push(s);
			else if (s) own(s);
		});
		const unsure = from.sets.some((s, i) => !kept[i] && left.some((l) => sameGymSet(l, s)));
		return { sets, shown, missing, unsure };
	});
	const best = reads.reduce((a, b) => (b.shown > a.shown ? b : a));
	const untouched = reads.every((r) => r.missing > 0) && identicalGymSets(from.sets, held.sets);

	return {
		base: { row: sentRow(from.row, sent, held), sets: untouched ? from.sets : best.sets },
		unsure: !untouched && best.unsure,
	};
}

/** A first save, stamped `at` as its `last_modified_at`. */
export type GymCreateSent = GymSaveSent & { at: string };

export function landedGymCreate(
	sent: readonly GymCreateSent[],
	held: GymWorkoutCopy,
	heldAt: string,
	landed: readonly string[] | null = null,
): { base: GymWorkoutCopy | null; unsure: boolean } {
	const stored = sent.find((c) => c.saveId && landed?.includes(c.saveId));
	if (stored) return { base: stored, unsure: false };
	if (landed) sent = sent.filter((c) => !c.saveId);
	const [last, ...older] = [...sent].reverse();
	if (!last) return { base: null, unsure: false };
	const at = Date.parse(heldAt);
	const sure = sent.find((c) => Date.parse(c.at) === at) ?? (older.length ? null : last);
	if (sure) return { base: sure, unsure: false };
	const left = [...held.sets];
	const sets = last.sets.filter((s) => {
		const i = left.findIndex((l) => sameGymSet(l, s));
		if (i >= 0) left.splice(i, 1);
		return i >= 0;
	});
	return {
		base: { row: sentRow(last.row, sent, held), sets },
		unsure: older.some((c) => c.sets.some((s) => left.some((l) => sameGymSet(l, s)))),
	};
}

/** `from`, with each column and metadata key that `held` has from one of `sent`. */
function sentRow(
	from: GymWorkoutCopy['row'],
	sent: readonly GymWorkoutCopy[],
	held: GymWorkoutCopy,
): GymWorkoutCopy['row'] {
	const row = { ...from, metadata: { ...from.metadata } };
	for (const c of sent) {
		for (const f of COLUMNS) {
			if (sameValue(c.row[f], held.row[f])) Object.assign(row, { [f]: held.row[f] });
		}
		const bag = c.row.metadata ?? {};
		const there = held.row.metadata ?? {};
		for (const k of new Set([...Object.keys(row.metadata), ...Object.keys(bag)])) {
			const has = Object.hasOwn(there, k);
			if (Object.hasOwn(bag, k) !== has || !sameValue(bag[k], there[k])) continue;
			if (has) row.metadata[k] = there[k];
			else delete row.metadata[k];
		}
	}
	return row;
}
