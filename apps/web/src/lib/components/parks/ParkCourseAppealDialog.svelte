<script lang="ts">
	// "Ask for a review" of the runner's own off-board park course time (issue
	// #1455, decisions § 2635). appeal_segment_effort holds every rule; the
	// appeal changes nothing by itself, a person decides in the report queue.
	// The note is optional (decisions § 2669).
	import { charLimit } from '#lib/util/char_limit.svelte.ts';
	import Modal from '../Modal.svelte';
	import { errorCopy } from '#lib/i18n/error_copy.ts';
	import { appealSegmentEffort } from '#lib/core/data.ts';
	import { showToast } from '#lib/stores/toast.svelte.ts';
	import { m } from '#lib/i18n/store.svelte.ts';
	import { FLAG_NOTE_MAX } from '#lib/parks/flag_time.ts';
	import { appealNoteValid } from '#lib/parks/park_course_standing.ts';
	import type { FocusTarget } from '#lib/util/focus_handoff.ts';

	interface Props {
		open: boolean;
		effortId: string;
		/// "Lake Loop · 21:42", naming the time asked about.
		label: string;
		onclose: () => void;
		onsent: (effortId: string) => void;
		/// Where focus goes when the button that opened this is gone on close.
		returnFocus?: FocusTarget;
	}

	let { open, effortId, label, onclose, onsent, returnFocus }: Props = $props();

	let note = $state('');
	let busy = $state(false);
	let error = $state<string | null>(null);

	const canSubmit = $derived(!busy && appealNoteValid(note));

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
			await appealSegmentEffort(effortId, note);
			showToast(m('runDetail.parkCourseAppealSent'), 'success');
			onsent(effortId);
			finish();
		} catch (e) {
			error = errorCopy(e, m, 'runDetail.parkCourseAppealErrorFailed', 'runDetail.parkCourseAppealErrorFailed');
		} finally {
			busy = false;
		}
	}
</script>

<Modal {open} title={m('runDetail.parkCourseAppealTitle')} narrow onclose={handleClose} {returnFocus} bodyClass="park-course-fix-body" data-testid="park-course-appeal-dialog">
	<p class="intro"><strong>{label}</strong></p>
	<p class="intro">{m('runDetail.parkCourseAppealBody')}</p>

	<label class="field">
		<span class="section-label">{m('runDetail.parkCourseAppealNoteLabel')} <span class="optional">{m('runDetail.parkCourseAppealNoteOptional')}</span></span>
		<textarea bind:value={note} rows="3" {@attach charLimit(FLAG_NOTE_MAX, () => note)} data-testid="park-course-appeal-note"></textarea>
	</label>

	{#if error}
		<p class="error" role="alert" data-testid="park-course-appeal-error">{error}</p>
	{/if}

	<div class="actions">
		<button type="button" class="btn btn-secondary" onclick={handleClose} disabled={busy}>
			{m('common.cancel')}
		</button>
		<button type="button" class="btn btn-primary" onclick={handleSubmit} aria-disabled={!canSubmit} data-testid="park-course-appeal-submit">
			{m('runDetail.parkCourseAppealSubmit')}
		</button>
	</div>
</Modal>

<style>
	.optional {
		font-weight: 400;
		color: var(--color-text-secondary);
	}
	:global(.park-course-fix-body) {
		display: flex;
		flex-direction: column;
		gap: 0.9rem;
	}
	.intro {
		margin: 0;
		font-size: 0.85rem;
		line-height: 1.45;
		color: var(--color-text-secondary);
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
