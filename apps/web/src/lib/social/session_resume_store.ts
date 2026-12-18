/// The follow-along runner's in-progress record in localStorage: one per user,
/// keyed by user id so a shared browser never offers one person's session to
/// another. The wire shape and its validation are `session_resume.ts`'s; this
/// is only the storage. Every call survives blocked storage (`localStore()`
/// is null) and a throwing write (quota, Safari private mode): resume is an
/// auxiliary layer and must never break the runner.

import { localStore } from '../core/browser_storage';
import { parseResume, serializeResume, type SessionResumeRecord } from './session_resume';

export const SESSION_RESUME_KEY_PREFIX = 'threkir.session_resume.';

export function sessionResumeKey(userId: string): string {
	return `${SESSION_RESUME_KEY_PREFIX}${userId}`;
}

export function loadSessionResume(userId: string): SessionResumeRecord | null {
	try {
		return parseResume(localStore()?.getItem(sessionResumeKey(userId)) ?? null);
	} catch (e) {
		console.warn('session resume: read failed', e);
		return null;
	}
}

export function saveSessionResume(userId: string, record: SessionResumeRecord): void {
	try {
		localStore()?.setItem(sessionResumeKey(userId), serializeResume(record));
	} catch (e) {
		console.warn('session resume: write failed', e);
	}
}

/// Drops the check-in score from the user's record, keeping the session:
/// health-data consent was withdrawn, the session was not.
export function dropSessionResumeCheckin(userId: string): void {
	const record = loadSessionResume(userId);
	if (record?.checkin) saveSessionResume(userId, { ...record, checkin: null });
}

export function clearSessionResume(userId: string): void {
	try {
		localStore()?.removeItem(sessionResumeKey(userId));
	} catch (e) {
		console.warn('session resume: clear failed', e);
	}
}
