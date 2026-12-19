/// Where the follow-along runner's in-progress record lives in localStorage,
/// and how it is cleared. Kept apart from `session_resume_store.ts` because
/// the auth store clears the record on every session end and sits in the app
/// shell: importing the store from there put the resume parser and the pacing
/// engine in every route's download (shell_import_graph_guard.test.ts).

import { localStore } from '../core/browser_storage';

export const SESSION_RESUME_KEY_PREFIX = 'threkir.session_resume.';

export function sessionResumeKey(userId: string): string {
	return `${SESSION_RESUME_KEY_PREFIX}${userId}`;
}

export function clearSessionResume(userId: string): void {
	try {
		localStore()?.removeItem(sessionResumeKey(userId));
	} catch (e) {
		console.warn('session resume: clear failed', e);
	}
}
