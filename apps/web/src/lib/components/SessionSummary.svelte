<script lang="ts">
	import { m } from '#lib/i18n/store.svelte.ts';
	import { formatDuration } from '#lib/format/time.ts';
	import type { MovementProgress, MovementStep, SessionProgress } from '#lib/social/session_outline.ts';
	import { sessionAmount } from '#lib/social/session_step_label.ts';

	/// What the session came to, before it is saved: how many movements were
	/// done, skipped or never reached, the time it took, and every movement to
	/// go back through. A movement done in several rounds or on two sides
	/// opens to show each one, and one with anything left can be done now.
	interface Props {
		progress: SessionProgress;
		activeS: number;
		plannedS: number;
		/** Null unless one was given and the reader's health-data consent is on. */
		checkinScore: number | null;
		oncatchup: (itemId: string) => void;
	}

	let { progress, activeS, plannedS, checkinScore, oncatchup }: Props = $props();
	const uid = $props.id();

	let open = $state<string | null>(null);

	const counts = $derived(
		[
			{ n: progress.done, label: m('session.run.statusDone'), testid: 'done', always: true },
			{ n: progress.partial, label: m('session.run.statusPartial'), testid: 'partial', always: false },
			{ n: progress.skipped, label: m('session.run.statusSkipped'), testid: 'skipped', always: true },
			{ n: progress.notReached, label: m('session.run.statusLeft'), testid: 'left', always: true }
		].filter((c) => c.always || c.n > 0)
	);

	const ICON = { done: 'check', partial: '', skipped: 'remove', current: '', upcoming: '' };

	function statusText(movement: MovementProgress): string {
		switch (movement.status) {
			case 'done':
				return movement.actualS < movement.plannedS
					? m('session.run.statusEarly')
					: m('session.run.statusDone');
			case 'partial':
				return m('session.run.statusPartial');
			case 'skipped':
				return m('session.run.statusSkipped');
			default:
				return m('session.run.statusLeft');
		}
	}

	function stepStatus({ outcome }: MovementStep): string {
		if (!outcome) return m('session.run.statusLeft');
		return outcome.status === 'skipped' ? m('session.run.statusSkipped') : m('session.run.statusDone');
	}

	const secondsOf = (actual: number, planned: number) => m('session.run.secondsOf', { actual, planned });

	function amount(movement: MovementProgress): string {
		if (movement.plannedS > 0) return secondsOf(movement.actualS, movement.plannedS);
		const first = movement.steps[0]?.step;
		return first ? sessionAmount(m, { ...first, perSide: false }) : '';
	}

	function stepAmount({ step, outcome }: MovementStep): string {
		return step.kind !== 'reps' && step.durationS
			? secondsOf(outcome?.actualS ?? 0, step.durationS)
			: sessionAmount(m, { ...step, perSide: false });
	}

	function stepLabel({ step }: MovementStep): string {
		return [
			step.roundCount > 1
				? m('session.run.round', { round: step.round, total: step.roundCount })
				: '',
			step.repeatCount > 1
				? m('session.run.repeat', { repeat: step.repeat, total: step.repeatCount })
				: '',
			step.side === 'left'
				? m('session.run.leftSide')
				: step.side === 'right'
					? m('session.run.rightSide')
					: ''
		]
			.filter(Boolean)
			.join(' · ');
	}
</script>

<div class="summary" data-testid="session-summary">
	<dl class={['counts', { four: counts.length === 4 }]}>
		{#each counts as c (c.testid)}
			<div>
				<dt>{c.label}</dt>
				<dd data-testid="session-summary-{c.testid}">{c.n}</dd>
			</div>
		{/each}
	</dl>

	<dl class="facts">
		<div>
			<span class="material-symbols" aria-hidden="true">timer</span>
			<dt>{m('session.run.activeTime')}</dt>
			<dd>
				{plannedS > 0
					? m('session.run.ofPlanned', {
							actual: formatDuration(activeS),
							planned: formatDuration(plannedS)
						})
					: formatDuration(activeS)}
			</dd>
		</div>
		{#if checkinScore !== null}
			<div data-testid="session-summary-checkin">
				<span class="material-symbols" aria-hidden="true">favorite</span>
				<dt>{m('session.run.checkinBefore')}</dt>
				<dd>{m('session.checkin.scoreAria', { score: checkinScore })}</dd>
			</div>
		{/if}
	</dl>

	{#snippet line(movement: MovementProgress)}
		<span
			class="mark {movement.status}"
			style:--part="{(100 * movement.completedSteps) / Math.max(1, movement.steps.length)}%"
			aria-hidden="true"
		>
			{#if ICON[movement.status]}<span class="material-symbols">{ICON[movement.status]}</span>{/if}
		</span>
		<span class="movement">
			<span id="{uid}-{movement.id}-name">{movement.name}</span><span class="status">{statusText(movement)}</span>
		</span>
		<span class="amount">{amount(movement)}</span>
	{/snippet}

	{#each progress.blocks as block (block.id ?? 'loose')}
		<section>
			{#if block.name}<h3>{block.name}</h3>{/if}
			<ul>
				{#each block.movements as movement (movement.id)}
					<li data-testid="session-summary-movement" data-status={movement.status}>
						<div class="line">
							{#if movement.steps.length > 1}
								<button
									type="button"
									class="row"
									aria-expanded={open === movement.id}
									aria-controls="{uid}-{movement.id}"
									onclick={() => (open = open === movement.id ? null : movement.id)}
								>
									{@render line(movement)}
									<span
										class={[
											'material-symbols chevron',
											{ open: open === movement.id },
										]}
										aria-hidden="true">expand_more</span
									>
								</button>
							{:else}
								<div class="row">{@render line(movement)}</div>
							{/if}
							{#if movement.status !== 'done'}
								<button
									type="button"
									class="btn btn-outline"
									id="{uid}-{movement.id}-do"
									aria-labelledby="{uid}-{movement.id}-do {uid}-{movement.id}-name"
									onclick={() => oncatchup(movement.id)}
									data-testid="session-catch-up"
								>
									{movement.status === 'partial'
										? m('session.run.finishIt')
										: m('session.run.doNow')}
								</button>
							{/if}
						</div>
						{#if movement.steps.length > 1}
							<ul id="{uid}-{movement.id}" class="steps" hidden={open !== movement.id}>
								{#each movement.steps as s (s.step.key)}
									<li>
										<span>{stepLabel(s)}<span class="status">{stepStatus(s)}</span></span>
										<span class="amount">{stepAmount(s)}</span>
									</li>
								{/each}
							</ul>
						{/if}
					</li>
				{/each}
			</ul>
		</section>
	{/each}
</div>

<style>
	.summary {
		flex: 1;
		width: 100%;
		min-height: 0;
		padding: var(--space-md);
		overflow-y: auto;
	}
	dl {
		margin: 0;
	}
	.counts {
		display: grid;
		grid-template-columns: repeat(3, 1fr);
		gap: var(--space-sm);
	}
	.counts.four {
		grid-template-columns: repeat(2, 1fr);
	}
	.counts div {
		display: flex;
		flex-direction: column-reverse;
		justify-content: flex-end;
		padding: var(--space-sm);
		border: 1px solid var(--color-border);
		border-radius: var(--radius-lg);
		text-align: center;
	}
	.counts dt {
		color: var(--color-text-secondary);
		font-size: 0.875rem;
	}
	.counts dd {
		margin: 0;
		font-size: 1.5rem;
		font-weight: 700;
		font-variant-numeric: tabular-nums;
	}
	.facts {
		margin: var(--space-sm) 0;
	}
	.facts div {
		display: flex;
		align-items: center;
		gap: var(--space-sm);
		min-height: 2.75rem;
	}
	.facts dt {
		flex: 1;
	}
	.facts dd {
		margin: 0;
		color: var(--color-text-secondary);
		text-align: end;
	}
	h3 {
		margin: var(--space-md) 0 var(--space-xs);
		font-size: 1.05rem;
	}
	ul {
		margin: 0;
		padding: 0;
		list-style: none;
	}
	/* The button drops under the movement where the two do not fit a line. */
	.line {
		display: flex;
		flex-wrap: wrap;
		align-items: center;
		justify-content: flex-end;
		column-gap: var(--space-sm);
	}
	.line .btn {
		min-height: var(--tap-target-min);
		margin-block: var(--space-2xs);
	}
	.row {
		display: flex;
		flex: 1 1 13rem;
		align-items: center;
		gap: var(--space-sm);
		min-width: 0;
		min-height: 3.25rem;
		padding: var(--space-xs) 0;
		border: none;
		background: none;
		color: inherit;
		font: inherit;
		text-align: start;
	}
	button.row {
		cursor: pointer;
	}
	button.row:focus-visible {
		outline: 2px solid var(--color-primary);
		outline-offset: 1px;
	}
	.movement {
		flex: 1;
		min-width: 0;
		overflow-wrap: anywhere;
	}
	.status {
		display: block;
		color: var(--color-text-secondary);
		font-size: 0.875rem;
	}
	.amount {
		color: var(--color-text-secondary);
		font-size: 0.95rem;
		font-variant-numeric: tabular-nums;
		text-align: end;
	}
	.mark {
		display: grid;
		place-items: center;
		flex: none;
		width: 1.6rem;
		height: 1.6rem;
		border: 1.5px solid var(--color-border);
		border-radius: var(--radius-sm);
	}
	.mark .material-symbols {
		font-size: 1.1rem;
	}
	.mark.done {
		border-color: var(--color-success-text);
		background: var(--color-success-text);
		color: var(--color-bg);
	}
	.mark.partial {
		border-color: var(--color-success-text);
		background: linear-gradient(to top, var(--color-success-text) var(--part), transparent var(--part));
	}
	.mark.skipped {
		border-style: dashed;
		border-color: var(--color-text-tertiary);
		background: var(--color-bg-tertiary);
		color: var(--color-text-secondary);
	}
	.chevron {
		color: var(--color-text-secondary);
		transition: transform var(--transition-fast);
	}
	.chevron.open {
		transform: rotate(180deg);
	}
	.steps {
		margin: 0 0 var(--space-sm);
		padding: var(--space-sm) var(--space-md);
		border: 1px solid var(--color-border);
		border-radius: var(--radius-lg);
		background: var(--color-bg-secondary);
	}
	.steps li {
		display: flex;
		align-items: center;
		justify-content: space-between;
		gap: var(--space-sm);
		padding: var(--space-xs) 0;
	}
</style>
