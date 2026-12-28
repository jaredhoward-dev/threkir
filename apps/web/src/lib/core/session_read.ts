// What the browser's sign-in says, with "could not be refreshed" kept apart
// from "nobody is signed in" (decisions § 3486). Pure, so it runs under
// `tsx --test`; `session.ts` binds it to the app's client.

import type { Session } from '@supabase/supabase-js';

import { dbError, SIGN_IN_UNREAD } from './supabase_error';

export interface SessionSource {
	getSession(): Promise<{ data: { session: Session | null }; error: unknown }>;
}

export interface SessionRead {
	session: Session | null;
	/// Set when a stored sign-in has expired and could not be refreshed. Who
	/// is looking is then unknown, and requests go out as an anonymous viewer.
	error: Error | null;
}

/// The library's failure under the app's own code, so a page can tell it from
/// a failed query. A copy: the library hands out the same object for a minute.
class SignInUnreadError extends Error {
	readonly code = SIGN_IN_UNREAD;
	readonly status: number | undefined;

	constructor(cause: unknown) {
		const { name, message, status } = (cause ?? {}) as { name?: unknown; message?: unknown; status?: unknown };
		super(typeof message === 'string' ? message : '');
		this.name = typeof name === 'string' ? name : 'SignInUnreadError';
		this.status = typeof status === 'number' ? status : undefined;
	}
}

/// supabase-js answers a null session both for a refresh that could not reach
/// the server and for one the server refused, with an error each time. Only the
/// refusal drops the stored sign-in, so a second ask tells them apart: signed
/// out answers without an error. The library remembers a failed refresh for a
/// minute, so the second ask costs no request.
export async function readSessionFrom(auth: SessionSource): Promise<SessionRead> {
	let read = await auth.getSession();
	if (read.error) read = await auth.getSession();
	return { session: read.data.session, error: read.error ? new SignInUnreadError(read.error) : null };
}

/// The session, or null for a viewer who is signed out. Throws when the
/// sign-in could not be read.
export async function requireSessionFrom(auth: SessionSource): Promise<Session | null> {
	const { session, error } = await readSessionFrom(auth);
	if (error) throw dbError(error);
	return session;
}
