<script lang="ts">
	import { charLimit } from '#lib/util/char_limit.svelte.ts';
	import { handsFocus } from '#lib/util/focus_handoff.ts';
	import { m as tr } from '#lib/i18n/store.svelte.ts';
	import { DM_BODY_MAX } from '#lib/social/dm_edit.ts';
	import type { PhotoDraft } from '#lib/social/photo_draft.svelte.ts';

	/// The foot of a direct or group conversation: the picked photo, the text
	/// box and Send.
	let {
		draft,
		photo,
		sending,
		label,
		oninput,
		onsend
	}: {
		draft: string;
		photo: PhotoDraft;
		sending: boolean;
		label?: string;
		oninput: (text: string) => void;
		onsend: () => void;
	} = $props();

	let photoInput = $state<HTMLInputElement | null>(null);

	function send() {
		if (sending || photo.preparing || (!draft.trim() && !photo.current)) return;
		onsend();
	}

	function onKeydown(e: KeyboardEvent) {
		if (e.key === 'Enter' && !e.shiftKey) {
			e.preventDefault();
			send();
		}
	}
</script>

{#if photo.current}
	<div class="photo-draft" data-testid="dm-photo-draft">
		<img src={photo.current.preview} alt={tr('messages.photoDraftAlt')} />
		<button
			type="button"
			class="btn btn-secondary btn-sm"
			onclick={handsFocus(photo.clear, ['.composer .attach:enabled', '.composer textarea'])}
			aria-label={tr('messages.photoRemove')}
			data-testid="dm-photo-remove"
		>
			<span class="material-symbols" aria-hidden="true">close</span>
		</button>
	</div>
{/if}
<div class="composer">
	{#if photo.enabled}
		<input
			bind:this={photoInput}
			type="file"
			accept="image/jpeg,image/png,image/webp"
			class="visually-hidden"
			tabindex="-1"
			onchange={(e) => void photo.pick(e.currentTarget)}
			data-testid="dm-photo-input"
		/>
		<button
			type="button"
			class="btn btn-secondary attach"
			aria-label={tr('messages.photoAttach')}
			title={tr('messages.photoAttach')}
			disabled={sending || photo.preparing}
			onclick={() => photoInput?.click()}
			data-testid="dm-attach-photo"
		>
			<span class="material-symbols" aria-hidden="true">add_photo_alternate</span>
		</button>
	{/if}
	<textarea
		value={draft}
		oninput={(e) => oninput(e.currentTarget.value)}
		onkeydown={onKeydown}
		placeholder={tr('messages.composerPlaceholder')}
		aria-label={label}
		rows="1"
		{@attach charLimit(DM_BODY_MAX, () => draft)}
	></textarea>
	<button
		class="btn btn-primary"
		onclick={send}
		aria-disabled={sending || photo.preparing || (!draft.trim() && !photo.current)}
	>
		{sending ? '…' : tr('messages.send')}
	</button>
</div>

<style>
	/* Send drops under the box before the box is too narrow to type in. */
	.composer {
		display: flex;
		flex-wrap: wrap;
		gap: 0.5rem;
		padding: var(--space-md) var(--space-lg);
		border-top: 1px solid var(--color-border);
	}
	.composer textarea {
		flex: 1 1 8rem;
		min-width: 0;
		resize: none;
		border: 1px solid var(--color-border);
		border-radius: var(--radius-md);
		padding: 0.5rem 0.7rem;
		font: inherit;
		background: var(--color-bg);
		color: var(--color-text);
	}
	.composer .attach {
		flex: 0 0 auto;
		min-width: 2.75rem;
	}
	.composer > :global(:last-child) {
		margin-inline-start: auto;
	}
	.photo-draft {
		display: flex;
		align-items: flex-start;
		gap: 0.5rem;
		padding: var(--space-sm) var(--space-lg) 0;
	}
	.photo-draft img {
		max-height: 6rem;
		max-width: 10rem;
		border-radius: var(--radius-md);
		object-fit: cover;
	}
</style>
