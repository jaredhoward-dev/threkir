<script lang="ts">
	import AvatarCropDialog from './AvatarCropDialog.svelte';
	import ConfirmDialog from './ConfirmDialog.svelte';
	import { uploadClubLogo, removeClubLogo } from '#lib/core/data.ts';
	import { AVATAR_SOURCE_MAX_BYTES } from '#lib/util/avatar_render.ts';
	import { showToast } from '#lib/stores/toast.svelte.ts';
	import { m } from '#lib/i18n/store.svelte.ts';
	import { errorCopy } from '#lib/i18n/error_copy.ts';

	/// The club logo's file picker, crop step and confirmed remove, with no
	/// buttons of its own: the club page's action menu calls `pick` and
	/// `askRemove`.
	interface Props {
		clubId: string;
		onchange: (url: string | null) => void;
	}

	let { clubId, onchange }: Props = $props();

	let fileInput = $state<HTMLInputElement | null>(null);
	// The picked file waits here while the crop dialog is open; only the
	// cropped, re-encoded square is uploaded.
	let cropFile = $state<File | null>(null);
	let busy = $state(false);
	let uploading = $state(false);
	let showRemoveConfirm = $state(false);

	export function pick() {
		if (!busy) fileInput?.click();
	}

	export function askRemove() {
		if (!busy) showRemoveConfirm = true;
	}

	function handleSelect(e: Event) {
		const input = e.currentTarget as HTMLInputElement;
		const file = input.files?.[0];
		input.value = '';
		if (!file) return;
		if (file.size > AVATAR_SOURCE_MAX_BYTES) {
			showToast(m('clubLogo.failed', { error: m('avatarCrop.tooLarge') }), 'error');
			return;
		}
		cropFile = file;
	}

	async function handleCropped(cropped: File) {
		cropFile = null;
		busy = true;
		uploading = true;
		try {
			onchange(await uploadClubLogo(clubId, cropped));
			showToast(m('clubLogo.saved'), 'success');
		} catch (err) {
			showToast(m('clubLogo.failed', { error: errorCopy(err, m, 'clubLogo.failed') }), 'error');
		} finally {
			busy = false;
			uploading = false;
		}
	}

	// The delete hits Storage and cannot be undone, so it confirms first.
	async function handleRemove() {
		showRemoveConfirm = false;
		busy = true;
		try {
			await removeClubLogo(clubId);
			onchange(null);
			showToast(m('clubLogo.removed'), 'success');
		} catch (err) {
			showToast(m('clubLogo.failed', { error: errorCopy(err, m, 'clubLogo.failed') }), 'error');
		} finally {
			busy = false;
		}
	}
</script>

<input
	bind:this={fileInput}
	type="file"
	accept="image/jpeg,image/png,image/webp"
	onchange={handleSelect}
	hidden
	data-testid="club-logo-file-input"
/>
{#if uploading}
	<p class="logo-status" role="status" data-testid="club-logo-status">{m('clubLogo.uploading')}</p>
{/if}

<AvatarCropDialog
	file={cropFile}
	title={m('clubLogo.cropTitle')}
	onconfirm={handleCropped}
	oncancel={() => (cropFile = null)}
/>

<ConfirmDialog
	open={showRemoveConfirm}
	title={m('clubLogo.removeConfirmTitle')}
	message={m('clubLogo.removeConfirmMessage')}
	confirmLabel={m('clubLogo.remove')}
	onconfirm={handleRemove}
	oncancel={() => (showRemoveConfirm = false)}
	danger
/>

<style>
	.logo-status {
		margin: 0;
		font-size: 0.8rem;
		color: var(--color-text-secondary);
	}
</style>
