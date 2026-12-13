<script lang="ts">
	import { onMount } from 'svelte';
	import { m } from '#lib/i18n/store.svelte.ts';
	import { fetchHappeningNear, fetchMyClubIds, type HappeningNearRow } from '#lib/core/data.ts';
	import { nearYouHref, pickThisWeekNearYou, type NearYouKind } from '#lib/explore/near_you.ts';
	import { NEAR_YOU_KIND_ICON, NEAR_YOU_KIND_LABEL, nearYouMetaLine } from '#lib/explore/near_you_text.svelte.ts';
	import { EXPLORE_MAP_VIEW_KEY, knownPlace } from '#lib/routes/map_view_memory.ts';
	import ListCard from './ListCard.svelte';

	// One optional row for a runner who already has runs (issue #1596): the
	// soonest club event or race within a week of a place the web already
	// knows. It never asks for a position and draws nothing until it has a
	// row, so Home gains no skeleton, empty card or error from it.

	let pick = $state<HappeningNearRow | null>(null);
	let clubIds: Promise<string[]> | null = null;
	let readId = 0;

	async function load(at: { lat: number; lng: number }) {
		const id = ++readId;
		try {
			clubIds ??= fetchMyClubIds();
			const [rows, mine] = await Promise.all([fetchHappeningNear(at), clubIds]);
			if (id !== readId) return;
			pick = pickThisWeekNearYou(rows, new Date(), mine);
		} catch (e) {
			if (id !== readId) return;
			console.warn('[near-you-week] read failed', e);
			clubIds = null;
			pick = null;
		}
	}

	onMount(() => {
		try {
			knownPlace(EXPLORE_MAP_VIEW_KEY, (at) => void load(at)).catch((e) =>
				console.warn('[near-you-week] quiet fix failed', e),
			);
		} catch (e) {
			console.warn('[near-you-week] opening place failed', e);
		}
	});
</script>

{#if pick}
	{@const kind = pick.kind as NearYouKind}
	<section class="near-week" data-testid="near-you-week" aria-labelledby="near-you-week-heading">
		<h2 id="near-you-week-heading">{m('nearYou.weekTitle')}</h2>
		<div data-testid="near-you-week-row" data-kind={pick.kind}>
			<ListCard
				href={nearYouHref(pick)}
				title={pick.name ?? ''}
				subtitle={nearYouMetaLine(pick, { kind: false })}
				chevron
				dense
			>
				{#snippet leading()}
					<span class="material-symbols near-week-icon" aria-hidden="true">{NEAR_YOU_KIND_ICON[kind]}</span>
					<span class="visually-hidden">{m(NEAR_YOU_KIND_LABEL[kind])}</span>
				{/snippet}
			</ListCard>
		</div>
	</section>
{/if}

<style>
	.near-week {
		display: flex;
		flex-direction: column;
		gap: var(--space-xs);
	}
	.near-week h2 {
		margin: 0;
		font-size: 1rem;
		font-weight: 650;
		color: var(--color-text);
	}
	.near-week-icon {
		font-size: 1.5rem;
		color: var(--color-text-secondary);
	}
</style>
