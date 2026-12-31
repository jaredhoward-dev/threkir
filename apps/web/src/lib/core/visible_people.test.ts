// Who data.ts links or lists when a block stands between a runner and the
// viewer (decisions § 3643), run for real over a fake PostgREST:
//   npx tsx --test src/lib/core/visible_people.test.ts
//
// The fake keeps the blocks and answers `visible_people` the way the database
// does, for whoever is signed in, so each direction is asked for by name.

import { registerHooks } from 'node:module';
import { beforeEach, test } from 'node:test';
import assert from 'node:assert/strict';
import { createClient } from '@supabase/supabase-js';

const db = {
	viewer: 'ann-id',
	profiles: [] as { id: string; handle: string }[],
	blocks: [] as [blocker: string, blocked: string][],
	refuse: false,
	asked: [] as string[][],
	paths: [] as string[],
};

const inList = (value: string) => [...value.replace('in.', '').matchAll(/[\w-]+/g)].map((m) => m[0]);

async function answer(input: string | URL | Request, init?: RequestInit): Promise<Response> {
	const url = new URL(input instanceof Request ? input.url : String(input));
	db.paths.push(url.pathname);
	if (url.pathname.endsWith('/rpc/visible_people')) {
		if (db.refuse) return Response.json({ message: 'boom', code: 'XX000' }, { status: 500 });
		const { p_user_ids: ids } = JSON.parse(String(init?.body)) as { p_user_ids: string[] };
		db.asked.push(ids);
		const blocked = (id: string) =>
			db.blocks.some(([a, b]) => (a === db.viewer && b === id) || (a === id && b === db.viewer));
		return Response.json(
			db.profiles.filter((p) => ids.includes(p.id) && !blocked(p.id)).map((p) => ({ user_id: p.id })),
		);
	}
	if (url.pathname.endsWith('/user_profiles')) {
		const handles = inList(url.searchParams.get('handle') ?? '');
		return Response.json(db.profiles.filter((p) => handles.includes(p.handle)));
	}
	throw new Error(`unexpected read of ${url.pathname}`);
}

(globalThis as Record<string, unknown>).__visiblePeople = createClient('http://postgrest.test', 'anon-key', {
	auth: { persistSession: false, autoRefreshToken: false },
	global: { fetch: answer },
});

registerHooks({
	resolve(specifier, context, next) {
		const stubbed =
			specifier.startsWith('$app/') || /(^|\/)supabase(\.ts)?$/.test(specifier) || /\.svelte(\.ts)?$/.test(specifier);
		return stubbed ? { url: 'stub:visible-people', format: 'module', shortCircuit: true } : next(specifier, context);
	},
	load(url, context, next) {
		if (url !== 'stub:visible-people') return next(url, context);
		return {
			format: 'module',
			shortCircuit: true,
			source: `
				export const supabase = globalThis.__visiblePeople;
				export const auth = { user: { id: 'ann-id' } };
				export const browser = false;
				export const m = (key) => key;
			`,
		};
	},
});

const { resolveMentionHandles } = await import('./data.ts');

beforeEach(() => {
	db.viewer = 'ann-id';
	db.profiles = [
		{ id: 'ann-id', handle: 'ann' },
		{ id: 'bea-id', handle: 'bea' },
		{ id: 'cal-id', handle: 'cal' },
	];
	db.blocks = [['ann-id', 'bea-id']];
	db.refuse = false;
	db.asked = [];
	db.paths = [];
});

test('the runner who was blocked sees the blocker\'s handle as plain text, like one nobody has', async () => {
	db.viewer = 'bea-id';
	const links = await resolveMentionHandles(['ann', 'nobody', 'Cal']);
	assert.deepEqual([...links], [['cal', 'cal-id']]);
	assert.equal(links.has('ann'), links.has('nobody'));
});

test('the runner who blocked sees the blocked runner\'s handle as plain text', async () => {
	assert.deepEqual([...(await resolveMentionHandles(['bea', 'cal']))], [['cal', 'cal-id']]);
});

test('a runner outside the block has both handles linked', async () => {
	db.viewer = 'cal-id';
	const links = await resolveMentionHandles(['ann', 'bea']);
	assert.deepEqual([...links].sort(), [['ann', 'ann-id'], ['bea', 'bea-id']]);
});

test('no handle is linked when the blocks cannot be checked', async (t) => {
	t.mock.method(console, 'error', () => {});
	db.refuse = true;
	assert.equal((await resolveMentionHandles(['cal'])).size, 0);
	assert.ok(db.paths.some((p) => p.endsWith('/rpc/visible_people')));
});

test('nothing is asked about people when no handle names one', async () => {
	assert.equal((await resolveMentionHandles(['nobody'])).size, 0);
	assert.deepEqual(db.asked, []);
});
