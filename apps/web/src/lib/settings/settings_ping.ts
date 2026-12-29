/// Tells this runner's other open tabs that a setting changed, so each reads
/// its own settings again (decisions § 3559). The message names nothing: no
/// account, no key, no value. A tab that missed it (frozen, or a browser
/// without BroadcastChannel) finds the stamp moved when it is next seen.
/// Nothing here throws: a setting is saved whether or not another tab hears.

import type { VisibilitySource } from '../format/local_day_ticker';

export const SETTINGS_PING_CHANNEL = 'threkir.settings.changed';
export const SETTINGS_PING_STAMP_KEY = 'threkir.settings.changed_at';
export const SETTINGS_PING_MESSAGE = 'changed';

export interface PingChannel {
	postMessage(message: unknown): void;
	addEventListener(type: 'message', fn: () => void): void;
	removeEventListener(type: 'message', fn: () => void): void;
}

export interface PingStorage {
	getItem(key: string): string | null;
	setItem(key: string, value: string): void;
}

export interface SettingsPingDeps {
	/// Null where the browser has no BroadcastChannel. May throw.
	openChannel: () => PingChannel | null;
	/// Null where there is no storage. Reading the property may throw.
	storage: () => PingStorage | null;
	now: () => number;
	doc: VisibilitySource | null;
}

const browserDeps = (): SettingsPingDeps => ({
	openChannel: () =>
		typeof BroadcastChannel === 'undefined' ? null : new BroadcastChannel(SETTINGS_PING_CHANNEL),
	storage: () => (typeof localStorage === 'undefined' ? null : localStorage),
	now: () => Date.now(),
	doc: typeof document === 'undefined' ? null : document
});

export class SettingsPing {
	readonly #makeDeps: () => SettingsPingDeps;
	#deps: SettingsPingDeps | null = null;
	#channel: PingChannel | null | undefined;
	#seen: string | null = null;

	constructor(deps: () => SettingsPingDeps = browserDeps) {
		this.#makeDeps = deps;
	}

	/// Call after a setting is saved. Never throws.
	announce(): void {
		try {
			const stamp = this.#nextStamp();
			this.#use().storage()?.setItem(SETTINGS_PING_STAMP_KEY, stamp);
			this.#seen = this.#stamp();
		} catch (e) {
			console.warn('settings ping: stamp not written', e);
		}
		try {
			this.#open()?.postMessage(SETTINGS_PING_MESSAGE);
		} catch (e) {
			console.warn('settings ping: not sent', e);
		}
	}

	/// Calls `onChange` when another tab announced, at once when the message
	/// arrives and otherwise when this tab is next seen. Returns the teardown.
	watch(onChange: () => void): () => void {
		const doc = this.#use().doc;
		this.#seen = this.#stamp();
		const tell = () => {
			try {
				onChange();
			} catch (e) {
				console.warn('settings ping: reader failed', e);
			}
		};
		const onMessage = () => {
			this.#seen = this.#stamp();
			tell();
		};
		const onVisibility = () => {
			if (doc?.visibilityState !== 'visible') return;
			const stamp = this.#stamp();
			if (stamp === this.#seen) return;
			this.#seen = stamp;
			tell();
		};
		const channel = this.#open();
		try {
			channel?.addEventListener('message', onMessage);
		} catch (e) {
			console.warn('settings ping: not listening', e);
		}
		doc?.addEventListener('visibilitychange', onVisibility);
		return () => {
			try {
				channel?.removeEventListener('message', onMessage);
			} catch {
				/* the channel is gone already */
			}
			doc?.removeEventListener('visibilitychange', onVisibility);
		};
	}

	#use(): SettingsPingDeps {
		return (this.#deps ??= this.#makeDeps());
	}

	/// One channel for sending and hearing: a channel does not hear itself, so
	/// the tab that announces is not told to read again.
	#open(): PingChannel | null {
		if (this.#channel !== undefined) return this.#channel;
		try {
			this.#channel = this.#use().openChannel();
		} catch (e) {
			console.warn('settings ping: no channel', e);
			this.#channel = null;
		}
		return this.#channel;
	}

	#stamp(): string | null {
		try {
			return this.#use().storage()?.getItem(SETTINGS_PING_STAMP_KEY) ?? null;
		} catch {
			return null;
		}
	}

	/// Never the stamp already there, so two saves in one millisecond still
	/// move it.
	#nextStamp(): string {
		const now = this.#use().now();
		const last = Number(this.#stamp());
		return String(Number.isFinite(last) && last >= now ? last + 1 : now);
	}
}

export const settingsPing = new SettingsPing();
