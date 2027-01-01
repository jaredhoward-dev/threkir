import { afterEach, beforeEach, test } from 'node:test';
import { strict as assert } from 'node:assert';
import { backUntil, leavePage } from './step_back.ts';

let entries: string[];
let at: number;
const real = { history: globalThis.history, location: globalThis.location, add: globalThis.addEventListener, remove: globalThis.removeEventListener };
let listeners: Set<() => void>;

function stub(name: string, value: unknown) {
	Object.defineProperty(globalThis, name, { value, configurable: true, writable: true });
}

beforeEach(() => {
	listeners = new Set();
	stub('location', { get pathname() { return entries[at].split(/[?#]/)[0]; } });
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

const settle = () => new Promise((r) => setTimeout(r, 50));

test('leavePage passes every entry of the page and stops at the one before', async () => {
	entries = ['/a', '/runs', '/runs/1', '/runs/1#main-content', '/runs/1?x=1#b'];
	at = 4;
	leavePage();
	await settle();
	assert.equal(entries[at], '/runs');
	assert.equal(listeners.size, 0);
});

test('a second press joins the first rather than going further', async () => {
	entries = ['/a', '/b', '/runs', '/runs/1', '/runs/1#main-content'];
	at = 4;
	leavePage();
	leavePage();
	await settle();
	assert.equal(entries[at], '/runs');
});

test('with nothing further back it gives up, and the next press works', async () => {
	entries = ['/runs/1'];
	at = 0;
	await backUntil(() => false);
	assert.equal(listeners.size, 0);
	entries = ['/runs', '/runs/1'];
	at = 1;
	leavePage();
	await settle();
	assert.equal(entries[at], '/runs');
});
