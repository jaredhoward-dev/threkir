<script lang="ts">
	import { onMount } from 'svelte';
	import PageHeader from '#lib/components/PageHeader.svelte';
	import EmptyState from '#lib/components/EmptyState.svelte';
	import SectionHeader from '#lib/components/SectionHeader.svelte';
	import ListCard from '#lib/components/ListCard.svelte';
	import AppSearchField from '#lib/components/AppSearchField.svelte';
	import type { PlaceSearchResult } from '#lib/routes/geocoding_math.ts';
	import { PLACE_LOOKUP_MIN_CHARS, placeLabel } from '#lib/parks/course_place_search.ts';
	import { formatList } from '#lib/i18n/list_format.ts';
	import { loadFailedKey } from '#lib/i18n/error_copy.ts';
	import type { MessageKey } from '#lib/i18n/messages.ts';
	import { m } from '#lib/i18n/store.svelte.ts';
	import { auth } from '#lib/stores/auth.svelte.ts';
	import { handsFocus } from '#lib/util/focus_handoff.ts';
	import { formatDistance } from '#lib/format/units.svelte.ts';
	import { locateReader, type LocateNote } from '#lib/explore/map_browse.ts';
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
		nearYouPlaceBias,
		nearYouPlaces,
		parksNear,
		progressFromRows,
		type NearYouRadiusKm,
	} from '#lib/parks/park_collections.ts';
	import { clearMySavedPlace, fetchMySavedPlace, saveMyPlace, savedPlaceEnabled, type SavedPlace } from '#lib/parks/saved_place.ts';

	// Every collection as a card with its rule summary, how many units it has
	// and, signed in, the reader's progress. Below it, "Parks near you" is
	// computed here from the device's own fix, or from a place the runner
	// looks up and picks, and never stored: the place lives in this page's
	// state only (decisions § 2890 reserves the `near-you` slug for exactly
	// that list; § 2940 for the place search). With the `saved_place` server
	// gate open, a signed-in runner may keep one place on their account, coarse
	// and owner-only, which the list then starts from (§ 2953).

	let collections = $state<ParkCollection[]>([]);
	let units = $state<ParkCollectionUnit[]>([]);
	let ticks = $state<ParkCollectionTick[]>([]);
	let loading = $state(true);
	let loadFailed = $state<MessageKey | null>(null);
	let ticksFailed = $state(false);

	let parks = $state<Park[]>([]);
	let parksState = $state<'idle' | 'loading' | 'ok' | 'failed'>('idle');
	let place = $state<{ lat: number; lng: number } | null>(null);
	// What the list is measured from, for the line above it: a picked place's
	// short name, or null for the device's own fix.
	let placeName = $state<string | null>(null);
	let locating = $state(false);
	let locateNote = $state<LocateNote | null>(null);
	let radiusKm = $state<NearYouRadiusKm>(NEAR_YOU_DEFAULT_RADIUS_KM);

	let saveAllowed = $state(false);
	let saved = $state<SavedPlace | null>(null);
	// True while the list is measured from the saved place itself.
	let fromSaved = $state(false);
	let saveState = $state<'idle' | 'saving' | 'saved' | 'saveFailed' | 'forgetFailed'>('idle');

	const nearParks = $derived(place ? parksNear(parks, place, radiusKm) : []);

	function unitCount(c: ParkCollection): number {
		return new Set(units.filter((u) => u.collection_id === c.id && u.has_open_course).map((u) => u.unit_key)).size;
	}

	function ruleSummary(c: ParkCollection): string {
		const parts: string[] = [];
		if (c.rule_designations?.includes('national_park')) parts.push(m('collections.ruleNationalParks'));
		if (c.rule_region_codes?.length) parts.push(formatList(c.rule_region_codes.map(regionName)));
		if (c.rule_agencies?.length) parts.push(formatList(c.rule_agencies));
		if (c.rule_kinds?.length) parts.push(formatList(c.rule_kinds));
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
		loadFailed = null;
		ticksFailed = false;
		try {
			[collections, units] = await Promise.all([fetchParkCollections(), fetchParkCollectionUnits()]);
		} catch (e) {
			console.error('park collections read failed', e);
			loadFailed = loadFailedKey(e, 'collections.loadFailed');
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

	// One read at a time: the fix and the place search both wait on it, and a
	// failed read is tried again by whichever asks next.
	let parksRead: Promise<void> | null = null;
	function loadParks(): Promise<void> {
		if (parksState === 'ok') return Promise.resolve();
		if (parksRead) return parksRead;
		parksState = 'loading';
		parksRead = fetchParks()
			.then((rows) => {
				parks = rows;
				parksState = 'ok';
			})
			.catch((e) => {
				console.error('fetchParks failed', e);
				parksState = 'failed';
			})
			.finally(() => {
				parksRead = null;
			});
		return parksRead;
	}

	// The latest of locate, pick and clear decides where the list is measured
	// from: a fix that answers after a later pick or clear sets nothing.
	let nearSeq = 0;

	// A failed locate says why and leaves the place in use, as on the phone
	// (decisions § 3514).
	async function locate() {
		if (locating) return;
		const seq = ++nearSeq;
		locateNote = null;
		locating = true;
		const found = await locateReader(navigator);
		if (seq !== nearSeq) return;
		locating = false;
		if (!found.at) {
			locateNote = found.note;
			return;
		}
		place = found.at;
		placeName = null;
		fromSaved = false;
		saveState = 'idle';
		void loadParks();
	}

	// The place search. A term is looked up once typing pauses, ranked near
	// the parks and held to their countries, and only places with a park in
	// reach are offered; one is applied when the runner picks it.
	type PlaceLookup =
		| { status: 'idle' }
		| { status: 'loading' }
		| { status: 'ok'; places: PlaceSearchResult[] }
		| { status: 'unavailable' };
	let placeQuery = $state('');
	let placeLookup = $state<PlaceLookup>({ status: 'idle' });
	let placeTimer: ReturnType<typeof setTimeout> | undefined;
	let placeController: AbortController | null = null;

	function onPlaceInput(value: string) {
		placeQuery = value;
		clearTimeout(placeTimer);
		placeController?.abort();
		placeController = null;
		if (value.trim().length < PLACE_LOOKUP_MIN_CHARS) {
			placeLookup = { status: 'idle' };
			return;
		}
		placeLookup = { status: 'loading' };
		placeTimer = setTimeout(lookUpPlace, 350);
	}

	async function lookUpPlace() {
		const term = placeQuery.trim();
		if (term.length < PLACE_LOOKUP_MIN_CHARS) return;
		placeController?.abort();
		const controller = new AbortController();
		placeController = controller;
		placeLookup = { status: 'loading' };
		await loadParks();
		if (controller.signal.aborted) return;
		// Without the parks there is nothing to measure a place against, so
		// "no place found" would be a lie; it is a failed lookup.
		if (parksState !== 'ok') {
			placeLookup = { status: 'unavailable' };
			return;
		}
		try {
			const { searchPlaces } = await import('#lib/routes/geocoding.ts');
			const bias = nearYouPlaceBias(parks, typeof navigator === 'undefined' ? null : navigator.language);
			const outcome = await searchPlaces(term, 8, controller.signal, bias);
			if (controller.signal.aborted || outcome.status === 'aborted') return;
			placeLookup =
				outcome.status === 'ok'
					? { status: 'ok', places: nearYouPlaces(outcome.results, parks) }
					: { status: 'unavailable' };
		} catch (e) {
			if (controller.signal.aborted) return;
			console.error('near-you place lookup failed', e);
			placeLookup = { status: 'unavailable' };
		}
	}

	function pickPlace(picked: PlaceSearchResult) {
		clearTimeout(placeTimer);
		placeController?.abort();
		placeController = null;
		nearSeq += 1;
		locating = false;
		place = { lat: picked.lat, lng: picked.lng };
		placeName = placeLabel(picked.name);
		fromSaved = false;
		saveState = 'idle';
		locateNote = null;
		placeQuery = '';
		placeLookup = { status: 'idle' };
	}

	function clearPlace() {
		nearSeq += 1;
		locating = false;
		locateNote = null;
		place = null;
		placeName = null;
		fromSaved = false;
	}

	async function loadSaved() {
		if (!auth.loggedIn) return;
		const enabled = await savedPlaceEnabled();
		if (!enabled) return;
		try {
			saved = await fetchMySavedPlace();
		} catch (e) {
			// The controls stay hidden: with the stored place unknown, Save could
			// overwrite it without the runner seeing what was there.
			console.error('saved place read failed', e);
			return;
		}
		saveAllowed = true;
		if (saved && !place && !locating) useSaved();
	}

	function useSaved() {
		if (!saved) return;
		nearSeq += 1;
		locating = false;
		locateNote = null;
		place = { lat: saved.lat, lng: saved.lng };
		placeName = null;
		fromSaved = true;
		saveState = 'idle';
		void loadParks();
	}

	async function savePlace() {
		if (!place || saveState === 'saving') return;
		saveState = 'saving';
		try {
			saved = await saveMyPlace(place.lat, place.lng);
			placeName = null;
			fromSaved = true;
			saveState = 'saved';
		} catch (e) {
			console.error('saving the place failed', e);
			saveState = 'saveFailed';
		}
	}

	async function forgetSaved() {
		try {
			await clearMySavedPlace();
			saved = null;
			if (fromSaved) clearPlace();
			saveState = 'idle';
		} catch (e) {
			console.error('forgetting the saved place failed', e);
			saveState = 'forgetFailed';
		}
	}

	onMount(async () => {
		await auth.ready();
		await load();
		await loadSaved();
	});
</script>

<svelte:head><title>{m('collections.title')}</title></svelte:head>

<div class="page">
	<a href="/races?show=courses" class="back-link" data-testid="collections-back-to-races">
		<span class="material-symbols" aria-hidden="true">arrow_back</span>
		{m('races.pageTitle')}
	</a>
	<PageHeader title={m('collections.title')} subtitle={m('collections.intro')} />

	<div class="live-region" role="status">
		{#if ticksFailed && !loading && !loadFailed && collections.length > 0}
			<p class="state-msg" data-testid="collections-ticks-failed">{m('collections.ticksFailed')}</p>
		{/if}
	</div>
	{#if loading}
		<p class="state-msg">{m('collections.loading')}</p>
	{:else if loadFailed}
		<EmptyState icon="error" tone="danger" title={m('collections.loadFailed')} text={loadFailed === 'collections.loadFailed' ? undefined : m(loadFailed)} role="alert" data-testid="collections-load-error">
			{#snippet actions()}
				<button type="button" class="btn btn-outline" onclick={handsFocus(load, ['[data-testid="collections-load-error"] button', '#main-content h1'])}>{m('parks.retry')}</button>
			{/snippet}
		</EmptyState>
	{:else if collections.length === 0}
		<EmptyState icon="park" title={m('collections.empty')} data-testid="collections-empty" />
	{:else}
		<ul class="list" data-testid="collections-list">
			{#each collections as c (c.id)}
				{const progress = $derived(progressFromRows(c.id, units, ticks))}
				{const summary = $derived(ruleSummary(c))}
				<li>
					<ListCard href="/collections/{c.slug}" title={c.title} subtitle={summary || undefined} chevron testid="collection-card">
						{#snippet meta()}
							<span data-testid="collection-card-facts">
								{#if auth.loggedIn && !ticksFailed}
									{m('collections.progress', { done: progress.done, total: progress.total })}
								{:else}
									{m('collections.unitCount', { n: unitCount(c) })}
								{/if}
							</span>
							{#if auth.loggedIn && !ticksFailed && progress.total > 0}
								<progress class="bar" max={progress.total} value={progress.done} aria-hidden="true"></progress>
							{/if}
						{/snippet}
					</ListCard>
				</li>
			{/each}
		</ul>
	{/if}

	<section class="near" aria-labelledby="collections-near-heading" data-testid="collections-near">
		<SectionHeader title label={m('collections.nearTitle')} id="collections-near-heading" />
		<p class="intro" id="collections-near-intro">{m('collections.nearIntro')}</p>
		<div class="near-controls">
			<button type="button" class="btn btn-outline" onclick={locate} aria-disabled={locating} data-testid="collections-near-locate">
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
			<div class="place-search">
				<AppSearchField
					value={placeQuery}
					oninput={onPlaceInput}
					label={m('collections.nearPlaceLabel')}
					describedby="collections-near-intro"
					testid="collections-near-place"
				/>
			</div>
		</div>
		<div class="live-region" role="status">
			{#if placeLookup.status === 'loading'}
				<p class="state-msg" data-testid="collections-near-place-loading">{m('collections.nearPlaceLoading')}</p>
			{:else if placeLookup.status === 'ok' && placeLookup.places.length === 0}
				<p class="state-msg" data-testid="collections-near-place-empty">{m('collections.nearPlaceEmpty')}</p>
			{/if}
		</div>
		{#if placeLookup.status === 'loading'}
			<!-- Said in the live region above. -->
		{:else if placeLookup.status === 'unavailable'}
			<div class="place-failed" role="alert" data-testid="collections-near-place-failed">
				<p class="state-msg">{m('collections.nearPlaceFailed')}</p>
				<button type="button" class="btn btn-outline" onclick={handsFocus(lookUpPlace, ['[data-testid="collections-near-place-retry"]', '[data-testid="collections-near-place-results"]', '[data-testid="collections-near-place"]'])} data-testid="collections-near-place-retry">{m('parks.retry')}</button>
			</div>
		{:else if placeLookup.status === 'ok' && placeLookup.places.length === 0}
			<!-- Said in the live region above. -->
		{:else if placeLookup.status === 'ok'}
			<ul class="near-list" aria-label={m('collections.nearPlaceResults')} data-testid="collections-near-place-results">
				{#each placeLookup.places as result (result.name)}
					<li>
						<ListCard
							onclick={() => pickPlace(result)}
							title={m('collections.nearPlaceSuggestion', { place: placeLabel(result.name) })}
							dense
							chevron
							testid="collections-near-place-suggestion"
						>
							{#snippet leading()}<span class="material-symbols" aria-hidden="true">near_me</span>{/snippet}
						</ListCard>
					</li>
				{/each}
			</ul>
		{/if}
		{#if place}
			<p class="from" data-testid="collections-near-from">
				<span>
					{#if fromSaved}
						{m('collections.savedPlaceFromUnnamed')}
					{:else}
						{placeName ? m('collections.nearFromPlace', { place: placeName }) : m('collections.nearFromYou')}
					{/if}
				</span>
				<button type="button" class="btn btn-outline" onclick={handsFocus(clearPlace, '[data-testid="collections-near-locate"]')} data-testid="collections-near-clear">
					{m('collections.nearClear')}
				</button>
			</p>
		{/if}
		{#if saveAllowed}
			<div class="saved-place" data-testid="collections-saved-place">
				{#if place && !fromSaved}
					<button
						type="button"
						class="btn btn-outline"
						onclick={handsFocus(savePlace, '[data-testid="collections-saved-place-forget"]')}
						aria-disabled={saveState === 'saving'}
						aria-describedby="collections-saved-place-note"
						data-testid="collections-saved-place-save"
					>
						<span class="material-symbols" aria-hidden="true">bookmark</span>
						{m('collections.savedPlaceSave')}
					</button>
				{/if}
				{#if saved && !fromSaved}
					<button type="button" class="btn btn-outline" onclick={useSaved} data-testid="collections-saved-place-use">
						<span class="material-symbols" aria-hidden="true">bookmark</span>
						{m('collections.savedPlaceUseUnnamed')}
					</button>
				{/if}
				{#if saved}
					<button type="button" class="btn btn-outline" onclick={forgetSaved} data-testid="collections-saved-place-forget">
						{m('collections.savedPlaceForget')}
					</button>
				{/if}
				<p class="intro" id="collections-saved-place-note">{m('collections.savedPlaceNote')}</p>
				<div class="live-region" role="status">
					{#if saveState === 'saved'}
						<p class="state-msg" data-testid="collections-saved-place-saved">{m('collections.savedPlaceSaved')}</p>
					{/if}
				</div>
				{#if saveState === 'saved'}
					<!-- Said in the live region above. -->
				{:else if saveState === 'saveFailed'}
					<p class="state-msg" role="alert" data-testid="collections-saved-place-failed">{m('collections.savedPlaceSaveFailed')}</p>
				{:else if saveState === 'forgetFailed'}
					<p class="state-msg" role="alert" data-testid="collections-saved-place-forget-failed">{m('collections.savedPlaceForgetFailed')}</p>
				{/if}
			</div>
		{/if}
		{#if locateNote}
			<p class="state-msg" role="alert" data-testid="collections-near-locate-failed">{m(locateNote)}</p>
		{/if}
		{#if place}
			{#if parksState === 'loading'}
				<p class="state-msg">{m('parks.loading')}</p>
			{:else if parksState === 'failed'}
				<div class="place-failed" role="alert" data-testid="collections-near-parks-failed">
					<p class="state-msg">{m('parks.loadFailed')}</p>
					<button type="button" class="btn btn-outline" onclick={handsFocus(loadParks, ['[data-testid="collections-near-parks-failed"] button', '#collections-near-heading'])}>{m('parks.retry')}</button>
				</div>
			{:else if nearParks.length === 0}
				<p class="state-msg" data-testid="collections-near-empty">{m('collections.nearEmpty', { radius: formatDistance(radiusKm * 1000) })}</p>
			{:else}
				<ul class="near-list" data-testid="collections-near-list">
					{#each nearParks as { park, distanceM } (park.id)}
						<li>
							<ListCard
								href="/parks/{regionSlug(park.region_code)}/{park.slug}"
								title={park.name}
								subtitle={m('collections.nearAway', { distance: formatDistance(distanceM) })}
								chevron
								testid="collections-near-park"
							/>
						</li>
					{/each}
				</ul>
			{/if}
		{/if}
	</section>
</div>

<style>
	.page {
		padding: var(--page-padding-y) var(--page-padding-x);
	}
	.list {
		list-style: none;
		margin: 0;
		padding: 0;
		display: flex;
		flex-direction: column;
		gap: 0.5rem;
	}
	.intro {
		color: var(--color-text-secondary);
		font-size: 0.9rem;
	}
	.bar {
		display: block;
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
	.place-search {
		flex: 1 1 16rem;
		min-width: 0;
	}
	.place-failed {
		display: flex;
		flex-wrap: wrap;
		gap: 0.75rem;
		align-items: center;
	}
	.from {
		display: flex;
		gap: 0.5rem;
		align-items: center;
		margin: 0.75rem 0 0;
	}
	.saved-place {
		display: flex;
		flex-wrap: wrap;
		gap: 0.5rem;
		align-items: center;
		margin: 0.75rem 0 0;
	}
	.saved-place .intro {
		flex-basis: 100%;
		margin: 0;
	}
	.near-list {
		list-style: none;
		margin: 1rem 0 0;
		padding: 0;
		display: flex;
		flex-direction: column;
		gap: 0.5rem;
	}
</style>
