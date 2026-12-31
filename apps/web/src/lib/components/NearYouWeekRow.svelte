<script lang="ts">
	import { onMount } from 'svelte';
	import { m } from '#lib/i18n/store.svelte.ts';
	import { fetchHappeningNear, type HappeningNearRow } from '#lib/core/data.ts';
	import { isNearYouHostRun, nearYouHref, pickThisWeekNearYou, type NearYouKind } from '#lib/explore/near_you.ts';
	import { NEAR_YOU_KIND_ICON, nearYouMetaLine } from '#lib/explore/near_you_text.ts';
	import { EXPLORE_MAP_VIEW_KEY, loadMapView, quietFix } from '#lib/routes/map_view_memory.ts';
	import ListCard from './ListCard.svelte';
	import UnverifiedTag from './UnverifiedTag.svelte';

	// An established runner's one row of Near you (issue #1596, decisions
	// § 2975). It draws nothing until it holds a row: no place, no dated item
	// this week, a failed read and a read still in flight all look the same,
	// and it never asks the browser for a position it has not already granted.

	let row = $state<HappeningNearRow | null>(null);

	onMount(() => {
		let gone = false;
		void (async () => {
			try {
				const here = await quietFix().catch(() => null);
				const kept = here ? null : loadMapView(EXPLORE_MAP_VIEW_KEY);
				const at = here ?? (kept ? { lat: kept.lat, lng: kept.lng } : null);
				if (!at || gone) return;
				const rows = await fetchHappeningNear(at);
				if (!gone) row = pickThisWeekNearYou(rows, new Date());
			} catch (e) {
				console.warn('[near-you] this week read failed', e);
			}
		})();
		return () => {
			gone = true;
		};
	});
</script>

{#snippet unverifiedBadge()}
	<UnverifiedTag />
{/snippet}

{#if row}
	{const item = $derived(row)}
	<section class="near-week" data-testid="near-you-week" aria-labelledby="near-you-week-heading">
		<h2 id="near-you-week-heading">{m('nearYou.weekTitle')}</h2>
		<ListCard
			href={nearYouHref(item)}
			title={item.name ?? ''}
			subtitle={nearYouMetaLine(item)}
			badge={isNearYouHostRun(item) ? unverifiedBadge : undefined}
			chevron
			dense
			testid="near-you-week-row"
		>
			{#snippet leading()}
				<span class="material-symbols near-week-icon" aria-hidden="true"
					>{NEAR_YOU_KIND_ICON[item.kind as NearYouKind]}</span
				>
				{#if item.kind === 'event'}<span class="visually-hidden">{m('nearYou.kindEvent')}</span>{/if}
			{/snippet}
		</ListCard>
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
		color: var(--color-text);
	}
	.near-week-icon {
		font-size: 1.5rem;
		color: var(--color-text-secondary);
	}
</style>
