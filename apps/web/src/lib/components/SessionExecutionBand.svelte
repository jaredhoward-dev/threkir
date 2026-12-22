<script lang="ts">
	import { m } from '#lib/i18n/store.svelte.ts';
	import type { SessionStep } from '#lib/social/session_steps.ts';
	import { sessionStepLabel, sessionStepName } from '#lib/social/session_step_label.ts';

	interface Props {
		step: SessionStep;
		/** The step after this one, previewed while a rest runs. */
		next?: SessionStep | null;
		index: number;
		total: number;
		remainingS: number | null;
		/** The step waits on Start: its length shows, and Done does not. */
		waiting?: boolean;
		onDone: () => void;
		onSkip: () => void;
		onEnd: () => void;
	}

	let { step, next = null, index, total, remainingS, waiting = false, onDone, onSkip, onEnd }: Props = $props();

	const isTimed = $derived(step.kind !== 'reps' && (step.durationS ?? 0) > 0);

	const movementName = $derived(sessionStepName(m, step));

	// It ends this movement, not the workout, so it says which.
	const doneLabel = $derived(
		index + 1 === total
			? m('session.run.finish')
			: step.kind === 'rest'
				? m('session.run.endRest')
				: m('session.run.done')
	);

	const progress = $derived.by(() => {
		if (!isTimed || remainingS === null) return 0;
		const total = step.durationS ?? 0;
		if (total <= 0) return 1;
		return Math.min(1, Math.max(0, (total - remainingS) / total));
	});
</script>

<div class="band" data-testid="session-execution-band" data-step={index}>
	<p class="counter">{m('session.run.stepCount', { index: index + 1, total })}</p>
	{#if step.roundCount > 1}
		<p class="counter" data-testid="session-round">
			{m('session.run.round', { round: step.round, total: step.roundCount })}
		</p>
	{/if}
	<h2 class="movement" data-testid="session-step-name">{movementName}</h2>

	{#if isTimed && remainingS !== null}
		<div
			class="countdown"
			role="timer"
			aria-live="off"
			aria-label={m('session.run.remaining', { seconds: remainingS })}
		>
			<span class="remaining" data-testid="session-remaining">{remainingS}</span>
			<div class="bar" aria-hidden="true">
				<div class="bar-fill" style="width: {progress * 100}%"></div>
			</div>
		</div>
	{:else if isTimed}
		<p class="target" data-testid="session-target">
			{m('session.run.remaining', { seconds: step.durationS ?? 0 })}
		</p>
	{/if}

	{#if step.kind === 'rest' && next}
		<p class="next" data-testid="session-next">
			{m('session.run.next', { step: sessionStepLabel(m, next) })}
		</p>
	{/if}

	{#if step.cue}
		<p class="cue">{step.cue}</p>
	{/if}
	{#if step.tempo}
		<p class="tempo">{step.tempo}</p>
	{/if}

	<div class="actions">
		<!-- Start is the one filled button while the step waits; a Done before
		     it has run would only record a skip. -->
		{#if !waiting}
			<button type="button" class="btn btn-primary" onclick={onDone} data-testid="session-done">
				{doneLabel}
			</button>
		{/if}
		<button type="button" class="btn btn-secondary" onclick={onSkip} data-testid="session-skip">
			{m('session.run.skip')}
		</button>
		<button type="button" class="btn btn-secondary" onclick={onEnd} data-testid="session-abandon">
			{m('session.run.abandon')}
		</button>
	</div>
</div>

<style>
	.band {
		display: flex;
		flex-direction: column;
		align-items: center;
		gap: var(--space-md);
		text-align: center;
	}
	.counter {
		color: var(--color-text-secondary);
		font-size: 0.85rem;
		margin: 0;
	}
	.movement {
		margin: 0;
		font-size: 1.6rem;
	}
	.countdown {
		display: flex;
		flex-direction: column;
		align-items: center;
		gap: var(--space-sm);
		width: 100%;
		max-width: 22rem;
	}
	.remaining {
		font-size: 3rem;
		font-weight: 700;
		font-variant-numeric: tabular-nums;
	}
	.bar {
		width: 100%;
		height: 0.5rem;
		border-radius: var(--radius-md);
		background: var(--color-fill-subtle);
		overflow: hidden;
	}
	.bar-fill {
		height: 100%;
		background: var(--color-primary);
		transition: width 0.25s linear;
	}
	.target {
		margin: 0;
		font-weight: 600;
		color: var(--color-text-secondary);
		font-variant-numeric: tabular-nums;
	}
	.next {
		margin: 0;
		font-weight: 600;
	}
	.cue {
		color: var(--color-text-secondary);
		margin: 0;
		max-width: 28rem;
	}
	.tempo {
		color: var(--color-text-secondary);
		font-size: 0.85rem;
		margin: 0;
	}
	.actions {
		display: flex;
		gap: var(--space-sm);
		flex-wrap: wrap;
		justify-content: center;
	}
</style>
