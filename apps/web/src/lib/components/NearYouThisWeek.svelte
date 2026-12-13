<script lang="ts">
	import { onMount } from 'svelte';
	import { m } from '#lib/i18n/store.svelte.ts';
	import { fetchHappeningNear, fetchMyClubIds, type HappeningNearRow } from '#lib/core/data.ts';
	import { nearYouHref, pickThisWeekNearYou, type NearYouKind } from '#lib/explore/near_you.ts';
	import { NEAR_YOU_KIND_ICON, NEAR_YOU_KIND_LABEL, nearYouMetaLine } from '#lib/explore/near_you_text.svelte.ts';
	import { EXPLORE_MAP_VIEW_KEY, settledPlace } from '#lib/routes/map_view_memory.ts';
	import ListCard from './ListCard.svelte';

	// One optional row for a runner who already has runs (issue #1596): the
	// soonest club event or race within a week of a place the web already
	// knows. It never asks for a position and draws nothing until it has a
	// row, so Home gains no skeleton, empty card or error from it.
	//
	// It reads once, for the place it ends on, and asks for the runner's clubs
	// only when the row would be an event: a race or no row needs no second
	// read. A read still open after READ_TIMEOUT_MS is aborted, which leaves
	// the row absent.

	const READ_TIMEOUT_MS = 8000;

	let pick = $state<HappeningNearRow | null>(null);

	async function load() {
		try {
			const at = await settledPlace(EXPLORE_MAP_VIEW_KEY);
			if (!at) return;
			const signal = AbortSignal.timeout(READ_TIMEOUT_MS);
			const rows = await fetchHappeningNear(at, signal);
			const now = new Date();
			const first = pickThisWeekNearYou(rows, now, []);
			pick =
				first?.kind === 'event' ? pickThisWeekNearYou(rows, now, await fetchMyClubIds(signal)) : first;
		} catch (e) {
			console.warn('[near-you-week] read failed', e);
			pick = null;
		}
	}

	onMount(() => void load());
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
