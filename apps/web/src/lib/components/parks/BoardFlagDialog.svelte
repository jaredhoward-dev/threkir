<script lang="ts">
	// "Flag this time" on a park course board entry (issue #1455, decisions
	// § 2634). flag_segment_effort holds every rule; enough distinct flags put
	// the time under review. The runner is never told who flagged it.
	import { charLimit } from '#lib/util/char_limit.svelte.ts';
	import Modal from '../Modal.svelte';
	import { errorCopy } from '#lib/i18n/error_copy.ts';
	import { flagSegmentEffort } from '#lib/core/data.ts';
	import { showToast } from '#lib/stores/toast.svelte.ts';
	import { m } from '#lib/i18n/store.svelte.ts';
	import { FLAG_NOTE_MAX, flagNoteValid } from '#lib/parks/flag_time.ts';

	interface Props {
		open: boolean;
		effortId: string;
		runnerName: string;
		timeLabel: string;
		onclose: () => void;
	}

	let { open, effortId, runnerName, timeLabel, onclose }: Props = $props();

	let note = $state('');
	let busy = $state(false);
	let error = $state<string | null>(null);

	const canSubmit = $derived(!busy && flagNoteValid(note));

	function finish() {
		note = '';
		error = null;
		busy = false;
		onclose();
	}

	// A send in flight keeps the dialog open, so its answer is seen.
	function handleClose() {
		if (busy) return;
		finish();
	}

	async function handleSubmit() {
		if (!canSubmit) return;
		busy = true;
		error = null;
		try {
			await flagSegmentEffort(effortId, note);
			showToast(m('boardFlag.sent'), 'success');
			finish();
		} catch (e) {
			error = errorCopy(e, m, 'boardFlag.errorFailed', 'boardFlag.errorFailed');
		} finally {
			busy = false;
		}
	}
</script>

<Modal {open} title={m('boardFlag.title')} narrow onclose={handleClose} bodyClass="board-flag-body" data-testid="board-flag-dialog">
	<p class="intro"><strong>{runnerName}</strong> · {timeLabel}</p>
	<p class="intro">{m('boardFlag.body')}</p>
	<p class="reason">{m('boardFlag.reason')}</p>

	<label class="field">
		<span class="section-label">{m('boardFlag.noteLabel')}</span>
		<textarea bind:value={note} rows="3" {@attach charLimit(FLAG_NOTE_MAX, () => note)} data-testid="board-flag-note"></textarea>
	</label>

	{#if error}
		<p class="error" role="alert" data-testid="board-flag-error">{error}</p>
	{/if}

	<div class="actions">
		<button type="button" class="btn btn-secondary" onclick={handleClose} disabled={busy}>
			{m('common.cancel')}
		</button>
		<button type="button" class="btn btn-primary" onclick={handleSubmit} aria-disabled={!canSubmit} data-testid="board-flag-submit">
			{m('boardFlag.submit')}
		</button>
	</div>
</Modal>

<style>
	:global(.board-flag-body) {
		display: flex;
		flex-direction: column;
		gap: 0.9rem;
	}
	.intro,
	.reason {
		margin: 0;
		font-size: 0.85rem;
		line-height: 1.45;
		color: var(--color-text-secondary);
	}
	.reason {
		font-weight: 600;
	}
	.field {
		display: flex;
		flex-direction: column;
		gap: 0.35rem;
	}
	.section-label {
		font-weight: 600;
		font-size: 0.85rem;
	}
	textarea {
		padding: 0.5rem 0.7rem;
		border: 1px solid var(--color-border);
		border-radius: var(--radius-md);
		background: var(--color-surface);
		font: inherit;
		color: inherit;
		resize: vertical;
	}
	textarea:focus-visible {
		outline: 2px solid var(--color-primary);
		outline-offset: 2px;
	}
	.error {
		margin: 0;
		padding: 0.5rem 0.7rem;
		border-radius: var(--radius-md);
		background: var(--color-danger-light);
		color: var(--color-danger-text);
		font-size: 0.85rem;
	}
	.actions {
		display: flex;
		justify-content: flex-end;
		gap: 0.5rem;
	}
</style>
