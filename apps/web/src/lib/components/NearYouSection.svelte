<script lang="ts">
	import { onMount } from 'svelte';
	import { currentLocale, m } from '#lib/i18n/store.svelte.ts';
	import type { MessageKey } from '#lib/i18n/messages.ts';
	import { fetchHappeningNear, type HappeningNearRow } from '#lib/core/data.ts';
	import {
		nearYouHref,
		nearYouMetaParts,
		pickNearYouRows,
		type NearYouKind,
		type NearYouMetaPart,
	} from '#lib/near_you.ts';
	import { EXPLORE_MAP_VIEW_KEY, loadMapView, opensOn, quietFix, type MapOpening } from '#lib/routes/map_view_memory.ts';
	import { fmtCompactDistance, formatDistance } from '#lib/format/units.svelte.ts';
	import { isKnownTimeZone } from '#lib/social/zoned_time.ts';
	import AppSearchField from './AppSearchField.svelte';
	import SkeletonBlock from './SkeletonBlock.svelte';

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
	let loading = $state(false);
	let failed = $state(false);
	let readId = 0;

	let typing = $state(false);
	let typed = $state('');
	let placeError = $state('');
	let looking = $state(false);
	let placeInput = $state<HTMLInputElement | null>(null);

	const shown = $derived(pickNearYouRows(rows));
	const placeLine = $derived(
		source === 'typed'
			? m('nearYou.nearPlace', { place: placeName })
			: source === 'map'
				? m('nearYou.nearLastMap')
				: m('nearYou.nearHere'),
	);

	const KIND_ICON: Record<NearYouKind, string> = {
		event: 'event',
		club: 'groups',
		race: 'flag',
		park_course: 'park',
		route: 'route',
	};
	const KIND_LABEL: Record<NearYouKind, MessageKey> = {
		event: 'nearYou.kindEvent',
		club: 'nearYou.kindClub',
		race: 'nearYou.kindRace',
		park_course: 'nearYou.kindParkCourse',
		route: 'nearYou.kindRoute',
	};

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

	function lookAt(at: { lat: number; lng: number }, from: PlaceSource, name = '') {
		center = at;
		source = from;
		placeName = name;
		typing = false;
		placeError = '';
		void load();
	}

	onMount(() => {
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
		if (!term || looking) return;
		chosen = true;
		looking = true;
		placeError = '';
		try {
			const { geocodePlace } = await import('#lib/routes/geocoding.ts');
			const place = await geocodePlace(term);
			if (place) lookAt({ lat: place.center.lat, lng: place.center.lng }, 'typed', term);
			else placeError = m('discover.nearNoMatch');
		} catch (err) {
			console.warn('[near-you] place lookup failed', err);
			placeError = m('discover.nearNoMatch');
		} finally {
			looking = false;
		}
	}

	function partText(part: NearYouMetaPart): string {
		const locale = currentLocale();
		switch (part.type) {
			case 'kind':
				return m(KIND_LABEL[part.kind]);
			case 'club_name':
				return part.name;
			case 'starts':
				return new Intl.DateTimeFormat(locale, {
					weekday: 'short',
					hour: 'numeric',
					minute: '2-digit',
					timeZone: isKnownTimeZone(part.timeZone) ? part.timeZone : undefined,
				}).format(new Date(part.at));
			case 'members':
				return m('socialClubs.memberCount', { n: part.count });
			case 'race_date':
				return new Intl.DateTimeFormat(locale, {
					day: 'numeric',
					month: 'short',
					year: 'numeric',
					timeZone: 'UTC',
				}).format(new Date(`${part.date}T00:00:00Z`));
			case 'length':
				return formatDistance(part.metres);
			case 'any_time':
				return m('nearYou.anyTime');
			case 'away':
				return m('discover.distanceAway', { distance: fmtCompactDistance(part.metres) });
		}
	}

	function metaLine(row: HappeningNearRow): string {
		try {
			return nearYouMetaParts(row).map(partText).join(' · ');
		} catch (e) {
			console.warn('[near-you] meta line failed', e);
			return '';
		}
	}
</script>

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
		<div class="near-you-ask" data-testid="near-you-ask">
			<p>{m('nearYou.askBody')}</p>
			<div class="near-you-ask-actions">
				<button
					type="button"
					class="btn btn-primary"
					onclick={useMyLocation}
					disabled={looking}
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
		<form class="near-you-form" onsubmit={submitPlace} data-testid="near-you-place-form">
			<AppSearchField
				bind:value={typed}
				bind:input={placeInput}
				label={m('nearYou.placeLabel')}
				testid="near-you-place-input"
				maxlength={120}
			/>
			<div class="near-you-form-actions">
				<button type="submit" class="btn btn-primary" disabled={looking} data-testid="near-you-place-submit">
					{m('nearYou.placeSubmit')}
				</button>
				{#if center}
					<button
						type="button"
						class="btn btn-outline"
						onclick={useMyLocation}
						disabled={looking}
						data-testid="near-you-use-location"
					>
						{m('nearYou.useLocation')}
					</button>
				{/if}
				<button type="button" class="btn btn-outline" onclick={() => (typing = false)}>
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
			<button type="button" class="btn btn-outline" onclick={load} data-testid="near-you-retry">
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
			</ul>
		</div>
	{:else if center}
		<ul class="near-you-rows">
			{#each shown as row (`${row.kind}:${row.id}`)}
				{@const kind = row.kind as NearYouKind}
				<li>
					<a class="near-you-row" href={nearYouHref(row)} data-testid="near-you-row" data-kind={row.kind}>
						<span class="material-symbols near-you-icon" aria-hidden="true">{KIND_ICON[kind]}</span>
						<span class="near-you-text">
							<span class="near-you-name">
								{#if kind === 'event'}<span class="visually-hidden">{m('nearYou.kindEvent')}</span>{/if}
								{row.name}
							</span>
							<span class="near-you-meta">{metaLine(row)}</span>
						</span>
						<span class="material-symbols near-you-chevron" aria-hidden="true">chevron_right</span>
					</a>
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
	.near-you-row {
		display: flex;
		align-items: center;
		gap: var(--space-sm);
		min-height: 3.5rem;
		padding: var(--space-sm) var(--space-md);
		background: var(--color-surface);
		border: 1px solid var(--color-border);
		border-radius: var(--radius-md);
		color: var(--color-text);
		text-decoration: none;
	}
	.near-you-icon {
		font-size: 1.5rem;
		color: var(--color-text-secondary);
	}
	.near-you-text {
		display: flex;
		flex-direction: column;
		flex: 1;
		min-width: 0;
	}
	.near-you-name {
		font-weight: 600;
		overflow-wrap: anywhere;
	}
	.near-you-meta {
		font-size: 0.875rem;
		color: var(--color-text-secondary);
		overflow-wrap: anywhere;
	}
	.near-you-chevron {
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
