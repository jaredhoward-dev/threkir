<script lang="ts">
	import { onMount } from 'svelte';
	import StaticMapImage from '#lib/components/StaticMapImage.svelte';
	import { PUBLIC_MAPTILER_KEY } from '$app/env/public';
	import { buildStaticMarkerMapUrl, mapsDirectionsUrl, geoUri } from '#lib/routes/static_map.ts';
	import { staticMapSlugFromPreference } from '#lib/routes/map-style.svelte.ts';
	import { consent } from '#lib/settings/consent.svelte.ts';
	import { m } from '#lib/i18n/store.svelte.ts';
	import { handsFocusToMap } from '#lib/util/focus_handoff.ts';

	// An event's meeting point: a static map that opens directions, and a
	// directions button. A club event's point reaches members only, a posted
	// group run's anyone (`get_event_meet_point`); the caller decides whether
	// it has one to show.
	let { lat, lng, label }: { lat: number; lng: number; label: string | null } = $props();

	// On Android, a `geo:` link hands off to the user's native maps app
	// (Google Maps, Waze, Organic Maps…); the universal https URL is the
	// safe fallback for desktop / iOS browsers (persona round-5
	// social-group). Set client-side — the page is statically prerendered.
	let isAndroid = $state(false);
	onMount(() => {
		isAndroid = /Android/i.test(navigator.userAgent);
	});
	let directionsHref = $derived(isAndroid ? geoUri(lat, lng, label ?? undefined) : mapsDirectionsUrl(lat, lng));
	// MapTiler logs the requester IP per static-map fetch, and a signed-in
	// session is not consent under ePrivacy Art 5(3) — so the meet-point
	// thumbnail waits for the cookie-banner choice, or the explicit
	// "Load map" tap as the affirmative act. audit/cookie-consent.
	let meetMapConsented = $state(false);
	// The OS read RunMap makes, so the meet-point preview's `streets` rung
	// matches the live maps' light or dark one.
	const prefersDark =
		typeof window !== 'undefined' && window.matchMedia('(prefers-color-scheme: dark)').matches;
	let meetMapUrl = $derived(
		(consent.accepted || meetMapConsented)
			? buildStaticMarkerMapUrl(lat, lng, {
					w: 320,
					h: 180,
					style: staticMapSlugFromPreference(prefersDark),
					key: PUBLIC_MAPTILER_KEY ?? ''
				})
			: null
	);
</script>

<div class="meet-point" data-testid="event-meet-point">
	{#if meetMapUrl}
		<StaticMapImage src={meetMapUrl} alt={m('clubEvent.meetMapAlt')} lazy returnFocus=".meet-directions">
			{#snippet frame(image)}
				<a
					class="meet-map"
					href={directionsHref}
					target="_blank"
					rel="noopener noreferrer"
					aria-label={m('clubEvent.openMeetInMaps')}
				>
					{@render image()}
				</a>
			{/snippet}
		</StaticMapImage>
	{:else if (PUBLIC_MAPTILER_KEY ?? '') && !consent.accepted && !meetMapConsented}
		<div class="meet-map-consent" data-testid="meet-map-consent">
			<h3>{m('runMap.consentTitle')}</h3>
			<p>
				{m('runMap.consentPrefix')}<strong>MapTiler</strong>{m('runMap.consentMiddle')}<strong>{m('runMap.loadMap')}</strong>{m('runMap.consentBeforeLink')}<a href="/cookie-notice">{m('runMap.cookieNotice')}</a>{m('runMap.consentSuffix')}
			</p>
			<button type="button" class="btn btn-secondary" onclick={handsFocusToMap(() => (meetMapConsented = true), ['.meet-map', '.meet-directions'])}>
				{m('runMap.loadMap')}
			</button>
		</div>
	{/if}
	<a class="btn btn-secondary meet-directions" href={directionsHref} target="_blank" rel="noopener noreferrer">
		<span class="material-symbols" aria-hidden="true">directions</span>
		{label ? m('clubEvent.getDirectionsTo', { label }) : m('clubEvent.getDirections')}
	</a>
</div>

<style>
	.meet-point {
		display: flex;
		flex-direction: column;
		gap: var(--space-sm);
		margin-top: var(--space-md);
		width: fit-content;
		max-width: 320px;
	}

	.meet-map {
		display: block;
		border-radius: var(--radius-md);
		overflow: hidden;
		line-height: 0;
		border: 1px solid var(--color-border);
	}

	.meet-map :global(img) {
		display: block;
		width: 320px;
		max-width: 100%;
		height: auto;
	}

	.meet-map-consent {
		width: 320px;
		max-width: 100%;
		padding: var(--space-md);
		border: 1px solid var(--color-border);
		border-radius: var(--radius-md);
		background: var(--color-bg-secondary);
	}

	.meet-map-consent h3 {
		margin: 0 0 var(--space-xs);
		font-size: 0.95rem;
	}

	.meet-map-consent p {
		margin: 0 0 var(--space-sm);
		color: var(--color-text-secondary);
		line-height: 1.5;
		font-size: 0.85rem;
	}

	.meet-directions {
		width: fit-content;
	}
</style>
