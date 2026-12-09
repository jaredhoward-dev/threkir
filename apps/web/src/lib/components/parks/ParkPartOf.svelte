<script lang="ts">
	import { m } from '#lib/i18n/store.svelte.ts';
	import { auth } from '#lib/stores/auth.svelte.ts';
	import { fetchParkCollectionTicks, fetchParkCollectionUnits, fetchParkCollections } from '#lib/core/data.ts';
	import { partOfCollections, type PartOfLine } from '#lib/parks/park_collections.ts';

	// "Part of: National parks, 4 of 34" under a park's or a course's name
	// (issue #1586 S4): the collections the park is a member of, each linking
	// its checklist, with the reader's progress signed in and the size
	// otherwise. An auxiliary read of its own: nothing renders until it
	// answers, and a failure leaves the line out.

	let { parkId }: { parkId: string } = $props();

	let lines = $state<PartOfLine[]>([]);

	$effect(() => {
		const id = parkId;
		let live = true;
		lines = [];
		(async () => {
			await auth.ready();
			try {
				const [collections, units, ticks] = await Promise.all([
					fetchParkCollections(),
					fetchParkCollectionUnits(),
					auth.loggedIn ? fetchParkCollectionTicks() : Promise.resolve([]),
				]);
				if (live) lines = partOfCollections(id, collections, units, ticks);
			} catch (e) {
				console.error('park collections read failed', e);
			}
		})();
		return () => {
			live = false;
		};
	});
</script>

{#if lines.length > 0}
	<p class="part-of" data-testid="park-part-of">
		{m('collections.partOf')}:
		{#each lines as line, i (line.slug)}
			{#if i > 0}·{/if}
			<a href="/collections/{line.slug}" data-testid="park-part-of-link">
				{#if auth.loggedIn}
					{m('collections.partOfItem', { title: line.title, done: line.progress.done, total: line.progress.total })}
				{:else}
					{line.title}, {m('collections.unitCount', { n: line.progress.total })}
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
