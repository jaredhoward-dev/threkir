import { test } from 'node:test';
import assert from 'node:assert/strict';

import { RACE_NAMES_FOR_MS, RaceNames, type RaceNamesRead } from './race_names';

function harness() {
	let now = 1_000_000;
	const asked: { viewer: string | null; ids: string[] }[] = [];
	const state = { friends: new Map<string, string | null>([['b', 'Bea']]), complete: true };
	const names = new RaceNames(
		async (viewer, ids): Promise<RaceNamesRead> => {
			asked.push({ viewer, ids });
			return {
				names: new Map(ids.filter((id) => state.friends.has(id)).map((id) => [id, state.friends.get(id)!])),
				complete: state.complete
			};
		},
		() => now
	);
	return { names, asked, state, pass: (ms: number) => (now += ms) };
}

test('a refresh asks only about the runners it has not asked about', async () => {
	const h = harness();
	assert.deepEqual([...(await h.names.revealed('me', ['a', 'b']))], [['b', 'Bea']]);
	assert.deepEqual([...(await h.names.revealed('me', ['b', 'a']))], [['b', 'Bea']]);
	assert.equal(h.asked.length, 1);
	await h.names.revealed('me', ['a', 'b', 'c']);
	assert.deepEqual(h.asked[1].ids, ['c']);
});

test('a failed read reveals nobody new and is asked again', async () => {
	const h = harness();
	h.state.friends = new Map();
	h.state.complete = false;
	assert.equal((await h.names.revealed('me', ['b'])).size, 0);
	h.state.friends = new Map([['b', 'Bea']]);
	h.state.complete = true;
	assert.equal((await h.names.revealed('me', ['b'])).get('b'), 'Bea');
	assert.equal(h.asked.length, 2);
});

test('another viewer, a while, and forget each ask again', async () => {
	const h = harness();
	await h.names.revealed('me', ['b']);
	h.state.friends = new Map();
	assert.equal((await h.names.revealed(null, ['b'])).size, 0);
	assert.deepEqual(h.asked[1], { viewer: null, ids: ['b'] });
	h.pass(RACE_NAMES_FOR_MS - 1);
	await h.names.revealed(null, ['b']);
	assert.equal(h.asked.length, 2);
	h.pass(1);
	await h.names.revealed(null, ['b']);
	assert.equal(h.asked.length, 3);
	h.names.forget();
	await h.names.revealed(null, ['b']);
	assert.equal(h.asked.length, 4);
});

test('an answer that was out when the names were forgotten is not kept', async () => {
	let answer: (v: RaceNamesRead) => void = () => {};
	let asks = 0;
	const names = new RaceNames(() => {
		asks++;
		return new Promise((r) => (answer = r));
	});
	const first = names.revealed(null, ['b']);
	names.forget();
	answer({ names: new Map([['b', 'Bea']]), complete: true });
	await first;
	const second = names.revealed(null, ['b']);
	assert.equal(asks, 2);
	answer({ names: new Map(), complete: true });
	assert.equal((await second).size, 0);
});
