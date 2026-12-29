import type { LoadedSettings } from './settings_overlay';

/// What an open settings page does when this tab reads the settings again
/// because they changed elsewhere (decisions § 3573). The read is the one the
/// settings ping already causes (`showChangedSettings`, § 3559); this only
/// hands its result to the page that is open.

/// Orders what this tab read against what it saved (decisions § 3578). A
/// count that only goes up, taken when a read is sent and when a save is
/// answered: a read sent after a save was answered holds that save, and one
/// sent before it may not. Nothing the server stamps is compared, because a
/// page saves to several rows (two bags and the profile's columns).
let moments = 0;
export function settingsMoment(): number {
	return ++moments;
}

type Reader = (settings: LoadedSettings, readStarted: number) => void;
const readers = new Set<Reader>();

export function onSettingsReadAgain(fn: Reader): () => void {
	readers.add(fn);
	return () => void readers.delete(fn);
}

/// `readStarted` is the `settingsMoment()` taken before the read was sent.
/// Never throws: the signals are already written when this runs.
export function tellSettingsReadAgain(settings: LoadedSettings, readStarted: number): void {
	for (const fn of [...readers]) {
		try {
			fn(settings, readStarted);
		} catch (e) {
			console.warn('settings read again: a page did not take it', e);
		}
	}
}

export interface FocusedElement {
	tagName: string;
	type?: string;
	isContentEditable?: boolean;
}

const NOT_TYPED_IN = new Set([
	'button',
	'checkbox',
	'color',
	'file',
	'hidden',
	'image',
	'radio',
	'range',
	'reset',
	'submit',
]);

/// The cursor is in something the person types into.
export function typingIn(el: FocusedElement | null | undefined): boolean {
	if (!el) return false;
	const tag = el.tagName.toUpperCase();
	if (tag === 'TEXTAREA') return true;
	if (tag === 'INPUT') return !NOT_TYPED_IN.has((el.type ?? 'text').toLowerCase());
	return el.isContentEditable === true;
}

/// Puts what a read found on the page's controls. Synchronous, so nothing
/// can be edited between the check that allows it and the last assignment.
export type PutSettings = () => void;

export interface SettingsRefreshGateOptions {
	/// The person has a change of their own on this page that is not saved.
	editing: () => boolean;
	/// Read everything the page shows and assign nothing; null when the read
	/// failed or the page left. Passed null it makes a new read, because the
	/// settings heard while editing are older than the edit just saved.
	read: (settings: LoadedSettings | null) => Promise<PutSettings | null>;
}

/// The rule: a page with nothing unsaved takes the change at once; a page
/// being edited keeps every control and reads again when the edit ends. An
/// edit that begins while the read is out counts: what was read is dropped.
/// So is anything read before the page's last edit ended, whoever sent the
/// read: it may hold the value from before the save.
export class SettingsRefreshGate {
	#owed = false;
	#reading = 0;
	#reads = 0;
	#editedAt = 0;

	constructor(private readonly opts: SettingsRefreshGateOptions) {}

	/// `readStarted` is the `settingsMoment()` taken before `settings` was
	/// asked for.
	changed(settings: LoadedSettings, readStarted: number): void {
		if (this.opts.editing()) {
			this.#owed = true;
			return;
		}
		if (readStarted < this.#editedAt) void this.#follow(null, settingsMoment());
		else void this.#follow(settings, readStarted);
	}

	/// Call whenever an edit may have begun or ended: a save was queued or
	/// finished, a field was left, a dialog closed. Every save a page makes
	/// must reach this once it is answered, or a read sent before it could
	/// put the old value back.
	editEnded(): void {
		this.#editedAt = settingsMoment();
		if (!this.#owed || this.opts.editing()) return;
		void this.#follow(null, settingsMoment());
	}

	get owed(): boolean {
		return this.#owed;
	}

	async #follow(settings: LoadedSettings | null, readStarted: number): Promise<void> {
		const mine = ++this.#reads;
		this.#reading = mine;
		this.#owed = false;
		let put: PutSettings | null = null;
		try {
			put = await this.opts.read(settings);
		} catch (e) {
			console.warn('settings page: a change made elsewhere was not shown', e);
		}
		// A newer read owns the page.
		if (this.#reading !== mine) return;
		this.#reading = 0;
		if (!put) return;
		if (readStarted < this.#editedAt || this.opts.editing()) {
			this.#owed = true;
			this.editEnded();
			return;
		}
		put();
	}
}
