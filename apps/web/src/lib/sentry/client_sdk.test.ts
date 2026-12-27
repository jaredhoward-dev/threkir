// Runs the real `client_sdk.ts` and `hooks.client.ts` over a fake Sentry. The
// e2e build has no DSN, so this is the only place either consent path runs.
import { before, beforeEach, test } from 'node:test';
import assert from 'node:assert/strict';
import { createRequire, registerHooks } from 'node:module';
import { readdirSync, readFileSync } from 'node:fs';
import { join, relative } from 'node:path';
import { pathToFileURL } from 'node:url';

const SRC = join(import.meta.dirname, '..', '..');

interface FakeEvent {
	request: { url: string };
}
interface FakeOptions {
	dsn: string;
	tracesSampleRate: number;
	replaysSessionSampleRate: number;
	replaysOnErrorSampleRate: number;
	enabled?: boolean;
	beforeSend(event: FakeEvent): FakeEvent | null;
}

const world = {
	consent: true,
	withdraw: [] as (() => void)[],
	sdkLoads: 0,
	/// The SDK's chunk finishes downloading when this resolves.
	arrival: Promise.resolve(),
	inits: [] as FakeOptions[],
	sent: [] as { error: unknown; url: string }[],
	/// The address the SDK would read when it captures.
	url: 'https://threkir.test/runs#token=secret',
};
(globalThis as Record<string, unknown>).__sentryWorld = world;

const stub = (source: string) => `data:text/javascript,${encodeURIComponent(source)}`;
const W = 'const w = globalThis.__sentryWorld;';
const CAPTURE = `
	const capture = (error) => {
		const event = w.inits.at(-1)?.beforeSend({ request: { url: w.url } });
		if (event) w.sent.push({ error, url: event.request.url });
	};`;

const STUBS: Record<string, string> = {
	'$app/env': 'export const dev = false;',
	'$app/env/public': `export const PUBLIC_APP_RELEASE = 'web@9.9.9'; export const PUBLIC_SENTRY_DSN = 'https://k@example.test/1';`,
	'@sentry/sveltekit': `${W}${CAPTURE}
		w.sdkLoads++;
		await w.arrival;
		export const init = (options) => {
			w.inits.push(options);
			window.addEventListener('error', (e) => capture(e.error));
		};
		export const getClient = () => ({ getOptions: () => w.inits.at(-1) });
		export const handleErrorWithSentry = () => (input) => capture(input.error);`,
	consent: `${W}
		export const hasAcceptedConsent = () => w.consent;
		export const onConsentWithdrawn = (fn) => { w.withdraw.push(fn); };`,
};

interface Hooks {
	handleError(input: unknown): unknown;
}
let visit = 0;
/// A fresh page load: every module of ours is evaluated again.
async function loadPage(): Promise<Hooks> {
	visit++;
	const url = pathToFileURL(join(SRC, 'hooks.client.ts'));
	return (await import(`${url.href}?visit=${visit}`)) as Hooks;
}
const settled = async () => {
	for (let i = 0; i < 20; i++) await new Promise((resolve) => setTimeout(resolve, 5));
};
const thrown = (error: unknown) => ({ kind: 'unknown', error, event: { route: { id: '/runs' } } });

before(() => {
	registerHooks({
		resolve(specifier, context, next) {
			const key = specifier.endsWith('settings/consent.svelte.ts') ? 'consent' : specifier;
			const source = STUBS[key];
			if (source) return { url: stub(`/*${visit}*/${source}`), shortCircuit: true };
			if (specifier.startsWith('#lib/')) {
				const file = pathToFileURL(join(SRC, 'lib', specifier.slice('#lib/'.length)));
				return next(`${file.href}?visit=${visit}`, context);
			}
			return next(specifier, context);
		},
	});
});

beforeEach((t) => {
	(t as unknown as { mock: typeof import('node:test').mock }).mock.method(console, 'error', () => {});
	(globalThis as Record<string, unknown>).window = new EventTarget();
	Object.assign(world, { consent: true, withdraw: [], sdkLoads: 0, arrival: Promise.resolve(), inits: [], sent: [] });
});

test('without consent the SDK is never fetched and nothing is reported', async () => {
	world.consent = false;
	const { handleError } = await loadPage();
	assert.equal(handleError(thrown(new Error('refused'))), undefined);
	await settled();
	assert.equal(world.sdkLoads, 0);
	assert.deepEqual(world.sent, []);
});

test('with consent an error thrown before the SDK arrives is sent, scrubbed', async () => {
	const download = Promise.withResolvers<void>();
	world.arrival = download.promise;
	const { handleError } = await loadPage();
	const error = new Error('early');
	assert.equal(handleError(thrown(error)), undefined);
	const uncaught = Object.assign(new Event('error'), { error: new Error('uncaught') });
	window.dispatchEvent(uncaught);
	await settled();
	assert.deepEqual(world.sent, []);
	download.resolve();
	await settled();
	assert.equal(world.sdkLoads, 1);
	assert.deepEqual(world.sent, [
		{ error, url: 'https://threkir.test/runs#[redacted]' },
		{ error: uncaught.error, url: 'https://threkir.test/runs#[redacted]' },
	]);
});

test('tracing and replay are sampled as before', async () => {
	await loadPage();
	await settled();
	const [options] = world.inits;
	assert.equal(options.dsn, 'https://k@example.test/1');
	assert.equal(options.tracesSampleRate, 0.1);
	assert.equal(options.replaysSessionSampleRate, 0);
	assert.equal(options.replaysOnErrorSampleRate, 0);
});

test('withdrawing consent stops both kinds of error without a reload', async () => {
	const { handleError } = await loadPage();
	await settled();
	world.consent = false;
	for (const listener of world.withdraw) listener();
	handleError(thrown(new Error('after')));
	window.dispatchEvent(Object.assign(new Event('error'), { error: new Error('after') }));
	assert.deepEqual(world.sent, []);
});

test('withdrawing consent shuts the client off for traces as well, and accepting again opens it', async () => {
	await loadPage();
	await settled();
	const [options] = world.inits;
	assert.equal(options.enabled, true);
	world.consent = false;
	assert.equal(options.enabled, false);
	world.consent = true;
	assert.equal(options.enabled, true);
});

test('the installed SDK sends nothing while `enabled` reads false', async () => {
	const from = createRequire(createRequire(import.meta.url).resolve('@sentry/node'));
	const { Client } = from('@sentry/core') as {
		Client: { prototype: { sendEnvelope(envelope: unknown): Promise<unknown> } };
	};
	let enabled = true;
	const sent: unknown[] = [];
	const client = Object.assign(Object.create(Client.prototype) as typeof Client.prototype, {
		_options: Object.defineProperty({}, 'enabled', { get: () => enabled }),
		_transport: { send: async (envelope: unknown) => sent.push(envelope) },
		_hooks: {},
	});
	await client.sendEnvelope('a trace');
	enabled = false;
	await client.sendEnvelope('a trace after');
	assert.deepEqual(sent, ['a trace']);
});

test('consent.set and reset tell the reporter about a withdrawal', () => {
	const src = readFileSync(join(SRC, 'lib', 'settings', 'consent.svelte.ts'), 'utf8');
	const calls = src.match(/for \(const listener of withdrawalListeners\) listener\(\)/g) ?? [];
	assert.equal(calls.length, 2, 'a refusal and a cleared choice must each run the withdrawal listeners');
});

function sources(dir: string): string[] {
	return readdirSync(dir, { recursive: true, encoding: 'utf8' })
		.filter((name) => /\.(ts|js|svelte)$/.test(name) && !name.endsWith('.test.ts'))
		.map((name) => join(dir, name));
}
const importsOf = (text: string, specifier: RegExp) =>
	[...text.matchAll(/\b(?:import|export)\s+(?!type\b)(?:[^'"`;()]*?\bfrom\s*)?['"]([^'"]+)['"]/g)].filter((m) =>
		specifier.test(m[1]),
	).length;

test('only client_sdk.ts and the two server tiers import a Sentry package', () => {
	const importers = sources(SRC)
		.filter((file) => {
			const text = readFileSync(file, 'utf8');
			return importsOf(text, /^@sentry\//) > 0 || /\bimport\(\s*['"]@sentry\//.test(text);
		})
		.map((file) => relative(SRC, file))
		.sort();
	assert.deepEqual(
		importers,
		['hooks.server.ts', 'lib/core/lambda_sentry.ts', 'lib/sentry/client_sdk.ts'],
		'client code reaches the SDK through import("#lib/sentry/client_sdk.ts") after consent (decisions § 3410)',
	);
});

test('client_sdk.ts is only ever imported dynamically, and only by hooks.client.ts', () => {
	const dynamic: string[] = [];
	for (const file of sources(SRC)) {
		const text = readFileSync(file, 'utf8');
		const name = relative(SRC, file);
		assert.equal(importsOf(text, /sentry\/client_sdk|^\.\/client_sdk/), 0, `${name} imports client_sdk.ts statically`);
		if (/\bimport\(\s*['"][^'"]*client_sdk/.test(text)) dynamic.push(name);
	}
	assert.deepEqual(dynamic, ['hooks.client.ts']);
});
