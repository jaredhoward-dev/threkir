<script lang="ts">
	import Modal from '#lib/components/Modal.svelte';
	import { m } from '#lib/i18n/store.svelte.ts';
	import { SESSION_CHECKIN_SCORES } from '#lib/social/session_checkin.ts';

	interface Props {
		label: string;
		lastScore: number | null;
		onstart: (score: number | null) => void;
		oncancel: () => void;
	}

	let { label, lastScore, onstart, oncancel }: Props = $props();
	const uid = $props.id();

	let score = $state<number | null>(null);
</script>

<Modal open title={m('session.checkin.title')} onclose={oncancel} narrow data-testid="session-checkin">
	<fieldset class="checkin" aria-describedby={lastScore !== null ? `${uid}-last` : undefined}>
		<legend class="checkin-label">{label}</legend>
		<div class="scores">
			{#each SESSION_CHECKIN_SCORES as s (s)}
				<label class={['checkin-score', { selected: score === s }]}>
					<input
						type="radio"
						name="{uid}-score"
						value={s}
						checked={score === s}
						onchange={() => (score = s)}
						aria-label={m('session.checkin.scoreAria', { score: s })}
						data-testid="session-checkin-score-{s}"
					/>
					<span aria-hidden="true">{s}</span>
				</label>
			{/each}
		</div>
		{#if lastScore !== null}
			<p class="last" id="{uid}-last" data-testid="session-checkin-last">
				{m('session.checkin.lastTime', { score: lastScore })}
			</p>
		{/if}
	</fieldset>
	<div class="actions">
		<button
			type="button"
			class="btn btn-secondary"
			onclick={() => onstart(null)}
			data-testid="session-checkin-skip"
		>
			{m('session.checkin.skip')}
		</button>
		<button
			type="button"
			class="btn btn-primary"
			disabled={score === null}
			onclick={() => onstart(score)}
			data-testid="session-checkin-start"
		>
			{m('session.run.start')}
		</button>
	</div>
</Modal>

<style>
	.checkin {
		border: 0;
		margin: 0;
		padding: 0;
		display: flex;
		flex-direction: column;
		gap: var(--space-md);
	}
	.checkin-label {
		font-weight: 600;
		padding: 0;
		margin-bottom: var(--space-sm);
	}
	.scores {
		display: grid;
		grid-template-columns: repeat(auto-fill, minmax(2.75rem, 1fr));
		gap: var(--space-xs);
	}
	.checkin-score {
		position: relative;
		display: flex;
		align-items: center;
		justify-content: center;
		min-height: 2.75rem;
		border: 1px solid var(--color-border);
		border-radius: var(--radius-md);
		font-variant-numeric: tabular-nums;
		cursor: pointer;
	}
	.checkin-score input {
		position: absolute;
		inset: 0;
		opacity: 0;
		margin: 0;
		cursor: pointer;
	}
	.checkin-score:has(input:focus-visible) {
		outline: 2px solid var(--color-primary);
		outline-offset: 2px;
	}
	.checkin-score.selected {
		background: var(--color-primary);
		border-color: var(--color-primary);
		color: var(--color-on-primary);
	}
	.last {
		margin: 0;
		color: var(--color-text-secondary);
	}
	.actions {
		display: flex;
		justify-content: flex-end;
		gap: var(--space-sm);
		margin-top: var(--space-lg);
	}
</style>
