import { localStore } from '../core/browser_storage';

/// This browser's device id, and whether the browser will remember it.
///
/// The id is minted once and kept in `localStorage`, so a return visit keeps
/// its per-device preferences. With storage off (a private window, blocked
/// site data, a full quota, SSR) the id lives in memory for the life of the
/// page and `saved` is false: every caller then leaves the server's device
/// rows alone, because a row keyed by an id nobody will present again is an
/// orphan on the account's device list (DECISION_DEVICE_ID).

export const DEVICE_ID_KEY = 'run_app.device_id';

export interface DeviceIdentity {
	id: string;
	saved: boolean;
}

let pageOnlyId: string | null = null;

function mintId(): string {
	try {
		return crypto.randomUUID();
	} catch {
		// `randomUUID` exists only in a secure context; `getRandomValues` does not need one.
		const b = crypto.getRandomValues(new Uint8Array(16));
		b[6] = (b[6] & 0x0f) | 0x40;
		b[8] = (b[8] & 0x3f) | 0x80;
		const hex = Array.from(b, (x) => x.toString(16).padStart(2, '0')).join('');
		return `${hex.slice(0, 8)}-${hex.slice(8, 12)}-${hex.slice(12, 16)}-${hex.slice(16, 20)}-${hex.slice(20)}`;
	}
}

export function deviceIdentity(): DeviceIdentity {
	// Once a page has fallen back it stays there: storage coming back
	// mid-visit must not split one page's writes across two ids.
	if (pageOnlyId !== null) return { id: pageOnlyId, saved: false };
	const store = localStore();
	if (store !== null) {
		try {
			const existing = store.getItem(DEVICE_ID_KEY);
			if (existing) return { id: existing, saved: true };
			const minted = mintId();
			store.setItem(DEVICE_ID_KEY, minted);
			// Some private modes accept the write and keep nothing.
			if (store.getItem(DEVICE_ID_KEY) === minted) return { id: minted, saved: true };
		} catch {
			// SecurityError or a full quota: fall through to the page-only id.
		}
	}
	pageOnlyId = mintId();
	return { id: pageOnlyId, saved: false };
}

export function getDeviceId(): string {
	return deviceIdentity().id;
}

/// False when this browser cannot keep a device id, so nothing per-device
/// (settings overrides, the push subscription) is written for it.
export function deviceIsSaved(): boolean {
	return deviceIdentity().saved;
}

/** @internal — test seam */
export function __resetDeviceIdentityForTests(): void {
	pageOnlyId = null;
}
