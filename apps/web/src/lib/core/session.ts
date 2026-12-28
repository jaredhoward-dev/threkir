// The one place the web app asks who is signed in (decisions § 3486).
// `session_guard.test.ts` fails on a `getSession` or `getUser` call anywhere
// else in the browser code.

import type { Session } from '@supabase/supabase-js';

import { supabase } from './supabase';
import { readSessionFrom, requireSessionFrom, type SessionRead } from './session_read';

export type { SessionRead };

/// The session with its failure beside it, for a surface that must still open
/// when the sign-in could not be refreshed. Every other reader takes one of the
/// three below, where that failure throws.
export function readSession(): Promise<SessionRead> {
	return readSessionFrom(supabase.auth);
}

export function currentSession(): Promise<Session | null> {
	return requireSessionFrom(supabase.auth);
}

/// Null means signed out, never "could not tell".
export async function sessionUserId(): Promise<string | null> {
	return (await currentSession())?.user?.id ?? null;
}

/// Null means signed out, never "could not tell".
export async function sessionAccessToken(): Promise<string | null> {
	return (await currentSession())?.access_token ?? null;
}
