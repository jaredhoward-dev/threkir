import { m } from '../i18n/store.svelte';
import { showToast } from '../stores/toast.svelte';
import type { BulkDeleteOutcome, DeletedItemKind } from './recently_deleted';
import { DELETED_ITEM_KIND_KEYS } from './recently_deleted_copy';

/// Longer than an ordinary toast, because this one carries a link.
const TOAST_MS = 8000;

export function deletedItemName(kind: DeletedItemKind, name: string | null | undefined): string {
	return name?.trim() || m(DELETED_ITEM_KIND_KEYS[kind]);
}

const restoreLink = () => ({ label: m('recentlyDeleted.title'), href: '/settings/account/deleted' });

/// Said after a delete that went to the trash, with the way back.
export function toastMovedToTrash(kind: DeletedItemKind, name: string | null | undefined): void {
	showToast(m('recentlyDeleted.moved', { name: deletedItemName(kind, name) }), 'success', TOAST_MS, restoreLink());
}

/// What a bulk delete of runs did, and why any are still there.
export function toastRunsDeleted({ trashed, deleted, failed, inUse }: BulkDeleteOutcome): void {
	const other = failed.length - inUse;
	const parts = [
		trashed.length > 0 && m('runs.movedToast', { count: trashed.length }),
		trashed.length === 0 && (deleted.length > 0 || failed.length === 0) && m('runs.deletedToast', { count: deleted.length }),
		inUse > 0 && m('recentlyDeleted.runsInUse', { count: inUse }),
		other > 0 && m('runs.notDeletedToast', { count: other }),
	].filter((p) => p !== false);
	const tone = failed.length > 0 ? 'error' : 'success';
	if (trashed.length > 0) showToast(parts.join(' '), tone, TOAST_MS, restoreLink());
	else showToast(parts.join(' '), tone);
}
