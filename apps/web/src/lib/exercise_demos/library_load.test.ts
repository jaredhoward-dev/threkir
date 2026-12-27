import { test } from 'node:test';
import { strict as assert } from 'node:assert';
import { demoLibraryLoader } from './library_load';
import type { DemoLibrary } from './match';

const LIBRARY: DemoLibrary = { howtos: [], movements: [] };
const ON = Promise.resolve(true);
const OFF = Promise.resolve(false);

function importer(outcomes: Array<'ok' | 'fail'>) {
	const state = { calls: 0 };
	const load = async (): Promise<DemoLibrary> => {
		const outcome = outcomes[Math.min(state.calls, outcomes.length - 1)];
		state.calls += 1;
		if (outcome === 'fail') throw new Error('Failed to fetch dynamically imported module');
		return LIBRARY;
	};
	return { state, load };
}

async function quiet<T>(run: () => Promise<T>): Promise<T> {
	const warn = console.warn;
	console.warn = () => {};
	try {
		return await run();
	} finally {
		console.warn = warn;
	}
}

test('with the gate on the library is imported once and kept', async () => {
	const { state, load } = importer(['ok']);
	const library = demoLibraryLoader(load);
	assert.equal(await library(ON), LIBRARY);
	assert.equal(await library(ON), LIBRARY);
	assert.equal(await library(ON), LIBRARY);
	assert.equal(state.calls, 1);
});

test('with the gate off nothing is imported', async () => {
	const { state, load } = importer(['ok']);
	const library = demoLibraryLoader(load);
	assert.equal(await library(OFF), null);
	assert.equal(await library(OFF), null);
	assert.equal(state.calls, 0);
});

test('a gate that turns off hides a library already held, without a new import', async () => {
	const { state, load } = importer(['ok']);
	const library = demoLibraryLoader(load);
	assert.equal(await library(ON), LIBRARY);
	assert.equal(await library(OFF), null);
	assert.equal(state.calls, 1);
});

test('a failed import is null, and the next need asks again and succeeds', async () => {
	const { state, load } = importer(['fail', 'ok']);
	const library = demoLibraryLoader(load);
	assert.equal(await quiet(() => library(ON)), null);
	assert.equal(state.calls, 1);
	assert.equal(await library(ON), LIBRARY);
	assert.equal(state.calls, 2);
	assert.equal(await library(ON), LIBRARY);
	assert.equal(state.calls, 2);
});

test('one need makes one attempt: a failure is not retried on its own', async () => {
	const { state, load } = importer(['fail']);
	const library = demoLibraryLoader(load);
	assert.equal(await quiet(() => library(ON)), null);
	await new Promise((r) => setTimeout(r, 5));
	assert.equal(state.calls, 1);
});

test('needs that arrive together share one import, failing or not', async () => {
	const failing = importer(['fail', 'ok']);
	const library = demoLibraryLoader(failing.load);
	assert.deepEqual(await quiet(() => Promise.all([library(ON), library(ON), library(ON)])), [null, null, null]);
	assert.equal(failing.state.calls, 1);
	assert.deepEqual(await Promise.all([library(ON), library(ON)]), [LIBRARY, LIBRARY]);
	assert.equal(failing.state.calls, 2);
});

test('an importer that throws before returning a promise is a failed load, not a crash', async () => {
	let calls = 0;
	const library = demoLibraryLoader(() => {
		calls += 1;
		if (calls === 1) throw new Error('sync');
		return Promise.resolve(LIBRARY);
	});
	assert.equal(await quiet(() => library(ON)), null);
	assert.equal(await library(ON), LIBRARY);
});
