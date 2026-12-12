<script lang="ts" module>
	export type PartOfItem = {
		slug: string;
		title: string;
		/** Units the checklist counts. */
		total: number;
		/** The reader's ticked units; null shows the size instead (signed out, or a page that reads no ticks). */
		done: number | null;
	};
</script>

<script lang="ts">
	import { m } from '#lib/i18n/store.svelte.ts';

	// "Part of: National parks, 4 of 34" (issue #1586 S4), as markup only: the
	// park and course pages read the collections themselves (ParkPartOf), the
	// share page gets them from its public lookup, and both draw this line.

	let { items, testid }: { items: readonly PartOfItem[]; testid: string } = $props();
</script>

{#if items.length > 0}
	<p class="part-of" data-testid={testid}>
		{m('collections.partOf')}:
		{#each items as item, i (item.slug)}
			{#if i > 0}·{/if}
			<a href="/collections/{item.slug}" data-testid="{testid}-link">
				{#if item.done != null}
					{m('collections.partOfItem', { title: item.title, done: item.done, total: item.total })}
				{:else}
					{item.title}, {m('collections.unitCount', { n: item.total })}
				{/if}
			</a>
		{/each}
	</p>
{/if}

<style>
	.part-of {
		margin: var(--space-xs) 0 0;
		color: var(--color-text-secondary);
		font-size: 0.9rem;
	}
</style>
