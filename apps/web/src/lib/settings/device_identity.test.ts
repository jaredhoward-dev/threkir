import { test, beforeEach, afterEach } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync, readdirSync } from 'node:fs';
import { join, resolve } from 'node:path';
import {
	DEVICE_ID_KEY,
	__resetDeviceIdentityForTests,
	deviceIdentity,
	deviceIsSaved,
	getDeviceId,
} from './device_identity.js';
import { LocalStoragePrefsCache } from './settings_cache.js';

// A private window, blocked site data and a full quota each fail a different
// call. Every one must end at a page-only id with `saved: false`, because a
// device row keyed by an id the browser cannot keep is an orphan.

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/;

let savedDescriptor: PropertyDescriptor | undefined;

function defineStorage(descriptor: PropertyDescriptor): void {
	Object.defineProperty(globalThis, 'localStorage', { configurable: true, ...descriptor });
}

function fakeStore(over: Partial<Storage> = {}): { store: Storage; items: Map<string, string> } {
	const items = new Map<string, string>();
	const store = {
		getItem: (k: string) => items.get(k) ?? null,
		setItem: (k: string, v: string) => void items.set(k, v),
		removeItem: (k: string) => void items.delete(k),
		...over,
	} as unknown as Storage;
	return { store, items };
}

beforeEach(() => {
	savedDescriptor = Object.getOwnPropertyDescriptor(globalThis, 'localStorage');
	__resetDeviceIdentityForTests();
});

afterEach(() => {
	if (savedDescriptor) Object.defineProperty(globalThis, 'localStorage', savedDescriptor);
	else delete (globalThis as Record<string, unknown>).localStorage;
	__resetDeviceIdentityForTests();
});

function assertPageOnly(): string {
	const first = deviceIdentity();
	assert.equal(first.saved, false);
	assert.match(first.id, UUID);
	assert.notEqual(first.id, 'ssr-placeholder');
	assert.deepEqual(deviceIdentity(), first, 'the page keeps one id for its whole life');
	assert.equal(getDeviceId(), first.id);
	assert.equal(deviceIsSaved(), false);
	return first.id;
}

test('working storage: the id is minted once, saved, and read back on the next visit', () => {
	const { store, items } = fakeStore();
	defineStorage({ value: store });
	const first = deviceIdentity();
	assert.equal(first.saved, true);
	assert.match(first.id, UUID);
	assert.equal(items.get(DEVICE_ID_KEY), first.id);
	__resetDeviceIdentityForTests();
	assert.deepEqual(deviceIdentity(), first);
	assert.equal(deviceIsSaved(), true);
});

test('no storage at all (SSR, no window): a page-only id', () => {
	delete (globalThis as Record<string, unknown>).localStorage;
	assertPageOnly();
});

test('the storage getter throws (blocked site data): a page-only id', () => {
	defineStorage({
		get() {
			throw new DOMException('The operation is insecure.', 'SecurityError');
		},
	});
	assertPageOnly();
});

test('getItem throws: a page-only id, and nothing is written', () => {
	let writes = 0;
	const { store } = fakeStore({
		getItem: () => {
			throw new DOMException('denied', 'SecurityError');
		},
		setItem: () => void writes++,
	});
	defineStorage({ value: store });
	assertPageOnly();
	assert.equal(writes, 0, 'a write after a failed read could replace an id the read could not see');
});

test('setItem throws (quota, Safari private mode): a page-only id', () => {
	const { store } = fakeStore({
		setItem: () => {
			throw new DOMException('full', 'QuotaExceededError');
		},
	});
	defineStorage({ value: store });
	assertPageOnly();
});

test('setItem keeps nothing without throwing: a page-only id', () => {
	const { store } = fakeStore({ setItem: () => undefined });
	defineStorage({ value: store });
	assertPageOnly();
});

test('storage coming back mid-visit does not give the page a second id', () => {
	delete (globalThis as Record<string, unknown>).localStorage;
	const id = assertPageOnly();
	const { store, items } = fakeStore();
	defineStorage({ value: store });
	assert.deepEqual(deviceIdentity(), { id, saved: false });
	assert.equal(items.size, 0);
});

test('two pages without storage do not share an id', () => {
	delete (globalThis as Record<string, unknown>).localStorage;
	const a = getDeviceId();
	__resetDeviceIdentityForTests();
	assert.notEqual(getDeviceId(), a);
});

test('no randomUUID (an insecure context) still mints a v4 id', () => {
	delete (globalThis as Record<string, unknown>).localStorage;
	const original = crypto.randomUUID;
	Object.defineProperty(crypto, 'randomUUID', { configurable: true, writable: true, value: undefined });
	try {
		assertPageOnly();
	} finally {
		Object.defineProperty(crypto, 'randomUUID', { configurable: true, writable: true, value: original });
	}
});

test('the localStorage settings cache reads as cold and drops writes when storage throws', () => {
	const { store } = fakeStore({
		getItem: () => {
			throw new DOMException('denied', 'SecurityError');
		},
		setItem: () => {
			throw new DOMException('full', 'QuotaExceededError');
		},
	});
	defineStorage({ value: store });
	const cache = new LocalStoragePrefsCache();
	assert.doesNotThrow(() => cache.writeUniversal('u1', { a: 1 }));
	assert.doesNotThrow(() => cache.writeDevice('u1', 'd1', { a: 1 }));
	assert.doesNotThrow(() => cache.appendPending('u1', 'd1', { isDevice: false, changes: { a: 1 } }));
	assert.equal(cache.readUniversal('u1'), null);
	assert.equal(cache.readDevice('u1', 'd1'), null);
	assert.deepEqual(cache.readPending('u1', 'd1'), []);
	assert.doesNotThrow(() => cache.clearPending('u1', 'd1'));
	assert.doesNotThrow(() => cache.dropUser('u1'));
});

// The callers below import the Supabase client, which a tsx run cannot load,
// so what each does with an unsaved id is pinned on its source.

const read = (rel: string) => readFileSync(resolve(rel), 'utf-8');

function slice(source: string, from: string, to: string): string {
	const start = source.indexOf(from);
	assert.notEqual(start, -1, `${from} missing`);
	const end = source.indexOf(to, start + from.length);
	return source.slice(start, end === -1 ? source.length : end);
}

test('settings.ts reaches storage only through device_identity and the cache', () => {
	const source = read('src/lib/settings/settings.ts');
	assert.doesNotMatch(source, /localStore\(|sessionStore\(|ssr-placeholder|run_app\.device_id/);
	assert.match(source, /from '\.\/device_identity'/);
});

test('the cache is in-memory for a browser that cannot keep its id', () => {
	const body = slice(read('src/lib/settings/settings.ts'), 'function activeCache()', '\n}\n');
	assert.match(body, /deviceIsSaved\(\) \? savedCache : pageCache/);
});

test('loadSettings reads and provisions the device row only for a saved id', () => {
	const body = slice(
		read('src/lib/settings/settings.ts'),
		'export async function loadSettings(',
		'\nexport async function ',
	);
	assert.match(body, /saved: deviceSaved \} = deviceIdentity\(\)/);
	const deviceRead = slice(body, 'deviceSaved\n', ': null,');
	assert.match(deviceRead, /\.from\('user_device_settings'\)/, 'the device read sits behind deviceSaved');
	assert.equal(
		body.split(".from('user_device_settings')").length - 1,
		2,
		'one guarded read and one guarded provision, no third path to the table',
	);
	assert.match(body, /if \(deviceRes && !deviceRes\.data\) \{\s*const provRes = await supabase\.from\('user_device_settings'\)/);
	assert.match(body, /\.from\('user_settings'\)\.select\('prefs'\)/, 'universal settings still load');
});

test('peekCachedSettings cannot throw on storage: it reads through the chosen cache', () => {
	const body = slice(
		read('src/lib/settings/settings.ts'),
		'export function peekCachedSettings(',
		'\n}\n',
	);
	assert.match(body, /const cache = activeCache\(\);/);
	assert.match(body, /getDeviceId\(\)/);
});

test('pushDevice sends nothing for an unsaved id, before the upserting RPC', () => {
	const body = slice(read('src/lib/settings/settings.ts'), 'async function pushDevice(', '\nasync function ');
	const guard = body.indexOf('if (!deviceIsSaved()) return { stamped: false, lost: [] };');
	assert.notEqual(guard, -1);
	assert.ok(guard < body.indexOf('.rpc('), 'the guard must come before the RPC');
});

test('pushUniversal is not gated: universal settings save with storage off', () => {
	const body = slice(read('src/lib/settings/settings.ts'), 'async function pushUniversal(', '\nasync function ');
	assert.doesNotMatch(body, /deviceIsSaved|deviceIdentity/);
});

test('push is not offered and no subscription is stored for an unsaved id', () => {
	const source = read('src/lib/util/push.ts');
	assert.match(
		slice(source, 'export function isPushSupported()', '\n}\n'),
		/if \(!deviceIsSaved\(\)\) return false;/,
	);
	const persist = slice(source, 'async function persistSubscription(', '\n}\n');
	const guard = persist.indexOf('if (!deviceIsSaved()) return;');
	assert.notEqual(guard, -1);
	assert.ok(guard < persist.indexOf('.rpc('), 'the guard must come before the RPC');
	assert.match(
		slice(source, 'export async function subscribeToPush()', '\n}\n'),
		/if \(!isPushSupported\(\)\) throw/,
		'subscribing must stop before asking the browser for a subscription',
	);
});

test('the devices page marks no row as this device and says storage is off', () => {
	const source = read('src/routes/settings/devices/+page.svelte');
	assert.match(source, /storageOff = !identity\.saved;/);
	assert.match(source, /currentDeviceId = identity\.saved \? identity\.id : '';/);
	assert.match(source, /\{#if storageOff && !loading\}\s*<p[^>]*>\{m\('settingsDevices\.storageOffNotice'\)\}<\/p>/);
	assert.doesNotMatch(source, /getDeviceId\(/);
});

test('the devices page clears this browser\'s id through the constant', () => {
	const source = read('src/routes/settings/devices/+page.svelte');
	assert.match(source, /localStore\(\)\?\.removeItem\(DEVICE_ID_KEY\);/);
});

test('no module but device_identity spells the device id key as a string', () => {
	const quoted = ["'", '"', '`'].map((q) => `${q}${DEVICE_ID_KEY}${q}`);
	const offenders: string[] = [];
	const walk = (dir: string) => {
		for (const entry of readdirSync(dir, { withFileTypes: true })) {
			const path = join(dir, entry.name);
			if (entry.isDirectory()) walk(path);
			else if (/\.(ts|js|svelte)$/.test(entry.name) && !path.endsWith('settings/device_identity.ts')) {
				const source = readFileSync(path, 'utf-8');
				if (quoted.some((literal) => source.includes(literal))) offenders.push(path);
			}
		}
	};
	walk(resolve('src'));
	assert.deepEqual(offenders, [], 'import DEVICE_ID_KEY from settings/device_identity instead');
});
