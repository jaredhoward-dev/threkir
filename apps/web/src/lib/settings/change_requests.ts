/// What the Waiting for you page decides (issue #1684 P3.3, decisions § 3222):
/// how the rows are read, what differs between before and after, and what each
/// answer from the database means. The calls are in `change_requests_api.ts`.
import { normaliseExerciseName, sameExerciseName } from '../gym/gym_prs';
import { formatList } from '../i18n/list_format';
import type { MessageKey } from '../i18n/messages';

/// 'end' is a training plan ended for good: nothing undoes it (decisions § 3579).
export type ChangeAction = 'edit' | 'delete' | 'end';

/// Where the runner answered: on Threkir's own screen, or in the chat with the
/// app that asked (decisions § 3566).
export type AnsweredIn = 'app' | 'chat';

export interface ChangeRequest {
	id: string;
	app: string | null;
	kind: string;
	name: string | null;
	date: string | null;
	action: ChangeAction;
	applied: boolean;
	/// Null while waiting, and for an answer older than the column.
	answeredIn: AnsweredIn | null;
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

/// A day has no zone: read as an instant it would show as the day before, west
/// of Greenwich.
function localDay(v: unknown): string | null {
	return typeof v === 'string' && /^\d{4}-\d{2}-\d{2}$/.test(v) ? instant(`${v}T00:00:00`) : null;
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
	const isEnd = r.action === 'end';
	return {
		id,
		app: text(r.app_name),
		kind: text(r.item_kind) ?? '',
		name: text(r.item_name) ?? text(before?.title),
		date: instant(r.item_date) ?? instant(before?.started_at) ?? localDay(before?.day),
		action: isDelete ? 'delete' : isEnd ? 'end' : 'edit',
		applied: r.status === 'applied',
		answeredIn: r.answered_in === 'app' || r.answered_in === 'chat' ? r.answered_in : null,
		before: before ?? {},
		after: after ?? {},
		expiresAt: instant(r.expires_at),
		partial: !before || (!isDelete && (!after || (r.action !== 'edit' && !isEnd))),
	};
}

export function parseChangeRequests(rows: unknown): ChangeRequest[] {
	if (!Array.isArray(rows)) throw new Error('list_change_requests: unexpected answer');
	return rows.map(parseChangeRequest).filter((r) => r !== null);
}

/// The line under "Changed by" for a change the runner approved in the chat.
/// One approved on this page needs no line: the runner did it here.
export function answeredInKey(r: ChangeRequest): MessageKey | null {
	return r.applied && r.answeredIn === 'chat' ? 'waiting.approvedInChat' : null;
}

const KIND_KEYS: Record<string, MessageKey> = {
	gym_workout: 'recentlyDeleted.kindWorkout',
	water_day: 'nutrition.water',
	saved_meal: 'waiting.kindSavedMeal',
	recipe: 'waiting.kindRecipe',
	run: 'recentlyDeleted.kindRun',
	setting: 'waiting.kindSetting',
	gym_routine: 'recentlyDeleted.kindRoutine',
	food: 'recentlyDeleted.kindFood',
	training_plan: 'waiting.kindPlan',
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
	distance: (metres: number) => string;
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
	name: 'waiting.fieldName',
	item_name: 'waiting.fieldName',
	meal_slot: 'nutrition.mealSlot',
	servings: 'waiting.fieldServings',
	per_serving: 'waiting.fieldPerServing',
	water_ml: 'waiting.fieldWater',
	started_at: 'waiting.fieldStart',
	duration_s: 'waiting.fieldLength',
	distance_m: 'runDetail.distance',
	notes: 'waiting.fieldNotes',
	activity_type: 'runs.activityTypeGroup',
	is_dnf: 'liveEvent.didNotFinish',
	exercise_count: 'gym.exercisesLabel',
	set_count: 'gym.setsLabel',
	photo_count: 'runPhotos.heading',
	comment_count: 'waiting.fieldComments',
	kudos_count: 'waiting.fieldKudos',
	workouts_kept: 'waiting.fieldWorkoutsKept',
	calories: 'nutrition.calories',
	protein_g: 'nutrition.protein',
	carbs_g: 'nutrition.carbs',
	fat_g: 'nutrition.fat',
	fiber_g: 'nutrition.fiber',
	sugar_g: 'nutrition.sugar',
	sodium_mg: 'nutrition.sodium',
	saturated_fat_g: 'nutrition.saturatedFat',
	cholesterol_mg: 'nutrition.cholesterol',
	is_estimate: 'nutrition.estimate',
};
const FIELD_ORDER = Object.keys(FIELDS);

function slotText(slot: string, w: Wording): string {
	switch (slot) {
		case 'breakfast':
		case 'lunch':
		case 'dinner':
		case 'snack':
			return w.m(`nutrition.slot_${slot}`);
		default:
			return slot;
	}
}

function activityText(type: string, w: Wording): string {
	switch (type) {
		case 'run':
		case 'walk':
		case 'hike':
		case 'cycle':
		case 'stroller':
			return w.m(`activityType.${type}`);
		default:
			return type;
	}
}

const AMOUNTS = ['calories', 'protein_g', 'carbs_g', 'fat_g'];

/// The amounts that are known, in the order the diary shows them.
function amountParts(v: Record<string, unknown>, w: Wording): string[] {
	const n = (key: string) => {
		const x = v[key];
		return typeof x === 'number' ? x.toLocaleString(w.locale) : null;
	};
	const [kcal, protein, carbs, fat] = AMOUNTS.map(n);
	return [
		kcal && `${kcal} kcal`,
		protein && w.m('waiting.protein', { n: protein }),
		carbs && w.m('waiting.carbs', { n: carbs }),
		fat && w.m('waiting.fat', { n: fat }),
	].filter((p) => p !== null);
}

/// Null for a value that cannot be put in words.
function fieldText(key: string, v: unknown, w: Wording): string[] | null {
	if (v === null || v === undefined) return [];
	if (typeof v === 'string') {
		if (key === 'started_at') return instant(v) ? [w.when(v)] : null;
		if (key === 'meal_slot') return [slotText(v, w)];
		if (key === 'activity_type') return [activityText(v, w)];
		return v.trim() ? [v.trim()] : [];
	}
	if (typeof v === 'boolean') {
		return key === 'is_dnf' || key === 'is_estimate' ? [w.m(v ? 'compare.cellYes' : 'compare.cellNo')] : null;
	}
	if (typeof v === 'number') {
		if (key === 'duration_s') return [w.duration(v)];
		if (key === 'distance_m') return [w.distance(v)];
		if (key === 'water_ml') return [`${(v / 1000).toLocaleString(w.locale)} L`];
		if (key === 'calories') return [`${v.toLocaleString(w.locale)} kcal`];
		if (key.endsWith('_mg')) return [`${v.toLocaleString(w.locale)} mg`];
		if (key.endsWith('_g')) return [`${v.toLocaleString(w.locale)} g`];
		return [v.toLocaleString(w.locale)];
	}
	const amounts = key === 'per_serving' ? bag(v) : null;
	if (amounts && Object.keys(amounts).every((k) => AMOUNTS.includes(k))) return amountParts(amounts, w);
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

function modalityText(modality: string, w: Wording): string {
	switch (modality) {
		case 'weight_reps':
		case 'time':
		case 'distance':
		case 'bodyweight_reps':
			return w.m(`gym.routine.modality.${modality}`);
		default:
			return modality;
	}
}

const SET_KEYS = [
	'exercise',
	'reps',
	'weight_kg',
	'duration_s',
	'rpe',
	'set_type',
	'target_reps_min',
	'target_reps_max',
	'target_weight_kg',
	'target_percent_1rm',
	'target_rpe',
	'rest_s',
	'tempo',
	'target_duration_s',
	'target_distance_m',
];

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

interface ShownRoutine {
	sets: ShownSet[];
	notes: Map<string, string>;
	/// What each exercise is measured by, in the order they are done.
	modalities: { exercise: string; modality: string | null }[];
}

/// A routine's exercises as one list of sets, worded as targets.
function readRoutine(v: unknown, w: Wording): ShownRoutine | null {
	if (v === null || v === undefined) return { sets: [], notes: new Map(), modalities: [] };
	if (!Array.isArray(v)) return null;
	const out: ShownRoutine = { sets: [], notes: new Map(), modalities: [] };
	const n = (x: number) => x.toLocaleString(w.locale);
	for (const item of v) {
		const e = bag(item);
		if (!e || !Array.isArray(e.sets)) return null;
		const exercise = text(e.exercise_name) ?? w.m('waiting.fieldOther');
		const notes = text(e.notes);
		if (notes) out.notes.set(exercise, out.notes.has(exercise) ? `${out.notes.get(exercise)}\n${notes}` : notes);
		out.modalities.push({ exercise, modality: text(e.modality) });
		for (const set of e.sets) {
			const s = bag(set);
			if (!s) return null;
			const min = typeof s.target_reps_min === 'number' ? s.target_reps_min : null;
			const max = typeof s.target_reps_max === 'number' && s.target_reps_max !== min ? s.target_reps_max : null;
			const load =
				typeof s.target_weight_kg === 'number'
					? w.weight(s.target_weight_kg)
					: typeof s.target_percent_1rm === 'number'
						? `${n(s.target_percent_1rm)} ${w.m('gym.routine.progression.percentLabel')}`
						: null;
			const parts: string[] = [];
			if (min !== null) {
				const reps = max === null ? n(min) : `${n(min)}–${n(max)}`;
				if (load) parts.push(`${reps} × ${load}`);
				else parts.push(max === null ? w.m('waiting.reps', { count: min }) : `${w.m('gym.routine.targetReps')} ${reps}`);
			} else if (load) parts.push(load);
			if (typeof s.target_duration_s === 'number') parts.push(w.duration(s.target_duration_s));
			if (typeof s.target_distance_m === 'number') parts.push(w.distance(s.target_distance_m));
			if (typeof s.target_rpe === 'number') parts.push(`${w.m('gym.rpe')} ${n(s.target_rpe)}`);
			if (typeof s.rest_s === 'number') parts.push(`${w.m('gym.routine.restLabel')} ${n(s.rest_s)}`);
			const tempo = text(s.tempo);
			if (tempo) parts.push(`${w.m('session.tempo')} ${tempo}`);
			const type = text(s.set_type);
			if (type && type !== 'working') parts.push(setTypeText(type, w));
			out.sets.push({
				exercise,
				text: parts.length ? formatList(parts, 'plain', w.locale) : w.m('waiting.emptySet'),
				// The app stores one rep target with no top; a connected app's has
				// the top equal to it. They are the same set.
				raw: { ...s, exercise, target_reps_max: s.target_reps_max ?? s.target_reps_min },
			});
		}
	}
	return out;
}

function routineLines(before: ShownRoutine, after: ShownRoutine, w: Wording): ChangeText {
	const sets = setLines(before.sets, after.sets, w);
	const lines = [...sets.lines];
	const there = (side: ShownRoutine, exercise: string) => side.sets.some((s) => sameExerciseName(s.exercise, exercise));
	const measured = (side: ShownRoutine, exercise: string) =>
		side.modalities.filter((e) => sameExerciseName(e.exercise, exercise)).flatMap((e) => (e.modality ? [modalityText(e.modality, w)] : []));
	const listed = new Map<string, string>();
	for (const e of before.modalities) {
		const key = normaliseExerciseName(e.exercise);
		if (!listed.has(key)) listed.set(key, e.exercise);
	}
	for (const exercise of listed.values()) {
		const a = measured(before, exercise);
		const b = measured(after, exercise);
		if (!after.modalities.some((e) => sameExerciseName(e.exercise, exercise)) || same(a, b)) continue;
		lines.push({
			label: formatList([exercise, w.m('gym.routine.modality')], 'plain', w.locale),
			before: a,
			after: b,
		});
	}
	for (const exercise of new Set([...before.notes.keys(), ...after.notes.keys()])) {
		const a = before.notes.get(exercise);
		const b = after.notes.get(exercise);
		if (a === b || !there(after, exercise)) continue;
		lines.push({
			label: formatList([exercise, w.m('waiting.fieldNotes')], 'plain', w.locale),
			before: a ? [a] : [],
			after: b ? [b] : [],
		});
	}
	const raw = (side: ShownRoutine) => side.sets.map((s) => s.raw);
	const setsDiffer = !same(raw(before), raw(after));
	const names = (side: ShownRoutine) => side.modalities.map((e) => e.exercise);
	// No set line can show an exercise that has no sets.
	const setlessGone = (side: ShownRoutine, other: ShownRoutine) =>
		names(side).some((e) => !there(side, e) && !names(other).some((o) => sameExerciseName(o, e)));
	return {
		lines,
		partial:
			(setsDiffer && sets.partial) ||
			setlessGone(before, after) ||
			setlessGone(after, before) ||
			(sets.lines.length === 0 && !same(names(before), names(after))) ||
			lines.length === 0,
	};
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

interface ShownFood {
	id: string | null;
	name: string;
	text: string;
	raw: Record<string, unknown>;
}

const FOOD_KEYS = ['id', 'item_name', 'meal_slot', 'quantity', ...AMOUNTS];

function readFoods(v: unknown, w: Wording): ShownFood[] | null {
	if (v === null || v === undefined) return [];
	if (!Array.isArray(v)) return null;
	const out: ShownFood[] = [];
	for (const item of v) {
		const f = bag(item);
		if (!f) return null;
		const parts = amountParts(f, w);
		const amounts = parts.length ? formatList(parts, 'plain', w.locale) : w.m('waiting.emptySet');
		const times = typeof f.quantity === 'number' && f.quantity !== 1 ? f.quantity.toLocaleString(w.locale) : null;
		const shown = times ? `${times} × (${amounts})` : amounts;
		const slot = text(f.meal_slot);
		out.push({
			id: text(f.id),
			name: text(f.item_name) ?? w.m('waiting.fieldOther'),
			text: slot ? formatList([slotText(slot, w), shown], 'plain', w.locale) : shown,
			raw: f,
		});
	}
	return out;
}

/// Foods are matched by id, so a renamed one is one change and not two.
function foodLines(before: ShownFood[], after: ShownFood[], w: Wording): ChangeText {
	const lines: ChangeLine[] = [];
	let partial = [...before, ...after].some((f) =>
		Object.keys(f.raw).some((k) => !FOOD_KEYS.includes(k) && f.raw[k] != null),
	);
	const kept = (f: ShownFood, side: ShownFood[]) => (f.id ? side.find((o) => o.id === f.id) : undefined);
	for (const f of before) {
		const now = kept(f, after);
		if (!now) lines.push({ label: f.name, before: [f.text], after: [] });
		else if (f.name !== now.name) lines.push({ label: f.name, before: [f.name, f.text], after: [now.name, now.text] });
		else if (f.text !== now.text) lines.push({ label: f.name, before: [f.text], after: [now.text] });
		else if (!same(f.raw, now.raw)) partial = true;
	}
	for (const f of after) if (!kept(f, before)) lines.push({ label: f.name, before: [], after: [f.text] });
	const from = before.filter((f) => kept(f, after));
	const to = after.filter((f) => kept(f, before));
	if (from.some((f, i) => f.id !== to[i].id)) {
		lines.push({ label: w.m('waiting.fieldFoodOrder'), before: from.map((f) => f.name), after: to.map((f) => f.name) });
	}
	return { lines, partial: partial || lines.length === 0 };
}

/// The display settings a connected app may ask to change, as the settings
/// pages word them (decisions § 3269). The list is the database's
/// (private.mcp_setting_choices); change_requests.test.ts holds the two together.
export const APP_SETTINGS: Record<string, { label: MessageKey; values: Record<string, MessageKey | { text: string }> }> = {
	default_activity_type: {
		label: 'prefs.defaultActivity',
		values: {
			run: 'activityType.run',
			walk: 'activityType.walk',
			hike: 'activityType.hike',
			cycle: 'activityType.cycle',
			stroller: 'activityType.stroller',
		},
	},
	preferred_unit: { label: 'prefs.distanceUnit', values: { km: 'prefs.kilometres', mi: 'prefs.miles' } },
	units_pace_format: {
		label: 'prefs.paceFormat',
		values: { min_per_km: { text: 'min/km' }, min_per_mi: { text: 'min/mi' }, kph: { text: 'km/h' }, mph: { text: 'mph' } },
	},
	week_start_day: { label: 'prefs.weekStartsOn', values: { monday: 'prefs.monday', sunday: 'prefs.sunday' } },
	weight_unit: { label: 'prefs.weightUnit', values: { kg: 'prefs.kilograms', lbs: 'prefs.pounds' } },
};

const PACE = 'units_pace_format';

/// One line: the setting by its own name, and its value before and after. A
/// setting or a value this build does not know is not put in words.
function settingText(r: ChangeRequest, w: Wording): ChangeText {
	const name = text(r.before.setting);
	const known = name && Object.hasOwn(APP_SETTINGS, name) ? APP_SETTINGS[name] : null;
	if (!known || r.after.setting !== name) return { lines: [], partial: true };
	const say = (of: (typeof APP_SETTINGS)[string], v: unknown): string[] | null => {
		if (v === null || v === undefined) return [w.m('waiting.settingDefault')];
		if (typeof v !== 'string' || !Object.hasOwn(of.values, v)) return null;
		const label = of.values[v];
		return [typeof label === 'string' ? w.m(label) : label.text];
	};
	const from = say(known, r.before.value);
	const to = say(known, r.after.value);
	if (!from || !to || same(from, to)) return { lines: [], partial: true };
	const lines: ChangeLine[] = [{ label: w.m(known.label), before: from, after: to }];
	// The pace format the distance unit takes with it, as the unit picker does.
	if (PACE in r.before || PACE in r.after) {
		const pace = APP_SETTINGS[PACE];
		const was = say(pace, r.before[PACE]);
		const becomes = say(pace, r.after[PACE]);
		if (name !== 'preferred_unit' || !was || !becomes || same(was, becomes)) return { lines, partial: true };
		lines.push({ label: w.m(pace.label), before: was, after: becomes });
	}
	return { lines, partial: r.partial };
}

/// Whether an answer changed a display setting on the server, so the app-wide
/// units and the saved settings are read again at once. Only an approval that
/// was applied and an undo that was made do; a refusal, a stale or expired
/// request and every other kind leave the settings as they were.
export function settingChanged(kind: string, press: 'approve' | 'refuse' | 'undo', answer: unknown): boolean {
	if (kind !== 'setting') return false;
	return press === 'approve' ? answer === 'applied' : press === 'undo' && answer === 'undone';
}

/// What a waiting or applied edit changes. What it leaves alone is left out,
/// but for a field of a run the app asked to set to what it already is.
export function changeText(r: ChangeRequest, w: Wording): ChangeText {
	if (r.kind === 'setting') return settingText(r, w);
	const lines: ChangeLine[] = [];
	let partial = r.partial;
	const keys = [...new Set([...FIELD_ORDER, ...Object.keys(r.before), ...Object.keys(r.after)])];
	for (const key of keys) {
		const from = r.before[key];
		const to = r.after[key];
		if (same(from, to)) {
			// A run request keeps a title or note the app sent although it matches
			// (decisions § 3248), so the runner is shown it and told it stays.
			const kept = r.kind === 'run' && Object.hasOwn(r.after, key) ? fieldText(key, from, w) : null;
			if (kept) lines.push({ label: w.m(FIELDS[key] ?? 'waiting.fieldOther'), before: kept, after: [w.m('waiting.noChange')] });
			continue;
		}
		if (key === 'sets') {
			const a = readSets(from, w);
			const b = readSets(to, w);
			const sets = a && b ? setLines(a, b, w) : { lines: [], partial: true };
			lines.push(...sets.lines);
			partial ||= sets.partial;
			continue;
		}
		if (key === 'exercises') {
			const a = readRoutine(from, w);
			const b = readRoutine(to, w);
			const routine = a && b ? routineLines(a, b, w) : { lines: [], partial: true };
			lines.push(...routine.lines);
			partial ||= routine.partial;
			continue;
		}
		if (key === 'foods') {
			const a = readFoods(from, w);
			const b = readFoods(to, w);
			const foods = a && b ? foodLines(a, b, w) : { lines: [], partial: true };
			lines.push(...foods.lines);
			partial ||= foods.partial;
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
		else if (value.length > 0) {
			facts.push({ label: w.m(FIELDS[key] ?? 'waiting.fieldOther'), value: formatList(value, 'plain', w.locale) });
		}
	}
	return { facts, partial };
}

export type PlanEnding = 'completed' | 'abandoned';

/// What a request to end a plan says: the plan's two days and how it would
/// end. `ending` is null when the row does not say, and then there is nothing
/// to approve: the page offers only Refuse.
export interface PlanEndText {
	start: string | null;
	end: string | null;
	ending: PlanEnding | null;
}

export function planEndText(r: ChangeRequest): PlanEndText {
	const status = r.after.status;
	return {
		start: localDay(r.before.start_date),
		end: localDay(r.before.end_date),
		ending: r.kind === 'training_plan' && r.action === 'end' && (status === 'completed' || status === 'abandoned') ? status : null,
	};
}

/// Whether Approve is offered. Ending a plan cannot be undone, so it is only
/// offered when the page can say how the plan would end.
export function canApprove(r: ChangeRequest): boolean {
	return r.action !== 'end' || planEndText(r).ending !== null;
}

type Said = { key: MessageKey; tone: 'success' | 'info' | 'error' };

const APPLIED: Record<ChangeAction, Said> = {
	edit: { key: 'waiting.applied', tone: 'success' },
	delete: { key: 'waiting.appliedDelete', tone: 'success' },
	end: { key: 'waiting.appliedEnd', tone: 'success' },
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
