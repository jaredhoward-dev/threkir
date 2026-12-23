/// What the Waiting for you page decides (issue #1684 P3.3, decisions § 3222):
/// how the rows are read, what differs between before and after, and what each
/// answer from the database means. The calls are in `change_requests_api.ts`.
import { formatList } from '../i18n/list_format';
import type { MessageKey } from '../i18n/messages';

export type ChangeAction = 'edit' | 'delete';

export interface ChangeRequest {
	id: string;
	app: string | null;
	kind: string;
	name: string | null;
	date: string | null;
	action: ChangeAction;
	applied: boolean;
	before: Record<string, unknown>;
	after: Record<string, unknown>;
	expiresAt: string | null;
	/// The row held something this build cannot show; the page says so.
	partial: boolean;
}

function text(v: unknown): string | null {
	return typeof v === 'string' && v.trim() ? v.trim() : null;
}

function instant(v: unknown): string | null {
	return typeof v === 'string' && Number.isFinite(Date.parse(v)) ? v : null;
}

function bag(v: unknown): Record<string, unknown> | null {
	return typeof v === 'object' && v !== null && !Array.isArray(v) ? (v as Record<string, unknown>) : null;
}

/// Null only for a row with no id or in a state with no button to offer.
/// Anything else is shown, with `partial` set where it cannot be shown whole.
export function parseChangeRequest(row: unknown): ChangeRequest | null {
	const r = bag(row);
	const id = text(r?.id);
	if (!r || !id || (r.status !== 'waiting' && r.status !== 'applied')) return null;
	const before = bag(r.before);
	const after = bag(r.after);
	const isDelete = r.action === 'delete';
	return {
		id,
		app: text(r.app_name),
		kind: text(r.item_kind) ?? '',
		name: text(r.item_name) ?? text(before?.title),
		date: instant(r.item_date) ?? instant(before?.started_at),
		action: isDelete ? 'delete' : 'edit',
		applied: r.status === 'applied',
		before: before ?? {},
		after: after ?? {},
		expiresAt: instant(r.expires_at),
		partial: !before || (!isDelete && (!after || r.action !== 'edit')),
	};
}

export function parseChangeRequests(rows: unknown): ChangeRequest[] {
	if (!Array.isArray(rows)) throw new Error('list_change_requests: unexpected answer');
	return rows.map(parseChangeRequest).filter((r) => r !== null);
}

const KIND_KEYS: Record<string, MessageKey> = {
	gym_workout: 'recentlyDeleted.kindWorkout',
};

export function kindKey(kind: string): MessageKey {
	return Object.hasOwn(KIND_KEYS, kind) ? KIND_KEYS[kind] : 'waiting.kindOther';
}

export interface Wording {
	m: (key: MessageKey, params?: Record<string, string | number>) => string;
	locale: string | undefined;
	weight: (kg: number) => string;
	when: (iso: string) => string;
	duration: (seconds: number) => string;
}

/// One thing that differs. A side with no lines had, or will have, nothing.
export interface ChangeLine {
	label: string;
	before: string[];
	after: string[];
}

export interface ChangeText {
	lines: ChangeLine[];
	/// Something also differs that `lines` cannot show.
	partial: boolean;
}

const FIELDS: Record<string, MessageKey> = {
	title: 'waiting.fieldName',
	started_at: 'waiting.fieldStart',
	duration_s: 'waiting.fieldLength',
	notes: 'waiting.fieldNotes',
	exercise_count: 'gym.exercisesLabel',
	set_count: 'gym.setsLabel',
};
const FIELD_ORDER = Object.keys(FIELDS);

/// Null for a value that cannot be put in words.
function fieldText(key: string, v: unknown, w: Wording): string[] | null {
	if (v === null || v === undefined) return [];
	if (typeof v === 'string') {
		if (key === 'started_at') return instant(v) ? [w.when(v)] : null;
		return v.trim() ? [v.trim()] : [];
	}
	if (typeof v === 'number') {
		if (key === 'duration_s') return [w.duration(v)];
		return [v.toLocaleString(w.locale)];
	}
	return null;
}

function same(a: unknown, b: unknown): boolean {
	if (a === b || (a ?? null) === (b ?? null)) return true;
	if (Array.isArray(a) && Array.isArray(b)) return a.length === b.length && a.every((v, i) => same(v, b[i]));
	const x = bag(a);
	const y = bag(b);
	if (!x || !y) return false;
	return [...new Set([...Object.keys(x), ...Object.keys(y)])].every((k) => same(x[k], y[k]));
}

interface ShownSet {
	exercise: string;
	text: string;
	raw: Record<string, unknown>;
}

function setTypeText(type: string, w: Wording): string {
	switch (type) {
		case 'warmup':
		case 'dropset':
		case 'amrap':
		case 'failure':
		case 'backoff':
		case 'working':
			return w.m(`gym.routine.setType.${type}`);
		default:
			return type;
	}
}

const SET_KEYS = ['exercise', 'reps', 'weight_kg', 'duration_s', 'rpe', 'set_type'];

/// Whether a set holds a value `readSets` leaves out of its text.
function hasMore(s: ShownSet): boolean {
	return Object.keys(s.raw).some((k) => !SET_KEYS.includes(k) && s.raw[k] != null);
}

function readSets(v: unknown, w: Wording): ShownSet[] | null {
	if (v === null || v === undefined) return [];
	if (!Array.isArray(v)) return null;
	const out: ShownSet[] = [];
	for (const item of v) {
		const s = bag(item);
		if (!s) return null;
		const load = typeof s.weight_kg === 'number' ? w.weight(s.weight_kg) : null;
		const parts: string[] = [];
		if (typeof s.reps === 'number') parts.push(load ? `${s.reps} × ${load}` : w.m('waiting.reps', { count: s.reps }));
		else if (load) parts.push(load);
		if (typeof s.duration_s === 'number') parts.push(w.duration(s.duration_s));
		if (typeof s.rpe === 'number') parts.push(`${w.m('gym.rpe')} ${s.rpe.toLocaleString(w.locale)}`);
		const type = text(s.set_type);
		if (type && type !== 'working') parts.push(setTypeText(type, w));
		out.push({
			exercise: text(s.exercise) ?? w.m('waiting.fieldOther'),
			text: parts.length ? formatList(parts, 'plain', w.locale) : w.m('waiting.emptySet'),
			raw: s,
		});
	}
	return out;
}

function byExercise(sets: ShownSet[]): Map<string, ShownSet[]> {
	const out = new Map<string, ShownSet[]>();
	for (const s of sets) out.set(s.exercise, [...(out.get(s.exercise) ?? []), s]);
	return out;
}

/// The exercises in the order they are done, leaving out any `other` lacks.
function sequence(sets: ShownSet[], other: Map<string, ShownSet[]>): string[] {
	return sets.map((s) => s.exercise).filter((name, i, all) => other.has(name) && name !== all[i - 1]);
}

function setLines(before: ShownSet[], after: ShownSet[], w: Wording): ChangeText {
	const lines: ChangeLine[] = [];
	let partial = [...before, ...after].some(hasMore);
	const was = byExercise(before);
	const becomes = byExercise(after);
	for (const exercise of new Set([...was.keys(), ...becomes.keys()])) {
		const a = was.get(exercise) ?? [];
		const b = becomes.get(exercise) ?? [];
		if (a.length === 0 || b.length === 0) {
			lines.push({ label: exercise, before: a.map((s) => s.text), after: b.map((s) => s.text) });
			continue;
		}
		// Sets equal at both ends are set aside first, so taking out one set does
		// not read as a change to every set after it.
		let start = 0;
		while (start < a.length && start < b.length && same(a[start].raw, b[start].raw)) start++;
		let end = 0;
		while (
			end < Math.min(a.length, b.length) - start &&
			same(a[a.length - 1 - end].raw, b[b.length - 1 - end].raw)
		)
			end++;
		for (let i = start; i < Math.max(a.length, b.length) - end; i++) {
			const x = i < a.length - end ? a[i] : null;
			const y = i < b.length - end ? b[i] : null;
			if (x && y && same(x.raw, y.raw)) continue;
			if (x?.text === y?.text) {
				partial = true;
				continue;
			}
			lines.push({
				label: w.m('waiting.fieldSet', { exercise, n: i + 1 }),
				before: x ? [x.text] : [],
				after: y ? [y.text] : [],
			});
		}
	}
	const from = sequence(before, becomes);
	const to = sequence(after, was);
	if (!same(from, to)) lines.push({ label: w.m('waiting.fieldOrder'), before: from, after: to });
	return { lines, partial: partial || lines.length === 0 };
}

/// What a waiting or applied edit changes, and nothing it leaves alone.
export function changeText(r: ChangeRequest, w: Wording): ChangeText {
	const lines: ChangeLine[] = [];
	let partial = r.partial;
	const keys = [...new Set([...FIELD_ORDER, ...Object.keys(r.before), ...Object.keys(r.after)])];
	for (const key of keys) {
		const from = r.before[key];
		const to = r.after[key];
		if (same(from, to)) continue;
		if (key === 'sets') {
			const a = readSets(from, w);
			const b = readSets(to, w);
			const sets = a && b ? setLines(a, b, w) : { lines: [], partial: true };
			lines.push(...sets.lines);
			partial ||= sets.partial;
			continue;
		}
		const a = fieldText(key, from, w);
		const b = fieldText(key, to, w);
		if (!a || !b || same(a, b)) partial = true;
		else lines.push({ label: w.m(FIELDS[key] ?? 'waiting.fieldOther'), before: a, after: b });
	}
	return { lines, partial: partial || lines.length === 0 };
}

/// What a deleted item holds, beside the name and date the card already shows.
export function deleteFacts(
	r: ChangeRequest,
	w: Wording,
): { facts: { label: string; value: string }[]; partial: boolean } {
	const facts: { label: string; value: string }[] = [];
	let partial = r.partial;
	for (const key of new Set([...FIELD_ORDER, ...Object.keys(r.before)])) {
		if (key === 'title' || key === 'started_at') continue;
		const value = fieldText(key, r.before[key], w);
		if (!value) partial = true;
		else if (value.length > 0) facts.push({ label: w.m(FIELDS[key] ?? 'waiting.fieldOther'), value: value[0] });
	}
	return { facts, partial };
}

type Said = { key: MessageKey; tone: 'success' | 'info' | 'error' };

const APPLIED: Record<ChangeAction, Said> = {
	edit: { key: 'waiting.applied', tone: 'success' },
	delete: { key: 'waiting.appliedDelete', tone: 'success' },
};
const ANSWERS: Record<string, Said> = {
	refused: { key: 'waiting.refused', tone: 'success' },
	stale: { key: 'waiting.stale', tone: 'error' },
	expired: { key: 'waiting.expired', tone: 'error' },
	not_found: { key: 'waiting.gone', tone: 'info' },
};
const UNDONE: Record<string, Said> = {
	undone: { key: 'waiting.undone', tone: 'success' },
	stale: { key: 'waiting.undoStale', tone: 'error' },
	expired: { key: 'waiting.undoExpired', tone: 'error' },
	not_found: { key: 'waiting.undoGone', tone: 'info' },
};

/// Null for an answer this build does not know, which the page reports as
/// unconfirmed rather than guessing what happened.
export function answerSaid(answer: unknown, action: ChangeAction): Said | null {
	if (answer === 'applied') return APPLIED[action];
	return typeof answer === 'string' && Object.hasOwn(ANSWERS, answer) ? ANSWERS[answer] : null;
}

export function undoSaid(answer: unknown): Said | null {
	return typeof answer === 'string' && Object.hasOwn(UNDONE, answer) ? UNDONE[answer] : null;
}
