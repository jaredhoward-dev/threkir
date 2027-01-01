/// The unfinished-session card and a workout's own page end a session that this
/// tab may still keep for a reload (decisions § 3658). `data.ts` cannot be
/// imported under tsx, so it is bundled here, with what these calls do not use
/// left empty.
import { before, beforeEach, test } from 'node:test';
import assert from 'node:assert/strict';
import { resolve } from 'node:path';
import { build } from 'esbuild';
import { draftMetadata } from '../gym/gym_session_draft';
import type { RoutineStep } from '../gym/gym_routine';
import type { GymWorkout } from './data';

const HERE = import.meta.dirname;
const KEPT = 'gym_first_save_me_r';
const DRAFT = { gym_session_draft: { v: 1, results: [] } };

const REAL: Record<string, string> = {
	data: '.',
	schema: '.',
	supabase_error: '.',
	browser_storage: '.',
	list_freshness: '.',
	race_session_ask: '../races',
	gym_session_draft: '../gym',
	gym_workout_save: '../gym',
	gym_workout_merge: '../gym',
	gym_prs: '../gym',
	exercise_fold_table: '../gym',
	pending_first_save: '../gym',
};

type Answer = { data?: unknown; error?: { code: string; message: string } | null };
let account: (name: string, params: Record<string, unknown>) => Answer;
const data = new Map<string, string>();
const tab = {
	getItem: (k: string) => data.get(k) ?? null,
	setItem: (k: string, v: string) => void data.set(k, v),
	removeItem: (k: string) => void data.delete(k),
	key: (i: number) => [...data.keys()][i] ?? null,
	get length() {
		return data.size;
	},
};

let api: {
	discardGymDraft(id: string, choice: string): Promise<unknown>;
	closeGymDraft(draft: GymWorkout): Promise<void>;
	deleteGymWorkout(id: string): Promise<unknown>;
};

before(async () => {
	Object.defineProperty(globalThis, 'sessionStorage', { value: tab, configurable: true });
	Object.assign(globalThis, {
		__cardTest: {
			supabase: {
				rpc: async (name: string, params: Record<string, unknown>) => ({ error: null, ...account(name, params) }),
				from: () => ({ delete: () => ({ eq: async () => ({ error: null, ...account('delete', {}) }) }) }),
			},
			auth: { user: { id: 'me' } },
			deleteItem: async (_kind: string, _id: string, _choice: string, remove: () => Promise<void>) => {
				await remove();
				return 'deleted';
			},
		},
	});
	const GIVEN: [RegExp, string][] = [
		[/(^|\/)supabase(\.ts)?$/, 'supabase'],
		[/(^|\/)auth\.svelte(\.ts)?$/, 'auth'],
		[/(^|\/)recently_deleted_api(\.ts)?$/, 'deleteItem'],
	];
	const built = await build({
		stdin: { contents: "export { discardGymDraft, closeGymDraft, deleteGymWorkout } from './data.ts';", resolveDir: HERE },
		bundle: true,
		format: 'esm',
		write: false,
		logLevel: 'silent',
		tsconfigRaw: {},
		plugins: [
			{
				name: 'only-the-gym',
				setup(b) {
					b.onResolve({ filter: /.*/ }, ({ path, kind }) => {
						if (kind === 'entry-point') return;
						for (const [filter, name] of GIVEN) if (filter.test(path)) return { path: name, namespace: 'given' };
						const real = path.split('/').at(-1)!.replace(/\.ts$/, '');
						if (real in REAL) return { path: resolve(HERE, REAL[real], `${real}.ts`) };
						return { path: 'empty', namespace: 'empty' };
					});
					b.onLoad({ filter: /.*/, namespace: 'given' }, ({ path }) => ({
						contents: `module.exports = { ${path}: globalThis.__cardTest.${path} };`,
					}));
					b.onLoad({ filter: /.*/, namespace: 'empty' }, () => ({
						contents: `const empty = new Proxy(class {}, { get: (_, key) => (key === '__esModule' || typeof key === 'symbol' ? undefined : empty), apply: () => empty, construct: () => ({}) });
							module.exports = empty;`,
					}));
				},
			},
		],
	});
	api = await import(`data:text/javascript;base64,${Buffer.from(built.outputFiles[0].contents).toString('base64')}`);
});

const row = (metadata: object) => ({ id: 'w', title: 'Legs', notes: null, is_public: false, duration_s: 60, started_at: 's', last_modified_at: 'v1', metadata });
const stored = (metadata: object, status = 'changed'): Answer => ({ data: { status, workout: row(metadata), sets: [], landed: [] } });

const step = {
	exerciseName: 'Squat',
	exerciseKey: 'squat',
	position: 0,
	supersetGroup: null,
	supersetOrder: null,
	setIndex: 0,
	setType: 'working',
	targetRepsMin: 5,
	targetRepsMax: null,
	targetWeightKg: 60,
	targetPercent1rm: null,
	targetRpe: null,
	restS: null,
	targetDurationS: null,
	targetDistanceM: null,
} satisfies RoutineStep;

beforeEach(() => {
	data.clear();
	const metadata = draftMetadata('r', [step], [], 0, '2026-12-31T10:00:00Z');
	const created = [{ row: { metadata }, sets: [], at: 'v1' }];
	for (const [key, id] of [[KEPT, 'w'], ['gym_first_save_me_other', 'w2']]) {
		data.set(key, JSON.stringify({ id, title: 'Legs', duration_s: 60, metadata, created }));
	}
});

test('Discard drops the copy this tab kept of that session, and no other', async () => {
	account = (name) => (name === 'save_gym_workout_edit' ? stored(DRAFT) : { data: 'deleted' });
	await api.discardGymDraft('w', 'unasked');
	assert.deepEqual([...data.keys()], ['gym_first_save_me_other']);
});

test('one found finished elsewhere is dropped too, and one that could not be discarded stays', async () => {
	account = () => ({ error: { code: '500', message: 'down' } });
	await assert.rejects(api.discardGymDraft('w', 'unasked'));
	assert.ok(data.has(KEPT));
	account = () => stored({});
	await assert.rejects(api.discardGymDraft('w', 'unasked'));
	assert.ok(!data.has(KEPT));
});

test('Save as is drops it, once saved', async () => {
	account = () => ({ error: { code: '500', message: 'down' } });
	await assert.rejects(api.closeGymDraft(row(DRAFT) as unknown as GymWorkout));
	assert.ok(data.has(KEPT));
	account = (_name, params) => (params.p_sets === null && !params.p_save_id ? stored(DRAFT) : stored({}, 'saved'));
	await api.closeGymDraft(row(DRAFT) as unknown as GymWorkout);
	assert.deepEqual([...data.keys()], ['gym_first_save_me_other']);
});

test('deleting the workout drops it', async () => {
	account = () => ({});
	await api.deleteGymWorkout('w');
	assert.deepEqual([...data.keys()], ['gym_first_save_me_other']);
});
