<script lang="ts">
	import type { Snippet } from 'svelte';

	// The one sheet frame a map page draws for everything that is not the map
	// (decisions § 2891). On a phone it floats over the map's foot, collapsed
	// to its peek (`peekMax` of the map, 30% unless the owner says) and
	// taller when `expanded`; from 64rem it stands as a column
	// beside the map in the owner's grid, grip hidden. The owner binds `cover`
	// and sets `--sheet-cover` on an ancestor of the map, so the control stack
	// and the basemap credit stand above the sheet rather than under it.
	let {
		idPrefix,
		label,
		state,
		expanded,
		grip = true,
		gripLabel,
		ongrip,
		cover = $bindable(0),
		peekMax = '30%',
		turns = false,
		children,
	}: {
		/// Names the frame for tests: `<prefix>-sheet` and `<prefix>-sheet-toggle`.
		idPrefix: string;
		/// The sheet's accessible name; the page's heading on the template.
		label: string;
		/// Written to `data-state`, the page's own word for what the sheet shows.
		state?: string;
		expanded: boolean;
		/// Absent while the sheet shows something the reader leaves with its own
		/// control (a selected item's card).
		grip?: boolean;
		gripLabel: string;
		ongrip: () => void;
		/// How far the sheet covers the map's foot, in px.
		cover?: number;
		/// The most of the map the collapsed sheet takes on a phone.
		peekMax?: string;
		/// On a phone on its side too short for a sheet under the map, stand it
		/// in the first of the owner's columns instead.
		turns?: boolean;
		children: Snippet;
	} = $props();
</script>

<section class={['sheet', { expanded, turns }]} style:--sheet-peek-max={peekMax} bind:offsetHeight={cover} aria-label={label} data-testid="{idPrefix}-sheet" data-state={state}>
	{#if grip}
		<button type="button" class="grip" aria-expanded={expanded} aria-label={gripLabel} onclick={ongrip} data-testid="{idPrefix}-sheet-toggle">
			<span class="bar" aria-hidden="true"></span>
		</button>
	{/if}
	{@render children()}
</section>

<style>
	.sheet {
		position: absolute;
		inset-inline: 0;
		inset-block-end: 0;
		z-index: 3;
		max-height: var(--sheet-peek-max);
		display: flex;
		flex-direction: column;
		padding: 0 var(--space-md) calc(var(--space-md) + var(--safe-area-bottom));
		border-radius: var(--radius-xl) var(--radius-xl) 0 0;
		background: var(--color-surface);
		box-shadow: var(--shadow-lg);
		overflow-y: auto;
	}
	.sheet.expanded {
		max-height: 75%;
	}
	.grip {
		align-self: center;
		display: grid;
		place-items: center;
		min-width: var(--tap-target-min);
		min-height: 1.75rem;
		border: none;
		background: none;
		cursor: pointer;
	}
	.grip .bar {
		width: 2.5rem;
		height: 0.3rem;
		border-radius: 999px;
		background: var(--color-border);
	}
	.grip:focus-visible {
		outline: 2px solid var(--color-primary);
		outline-offset: 2px;
	}

	@media (max-width: 63.99rem) and (min-width: 480px) and (max-height: 23rem) {
		.sheet.turns {
			position: static;
			max-height: none;
			padding-block-start: var(--space-md);
			border-radius: 0;
		}
		.sheet.turns .grip {
			display: none;
		}
	}
	@media (min-width: 64rem) {
		.sheet {
			position: static;
			max-height: none;
			padding-block-end: var(--space-md);
			border-radius: var(--radius-lg);
			box-shadow: none;
			border: 1px solid var(--color-border);
		}
		.grip {
			display: none;
		}
	}
</style>
