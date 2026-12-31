<script lang="ts" module>
	export type ExploreRow = {
		key: string;
		name: string;
		meta?: string;
		/// The layer's pin colour, drawn as the row's dot.
		colour?: string;
		/// A Material Symbols glyph in the dot's place, for a row with no layer.
		icon?: string;
		testid: string;
		onpick: () => void;
	};
</script>

<script lang="ts">
	import ListCard from '#lib/components/ListCard.svelte';

	// Every pickable list on Explore: what the view holds, the "Which one?"
	// list of a small cluster, and the search's routes and places. In the wide
	// list column (issue #1642) a row is a `ListCard`; in the sheet it is a
	// plain row. The page chooses with `cards`, so the three lists cannot
	// drift apart.
	let { rows, cards = false, testid }: { rows: readonly ExploreRow[]; cards?: boolean; testid?: string } = $props();
</script>

{#snippet mark(row: ExploreRow)}
	{#if row.icon}
		<span class="material-symbols glyph" aria-hidden="true">{row.icon}</span>
	{:else}
		<span class="dot" style:background={row.colour} aria-hidden="true"></span>
	{/if}
{/snippet}

<ul class={['rows', { cards }]} data-testid={testid}>
	{#each rows as row (row.key)}
		<li>
			{#if cards}
				<ListCard dense title={row.name} subtitle={row.meta || undefined} onclick={row.onpick} testid={row.testid}>
					{#snippet leading()}{@render mark(row)}{/snippet}
				</ListCard>
			{:else}
				<button type="button" class="row" onclick={row.onpick} data-testid={row.testid}>
					{@render mark(row)}
					<span class="row-text">
						<span class="row-name">{row.name}</span>
						{#if row.meta !== undefined}<span class="row-meta">{row.meta}</span>{/if}
					</span>
				</button>
			{/if}
		</li>
	{/each}
</ul>

<style>
	.rows {
		list-style: none;
		margin: 0;
		padding: 0;
	}
	.rows.cards {
		display: grid;
		gap: var(--space-sm);
	}
	.row {
		display: flex;
		align-items: center;
		gap: var(--space-sm);
		width: 100%;
		min-height: var(--tap-target-min);
		padding: var(--space-xs) 0;
		border: none;
		border-top: 1px solid var(--color-border);
		background: none;
		color: var(--color-text);
		font: inherit;
		text-align: start;
		cursor: pointer;
	}
	.row:focus-visible {
		outline: 2px solid var(--color-primary);
		outline-offset: 2px;
	}
	.dot {
		flex: none;
		width: 0.75rem;
		height: 0.75rem;
		border-radius: 50%;
	}
	.glyph {
		flex: none;
		width: 0.75rem;
		font-size: 1rem;
		color: var(--color-text-secondary);
	}
	.row-text {
		display: flex;
		flex-direction: column;
		min-width: 0;
	}
	.row-name {
		font-weight: 600;
	}
	.row-meta {
		font-size: 0.85rem;
		color: var(--color-text-secondary);
	}
</style>
