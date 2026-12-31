/// The follow-along runner's in-progress record in localStorage: one per user,
/// keyed by user id so a shared browser never offers one person's session to
/// another. The wire shape and its validation are `session_resume.ts`'s, the
/// key and the clear `session_resume_key.ts`'s; this is only the read and the
/// writes. Every call survives blocked storage (`localStore()` is null) and a
/// throwing write (quota, Safari private mode): resume is an auxiliary layer
/// and must never break the runner.

import { localStore } from '../core/browser_storage';
import { parseResume, serializeResume, type SessionResumeRecord } from './session_resume';
import { sessionResumeKey } from './session_resume_key';

export function loadSessionResume(userId: string): SessionResumeRecord | null {
	try {
		return parseResume(localStore()?.getItem(sessionResumeKey(userId)) ?? null);
	} catch (e) {
		console.warn('session resume: read failed', e);
		return null;
	}
}

/// Whether the record is now stored.
export function saveSessionResume(userId: string, record: SessionResumeRecord): boolean {
	try {
		const store = localStore();
		if (!store) return false;
		store.setItem(sessionResumeKey(userId), serializeResume(record));
		return true;
	} catch (e) {
		console.warn('session resume: write failed', e);
		return false;
	}
}

/// Drops the check-in score from the user's record, keeping the session:
/// health-data consent was withdrawn, the session was not.
export function dropSessionResumeCheckin(userId: string): void {
	const record = loadSessionResume(userId);
	if (record?.checkin) saveSessionResume(userId, { ...record, checkin: null });
}
