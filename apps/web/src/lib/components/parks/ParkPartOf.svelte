<script lang="ts">
	import { m } from '#lib/i18n/store.svelte.ts';
	import { auth } from '#lib/stores/auth.svelte.ts';
	import { fetchParkCollectionTicks, fetchParkCollectionUnits, fetchParkCollections } from '#lib/core/data.ts';
	import { partOfCollections, type PartOfLine } from '#lib/parks/park_collections.ts';
	import CollectionsPartOf from './CollectionsPartOf.svelte';

	// "Part of: National parks, 4 of 34" under a park's or a course's name
	// (issue #1586 S4): the collections the park is a member of, each linking
	// its checklist, with the reader's progress signed in and the size
	// otherwise, or when the progress could not be read. An auxiliary read of its own: nothing renders until it
	// answers, and a failure leaves the line out.

	let { parkId }: { parkId: string } = $props();

	let lines = $state<PartOfLine[]>([]);
	let ticksRead = $state(false);
	const items = $derived(
		lines.map((l) => ({
			slug: l.slug,
			title: l.title,
			total: l.progress.total,
			done: auth.loggedIn && ticksRead ? l.progress.done : null,
		})),
	);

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
					auth.loggedIn
						? fetchParkCollectionTicks().catch((e) => {
								console.error('park collection ticks read failed', e);
								return null;
							})
						: null,
				]);
				if (!live) return;
				ticksRead = ticks !== null;
				lines = partOfCollections(id, collections, units, ticks ?? []);
			} catch (e) {
				console.error('park collections read failed', e);
			}
		})();
		return () => {
			live = false;
		};
	});
</script>

<CollectionsPartOf {items} testid="park-part-of" />
