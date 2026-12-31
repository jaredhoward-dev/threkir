import { afterEach, test } from 'node:test';
import assert from 'node:assert/strict';
import { existsSync, readFileSync, readdirSync } from 'node:fs';
import { resolve } from 'node:path';

import type { SharedLookupState } from './share_lookup_result';

// Every share lookup, run against a backend that is down, that has no such
// row, and that holds the row back. The set is read from the directory and the
// share-page routes, so a new lookup is asked the same questions the day it is
// added: one that answers "not found" for an outage fails here before a
// crawler keeps the 404 (decisions § 3646).

(globalThis as Record<string, unknown>).__SPA_SHELL_HTML__ =
	'<!DOCTYPE html><html><head><title>Threkir</title></head><body><div id="svelte"></div></body></html>';

const ID = '11111111-1111-4111-8111-111111111111';
const CONFIG = { supabaseUrl: 'https://stub.supabase.co', supabaseAnonKey: 'anon' };
const dir = import.meta.dirname;
const routes = resolve(dir, '../../routes');

const surfaces = readdirSync(dir)
	.map((f) => f.match(/^share_([a-z]+)_lookup\.ts$/)?.[1])
	.filter((s): s is string => s !== undefined)
	.sort();

const keyOf = (surface: string) =>
	surface === 'course' ? 'us-va/p/lake-loop' : surface === 'club' ? 'river-runners' : ID;
const pagePath = (surface: string) =>
	surface === 'recap' ? `/recap/share/${ID}` : `/share/${surface}/${keyOf(surface)}`;

type Lookup = (key: string, config: typeof CONFIG) => Promise<SharedLookupState>;

async function lookupOf(surface: string): Promise<Lookup> {
	const mod = (await import(`./share_${surface}_lookup.ts`)) as Record<string, unknown>;
	const fn = mod[`lookupShared${surface[0].toUpperCase()}${surface.slice(1)}`];
	assert.equal(typeof fn, 'function', `share_${surface}_lookup.ts exports no lookupShared*`);
	return fn as Lookup;
}

interface Answer {
	statusCode: number;
	headers: Record<string, string>;
	body: string;
}

async function serve(surface: string, rawPath: string): Promise<Answer> {
	const own = resolve(dir, `../../../lambda/share-${surface}/src/index.ts`);
	const mod = (await import(
		existsSync(own) ? own : resolve(dir, '../../../lambda/share-entity/src/index.ts')
	)) as { handler: (event: unknown) => Promise<Answer> };
	process.env.PUBLIC_SUPABASE_URL = CONFIG.supabaseUrl;
	process.env.PUBLIC_SUPABASE_ANON_KEY = CONFIG.supabaseAnonKey;
	return mod.handler({ rawPath, headers: {}, requestContext: { http: { method: 'GET' } } });
}

const realFetch = globalThis.fetch;
const realError = console.error;
afterEach(() => {
	globalThis.fetch = realFetch;
	console.error = realError;
	delete process.env.PUBLIC_SUPABASE_URL;
	delete process.env.PUBLIC_SUPABASE_ANON_KEY;
});

function backend(answer: () => Response) {
	console.error = () => {};
	globalThis.fetch = (async () => answer()) as typeof fetch;
}
const json = (body: unknown, status = 200) =>
	new Response(JSON.stringify(body), { status, headers: { 'content-type': 'application/json' } });

const DOWN: [string, () => Response][] = [
	['answers an error', () => json({ message: 'down' }, 500)],
	[
		'does not answer in time',
		() => {
			// An abort, because postgrest-js tries a plain network error again
			// for seven seconds before it reports it.
			throw Object.assign(new Error('timed out'), { name: 'AbortError' });
		},
	],
];
/// What PostgREST and an RPC each say for "no such row".
const NOTHING: [string, () => Response][] = [
	['no rows', () => json([])],
	['null', () => json(null)],
];

test('the lookups under test are the ones the share pages use', () => {
	const pages = readdirSync(resolve(routes, 'share'), { withFileTypes: true })
		.filter((e) => e.isDirectory())
		.map((e) => e.name);
	assert.deepEqual([...pages, 'recap'].sort(), surfaces);
});

for (const surface of surfaces) {
	test(`${surface}: a failed read is unread, and no row is not`, async () => {
		const lookup = await lookupOf(surface);
		for (const [how, answer] of DOWN) {
			backend(answer);
			assert.equal((await lookup(keyOf(surface), CONFIG)).unread, true, `backend ${how}`);
		}
		for (const [how, answer] of NOTHING) {
			backend(answer);
			assert.equal((await lookup(keyOf(surface), CONFIG)).unread, false, `backend says ${how}`);
		}
	});

	test(`${surface}: the Lambda answers an outage with a 503 nothing keeps`, async () => {
		for (const [how, answer] of DOWN) {
			backend(answer);
			const page = await serve(surface, pagePath(surface));
			assert.equal(page.statusCode, 503, how);
			assert.equal(page.headers['cache-control'], 'no-store', how);
			assert.doesNotMatch(page.body, /noindex|not found/i, how);
			assert.match(page.body, /id="svelte"/, 'the app must load and ask again');
		}
		if (!existsSync(resolve(routes, `og/${surface}`))) return;
		backend(DOWN[0][1]);
		const image = await serve(surface, `/og/${surface}/${ID}.png`);
		assert.equal(image.statusCode, 200);
		assert.equal(image.headers['content-type'], 'image/png');
		assert.equal(image.headers['cache-control'], 'no-store');
	});
}

test('challenge: a board that could not be read is unread, not a challenge nobody joined', async () => {
	const row = { id: ID, title: 'Winter 100', scope: 'individual', is_public: true };
	console.error = () => {};
	globalThis.fetch = (async (input: RequestInfo | URL) =>
		String(input instanceof Request ? input.url : input).includes('challenge_leaderboard')
			? json({ message: 'down' }, 500)
			: json([row])) as typeof fetch;
	const lookup = await lookupOf('challenge');
	assert.equal((await lookup(ID, CONFIG)).unread, true);
});

/// A row PostgREST should have held back but did not, for the lookups that
/// check again. The rest read a view or an RPC that never returns one, so
/// their private row is already `no rows` above.
const HELD_BACK: Record<string, unknown> = {
	club: { id: ID, slug: 'river-runners', name: 'Secret', is_public: false },
	event: { id: ID, club_id: ID, title: 'Secret', clubs: { name: 'Secret', is_public: false } },
	challenge: { id: ID, title: 'Secret', is_public: false },
};

test('a private row answers exactly what a row that never existed answers', async () => {
	for (const [surface, row] of Object.entries(HELD_BACK)) {
		backend(() => json([]));
		const never = await serve(surface, pagePath(surface));
		assert.equal(never.statusCode, 404, surface);
		backend(() => json([row]));
		assert.deepEqual(await serve(surface, pagePath(surface)), never, surface);
	}
});

test('every share page shows the unread card, never "not found", for a failed read', () => {
	for (const surface of surfaces) {
		// The route page reads the route again itself and has its own Retry.
		if (surface === 'route') continue;
		const base = surface === 'recap' ? resolve(routes, 'recap/share') : resolve(routes, 'share', surface);
		const file = (name: string) => {
			const hit = readdirSync(base, { recursive: true }).find((f) => String(f).endsWith(name));
			return readFileSync(resolve(base, String(hit)), 'utf8');
		};
		assert.match(file('+page.ts'), /\bunread\b/, `${surface}: load() drops unread`);
		assert.match(
			file('+page.svelte'),
			/data\.unread\}\s*<ShareUnread \/>\s*\{:else/,
			`${surface}: the page never shows <ShareUnread /> ahead of its not-found card`,
		);
	}
});
