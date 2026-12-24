import { m } from '../i18n/store.svelte';
import { showToast } from '../stores/toast.svelte';
import type { DeletedItemKind } from './recently_deleted';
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

/// The same for several runs at once, with how many are still there.
export function toastRunsMovedToTrash(count: number, failed: number): void {
	const moved = m('runs.movedToast', { count });
	if (failed === 0) showToast(moved, 'success', TOAST_MS, restoreLink());
	else showToast(`${moved} ${m('runs.notDeletedToast', { count: failed })}`, 'error', TOAST_MS, restoreLink());
}
