/// A change that waited in the queue was sent, and the server kept something
/// else (decisions § 3695). Nobody is waiting on that send, so the shell says it
/// once. One that happens before the shell listens is said when it does.

/// Written without anybody choosing it, so there is nothing to tell them.
const OWN_KEYS: ReadonlySet<string> = new Set(['time_zone']);

let owed = false;
let say: (() => void) | null = null;

function tell(): void {
	if (!owed || !say) return;
	owed = false;
	say();
}

export function settingsNotKept(keys: readonly string[]): void {
	if (keys.every((key) => OWN_KEYS.has(key))) return;
	owed = true;
	tell();
}

export function onSettingsNotKept(fn: () => void): () => void {
	say = fn;
	tell();
	return () => {
		if (say === fn) say = null;
	};
}

/// The person it was for has signed out.
export function forgetSettingsNotKept(): void {
	owed = false;
}
