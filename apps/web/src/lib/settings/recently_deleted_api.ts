/// Reads and writes for the Recently deleted page (issue #1684 P3.7, decisions
/// § 3202, § 3213). The four functions are the only way to the trash, and each
/// refuses while the `recently_deleted` switch is off for the caller.
import { supabase } from '../core/supabase';
import { dbError } from '../core/supabase_error';
import { markListsStale } from '../core/list_freshness';
import { auth } from '../stores/auth.svelte';
import {
	DELETED_ITEMS_PAGE_SIZE,
	deletedItemsPage,
	isRecentlyDeletedOff,
	parseRestoreResult,
	runDelete,
	type DeleteChoice,
	type DeletedItem,
	type DeletedItemKind,
	type DeletedItemsPage,
	type DeleteOutcome,
	type RestoreResult,
} from './recently_deleted';

let known: { uid: string; on: Promise<boolean> } | null = null;

/// Whether the trash is on for this runner. The switch has no reader of its
/// own, so this asks the list for one row, which answers the question and can
/// never disagree with what the page itself will be told. Throws when there is
/// no definite answer, which is not kept.
export async function trashIsOn(): Promise<boolean> {
	await auth.ready();
	const uid = auth.user?.id;
	if (!uid) return false;
	if (known?.uid !== uid) known = { uid, on: probe() };
	return known.on;
}

/// Whether to offer Recently deleted to this runner: off on any failure.
export async function recentlyDeletedEnabled(): Promise<boolean> {
	return trashIsOn().catch(() => false);
}

async function probe(): Promise<boolean> {
	try {
		const { error } = await supabase.rpc('list_deleted_items', { p_limit: 1 }, { get: true });
		if (error && !isRecentlyDeletedOff(error)) throw dbError(error);
		return !error;
	} catch (e) {
		known = null;
		throw e;
	}
}

/// Deletes an item the trash can keep. `remove` is the permanent delete.
export async function deleteItem(
	kind: DeletedItemKind,
	id: string,
	choice: DeleteChoice,
	remove: () => Promise<void>,
): Promise<DeleteOutcome> {
	return runDelete(choice, {
		move: async () => {
			const { data, error } = await supabase.rpc('move_to_trash', { p_kind: kind, p_id: id });
			if (!error) return data;
			if (isRecentlyDeletedOff(error)) known = null;
			throw dbError(error);
		},
		eraseCopy: () => deleteForGood({ kind, id }),
		remove,
	});
}

/// One page of the runner's deleted items, newest first.
export async function fetchDeletedItems(before: string | null): Promise<DeletedItemsPage> {
	const { data, error } = await supabase.rpc(
		'list_deleted_items',
		{ p_before: before ?? undefined, p_limit: DELETED_ITEMS_PAGE_SIZE },
		{ get: true },
	);
	if (error) throw dbError(error);
	return deletedItemsPage(data ?? [], DELETED_ITEMS_PAGE_SIZE);
}

/// Safe to send again after a lost reply: the second answer is
/// `already_restored`.
export async function restoreDeletedItem(item: DeletedItem): Promise<RestoreResult> {
	if (item.kind === 'run') markListsStale('runs', 'history', 'routes');
	else markListsStale('history');
	const { data, error } = await supabase.rpc('restore_deleted_item', { p_kind: item.kind, p_id: item.id });
	if (error) throw dbError(error);
	const result = parseRestoreResult(data);
	if (!result) throw new Error('restore_deleted_item: unexpected answer');
	return result;
}

/// False when the item was no longer there to delete.
export async function deleteForGood(item: Pick<DeletedItem, 'kind' | 'id'>): Promise<boolean> {
	const { data, error } = await supabase.rpc('delete_for_good', { p_kind: item.kind, p_id: item.id });
	if (error) throw dbError(error);
	return data === true;
}
