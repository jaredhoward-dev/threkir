<script lang="ts">
	import type { MovementProgress, SessionProgress } from '#lib/social/session_outline.ts';

	/// The session player's progress: one segment per movement, grouped under
	/// its block's name, rests left out. Each status has its own shape or mark
	/// as well as its colour, and the whole strip is one image to a screen
	/// reader, so it hears a sentence instead of a row of ticks.
	interface Props {
		progress: SessionProgress;
		label: string;
	}

	let { progress, label }: Props = $props();

	const MARK: Partial<Record<MovementProgress['status'], string>> = { done: '✓', skipped: '–' };
</script>

<div class="strip" role="img" aria-label={label} data-testid="session-strip">
	{#each progress.blocks as block (block.id ?? 'loose')}
		<div class="group" style:flex-grow={Math.max(block.movements.length, progress.total / 4)}>
			<div class="segments">
				{#each block.movements as movement (movement.id)}
					<span
						class="segment {movement.status}"
						style:--part="{(100 * movement.completedSteps) / Math.max(1, movement.steps.length)}%"
						data-status={movement.status}>{MARK[movement.status] ?? ''}</span
					>
				{/each}
			</div>
			{#if block.name}<span class="name">{block.name}</span>{/if}
		</div>
	{/each}
</div>

<style>
	.strip {
		display: flex;
		gap: var(--space-sm);
		width: 100%;
	}
	.group {
		flex: 1 1 0;
		min-width: 0;
	}
	/* A block with more movements than fit wraps onto a second line rather
	   than shrinking its segments to slivers. */
	.segments {
		display: flex;
		flex-wrap: wrap;
		align-items: center;
		gap: 3px;
		min-height: 1.5rem;
	}
	.segment {
		display: grid;
		place-items: center;
		flex: 1 1 0.75rem;
		min-width: 0.75rem;
		height: 0.9rem;
		border: 1.5px solid var(--color-border);
		border-radius: var(--radius-sm);
		overflow: hidden;
		font-size: 0.75rem;
		font-weight: 700;
		line-height: 1;
	}
	.segment.done {
		height: 1.15rem;
		border-color: var(--color-success-text);
		background: var(--color-success-text);
		color: var(--color-bg);
	}
	.segment.partial {
		height: 1.15rem;
		border-color: var(--color-success-text);
		background: linear-gradient(to top, var(--color-success-text) var(--part), transparent var(--part));
	}
	.segment.skipped {
		height: 1.15rem;
		border-style: dashed;
		border-color: var(--color-text-tertiary);
		background: var(--color-bg-tertiary);
		color: var(--color-text-secondary);
	}
	.segment.current {
		height: 1.5rem;
		border: 3px solid var(--color-primary);
		background: var(--color-primary-light);
	}
	.name {
		display: block;
		margin-top: var(--space-xs);
		overflow: hidden;
		color: var(--color-text-secondary);
		font-size: 0.875rem;
		text-overflow: ellipsis;
		white-space: nowrap;
	}
</style>
