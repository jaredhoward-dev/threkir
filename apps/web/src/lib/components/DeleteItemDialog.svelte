<script lang="ts">
	/// Deletes one item the trash can keep (decisions § 3225). While the trash
	/// is on it offers two outcomes, restorable or for good; while it is off,
	/// or the item is not the viewer's to restore, it is the plain confirm that
	/// a permanent delete always had. It opens only once it knows which.
	import type { ComponentProps } from 'svelte';
	import ConfirmDialog from './ConfirmDialog.svelte';
	import { m } from '#lib/i18n/store.svelte.ts';
	import { showToast } from '#lib/stores/toast.svelte.ts';
	import { trashIsOn } from '#lib/settings/recently_deleted_api.ts';
	import { deletedItemName, toastMovedToTrash } from '#lib/settings/moved_to_trash_toast.ts';
	import {
		isRecentlyDeletedOff,
		isRunInUse,
		type DeleteChoice,
		type DeletedItemKind,
		type DeleteOutcome,
	} from '#lib/settings/recently_deleted.ts';

	interface Props {
		open: boolean;
		kind: DeletedItemKind;
		name?: string | null;
		title: string;
		/// Shown when the delete is permanent.
		message: string;
		confirmLabel: string;
		failed: string | ((e: unknown) => string);
		/// Toast after a delete with no trash to name.
		deleted?: string;
		/// False when the item belongs to someone else, whose trash is not ours.
		mine?: boolean;
		remove: (choice: DeleteChoice) => Promise<DeleteOutcome>;
		ondeleted: () => unknown;
		/// Says what happened in place of the dialog's own toasts, for a delete
		/// of several items.
		announce?: (outcome: DeleteOutcome) => void;
		/// Where focus goes on close when the button that opened the dialog has
		/// gone with its row.
		returnFocus?: ComponentProps<typeof ConfirmDialog>['returnFocus'];
		'data-testid'?: string;
	}

	let {
		open = $bindable(),
		kind,
		name,
		title,
		message,
		confirmLabel,
		failed,
		deleted,
		mine = true,
		remove,
		ondeleted,
		announce,
		returnFocus,
		'data-testid': testId,
	}: Props = $props();

	/// Null until known.
	let trash = $state<boolean | null>(null);

	$effect(() => {
		trash = null;
		if (!open) return;
		if (!mine) {
			trash = false;
			return;
		}
		let current = true;
		trashIsOn(kind).then(
			(on) => {
				if (current) trash = on;
			},
			(e) => {
				if (current) fail(e);
			},
		);
		return () => {
			current = false;
		};
	});

	function fail(e: unknown) {
		console.error(`delete ${kind} failed`, e);
		open = false;
		showToast(isRunInUse(e) ? m('recentlyDeleted.runInUse') : typeof failed === 'string' ? failed : failed(e), 'error');
	}

	async function run(choice: DeleteChoice) {
		const said = deletedItemName(kind, name);
		const chosen = trash === true && choice === 'for_good';
		let outcome: DeleteOutcome;
		try {
			outcome = await remove(choice);
		} catch (e) {
			// Switched off since the dialog opened: the restore it offered is
			// gone, so it asks again as a permanent delete.
			if (choice === 'restorable' && isRecentlyDeletedOff(e)) {
				trash = false;
				showToast(m('recentlyDeleted.off'));
			} else fail(e);
			return;
		}
		if (announce) announce(outcome);
		else if (outcome === 'trashed') toastMovedToTrash(kind, name);
		else if (chosen) showToast(m('recentlyDeleted.deletedForGood', { name: said }), 'success');
		else if (deleted) showToast(deleted, 'success');
		open = false;
		await ondeleted();
	}
</script>

<ConfirmDialog
	open={open && trash !== null}
	{title}
	message={trash ? m('recentlyDeleted.choice') : message}
	{confirmLabel}
	danger={!trash}
	onconfirm={() => run(trash ? 'restorable' : 'for_good')}
	altLabel={trash ? m('recentlyDeleted.forGood') : undefined}
	altDanger
	onalt={() => run('for_good')}
	oncancel={() => (open = false)}
	{returnFocus}
	data-testid={testId}
/>
