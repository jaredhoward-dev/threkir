<script lang="ts">
	import type { Snippet } from 'svelte';

	// The one bar floating on a map's top edge (decisions § 2891): a surface
	// with the sheet's radius and shadow, inset from the pane's edges, holding
	// whatever the page puts in it. MapBrowsePage puts FilterBar there; the
	// route builder its place search. It has no z-index on purpose: one would
	// make the bar a stacking context, and a sheet rendered inside it (the
	// Filters sheet) would then sit under the controls and the bottom sheet.
	// Coming after the map in the document already paints it above.
	// The owner binds `cover`, the bar's height, to keep the control stack
	// under it (`--bar-clear`).
	let { children, testid, cover = $bindable(0) }: { children: Snippet; testid?: string; cover?: number } = $props();
</script>

<div class="map-search-bar" bind:offsetHeight={cover} data-testid={testid}>
	{@render children()}
</div>

<style>
	.map-search-bar {
		position: absolute;
		inset-block-start: var(--space-sm);
		inset-inline: var(--space-sm);
		padding: var(--space-xs) var(--space-sm);
		border-radius: var(--radius-xl);
		background: var(--color-surface);
		box-shadow: var(--shadow-lg);
	}
</style>
