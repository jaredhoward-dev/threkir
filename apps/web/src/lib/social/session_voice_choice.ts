import { localStore } from '../core/browser_storage';

/// Whether this runner turned the player's voice on in this browser. Kept
/// here and never synced: `voice_feedback_enabled` is on for everybody who
/// has not turned it off, and it is about runs, so following it would make a
/// browser speak to people who never asked (decisions § 3644).

const KEY_PREFIX = 'run_app.session_voice_v1';

export function sessionVoiceKey(userId: string | null | undefined): string {
	return `${KEY_PREFIX}:${userId ?? 'anon'}`;
}

export function readSessionVoice(userId: string | null | undefined): boolean {
	try {
		return localStore()?.getItem(sessionVoiceKey(userId)) === '1';
	} catch {
		return false;
	}
}

export function writeSessionVoice(userId: string | null | undefined, on: boolean): void {
	try {
		if (on) localStore()?.setItem(sessionVoiceKey(userId), '1');
		else localStore()?.removeItem(sessionVoiceKey(userId));
	} catch {
		// Storage is blocked or full: the choice holds for this session.
	}
}
