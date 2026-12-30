import type { LoadedSettings } from './settings_overlay';

/// What an open settings page does when this tab reads the settings again
/// because they changed elsewhere (decisions § 3573). The read is the one the
/// settings ping already causes (`showChangedSettings`, § 3559); this only
/// hands its result to the page that is open.

/// Orders what this tab read against what it saved (decisions § 3578). A
/// count that only goes up, taken when a read is sent and when a save is
/// answered: a read sent after a save was answered holds that save, and one
/// sent before it may not. Nothing the server stamps is compared, because a
/// page saves to several rows (two bags and the profile's columns). The
/// moment of the last answered save is the tab's, not a page's: a read sent
/// before a save on one settings page is as old on the page opened next.
let moments = 0;
let savedAt = 0;
let shownFrom = 0;
export function settingsMoment(): number {
	return ++moments;
}

/// A save this tab made was answered, or an edit that may have saved ended.
export function settingsSaved(): void {
	savedAt = settingsMoment();
}

export function readBeforeLastSave(readStarted: number): boolean {
	return readStarted < savedAt;
}

type Reader = (settings: LoadedSettings, readStarted: number) => void;
const readers = new Map<Reader, () => boolean>();

/// `editing` says whether the page has unsaved work of its own.
export function onSettingsReadAgain(fn: Reader, editing: () => boolean = () => false): () => void {
	readers.set(fn, editing);
	return () => void readers.delete(fn);
}

function editingSomewhere(): boolean {
	for (const editing of readers.values()) {
		try {
			if (editing()) return true;
		} catch (e) {
			console.warn('settings read again: a page did not say whether it is edited', e);
		}
	}
	return false;
}

/// `readStarted` is the `settingsMoment()` taken before the read was sent.
/// Never throws: the signals are already written when this runs.
export function tellSettingsReadAgain(settings: LoadedSettings, readStarted: number): void {
	for (const fn of [...readers.keys()]) {
		try {
			fn(settings, readStarted);
		} catch (e) {
			console.warn('settings read again: a page did not take it', e);
		}
	}
}

/// What one read of the settings found. `putAppWide` writes the values every
/// view reads (units, map style, undo window, Gym and Nutrition) and awaits
/// nothing.
export interface SettingsRead {
	settings: LoadedSettings;
	putAppWide: () => void;
}

type ReadSettings = () => Promise<SettingsRead | null>;
let owedRead: ReadSettings | null = null;

/// The one way a read made because the settings changed reaches the screen.
/// Nothing it found is written, app-wide or on a page, until the read is
/// known to be no older than the tab's last answered save. A read sent before
/// that save is dropped whole and made again. While a page is being edited
/// the read is dropped whole too and made again when the edit ends: the save
/// in flight is not in it, and the page has already shown its own value
/// app-wide. `read` answers null when there is nothing to show (signed out);
/// what it throws is the caller's.
export async function takeSettingsRead(read: ReadSettings): Promise<void> {
	for (;;) {
		const readStarted = settingsMoment();
		const got = await read();
		if (!got) return;
		if (editingSomewhere()) {
			owedRead = read;
			return;
		}
		if (readBeforeLastSave(readStarted)) continue;
		// A read sent later is already on screen.
		if (readStarted < shownFrom) return;
		shownFrom = readStarted;
		got.putAppWide();
		tellSettingsReadAgain(got.settings, readStarted);
		return;
	}
}

function takeOwedRead(): void {
	if (!owedRead || editingSomewhere()) return;
	const read = owedRead;
	owedRead = null;
	takeSettingsRead(read).catch((e) => console.warn('settings: a change made elsewhere was not shown', e));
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
/// So is anything read before the tab's last edit ended, whoever sent the
/// read and whichever page the edit was on: it may hold the value from
/// before the save.
export class SettingsRefreshGate {
	#owed = false;
	#reading = 0;
	#reads = 0;

	constructor(private readonly opts: SettingsRefreshGateOptions) {}

	/// `readStarted` is the `settingsMoment()` taken before `settings` was
	/// asked for.
	changed(settings: LoadedSettings, readStarted: number): void {
		if (this.opts.editing()) {
			this.#owed = true;
			return;
		}
		if (readBeforeLastSave(readStarted)) void this.#follow(null, settingsMoment());
		else void this.#follow(settings, readStarted);
	}

	/// Call whenever an edit may have begun or ended: a save was queued or
	/// finished, a field was left, a dialog closed. Every save a page makes
	/// must reach this once it is answered, or a read sent before it could
	/// put the old value back.
	editEnded(): void {
		settingsSaved();
		if (this.opts.editing()) return;
		takeOwedRead();
		if (this.#owed) void this.#follow(null, settingsMoment());
	}

	get editing(): boolean {
		return this.opts.editing();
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
		if (readBeforeLastSave(readStarted) || this.opts.editing()) {
			this.#owed = true;
			this.editEnded();
			return;
		}
		put();
	}
}
