<script lang="ts">
	import { onMount } from 'svelte';
	import PageHeader from '#lib/components/PageHeader.svelte';
	import EmptyState from '#lib/components/EmptyState.svelte';
	import SectionHeader from '#lib/components/SectionHeader.svelte';
	import { m } from '#lib/i18n/store.svelte.ts';
	import { auth } from '#lib/stores/auth.svelte.ts';
	import { formatDistance } from '#lib/format/units.svelte.ts';
	import {
		fetchParkCollectionTicks,
		fetchParkCollectionUnits,
		fetchParkCollections,
		fetchParks,
		type Park,
		type ParkCollection,
		type ParkCollectionTick,
		type ParkCollectionUnit,
	} from '#lib/core/data.ts';
	import { regionName, regionSlug } from '#lib/parks/park_courses.ts';
	import {
		NEAR_YOU_DEFAULT_RADIUS_KM,
		NEAR_YOU_RADII_KM,
		parksNear,
		progressFromRows,
		type NearYouRadiusKm,
	} from '#lib/parks/park_collections.ts';

	// Every collection as a card with its rule summary, how many units it has
	// and, signed in, the reader's progress. Below it, "Parks near you" is
	// computed here from the device's own fix and never stored (decisions
	// § 2890 reserves the `near-you` slug for exactly that list).

	let collections = $state<ParkCollection[]>([]);
	let units = $state<ParkCollectionUnit[]>([]);
	let ticks = $state<ParkCollectionTick[]>([]);
	let loading = $state(true);
	let loadFailed = $state(false);
	let ticksFailed = $state(false);

	let parks = $state<Park[]>([]);
	let parksState = $state<'idle' | 'loading' | 'ok' | 'failed'>('idle');
	let place = $state<{ lat: number; lng: number } | null>(null);
	let locating = $state(false);
	let locateFailed = $state(false);
	let radiusKm = $state<NearYouRadiusKm>(NEAR_YOU_DEFAULT_RADIUS_KM);

	const nearParks = $derived(place ? parksNear(parks, place, radiusKm) : []);

	function unitCount(c: ParkCollection): number {
		return new Set(units.filter((u) => u.collection_id === c.id && u.has_open_course).map((u) => u.unit_key)).size;
	}

	function ruleSummary(c: ParkCollection): string {
		const parts: string[] = [];
		if (c.rule_designations?.includes('national_park')) parts.push(m('collections.ruleNationalParks'));
		if (c.rule_region_codes?.length) parts.push(c.rule_region_codes.map(regionName).join(', '));
		if (c.rule_agencies?.length) parts.push(c.rule_agencies.join(', '));
		if (c.rule_kinds?.length) parts.push(c.rule_kinds.join(', '));
		if (c.rule_park_slugs?.length) parts.push(m('collections.ruleNamedParks', { n: c.rule_park_slugs.length }));
		if (c.min_course_distance_m || c.max_course_distance_m) {
			parts.push(
				c.min_course_distance_m && c.max_course_distance_m
					? m('collections.ruleDistanceBetween', {
							min: formatDistance(c.min_course_distance_m),
							max: formatDistance(c.max_course_distance_m),
						})
					: c.min_course_distance_m
						? m('collections.ruleDistanceAtLeast', { min: formatDistance(c.min_course_distance_m) })
						: m('collections.ruleDistanceUpTo', { max: formatDistance(c.max_course_distance_m ?? 0) }),
			);
		}
		return parts.join(' · ');
	}

	async function load() {
		loading = true;
		loadFailed = false;
		ticksFailed = false;
		try {
			[collections, units] = await Promise.all([fetchParkCollections(), fetchParkCollectionUnits()]);
		} catch (e) {
			console.error('park collections read failed', e);
			loadFailed = true;
		} finally {
			loading = false;
		}
		if (auth.loggedIn) {
			try {
				ticks = await fetchParkCollectionTicks();
			} catch (e) {
				console.error('park collection ticks read failed', e);
				ticksFailed = true;
			}
		}
	}

	async function loadParks() {
		if (parksState === 'ok' || parksState === 'loading') return;
		parksState = 'loading';
		try {
			parks = await fetchParks();
			parksState = 'ok';
		} catch (e) {
			console.error('fetchParks failed', e);
			parksState = 'failed';
		}
	}

	function locate() {
		locateFailed = false;
		if (typeof navigator === 'undefined' || !navigator.geolocation) {
			locateFailed = true;
			return;
		}
		locating = true;
		navigator.geolocation.getCurrentPosition(
			(pos) => {
				place = { lat: pos.coords.latitude, lng: pos.coords.longitude };
				locating = false;
				void loadParks();
			},
			() => {
				locating = false;
				locateFailed = true;
			},
			{ maximumAge: 300_000, timeout: 15_000 },
		);
	}

	onMount(async () => {
		await auth.ready();
		await load();
	});
</script>

<svelte:head><title>{m('collections.title')}</title></svelte:head>

<div class="page">
	<a href="/races?show=courses" class="back-link" data-testid="collections-back-to-races">
		<span class="material-symbols" aria-hidden="true">arrow_back</span>
		{m('races.pageTitle')}
	</a>
	<PageHeader title={m('collections.title')} subtitle={m('collections.intro')} />

	{#if loading}
		<p class="state-msg">{m('collections.loading')}</p>
	{:else if loadFailed}
		<EmptyState icon="error" tone="danger" title={m('collections.loadFailed')} role="alert" data-testid="collections-load-error">
			{#snippet actions()}
				<button type="button" class="btn btn-outline" onclick={load}>{m('parks.retry')}</button>
			{/snippet}
		</EmptyState>
	{:else if collections.length === 0}
		<EmptyState icon="park" title={m('collections.empty')} data-testid="collections-empty" />
	{:else}
		{#if ticksFailed}
			<p class="state-msg" role="status" data-testid="collections-ticks-failed">{m('collections.ticksFailed')}</p>
		{/if}
		<ul class="list" data-testid="collections-list">
			{#each collections as c (c.id)}
				{@const progress = progressFromRows(c.id, units, ticks)}
				<li>
					<a href="/collections/{c.slug}" class="card-elevated collection-card" data-testid="collection-card">
						<span class="name">{c.title}</span>
						{#if ruleSummary(c)}<span class="rule">{ruleSummary(c)}</span>{/if}
						<span class="facts" data-testid="collection-card-facts">
							{#if auth.loggedIn && !ticksFailed}
								{m('collections.progress', { done: progress.done, total: progress.total })}
							{:else}
								{m('collections.unitCount', { n: unitCount(c) })}
							{/if}
						</span>
						{#if auth.loggedIn && !ticksFailed && progress.total > 0}
							<progress class="bar" max={progress.total} value={progress.done} aria-hidden="true"></progress>
						{/if}
					</a>
				</li>
			{/each}
		</ul>
	{/if}

	<section class="near" aria-labelledby="collections-near-heading" data-testid="collections-near">
		<SectionHeader title label={m('collections.nearTitle')} id="collections-near-heading" />
		<p class="intro">{m('collections.nearIntro')}</p>
		<div class="near-controls">
			<button type="button" class="btn btn-outline" onclick={locate} disabled={locating} data-testid="collections-near-locate">
				<span class="material-symbols" aria-hidden="true">my_location</span>
				{locating ? m('collections.nearLocating') : m('collections.nearUseLocation')}
			</button>
			<label class="radius">
				<span>{m('collections.nearRadius')}</span>
				<select bind:value={radiusKm} data-testid="collections-near-radius">
					{#each NEAR_YOU_RADII_KM as r (r)}
						<option value={r}>{formatDistance(r * 1000)}</option>
					{/each}
				</select>
			</label>
		</div>
		{#if locateFailed}
			<p class="state-msg" role="alert" data-testid="collections-near-locate-failed">{m('collections.nearLocateFailed')}</p>
		{:else if place}
			{#if parksState === 'loading'}
				<p class="state-msg">{m('parks.loading')}</p>
			{:else if parksState === 'failed'}
				<p class="state-msg" role="alert">{m('parks.loadFailed')}</p>
			{:else if nearParks.length === 0}
				<p class="state-msg" data-testid="collections-near-empty">{m('collections.nearEmpty', { radius: formatDistance(radiusKm * 1000) })}</p>
			{:else}
				<ul class="near-list" data-testid="collections-near-list">
					{#each nearParks as { park, distanceM } (park.id)}
						<li>
							<a href="/parks/{regionSlug(park.region_code)}/{park.slug}" class="near-row">
								<span class="name">{park.name}</span>
								<span class="dist">{m('collections.nearAway', { distance: formatDistance(distanceM) })}</span>
							</a>
						</li>
					{/each}
				</ul>
			{/if}
		{/if}
	</section>
</div>

<style>
	.list {
		list-style: none;
		margin: 0;
		padding: 0;
		display: grid;
		gap: 0.75rem;
		grid-template-columns: repeat(auto-fill, minmax(16rem, 1fr));
	}
	.collection-card {
		display: flex;
		flex-direction: column;
		gap: 0.25rem;
		padding: 1rem;
		color: inherit;
		text-decoration: none;
	}
	.name {
		font-weight: 600;
	}
	.rule,
	.facts,
	.dist,
	.intro {
		color: var(--color-text-secondary);
		font-size: 0.9rem;
	}
	.bar {
		width: 100%;
		height: 0.4rem;
		margin-top: 0.25rem;
	}
	.near {
		margin-top: 2rem;
	}
	.near-controls {
		display: flex;
		flex-wrap: wrap;
		gap: 0.75rem;
		align-items: center;
	}
	.radius {
		display: inline-flex;
		gap: 0.5rem;
		align-items: center;
	}
	.near-list {
		list-style: none;
		margin: 1rem 0 0;
		padding: 0;
		display: flex;
		flex-direction: column;
		gap: 0.5rem;
	}
	.near-row {
		display: flex;
		justify-content: space-between;
		gap: 1rem;
		color: inherit;
		text-decoration: none;
	}
</style>
