/// A page reads its address again when the address changes (decisions § 3428).
/// SvelteKit keeps a page component mounted when only an address parameter
/// changes (a bell link, Back held down to skip the list between two items),
/// so a page that reads its parameter once, on mount, shows the previous item
/// under the new address.
///
/// This parses every `+page.svelte` under a `[param]` directory and fails one
/// whose `onMount`, or a function it calls, or a plain top-level declaration,
/// reads the address, unless
///   - a `+layout.svelte` above it keys its children on every parameter, or
///   - an `$effect` that reads the address calls the same loader.
/// The address is `page.params.x`, a page's `data` when its `+page.ts` reads
/// `params`, and anything `$derived` from either.
///
/// `ONCE` holds the pages that may load once, each with the reason. `OWED`
/// holds pages known to be affected and not fixed. An entry in either for a
/// page the scan no longer finds fails too.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { existsSync, readFileSync, readdirSync } from 'node:fs';
import { dirname, relative, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import { parse } from 'svelte/compiler';

import { stripComments } from './core/strip_comments.ts';

const ROUTES = resolve(dirname(fileURLToPath(import.meta.url)), '../routes');

const SHARED =
	'everything it shows follows the address; the onMount only counts the view, so a second one reached in the app goes uncounted';
const INVITE = 'an invite is opened from outside the app or through sign-in, never from another invite';

const ONCE: Record<string, string> = {
	'challenges/join/[token]': INVITE,
	'clubs/join/[token]': INVITE,
	'coaching/accept/[token]': INVITE,
	'live/[id]': 'its one link in the app is on /share/run, which is itself only opened from outside',
	'recap/[year]': 'the app links to the current year only',
	'recap/[year]/[month]': 'nothing in the app links to a month; the phone opens it in the browser',
	'share/challenge/[id]':
		'as SHARED, except that a failed Join would stay on screen; the app links to one only from its own challenge and Your shares',
	'share/plan/[id]': SHARED,
	'share/profile/[id]': SHARED,
	'share/route/[id]': 'nothing in the app links to a /share address, so a second one is always a fresh page load',
	'share/session/[id]': SHARED,
	'share/workout/[id]': SHARED,
};

const OWED: Record<string, string> = {};

type Node = { type: string; [key: string]: unknown };

function isNode(value: unknown): value is Node {
	return typeof value === 'object' && value !== null && typeof (value as Node).type === 'string';
}

function walk(node: unknown, visit: (n: Node) => void): void {
	if (Array.isArray(node)) {
		for (const child of node) walk(child, visit);
		return;
	}
	if (!isNode(node)) return;
	visit(node);
	for (const value of Object.values(node)) if (typeof value === 'object') walk(value, visit);
}

function isCall(node: unknown, name: string): boolean {
	if (!isNode(node) || node.type !== 'CallExpression') return false;
	const callee = node.callee as Node;
	if (callee.type === 'Identifier') return callee.name === name;
	return callee.type === 'MemberExpression' && (callee.object as Node).name === name;
}

function identifiers(node: unknown): Set<string> {
	const out = new Set<string>();
	walk(node, (n) => {
		if (n.type === 'MemberExpression' && !n.computed) (n.property as Node).skip = true;
		if (n.type === 'Property' && !n.computed && !n.shorthand) (n.key as Node).skip = true;
		if (n.type === 'Identifier' && !n.skip) out.add(n.name as string);
	});
	return out;
}

/// A declaration that hands a function on (`smartBack(() => …)`) reads the
/// address when that function runs, not when the page mounts.
function holdsFunction(node: unknown): boolean {
	let found = false;
	walk(node, (n) => {
		if (n.type === 'ArrowFunctionExpression' || n.type === 'FunctionExpression') found = true;
	});
	return found;
}

function readsParams(node: unknown): boolean {
	let found = false;
	walk(node, (n) => {
		if (n.type !== 'MemberExpression') return;
		if ((n.object as Node).name === 'page' && (n.property as Node).name === 'params') found = true;
	});
	return found;
}

/// Whether a page's script loads from its address once and never again.
export function loadsOnce(source: string, loadReadsParams: boolean): boolean {
	const script = parse(source, { modern: true }).instance;
	if (!script) return false;
	const body = (script.content as unknown as { body: Node[] }).body;

	const address = new Set<string>();
	const functions = new Map<string, Node>();
	const plain: Node[] = [];
	const derived: { name: string; init: Node }[] = [];
	const mounts: Node[] = [];
	const effects: Node[] = [];

	for (const statement of body) {
		if (statement.type === 'FunctionDeclaration') {
			functions.set((statement.id as Node).name as string, statement);
		} else if (statement.type === 'VariableDeclaration') {
			for (const { id, init } of statement.declarations as { id: Node; init: Node | null }[]) {
				if (!init) continue;
				if (isCall(init, '$props')) {
					for (const p of (id.properties ?? []) as { key?: Node; value?: Node }[]) {
						if (loadReadsParams && p.key?.name === 'data') address.add(p.value?.name as string);
					}
				} else if (isCall(init, '$derived')) {
					if (id.name) derived.push({ name: id.name as string, init });
				} else if (init.type === 'ArrowFunctionExpression' || init.type === 'FunctionExpression') {
					functions.set(id.name as string, init);
				} else {
					plain.push(init);
				}
			}
		} else if (statement.type === 'ExpressionStatement') {
			const call = statement.expression as Node;
			if (isCall(call, 'onMount')) mounts.push(call);
			else if (isCall(call, '$effect')) effects.push(call);
		}
	}

	const reads = (node: unknown) =>
		readsParams(node) || [...identifiers(node)].some((name) => address.has(name));
	for (let grew = true; grew; ) {
		grew = false;
		for (const { name, init } of derived) {
			if (address.has(name) || !reads(init)) continue;
			address.add(name);
			grew = true;
		}
	}

	const reached = (from: Node): Set<string> => {
		const out = new Set<string>();
		const queue: Node[] = [from];
		for (let next = queue.pop(); next; next = queue.pop()) {
			for (const name of identifiers(next)) {
				const fn = functions.get(name);
				if (!fn || out.has(name)) continue;
				out.add(name);
				queue.push(fn);
			}
		}
		return out;
	};

	if (plain.some((init) => !holdsFunction(init) && reads(init))) return true;
	const followed = new Set<string>();
	for (const effect of effects) if (reads(effect)) for (const name of reached(effect)) followed.add(name);
	return mounts.some((mount) => {
		if (reads(mount)) return true;
		return [...reached(mount)].some((name) => reads(functions.get(name)) && !followed.has(name));
	});
}

function keyedOn(layout: string): string[] {
	const key = /\{#key ([^\n]*)\}\s*\{@render children\(\)\}/.exec(layout)?.[1] ?? '';
	return [...key.matchAll(/page\.params\.(\w+)/g)].map(([, name]) => name);
}

function params(route: string): string[] {
	return [...route.matchAll(/\[+(?:\.\.\.)?(\w+)/g)].map(([, name]) => name);
}

function keyedAbove(route: string): boolean {
	const segments = route.split('/');
	return segments.some((_, i) => {
		const file = resolve(ROUTES, ...segments.slice(0, i + 1), '+layout.svelte');
		if (!existsSync(file)) return false;
		const on = keyedOn(stripComments(readFileSync(file, 'utf-8')));
		return params(route).every((name) => on.includes(name));
	});
}

const pages = readdirSync(ROUTES, { recursive: true, withFileTypes: true })
	.filter((entry) => entry.name === '+page.svelte')
	.map((entry) => relative(ROUTES, entry.parentPath))
	.filter((route) => params(route).length > 0)
	.sort();

function pageLoadsOnce(route: string): boolean {
	const load = resolve(ROUTES, route, '+page.ts');
	const readsAddress = existsSync(load) && /\bparams\b/.test(stripComments(readFileSync(load, 'utf-8')));
	return loadsOnce(readFileSync(resolve(ROUTES, route, '+page.svelte'), 'utf-8'), readsAddress);
}

test('a page that reads its address on mount is keyed on it or follows it', () => {
	assert.ok(pages.length > 40, `only ${pages.length} pages found`);
	const found = pages.filter((route) => pageLoadsOnce(route) && !keyedAbove(route));
	const listed = [...Object.keys(ONCE), ...Object.keys(OWED)].sort();
	assert.deepEqual(
		found.filter((route) => !listed.includes(route)),
		[],
		'these read their address once and keep the previous item when only the address changes: add a keyed +layout.svelte (conventions.md § Web page reads)',
	);
	assert.deepEqual(
		listed.filter((route) => !found.includes(route)),
		[],
		'these are listed and no longer load once: take them out of the list',
	);
});

test('the pages that need the keyed layout have it', () => {
	const KEYED = [
		'clubs/[slug]',
		'clubs/[slug]/events/[id]',
		'coaching/athletes/[id]',
		'events/[id]',
		'fundraisers/[id]',
		'gym/[id]',
		'gym/routines/[id]',
		'gym/routines/[id]/edit',
		'gym/routines/library/[id]',
		'gym/session/[routineId]',
		'live/event/[id]/[instance]',
		'nutrition/[date]/[slot]',
		'nutrition/plans/[id]',
		'plans/[id]/workouts/[wid]',
		'plans/library/[id]',
		'routes/[id]',
		'runs/[id]',
		'sessions/[id]',
		'share/event/[id]/results',
	];
	assert.deepEqual(KEYED.filter((route) => !keyedAbove(route)), []);
	assert.deepEqual(KEYED.filter((route) => !pageLoadsOnce(route) && route !== 'events/[id]'), []);
});

test('the scan tells a page that loads once from one that follows', () => {
	const page = (script: string) => `<script lang="ts">\n${script}\n</script>`;
	const id = `const id = $derived(page.params.id ?? '');`;
	const once = (script: string, data = false) => loadsOnce(page(script), data);

	assert.equal(once(`${id} async function load() { await read(id); } onMount(load);`), true);
	assert.equal(once(`${id} onMount(async () => { await read(id); });`), true);
	assert.equal(once(`${id} const load = async () => read(id); onMount(async () => { await load(); });`), true);
	assert.equal(once(`${id} const key = $derived('x' + id); onMount(() => read(key));`), true);
	assert.equal(once(`const id = page.params.id ?? '';`), true);
	assert.equal(once(`let { data } = $props(); onMount(() => read(data.id));`, true), true);
	assert.equal(once(`let { data: own } = $props(); onMount(() => read(own.id));`, true), true);

	assert.equal(once(`${id} const back = smartBack((from) => from === id);`), false);
	assert.equal(once(`let { data } = $props(); onMount(() => read(data.id));`), false);
	assert.equal(once(`${id} onMount(() => read(other.id));`), false);
	assert.equal(once(`${id} async function load() { await read(id); } $effect(() => { void id; load(); });`), false);
	assert.equal(
		once(`${id} let done = $state(null); async function load() { await read(id); }
			$effect(() => { if (done !== id) void load(); }); onMount(async () => { await load(); });`),
		false,
	);
	assert.equal(
		once(`${id} async function load() { await read(id); }
			$effect(() => { if (signedIn) void load(); }); onMount(load);`),
		true,
	);
	assert.equal(
		once(`${id} let total = $state(0); async function load() { await read(id); }
			$effect(() => { total = sum(id); }); onMount(load);`),
		true,
	);
});

/// A remount leaves the old page's requests out, and one that ends by moving
/// the browser would take the reader off the page they went to
/// (decisions § 3443).
test('a request the old page left out does not move the new one', () => {
	const MOVES: [route: string, fn: string, move: RegExp][] = [
		['routes/[id]', 'confirmDelete', /goto\(/],
		['fundraisers/[id]', 'submitDonation', /window\.location\.href = /],
		['plans/[id]', 'doRestartPlan', /goto\(/],
		['plans/library/[id]', 'clone', /goto\(/],
		['gym/routines/library/[id]', 'adopt', /goto\(/],
	];
	for (const [route, fn, move] of MOVES) {
		const source = stripComments(readFileSync(resolve(ROUTES, route, '+page.svelte'), 'utf-8'));
		const body = source.slice(source.indexOf(`async function ${fn}(`)).split('\n\t}\n')[0];
		const at = body.search(move);
		assert.ok(at > 0, `${route}: ${fn} no longer moves the browser`);
		assert.match(
			body.slice(body.lastIndexOf('await ', body.lastIndexOf('\n', at)), at),
			/lifetime\.aborted/,
			`${route}: ${fn} must check it is still open after its request and before it moves`,
		);
	}
});
