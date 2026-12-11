<script lang="ts">
	import { m } from '#lib/i18n/store.svelte.ts';
	import { PLATFORMS, storeListings } from '#lib/marketing/platforms.ts';

	// The web records no runs: wherever a page tells a runner to start
	// recording, this says where that happens and links each store listing.
	let { testid }: { testid: string } = $props();

	const listings = storeListings(PLATFORMS);
</script>

{#if listings.length > 0}
	<p class="record-in-app" data-testid={testid}>
		<span>{m('parks.recordInApp')}</span>
		{#each listings as listing (listing.store)}
			<a href={listing.href} target="_blank" rel="noopener noreferrer" data-testid="{testid}-{listing.store === 'App Store' ? 'app-store' : 'google-play'}">{listing.store}</a>
		{/each}
	</p>
{/if}

<style>
	.record-in-app {
		display: flex;
		flex-wrap: wrap;
		align-items: baseline;
		gap: var(--space-xs) var(--space-md);
		margin: var(--space-xs) 0 0;
	}
	.record-in-app a {
		display: inline-flex;
		align-items: center;
		min-height: 24px;
		font-weight: 600;
		text-decoration: underline;
	}
</style>
