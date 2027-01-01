import { afterEach, beforeEach, test } from 'node:test';
import { strict as assert } from 'node:assert';
import { registerHooks } from 'node:module';

let entries: string[];
let at: number;
let rewrites = 0;
/** The page on screen, which trails the address until the next one has loaded. */
const shown = { url: { pathname: '' }, state: {} };
const goto = async (href: string, options: object) => {
	assert.deepEqual(options, { replace: true, reset: false, state: shown.state });
	entries[at] = href;
	rewrites++;
};
Object.assign(globalThis, { __stepBackPage: shown, __stepBackGoto: goto });
registerHooks({
	resolve(specifier, context, nextResolve) {
		const stub = { '$app/state': 'page = globalThis.__stepBackPage', '$app/navigation': 'goto = globalThis.__stepBackGoto' }[specifier];
		if (!stub) return nextResolve(specifier, context);
		return { url: `data:text/javascript,export const ${stub};`, shortCircuit: true };
	},
});
const { backUntil, closeEntry, leavePage } = await import('./step_back.ts');

function open(list: string[], index: number) {
	entries = list;
	at = index;
	shown.url.pathname = location.pathname;
}
const real = { history: globalThis.history, location: globalThis.location, add: globalThis.addEventListener, remove: globalThis.removeEventListener };
let listeners: Set<() => void>;

function stub(name: string, value: unknown) {
	Object.defineProperty(globalThis, name, { value, configurable: true, writable: true });
}

beforeEach(() => {
	listeners = new Set();
	stub('location', {
		get pathname() { return entries[at].split(/[?#]/)[0]; },
		get search() { return new URL(entries[at], 'http://localhost').search; },
	});
	stub('history', {
		go(n: number) {
			setTimeout(() => {
				if (at + n < 0) return;
				at += n;
				for (const l of [...listeners]) l();
			});
		},
	});
	stub('addEventListener', (_: string, l: () => void) => listeners.add(l));
	stub('removeEventListener', (_: string, l: () => void) => listeners.delete(l));
});
afterEach(() => {
	stub('history', real.history);
	stub('location', real.location);
	stub('addEventListener', real.add);
	stub('removeEventListener', real.remove);
});

/** A walk listens from the press until its last step, however slow the steps are. */
async function settle() {
	while (listeners.size > 0) await new Promise((r) => setTimeout(r));
}

test('leavePage passes every entry of the page and stops at the one before', async () => {
	open(['/a', '/runs', '/runs/1', '/runs/1#main-content', '/runs/1?x=1#b'], 4);
	leavePage();
	await settle();
	assert.equal(entries[at], '/runs');
	assert.equal(listeners.size, 0);
});

test('a second press joins the first rather than going further', async () => {
	open(['/a', '/b', '/runs', '/runs/1', '/runs/1#main-content'], 4);
	leavePage();
	leavePage();
	await settle();
	assert.equal(entries[at], '/runs');
});

test('a press on a page the address has already left is ignored, and the next page goes back at once', async () => {
	open(['/a', '/runs', '/runs/1'], 2);
	leavePage();
	await settle();
	leavePage();
	await settle();
	assert.equal(entries[at], '/runs');
	shown.url.pathname = '/runs';
	leavePage();
	await settle();
	assert.equal(entries[at], '/a');
});

test('a leave the page cancelled can be pressed again', async () => {
	open(['/a', '/runs', '/runs/1'], 2);
	leavePage();
	await settle();
	at = 2;
	leavePage();
	await settle();
	assert.equal(entries[at], '/runs');
});

test('with nothing further back it gives up, and the next press works', async () => {
	open(['/runs/1'], 0);
	await backUntil(() => false);
	assert.equal(listeners.size, 0);
	open(['/runs', '/runs/1'], 1);
	leavePage();
	await settle();
	assert.equal(entries[at], '/runs');
});

test('closing what the page opened keeps the address as it was changed meanwhile', async () => {
	open(['/a', '/explore?show=routes', '/explore?show=routes&distance=5k', '/explore?show=routes&distance=5k#main-content'], 3);
	await closeEntry(() => at === 1);
	assert.deepEqual([at, entries[at]], [1, '/explore?show=routes&distance=5k']);
});

test('closing goes nowhere else when the address was not changed, or the walk left the page', async () => {
	const list = ['/runs', '/explore?show=routes', '/explore?show=routes'];
	open([...list], 2);
	rewrites = 0;
	await closeEntry(() => at === 1);
	assert.deepEqual([at, entries, rewrites], [1, list, 0]);
	open([...list], 2);
	await closeEntry(() => at === 0);
	assert.deepEqual([at, entries], [0, list]);
});
