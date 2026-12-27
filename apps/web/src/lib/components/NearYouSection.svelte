<script lang="ts">
	import { onMount } from 'svelte';
	import { m } from '#lib/i18n/store.svelte.ts';
	import { handsFocus, handsFocusOnLeave } from '#lib/util/focus_handoff.ts';
	import { fetchClublessGroupRunsEnabled, fetchHappeningNear, type HappeningNearRow } from '#lib/core/data.ts';
	import { isNearYouHostRun, nearYouHref, pickNearYouRows, type NearYouKind } from '#lib/explore/near_you.ts';
	import { NEAR_YOU_KIND_ICON, nearYouMetaLine } from '#lib/explore/near_you_text.ts';
	import { MIN_PLACE_QUERY_LENGTH } from '#lib/routes/geocoding_math.ts';
	import { EXPLORE_MAP_VIEW_KEY, loadMapView, opensOn, quietFix, type MapOpening } from '#lib/routes/map_view_memory.ts';
	import AppSearchField from './AppSearchField.svelte';
	import SkeletonBlock from './SkeletonBlock.svelte';
	import ListCard from './ListCard.svelte';
	import UnverifiedTag from './UnverifiedTag.svelte';

	// What is happening around the runner (issue #1596). The centre is only
	// ever the read's argument: nothing here writes it to the server. The
	// browser is asked for a position only by "Use my location"; before that
	// the section opens on the best place the web already knows (decisions
	// § 2613): the Explore map's remembered view, then a fix the browser has
	// already been granted.

	type PlaceSource = 'map' | 'here' | 'typed';

	let center = $state<{ lat: number; lng: number } | null>(null);
	let source = $state<PlaceSource>('here');
	let placeName = $state('');
	let opening: MapOpening = 'world';
	let chosen = false;

	let rows = $state<HappeningNearRow[]>([]);
	// "Post a group run" shows only while posting is open (decisions § 2982);
	// a failed read keeps it hidden.
	let canPostRun = $state(false);
	let loading = $state(false);
	let failed = $state(false);
	let readId = 0;

	let typing = $state(false);
	let typed = $state('');
	let placeError = $state('');
	let looking = $state(false);
	let placeInput = $state<HTMLInputElement | null>(null);
	let placeForm = $state<HTMLFormElement>();
	let askBlock = $state<HTMLElement>();

	const shown = $derived(pickNearYouRows(rows));
	const placeLine = $derived(
		source === 'typed'
			? m('nearYou.nearPlace', { place: placeName })
			: source === 'map'
				? m('nearYou.nearLastMap')
				: m('nearYou.nearHere'),
	);

	async function load() {
		const at = center;
		if (!at) return;
		const id = ++readId;
		loading = true;
		failed = false;
		try {
			const next = await fetchHappeningNear(at);
			if (id !== readId) return;
			rows = next;
		} catch (e) {
			if (id !== readId) return;
			console.warn('[near-you] read failed', e);
			failed = true;
		} finally {
			if (id === readId) loading = false;
		}
	}

	function closeTyping() {
		void handsFocusOnLeave([placeForm, askBlock], ['[data-testid="near-you-change"]', '[data-testid="near-you-type-place"]']);
		typing = false;
	}

	function lookAt(at: { lat: number; lng: number }, from: PlaceSource, name = '') {
		center = at;
		source = from;
		placeName = name;
		closeTyping();
		placeError = '';
		void load();
	}

	onMount(() => {
		void fetchClublessGroupRunsEnabled().then((on) => (canPostRun = on));
		try {
			const kept = loadMapView(EXPLORE_MAP_VIEW_KEY);
			if (kept) {
				opening = 'remembered';
				lookAt({ lat: kept.lat, lng: kept.lng }, 'map');
			}
			void quietFix()
				.then((at) => {
					if (!at || !opensOn(opening, 'here', chosen)) return;
					opening = 'here';
					lookAt(at, 'here');
				})
				.catch((e) => console.warn('[near-you] quiet fix failed', e));
		} catch (e) {
			console.warn('[near-you] opening place failed', e);
		}
	});

	function useMyLocation() {
		if (looking) return;
		placeError = '';
		if (typeof navigator === 'undefined' || !navigator.geolocation) {
			placeError = m('discover.geoNeedsHttps');
			return;
		}
		chosen = true;
		looking = true;
		navigator.geolocation.getCurrentPosition(
			(pos) => {
				looking = false;
				lookAt({ lat: pos.coords.latitude, lng: pos.coords.longitude }, 'here');
			},
			() => {
				looking = false;
				placeError = m('discover.geoFailed');
			},
			{ enableHighAccuracy: false, timeout: 15000, maximumAge: 60000 },
		);
	}

	function openTyping() {
		typing = true;
		placeError = '';
		queueMicrotask(() => placeInput?.focus());
	}

	async function submitPlace(e: SubmitEvent) {
		e.preventDefault();
		const term = typed.trim();
		if (term.length < MIN_PLACE_QUERY_LENGTH || looking) return;
		chosen = true;
		looking = true;
		placeError = '';
		try {
			const { geocodePlace } = await import('#lib/routes/geocoding.ts');
			const outcome = await geocodePlace(term);
			const place = outcome.status === 'ok' ? outcome.place : null;
			if (place) lookAt({ lat: place.center.lat, lng: place.center.lng }, 'typed', term);
			else if (outcome.status === 'ok') placeError = m('discover.nearNoMatch');
			else if (outcome.status === 'unavailable') placeError = m('discover.nearUnavailable');
		} catch (err) {
			console.warn('[near-you] place lookup failed', err);
			placeError = m('discover.nearUnavailable');
		} finally {
			looking = false;
		}
	}
</script>

{#snippet unverifiedBadge()}
	<UnverifiedTag />
{/snippet}

<section class="near-you" data-testid="near-you" aria-labelledby="near-you-heading">
	<header class="near-you-head">
		<h2 id="near-you-heading">{m('nearYou.title')}</h2>
		<a class="near-you-map" href="/explore" data-testid="near-you-map">{m('nearYou.seeMap')}</a>
	</header>

	{#if center}
		<p class="near-you-place">
			<span data-testid="near-you-place">{placeLine}</span>
			<button type="button" class="near-you-change" onclick={openTyping} data-testid="near-you-change">
				{m('nearYou.change')}
			</button>
		</p>
	{:else}
		<div class="near-you-ask" bind:this={askBlock} data-testid="near-you-ask">
			<p>{m('nearYou.askBody')}</p>
			<div class="near-you-ask-actions">
				<button
					type="button"
					class="btn btn-primary"
					onclick={useMyLocation}
					aria-disabled={looking}
					data-testid="near-you-use-location"
				>
					{m('nearYou.useLocation')}
				</button>
				<button type="button" class="btn btn-outline" onclick={openTyping} data-testid="near-you-type-place">
					{m('nearYou.typePlace')}
				</button>
			</div>
		</div>
	{/if}

	{#if typing}
		<form class="near-you-form" bind:this={placeForm} onsubmit={submitPlace} data-testid="near-you-place-form">
			<AppSearchField
				bind:value={typed}
				bind:input={placeInput}
				label={m('nearYou.placeLabel')}
				testid="near-you-place-input"
				maxlength={120}
			/>
			<div class="near-you-form-actions">
				<button type="submit" class="btn btn-primary" aria-disabled={looking || (typed.trim().length < MIN_PLACE_QUERY_LENGTH)} data-testid="near-you-place-submit">
					{m('nearYou.placeSubmit')}
				</button>
				{#if center}
					<button
						type="button"
						class="btn btn-outline"
						onclick={useMyLocation}
						aria-disabled={looking}
						data-testid="near-you-use-location"
					>
						{m('nearYou.useLocation')}
					</button>
				{/if}
				<button type="button" class="btn btn-outline" onclick={closeTyping}>
					{m('nearYou.placeCancel')}
				</button>
			</div>
		</form>
	{/if}
	{#if placeError}
		<p class="near-you-place-error" role="status" data-testid="near-you-place-error">{placeError}</p>
	{/if}

	{#if center && loading}
		<div class="near-you-loading" data-testid="near-you-loading">
			<p class="visually-hidden" role="status">{m('nearYou.loading')}</p>
			{#each [0, 1, 2] as i (i)}
				<SkeletonBlock height="3.5rem" radius="var(--radius-md)" />
			{/each}
		</div>
	{:else if center && failed}
		<div class="near-you-error" role="alert" data-testid="near-you-error">
			<span class="material-symbols" aria-hidden="true">error</span>
			<span>{m('nearYou.error')}</span>
			<button type="button" class="btn btn-outline" onclick={handsFocus(load, ['[data-testid="near-you-retry"]', '#near-you-heading'])} data-testid="near-you-retry">
				{m('dash.retry')}
			</button>
		</div>
	{:else if center && shown.length === 0}
		<div class="near-you-fallback" data-testid="near-you-fallback">
			<p>{m('nearYou.fallback')}</p>
			<ul>
				<li><a href="/challenges">{m('nearYou.fallbackChallenges')}</a></li>
				<li><a href="/plans">{m('nearYou.fallbackPlans')}</a></li>
				<li><a href="/clubs/new">{m('nearYou.fallbackStartClub')}</a></li>
				<li><a href="/races">{m('nearYou.fallbackAddRace')}</a></li>
				{#if canPostRun}
					<li><a href="/group-runs/new" data-testid="near-you-post-group-run">{m('groupRun.postCta')}</a></li>
				{/if}
			</ul>
		</div>
	{:else if center}
		<ul class="near-you-rows">
			{#each shown as row (`${row.kind}:${row.id}`)}
				{@const kind = row.kind as NearYouKind}
				<li data-testid="near-you-row" data-kind={row.kind}>
					<ListCard
						href={nearYouHref(row)}
						title={row.name ?? ''}
						subtitle={nearYouMetaLine(row)}
						badge={isNearYouHostRun(row) ? unverifiedBadge : undefined}
						chevron
						dense
					>
						{#snippet leading()}
							<span class="material-symbols near-you-icon" aria-hidden="true">{NEAR_YOU_KIND_ICON[kind]}</span>
							{#if kind === 'event'}<span class="visually-hidden">{m('nearYou.kindEvent')}</span>{/if}
						{/snippet}
					</ListCard>
				</li>
			{/each}
		</ul>
	{/if}
</section>

<style>
	.near-you {
		display: flex;
		flex-direction: column;
		gap: var(--space-sm);
		text-align: start;
	}
	.near-you-head {
		display: flex;
		align-items: baseline;
		justify-content: space-between;
		gap: var(--space-sm);
	}
	.near-you-head h2 {
		margin: 0;
		font-size: 1.15rem;
		font-weight: 650;
		color: var(--color-text);
	}
	.near-you-map,
	.near-you-fallback a {
		color: var(--color-primary);
	}
	.near-you-place {
		margin: 0;
		display: flex;
		flex-wrap: wrap;
		align-items: center;
		gap: var(--space-sm);
		color: var(--color-text-secondary);
	}
	.near-you-change {
		min-height: 2.75rem;
		padding: 0 var(--space-xs);
		background: none;
		border: none;
		font: inherit;
		color: var(--color-primary);
		text-decoration: underline;
		cursor: pointer;
	}
	.near-you-ask,
	.near-you-fallback {
		display: flex;
		flex-direction: column;
		gap: var(--space-sm);
		padding: var(--space-lg);
		background: var(--color-surface);
		border: 1px solid var(--color-border);
		border-radius: var(--radius-lg);
	}
	.near-you-ask p,
	.near-you-fallback p {
		margin: 0;
		color: var(--color-text);
		line-height: 1.55;
	}
	.near-you-ask-actions,
	.near-you-form-actions {
		display: flex;
		flex-wrap: wrap;
		gap: var(--space-sm);
	}
	.near-you-form {
		display: flex;
		flex-direction: column;
		gap: var(--space-sm);
	}
	.near-you-place-error {
		margin: 0;
		color: var(--color-text-secondary);
	}
	.near-you-loading,
	.near-you-rows {
		display: flex;
		flex-direction: column;
		gap: var(--space-xs);
	}
	.near-you-rows,
	.near-you-fallback ul {
		list-style: none;
		margin: 0;
		padding: 0;
	}
	.near-you-fallback ul {
		display: flex;
		flex-direction: column;
	}
	.near-you-fallback a {
		display: flex;
		align-items: center;
		min-height: 2.75rem;
	}
	.near-you-icon {
		font-size: 1.5rem;
		color: var(--color-text-secondary);
	}
	.near-you-error {
		display: flex;
		flex-wrap: wrap;
		align-items: center;
		gap: var(--space-sm);
		padding: var(--space-md);
		background: var(--color-surface);
		border: 1px solid var(--color-border);
		border-radius: var(--radius-md);
		color: var(--color-text);
	}

	@media (max-width: 480px) {
		.near-you-ask-actions,
		.near-you-form-actions {
			flex-direction: column;
		}
	}
</style>
