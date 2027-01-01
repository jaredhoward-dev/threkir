<script lang="ts">
	import { m } from '#lib/i18n/store.svelte.ts';
	import Modal from '#lib/components/Modal.svelte';

	/// What the player's close button and End session ask. Its buttons are
	/// stacked, so all four read in full on the narrowest phone.
	interface Props {
		open: boolean;
		done: number;
		total: number;
		/** Something was completed, so there is a workout to save. */
		canSave: boolean;
		onreview: () => void;
		onstop: () => void;
		onkeepgoing: () => void;
		ondiscard: () => void;
	}

	let { open, done, total, canSave, onreview, onstop, onkeepgoing, ondiscard }: Props = $props();
	const uid = $props.id();
</script>

<Modal
	{open}
	title={m('session.run.endTitle')}
	narrow
	onclose={onkeepgoing}
	data-testid="session-abandon-dialog"
>
	<div class="choice">
		<p>{canSave ? m('session.run.endBody', { done, total }) : m('session.run.nothingDone')}</p>
		<p id="{uid}-stop">{m('session.run.stopBody')}</p>
		{#if canSave}
			<button type="button" class="btn btn-primary" onclick={onreview}>
				{m('session.run.reviewAndSave')}
			</button>
		{/if}
		<button
			type="button"
			class="btn btn-outline"
			aria-describedby="{uid}-stop"
			onclick={onstop}
			data-testid="session-stop-for-now"
		>
			{m('session.run.stopForNow')}
		</button>
		<button type="button" class="btn btn-outline" onclick={onkeepgoing}>
			{m('session.run.keepGoing')}
		</button>
		<button type="button" class="btn btn-outline discard" onclick={ondiscard}>
			{m('session.run.discardConfirm')}
		</button>
	</div>
</Modal>

<style>
	.choice {
		display: flex;
		flex-direction: column;
		gap: var(--space-sm);
	}
	p {
		margin: 0 0 var(--space-xs);
		color: var(--color-text-secondary);
		line-height: 1.5;
	}
	.btn {
		min-height: 3rem;
	}
	.discard {
		color: var(--color-danger-text);
	}
</style>
