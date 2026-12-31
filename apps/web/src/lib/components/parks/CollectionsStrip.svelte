<script lang="ts">
	import { onMount } from 'svelte';
	import { m } from '#lib/i18n/store.svelte.ts';
	import { auth } from '#lib/stores/auth.svelte.ts';
	import {
		fetchParkCollectionTicks,
		fetchParkCollectionUnits,
		fetchParkCollections,
		type ParkCollection,
		type ParkCollectionTick,
		type ParkCollectionUnit,
	} from '#lib/core/data.ts';
	import { progressFromRows } from '#lib/parks/park_collections.ts';

	// The collections as a row of chips under Run any time (issue #1586 S4),
	// each with the reader's progress when signed in and its size otherwise.
	// An auxiliary read of its own: while loading or after a failure, and when
	// no collection is committed, the strip renders nothing at all.

	let collections = $state<ParkCollection[]>([]);
	let units = $state<ParkCollectionUnit[]>([]);
	let ticks = $state<ParkCollectionTick[]>([]);
	let ticksOk = $state(false);

	onMount(async () => {
		await auth.ready();
		try {
			[collections, units] = await Promise.all([fetchParkCollections(), fetchParkCollectionUnits()]);
		} catch (e) {
			console.error('park collections read failed', e);
			return;
		}
		if (!auth.loggedIn) return;
		try {
			ticks = await fetchParkCollectionTicks();
			ticksOk = true;
		} catch (e) {
			console.error('park collection ticks read failed', e);
		}
	});
</script>

{#if collections.length > 0}
	<nav class="strip" aria-label={m('collections.stripTitle')} data-testid="races-collections">
		<ul>
			{#each collections as c (c.id)}
				{const progress = $derived(progressFromRows(c.id, units, ticks))}
				<li>
					<a href="/collections/{c.slug}" class="chip" data-testid="races-collection-chip">
						<span class="material-symbols" aria-hidden="true">{ticksOk && progress.total > 0 && progress.done === progress.total ? 'check_circle' : 'park'}</span>
						<span class="title">{c.title}</span>
						<span class="count">
							{#if ticksOk}
								{m('collections.progress', { done: progress.done, total: progress.total })}
							{:else}
								{m('collections.unitCount', { n: progress.total })}
							{/if}
						</span>
					</a>
				</li>
			{/each}
			<li>
				<a href="/collections" class="chip all" data-testid="races-collections-all">{m('collections.stripAll')}</a>
			</li>
		</ul>
	</nav>
{/if}

<style>
	.strip ul {
		list-style: none;
		margin: 0 0 var(--space-md);
		padding: 0;
		display: flex;
		flex-wrap: wrap;
		gap: var(--space-xs);
	}
	.chip {
		display: inline-flex;
		align-items: center;
		gap: 0.35rem;
		padding: 0.35rem 0.75rem;
		border: 1px solid var(--color-border);
		border-radius: 999px;
		color: inherit;
		text-decoration: none;
		font-size: 0.9rem;
	}
	.chip .material-symbols {
		font-size: 1.1rem;
	}
	.count {
		color: var(--color-text-secondary);
	}
	.all {
		color: var(--color-text-secondary);
	}
</style>
