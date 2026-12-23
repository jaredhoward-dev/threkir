import { m } from '../i18n/store.svelte';
import { showToast } from '../stores/toast.svelte';
import { DELETED_ITEM_KIND_KEYS, type DeletedItemKind } from './recently_deleted';

/// Longer than an ordinary toast, because this one carries a link.
const TOAST_MS = 8000;

export function deletedItemName(kind: DeletedItemKind, name: string | null | undefined): string {
	return name?.trim() || m(DELETED_ITEM_KIND_KEYS[kind]);
}

/// Said after a delete that went to the trash, with the way back.
export function toastMovedToTrash(kind: DeletedItemKind, name: string | null | undefined): void {
	showToast(m('recentlyDeleted.moved', { name: deletedItemName(kind, name) }), 'success', TOAST_MS, {
		label: m('recentlyDeleted.title'),
		href: '/settings/account/deleted',
	});
}
