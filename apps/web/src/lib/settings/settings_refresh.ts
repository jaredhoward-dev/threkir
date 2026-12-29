import type { LoadedSettings } from './settings_overlay';

/// What an open settings page does when this tab reads the settings again
/// because they changed elsewhere (decisions § 3573). The read is the one the
/// settings ping already causes (`showChangedSettings`, § 3559); this only
/// hands its result to the page that is open.

type Reader = (settings: LoadedSettings) => void;
const readers = new Set<Reader>();

export function onSettingsReadAgain(fn: Reader): () => void {
	readers.add(fn);
	return () => void readers.delete(fn);
}

/// Never throws: the signals are already written when this runs.
export function tellSettingsReadAgain(settings: LoadedSettings): void {
	for (const fn of [...readers]) {
		try {
			fn(settings);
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

export interface SettingsRefreshGateOptions {
	/// The person has a change of their own on this page that is not saved.
	editing: () => boolean;
	/// Put settings on the page's controls; null asks for a new read, because
	/// the ones heard while editing are older than the edit just saved.
	apply: (settings: LoadedSettings | null) => void;
}

/// The rule: a page with nothing unsaved takes the change at once; a page
/// being edited keeps every control and reads again when the edit ends.
export class SettingsRefreshGate {
	#owed = false;

	constructor(private readonly opts: SettingsRefreshGateOptions) {}

	changed(settings: LoadedSettings): void {
		if (this.opts.editing()) {
			this.#owed = true;
			return;
		}
		this.#owed = false;
		this.opts.apply(settings);
	}

	/// Call whenever an edit may have ended: a save finished, a field was left.
	editEnded(): void {
		if (!this.#owed || this.opts.editing()) return;
		this.#owed = false;
		this.opts.apply(null);
	}

	get owed(): boolean {
		return this.#owed;
	}
}
