/// The three functions behind Waiting for you (issue #1684 P3.3, decisions
/// § 3222): what connected apps asked to change, the runner's answer, and the
/// undo. Each refuses with SQLSTATE 0A000 while the `mcp_own_data_write`
/// switch is off for the caller.
import { supabase } from '../core/supabase';
import { DbError, dbError } from '../core/supabase_error';
import { SNAPSHOT_LISTS, markListsStale } from '../core/list_freshness';
import { auth } from '../stores/auth.svelte';

type Reply = { data: unknown; error: { code?: string; message: string } | null };

/// The one cast: the generated types do not list the three functions yet, so
/// every reply is `unknown` until `change_requests.ts` has read it.
const db = supabase as unknown as {
	rpc(fn: string, args: Record<string, unknown>, options?: { get: true }): PromiseLike<Reply>;
};

async function dataOf(reply: PromiseLike<Reply>): Promise<unknown> {
	const { data, error } = await reply;
	if (error) throw dbError(error);
	return data;
}

export function isWaitingOff(error: unknown): boolean {
	return error instanceof DbError && error.code === '0A000';
}

/// The rows as the database sent them; `change_requests.ts` reads them.
export function fetchChangeRows(): Promise<unknown> {
	return dataOf(db.rpc('list_change_requests', {}, { get: true }));
}

let offFor: string | null = null;

/// How many requests wait for an answer, or null when the page is not to be
/// offered: the switch is off, or the read failed. Off is remembered until the
/// page is loaded again, so Home does not ask a refused question each visit.
export async function waitingChangeCount(): Promise<number | null> {
	await auth.ready();
	const uid = auth.user?.id;
	if (!uid || offFor === uid) return null;
	try {
		const rows = await fetchChangeRows();
		return Array.isArray(rows) ? rows.filter((r) => r?.status === 'waiting').length : null;
	} catch (e) {
		if (isWaitingOff(e)) offFor = uid;
		return null;
	}
}

export function sendAnswer(id: string, approve: boolean): Promise<unknown> {
	if (approve) markListsStale(...SNAPSHOT_LISTS);
	return dataOf(db.rpc('answer_change_request', { p_id: id, p_approve: approve }));
}

export function sendUndo(id: string): Promise<unknown> {
	markListsStale(...SNAPSHOT_LISTS);
	return dataOf(db.rpc('undo_change_request', { p_id: id }));
}
