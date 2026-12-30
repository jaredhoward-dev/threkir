/// The three functions behind Waiting for you (issue #1684 P3.3, decisions
/// § 3222): what connected apps asked to change, the runner's answer, and the
/// undo. Each refuses with SQLSTATE 0A000 while the `mcp_own_data_write`
/// switch is off for the caller.
import { supabase } from '../core/supabase';
import { DbError, dbError } from '../core/supabase_error';
import { SNAPSHOT_LISTS, markListsStale } from '../core/list_freshness';
import { auth } from '../stores/auth.svelte';
import { parsePreferredUnit } from '../types';
import { loadSettings } from './settings';
import { takeSettingsRead } from './settings_refresh';
import { applyShellSettings } from './shell_settings';

type Reply = { data: unknown; error: { code: string; message: string } | null };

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
	return dataOf(supabase.rpc('list_change_requests', undefined, { get: true }));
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
	return dataOf(supabase.rpc('answer_change_request', { p_id: id, p_approve: approve }));
}

export function sendUndo(id: string): Promise<unknown> {
	markListsStale(...SNAPSHOT_LISTS);
	return dataOf(supabase.rpc('undo_change_request', { p_id: id }));
}

/// Reads the settings again and puts them on the app-wide signals, after a
/// setting an app asked for was approved or undone: the root layout loads
/// them only at sign-in. The profile's unit column is read too, because an
/// undo can hand the distance unit back to it. Throws when the settings could
/// not be read; the answer is saved either way, and the caller only logs it.
/// `savedCopy` is for a tab told by another tab (`followSettingsChanges`):
/// the tab that made the change wrote this browser's saved copy, so offline
/// it is the newer one. Nothing is written here: `takeSettingsRead` decides
/// whether the read is shown, and writes the unit column with the rest.
export function showChangedSettings(from: { savedCopy?: boolean } = {}): Promise<void> {
	return takeSettingsRead(async () => {
		const uid = auth.user?.id;
		if (!uid) return null;
		const [settings, profile] = await Promise.all([
			loadSettings(uid),
			supabase.rpc('get_my_profile', undefined, { get: true }).maybeSingle(),
		]);
		if (auth.user?.id !== uid) return null;
		if (settings.fromCache && (!from.savedCopy || settings.universalUnknown)) {
			throw new Error('settings not read from the server');
		}
		if (profile.error) console.warn('settings: profile unit not read', profile.error);
		return {
			settings,
			putAppWide: () => {
				if (auth.user?.id !== uid) return;
				// Another tab may have signed in as somebody else since this one loaded.
				if (!profile.error && profile.data?.id === uid) {
					auth.notePreferredUnit(parsePreferredUnit(profile.data.preferred_unit));
				}
				applyShellSettings(settings, auth.user.preferred_unit);
			},
		};
	});
}
