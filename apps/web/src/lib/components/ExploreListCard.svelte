<script lang="ts">
	import type { Snippet } from 'svelte';
	import { nearViewport } from '#lib/util/near_viewport.ts';

	// A row of the segment catalogue's list: the shape on the left, the whole
	// name and the stats on the right, opening the segment. The list holds
	// every segment, so the drawing waits until the card nears the viewport
	// while its name and stats render at once (decisions § 2733, § 2756).
	let {
		name,
		detail,
		stats,
		thumbnail,
		href,
		testid,
	}: {
		name: string;
		detail?: string | null;
		stats: string;
		thumbnail: Snippet;
		href: string;
		testid?: string;
	} = $props();

	let near = $state(false);
</script>

<a class="list-card" {href} data-testid={testid}>
	<span class="thumb" aria-hidden="true" {@attach nearViewport(() => (near = true))}>
		{#if near}{@render thumbnail()}{/if}
	</span>
	<span class="body">
		<span class="name">{name}</span>
		{#if detail}<span class="meta">{detail}</span>{/if}
		<span class="meta">{stats}</span>
	</span>
</a>

<style>
	.list-card {
		display: flex;
		align-items: flex-start;
		gap: var(--space-md);
		width: 100%;
		padding: var(--space-sm);
		border: 1px solid var(--color-border);
		border-radius: var(--radius-lg);
		background: var(--color-surface);
		color: var(--color-text);
		text-align: start;
		text-decoration: none;
	}
	.list-card:hover {
		border-color: var(--color-primary);
	}
	.list-card:focus-visible {
		outline: 2px solid var(--color-primary);
		outline-offset: 2px;
	}
	.thumb {
		flex: none;
		width: 4.75rem;
		height: 4.75rem;
		overflow: hidden;
		border-radius: var(--radius-md);
		background: var(--color-bg-tertiary);
	}
	.body {
		display: flex;
		flex-direction: column;
		gap: var(--space-2xs);
		min-width: 0;
	}
	.name {
		font-weight: 700;
		overflow-wrap: anywhere;
	}
	.meta {
		color: var(--color-text-secondary);
		font-size: 0.85rem;
	}

	@media (max-width: 17rem) {
		.list-card {
			flex-wrap: wrap;
		}
		.body {
			flex: 1 1 100%;
		}
	}
</style>
