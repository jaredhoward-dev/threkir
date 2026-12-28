<script lang="ts">
	// Change the run's activity type, the self-fix for course times a ride
	// left off the boards (issue #1455, decisions § 2635). Offers only the
	// types the boards count; the page saves it through updateRunActivityType.
	import Modal from '../Modal.svelte';
	import { m } from '#lib/i18n/store.svelte.ts';
	import { activityTypeLabel } from '#lib/runs/activity_type.svelte.ts';
	import { ACTIVITY_TYPE_ICONS } from '#lib/runs/activity_type.ts';
	import { ON_FOOT_ACTIVITY_TYPES } from '#lib/parks/park_course_standing.ts';
	import type { ActivityType } from '#lib/types.ts';
	import type { FocusTarget } from '#lib/util/focus_handoff.ts';

	interface Props {
		open: boolean;
		onclose: () => void;
		/// Saves the change; resolves when the page has handled the outcome.
		onconfirm: (to: ActivityType) => Promise<void>;
		/// Where focus goes when the button that opened this is gone on close.
		returnFocus?: FocusTarget;
	}

	let { open, onclose, onconfirm, returnFocus }: Props = $props();

	let choice = $state<ActivityType>('run');
	let busy = $state(false);

	function handleClose() {
		if (busy) return;
		choice = 'run';
		onclose();
	}

	async function handleSubmit() {
		if (busy) return;
		busy = true;
		try {
			await onconfirm(choice);
		} finally {
			busy = false;
		}
	}
</script>

<Modal {open} title={m('runDetail.parkCourseActivityTitle')} narrow onclose={handleClose} {returnFocus} bodyClass="park-course-fix-body" data-testid="park-course-activity-dialog">
	<p class="intro">{m('runDetail.parkCourseActivityBody')}</p>

	<fieldset class="choices">
		<legend class="visually-hidden">{m('runDetail.activity')}</legend>
		{#each ON_FOOT_ACTIVITY_TYPES as type (type)}
			<label class="choice">
				<input type="radio" name="park-course-activity" value={type} bind:group={choice} data-testid="park-course-activity-{type}" />
				<span class="material-symbols" aria-hidden="true">{ACTIVITY_TYPE_ICONS[type]}</span>
				<span>{activityTypeLabel(type)}</span>
			</label>
		{/each}
	</fieldset>

	<div class="actions">
		<button type="button" class="btn btn-secondary" onclick={handleClose} disabled={busy}>
			{m('common.cancel')}
		</button>
		<button type="button" class="btn btn-primary" onclick={handleSubmit} aria-disabled={busy} data-testid="park-course-activity-submit">
			{m('runDetail.parkCourseActivitySubmit')}
		</button>
	</div>
</Modal>

<style>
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
	.choices {
		display: flex;
		flex-direction: column;
		gap: 0.4rem;
		margin: 0;
		padding: 0;
		border: none;
	}
	.choice {
		display: flex;
		align-items: center;
		gap: 0.6rem;
		min-height: 44px;
		padding: 0 0.7rem;
		border: 1px solid var(--color-border);
		border-radius: var(--radius-md);
		cursor: pointer;
	}
	.choice:has(input:checked) {
		border-color: var(--color-primary);
		background: var(--color-primary-light);
	}
	.actions {
		display: flex;
		justify-content: flex-end;
		gap: 0.5rem;
	}
</style>
