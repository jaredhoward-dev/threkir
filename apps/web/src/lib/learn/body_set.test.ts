import { test } from 'node:test';
import assert from 'node:assert/strict';
import { GuideBodySet } from './body_set';

function harness(down = new Set<string>()) {
	const asked: string[] = [];
	const errors: string[] = [];
	let changes = 0;
	const loader = (locale: string) => async () => {
		asked.push(locale);
		if (down.has(locale)) throw new Error('down');
		return { a: `a-${locale}` };
	};
	const set = new GuideBodySet<string>({
		loaders: { en: loader('en'), de: loader('de') },
		onChange: () => (changes += 1),
		onError: (locale) => errors.push(locale),
	});
	return { set, asked, errors, down, changes: () => changes };
}

test('a language is fetched once however many ask, and kept', async () => {
	const { set, asked, changes } = harness();
	assert.equal(set.body('a', 'de'), null);
	assert.deepEqual(await Promise.all([set.load('de'), set.load('de')]), [true, true]);
	assert.equal(await set.load('de'), true);
	assert.deepEqual(asked, ['de']);
	assert.equal(set.body('a', 'de'), 'a-de');
	assert.equal(set.body('missing', 'de'), null);
	assert.equal(set.body('a', 'en'), null);
	assert.equal(changes(), 1);
});

test('a failure is reported, asked again next time, and cleared by a success', async () => {
	const { set, asked, errors, down } = harness(new Set(['de']));
	assert.equal(await set.load('de'), false);
	assert.equal(set.failed('de'), true);
	assert.deepEqual(errors, ['de']);
	down.clear();
	const retry = set.load('de');
	assert.equal(set.failed('de'), true, 'the failure stays up until the retry answers');
	assert.equal(await retry, true);
	assert.equal(set.failed('de'), false);
	assert.deepEqual(asked, ['de', 'de']);
});

test('a language with no bodies fails rather than rejecting', async () => {
	const { set } = harness();
	assert.equal(await set.load('xx'), false);
	assert.equal(set.failed('xx'), true);
});

test('loadOrEnglish fetches English only when the language cannot be had', async () => {
	const ok = harness();
	assert.equal(await ok.set.loadOrEnglish('de', 'en'), true);
	assert.deepEqual(ok.asked, ['de']);
	const failing = harness(new Set(['de']));
	assert.equal(await failing.set.loadOrEnglish('de', 'en'), false);
	assert.deepEqual(failing.asked, ['de', 'en']);
	const english = harness(new Set(['en']));
	assert.equal(await english.set.loadOrEnglish('en', 'en'), false);
	assert.deepEqual(english.asked, ['en']);
});
