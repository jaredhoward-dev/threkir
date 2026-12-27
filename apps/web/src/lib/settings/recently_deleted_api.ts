/// Reads and writes for the Recently deleted page (issue #1684 P3.7, decisions
/// § 3202, § 3213). The four functions are the only way to the trash, and each
/// refuses while the `recently_deleted` switch is off for the caller.
import { supabase } from '../core/supabase';
import { TABLES } from '../core/schema';
import { dbError } from '../core/supabase_error';
import { markListsStale } from '../core/list_freshness';
import { auth } from '../stores/auth.svelte';
import {
	atRunVersion,
	DELETED_ITEMS_PAGE_SIZE,
	deletedItemsPage,
	isRecentlyDeletedOff,
	parseRestoreResult,
	runDelete,
	runIdsInTrash,
	runsInTrash,
	type DeleteChoice,
	type DeletedItem,
	type DeletedItemKind,
	type DeletedItemsPage,
	type DeleteOutcome,
	type RestoreResult,
} from './recently_deleted';

type Switch = 'items' | 'runs';
const known = new Map<Switch, { uid: string; on: Promise<boolean> }>();

/// No run has this id, so moving it asks the switch and changes nothing.
const NO_RUN = '00000000-0000-0000-0000-000000000000';

/// Whether the trash takes this kind of item for this runner. The switches have
/// no reader of their own, so this asks the list for one row, which can never
/// disagree with what the page itself will be told; runs have a second switch,
/// which only a move answers for (decisions § 3224, § 3237). Throws when there
/// is no definite answer, which is not kept.
export async function trashIsOn(kind: DeletedItemKind): Promise<boolean> {
	await auth.ready();
	const uid = auth.user?.id;
	if (!uid) return false;
	const which = kind === 'run' ? 'runs' : 'items';
	let entry = known.get(which);
	if (entry?.uid !== uid) {
		entry = { uid, on: probe(which) };
		known.set(which, entry);
	}
	return entry.on;
}

/// Whether to offer Recently deleted to this runner: off on any failure.
export async function recentlyDeletedEnabled(): Promise<boolean> {
	return trashIsOn('food').catch(() => false);
}

async function probe(which: Switch): Promise<boolean> {
	try {
		const { error } = await (which === 'runs'
			? supabase.rpc('move_to_trash', { p_kind: 'run', p_id: NO_RUN })
			: supabase.rpc('list_deleted_items', { p_limit: 1 }, { get: true }));
		if (error && !isRecentlyDeletedOff(error)) throw dbError(error);
		return !error;
	} catch (e) {
		known.delete(which);
		throw e;
	}
}

function sendAtRunVersion(
	id: string,
	send: (updatedAt: string | undefined) => PromiseLike<{ data: unknown; error: unknown }>,
): Promise<unknown> {
	return atRunVersion(
		async () => {
			const { data, error } = await supabase.from(TABLES.runs).select('updated_at').eq('id', id).maybeSingle();
			if (error) throw dbError(error);
			return data;
		},
		async (updatedAt) => {
			const { data, error } = await send(updatedAt);
			if (error) throw dbError(error);
			return data;
		},
	);
}

/// Deletes a run with no way back. The server deletes the row and lists its
/// files to be erased together, so none goes while the run stays. A run already
/// gone counts as deleted.
export async function eraseRunRow(id: string): Promise<void> {
	const answer = await sendAtRunVersion(id, (updatedAt) =>
		supabase.rpc('delete_run_for_good', { p_id: id, p_expected_updated_at: updatedAt }),
	);
	if (answer !== 'deleted' && answer !== 'not_found') throw new Error('delete_run_for_good: unexpected answer');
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
			const move = (updatedAt?: string) =>
				supabase.rpc('move_to_trash', { p_kind: kind, p_id: id, p_expected_updated_at: updatedAt });
			try {
				if (kind === 'run') return await sendAtRunVersion(id, move);
				const { data, error } = await move();
				if (error) throw dbError(error);
				return data;
			} catch (e) {
				if (isRecentlyDeletedOff(e)) known.clear();
				throw e;
			}
		},
		eraseCopy: () => deleteForGood({ kind, id }),
		remove,
	});
}

/// The ids of the runner's runs in the trash; none while it is off. Throws when
/// they could not all be read.
export async function trashedRunIds(): Promise<Set<string>> {
	return runIdsInTrash(fetchDeletedItems);
}

/// When each of the runner's runs in the trash started, by id. As
/// `trashedRunIds` otherwise.
export async function trashedRunStarts(): Promise<Map<string, string | null>> {
	return runsInTrash(fetchDeletedItems);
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
