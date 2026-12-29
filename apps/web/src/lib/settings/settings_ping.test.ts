import { test } from 'node:test';
import assert from 'node:assert/strict';

import {
	SETTINGS_PING_MESSAGE,
	SETTINGS_PING_STAMP_KEY,
	SettingsPing,
	type PingChannel,
	type SettingsPingDeps
} from './settings_ping';

/// One browser: tabs share the storage and hear each other's channels.
function browser(options: { channels?: boolean } = {}) {
	const store = new Map<string, string>();
	const open = new Set<{ heard: Set<() => void> }>();
	const sent: unknown[] = [];
	let clock = 1_000;
	return {
		store,
		sent,
		tick: (ms: number) => (clock += ms),
		tab(initial: 'visible' | 'hidden' = 'visible') {
			const seen = new Set<() => void>();
			const doc = {
				visibilityState: initial as string,
				addEventListener: (_: 'visibilitychange', fn: () => void) => seen.add(fn),
				removeEventListener: (_: 'visibilitychange', fn: () => void) => seen.delete(fn)
			};
			let frozen = false;
			const deps: SettingsPingDeps = {
				openChannel: () => {
					if (options.channels === false) return null;
					const me = { heard: new Set<() => void>() };
					open.add(me);
					const channel: PingChannel = {
						postMessage(message) {
							sent.push(message);
							for (const other of open) {
								if (other !== me) for (const fn of [...other.heard]) fn();
							}
						},
						addEventListener: (_, fn) => me.heard.add(() => !frozen && fn()),
						removeEventListener: () => me.heard.clear()
					};
					return channel;
				},
				storage: () => ({
					getItem: (k) => store.get(k) ?? null,
					setItem: (k, v) => void store.set(k, v)
				}),
				now: () => clock,
				doc
			};
			let changes = 0;
			const ping = new SettingsPing(() => deps);
			return {
				ping,
				deps,
				listeners: seen,
				get changes() {
					return changes;
				},
				watch: () => ping.watch(() => changes++),
				freeze: (on: boolean) => (frozen = on),
				show(state: 'visible' | 'hidden') {
					doc.visibilityState = state;
					for (const fn of [...seen]) fn();
				}
			};
		}
	};
}

test('another tab is told at once, the tab that announced is not', () => {
	const b = browser();
	const a = b.tab();
	const other = b.tab();
	a.watch();
	other.watch();
	a.ping.announce();
	assert.equal(other.changes, 1);
	assert.equal(a.changes, 0);
	a.show('hidden');
	a.show('visible');
	assert.equal(a.changes, 0, 'its own stamp is not news to it');
});

test('the message carries no account, key or value', () => {
	const b = browser();
	const a = b.tab();
	a.ping.announce();
	assert.deepEqual(b.sent, [SETTINGS_PING_MESSAGE]);
	assert.deepEqual([...b.store.keys()], [SETTINGS_PING_STAMP_KEY]);
	assert.match(b.store.get(SETTINGS_PING_STAMP_KEY) ?? '', /^\d+$/);
});

test('a tab that heard the message is not told again when it is next seen', () => {
	const b = browser();
	const a = b.tab();
	const other = b.tab('hidden');
	other.watch();
	a.ping.announce();
	assert.equal(other.changes, 1);
	other.show('visible');
	assert.equal(other.changes, 1);
});

test('a tab that missed the message is told when it is next seen, once', () => {
	const b = browser();
	const a = b.tab();
	const other = b.tab('hidden');
	other.watch();
	other.freeze(true);
	a.ping.announce();
	b.tick(5);
	a.ping.announce();
	assert.equal(other.changes, 0);
	other.freeze(false);
	other.show('visible');
	assert.equal(other.changes, 1);
	other.show('hidden');
	other.show('visible');
	assert.equal(other.changes, 1);
});

test('without BroadcastChannel the stamp alone tells a tab on its way back', () => {
	const b = browser({ channels: false });
	const a = b.tab();
	const other = b.tab('hidden');
	other.watch();
	a.ping.announce();
	assert.equal(other.changes, 0);
	other.show('visible');
	assert.equal(other.changes, 1);
});

test('two saves in one millisecond still move the stamp', () => {
	const b = browser({ channels: false });
	const a = b.tab();
	const other = b.tab('hidden');
	other.watch();
	a.ping.announce();
	other.show('visible');
	other.show('hidden');
	a.ping.announce();
	other.show('visible');
	assert.equal(other.changes, 2);
});

test('a change made before the tab began watching is not news', () => {
	const b = browser();
	const a = b.tab();
	a.ping.announce();
	const late = b.tab('hidden');
	late.watch();
	late.show('visible');
	assert.equal(late.changes, 0);
});

test('announce never throws: storage refused, channel refused, post refused', () => {
	const b = browser();
	const a = b.tab();
	const other = b.tab();
	other.watch();
	const quiet = console.warn;
	console.warn = () => {};
	try {
		const noStorage = new SettingsPing(() => ({
			...a.deps,
			storage: () => {
				throw new Error('SecurityError');
			}
		}));
		assert.doesNotThrow(() => noStorage.announce());
		assert.equal(other.changes, 1, 'the message still goes when the stamp cannot be written');

		const noChannel = new SettingsPing(() => ({
			...a.deps,
			openChannel: () => {
				throw new Error('no channel');
			}
		}));
		assert.doesNotThrow(() => noChannel.announce());
		assert.doesNotThrow(() => noChannel.watch(() => {})());

		const closed = new SettingsPing(() => ({
			...a.deps,
			openChannel: () => ({
				postMessage: () => {
					throw new Error('InvalidStateError');
				},
				addEventListener: () => {},
				removeEventListener: () => {}
			})
		}));
		assert.doesNotThrow(() => closed.announce());

		const full = new SettingsPing(() => ({
			...a.deps,
			storage: () => ({
				getItem: () => null,
				setItem: () => {
					throw new Error('QuotaExceededError');
				}
			})
		}));
		assert.doesNotThrow(() => full.announce());
	} finally {
		console.warn = quiet;
	}
});

test('a reader that throws does not reach the channel or the page', () => {
	const b = browser();
	const a = b.tab();
	const other = b.tab();
	const quiet = console.warn;
	console.warn = () => {};
	try {
		other.ping.watch(() => {
			throw new Error('reader');
		});
		assert.doesNotThrow(() => a.ping.announce());
	} finally {
		console.warn = quiet;
	}
});

test('teardown stops both paths', () => {
	const b = browser();
	const a = b.tab();
	const other = b.tab('hidden');
	const stop = other.watch();
	stop();
	assert.equal(other.listeners.size, 0);
	a.ping.announce();
	other.show('visible');
	assert.equal(other.changes, 0);
});

test('with no document, storage or channel it does nothing and does not throw', () => {
	const ping = new SettingsPing(() => ({
		openChannel: () => null,
		storage: () => null,
		now: () => 1,
		doc: null
	}));
	assert.doesNotThrow(() => ping.announce());
	assert.doesNotThrow(() => ping.watch(() => assert.fail('nothing to hear'))());
});
