import { test } from 'node:test';
import assert from 'node:assert/strict';
import { MAX_HELD_ERRORS, startErrorReporter, type ErrorReportingSdk } from './error_reporter';

/// Stands in for the SDK: once started it listens for the window's own error
/// events, as Sentry's global handlers do.
function setup(options: { consent?: boolean } = {}) {
	const target = new EventTarget();
	const state = { consent: options.consent ?? true, loads: 0, starts: 0 };
	const sent: unknown[] = [];
	const sdk: ErrorReportingSdk<string> = {
		start() {
			state.starts++;
			for (const type of ['error', 'unhandledrejection']) {
				target.addEventListener(type, (event) => sent.push(event));
			}
		},
		report: (input) => void sent.push(input),
	};
	let arrive!: () => void;
	let fail!: (cause: unknown) => void;
	const download = new Promise<ErrorReportingSdk<string>>((resolve, reject) => {
		arrive = () => resolve(sdk);
		fail = reject;
	});
	const reporter = startErrorReporter<string>({
		load: () => (state.loads++, download),
		hasConsent: () => state.consent,
		target,
	});
	return { target, state, sent, sdk, reporter, arrive, fail };
}

const settled = () => new Promise((resolve) => setImmediate(resolve));

test('errors thrown before the SDK arrives are sent once, in order, after it starts', async () => {
	const t = setup();
	const uncaught = new Event('error');
	const rejection = new Event('unhandledrejection');
	t.reporter.report('first');
	t.target.dispatchEvent(uncaught);
	t.target.dispatchEvent(rejection);
	t.reporter.report('last');
	assert.deepEqual(t.sent, []);
	t.arrive();
	await settled();
	assert.deepEqual(t.sent, ['first', uncaught, rejection, 'last']);
	assert.equal(t.state.starts, 1);
	assert.equal(t.state.loads, 1);
});

test('once started, errors go straight to the SDK and are not held as well', async () => {
	const t = setup();
	t.arrive();
	await settled();
	const uncaught = new Event('error');
	t.target.dispatchEvent(uncaught);
	t.reporter.report('live');
	assert.deepEqual(t.sent, [uncaught, 'live']);
});

test('the hold is bounded and keeps the first errors', async () => {
	const t = setup();
	for (let i = 0; i < MAX_HELD_ERRORS + 5; i++) t.reporter.report(`e${i}`);
	t.arrive();
	await settled();
	assert.equal(t.sent.length, MAX_HELD_ERRORS);
	assert.equal(t.sent[0], 'e0');
	assert.equal(t.sent.at(-1), `e${MAX_HELD_ERRORS - 1}`);
});

test('consent withdrawn during the download: the SDK never starts and nothing is sent', async () => {
	const t = setup();
	t.reporter.report('held');
	t.state.consent = false;
	t.reporter.discard();
	t.arrive();
	await settled();
	assert.equal(t.state.starts, 0);
	t.state.consent = true;
	t.reporter.report('later');
	t.target.dispatchEvent(new Event('error'));
	assert.deepEqual(t.sent, []);
});

test('an error held before a refusal is not sent when consent is given again', async () => {
	const t = setup();
	t.reporter.report('before the refusal');
	t.state.consent = false;
	t.reporter.discard();
	t.reporter.report('while refused');
	t.state.consent = true;
	t.reporter.report('after consent again');
	t.arrive();
	await settled();
	assert.deepEqual(t.sent, ['after consent again']);
});

test('a failed download drops what was held, stops listening and is not retried', async (t) => {
	const warn = t.mock.method(console, 'warn', () => {});
	const s = setup();
	s.reporter.report('held');
	s.fail(new TypeError('Failed to fetch dynamically imported module'));
	await settled();
	s.reporter.report('later');
	s.target.dispatchEvent(new Event('error'));
	await settled();
	assert.equal(s.state.loads, 1);
	assert.equal(s.state.starts, 0);
	assert.deepEqual(s.sent, []);
	assert.equal(warn.mock.callCount(), 1);
});

test('an SDK that throws as it starts, or on one error, does not escape', async (t) => {
	t.mock.method(console, 'warn', () => {});
	const broken = setup();
	broken.sdk.start = () => {
		throw new Error('init failed');
	};
	broken.reporter.report('held');
	broken.arrive();
	await settled();
	assert.doesNotThrow(() => broken.reporter.report('later'));
	assert.deepEqual(broken.sent, []);

	const picky = setup();
	picky.sdk.report = (input) => {
		if (input === 'bad') throw new Error('cannot serialise');
		picky.sent.push(input);
	};
	picky.reporter.report('bad');
	picky.reporter.report('good');
	picky.arrive();
	await settled();
	assert.deepEqual(picky.sent, ['good']);
});

test('a loader that throws instead of rejecting does not escape', (t) => {
	t.mock.method(console, 'warn', () => {});
	assert.doesNotThrow(() =>
		startErrorReporter<string>({
			load: () => {
				throw new Error('no import()');
			},
			hasConsent: () => true,
			target: new EventTarget(),
		}),
	);
});
