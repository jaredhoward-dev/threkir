<script lang="ts">
	import { onMount, onDestroy } from 'svelte';
	import maplibregl from '#lib/routes/maplibre.ts';
	import { zoomStep } from '#lib/routes/map_whole_view.ts';
	import MapControlStack from '#lib/components/MapControlStack.svelte';
	import { PUBLIC_MAPTILER_KEY as PUBLIC_MAPTILER_KEY_ENV } from '$app/env/public';
	import { basemapIsDarkFromEnv, mapStyleUrlFromEnv as mapStyleUrl } from '#lib/routes/map-style.svelte.ts';
	import { mapZoneBoundary } from '#lib/routes/basemap_contrast.ts';
	import { watchMapResize } from '#lib/routes/map_resize.ts';
	import { lockNorthUp } from '#lib/geo/map_north_up.ts';
	import { m } from '#lib/i18n/store.svelte.ts';
	import { errorCopy } from '#lib/i18n/error_copy.ts';
	import { hasAcceptedConsent } from '#lib/settings/consent.svelte.ts';
	import { handsFocusToMap } from '#lib/util/focus_handoff.ts';

	// One point on a map, chosen by a tap and fine-tuned by dragging the pin:
	// the privacy-zone centre and a posted group run's meeting point. The host
	// owns the form around it; this is the map, its consent gate (MapTiler logs
	// the requester IP per tile, so nothing loads before the cookie banner is
	// accepted or "Load map" is tapped, audit/cookie-consent), the control
	// column and "where I am". `onready` hands the map to a host that draws on
	// it (the privacy zone's circle).
	const PUBLIC_MAPTILER_KEY = PUBLIC_MAPTILER_KEY_ENV ?? '';

	let {
		lat = $bindable(null),
		lng = $bindable(null),
		center = null,
		zoom = 13,
		idPrefix,
		testid,
		onready,
	}: {
		lat?: number | null;
		lng?: number | null;
		/// Where the map opens when no point is set yet.
		center?: { lat: number; lng: number } | null;
		zoom?: number;
		/// Names the control column's parts (`<prefix>-controls`, …).
		idPrefix: string;
		/// The consent card's `data-testid`; the map frame is `<testid>-map`.
		testid: string;
		onready?: (map: maplibregl.Map) => void;
	} = $props();

	const FALLBACK_CENTER = { lat: 40.7128, lng: -74.006 };

	let mapEl = $state<HTMLDivElement>();
	let map: maplibregl.Map | null = null;
	let marker: maplibregl.Marker | null = null;
	let stopResizeWatch: (() => void) | null = null;
	let mapConsented = $state(hasAcceptedConsent());
	let geoBusy = $state(false);
	let geoError = $state<string | null>(null);

	const prefersDark = typeof window !== 'undefined' && window.matchMedia('(prefers-color-scheme: dark)').matches;
	// The pin is drawn over the basemap, not the OS theme (§ 526).
	const darkBasemap = $derived(basemapIsDarkFromEnv(PUBLIC_MAPTILER_KEY, prefersDark));

	onMount(() => {
		if (mapConsented) initMap();
	});

	onDestroy(() => {
		stopResizeWatch?.();
		map?.remove();
		map = null;
	});

	function loadMapNow() {
		mapConsented = true;
		// The map container mounts only once `mapConsented` flips.
		queueMicrotask(initMap);
	}

	function initMap() {
		if (map || !mapEl) return;
		const start = lat != null && lng != null ? { lat, lng } : (center ?? FALLBACK_CENTER);
		map = new maplibregl.Map({
			container: mapEl,
			style: mapStyleUrl(PUBLIC_MAPTILER_KEY, prefersDark),
			center: [start.lng, start.lat],
			zoom: lat != null && lng != null ? Math.max(zoom, 15) : zoom,
		});
		stopResizeWatch = watchMapResize(mapEl, map);
		lockNorthUp(map);
		map.on('click', (e) => setPoint(e.lngLat.lat, e.lngLat.lng));
		if (lat != null && lng != null) drawMarker(lat, lng);
		onready?.(map);
	}

	function drawMarker(nextLat: number, nextLng: number) {
		if (!map) return;
		if (!marker) {
			marker = new maplibregl.Marker({ color: mapZoneBoundary(darkBasemap), draggable: true })
				.setLngLat([nextLng, nextLat])
				.addTo(map);
			marker.on('dragend', () => {
				const ll = marker!.getLngLat();
				lat = ll.lat;
				lng = ll.lng;
			});
		} else {
			marker.setLngLat([nextLng, nextLat]);
		}
	}

	function setPoint(nextLat: number, nextLng: number) {
		lat = nextLat;
		lng = nextLng;
		drawMarker(nextLat, nextLng);
	}

	// A point the host sets (a looked-up place) moves the pin and the map to it.
	$effect(() => {
		const a = lat;
		const b = lng;
		if (a == null || b == null || !map) return;
		const at = marker?.getLngLat();
		if (at && at.lat === a && at.lng === b) return;
		drawMarker(a, b);
		map.flyTo({ center: [b, a], zoom: Math.max(map.getZoom(), 15) });
	});

	// A place the host learns after the map opened (a remembered map view, a
	// position the browser already allows) moves an empty map there.
	$effect(() => {
		const c = center;
		if (!c || !map || lat != null || lng != null) return;
		map.jumpTo({ center: [c.lng, c.lat] });
	});

	async function useCurrentLocation() {
		if (!navigator.geolocation) {
			geoError = m('privacyZonePicker.geoUnavailable');
			return;
		}
		geoBusy = true;
		geoError = null;
		try {
			const pos = await new Promise<GeolocationPosition>((resolve, reject) => {
				navigator.geolocation.getCurrentPosition(resolve, reject, { enableHighAccuracy: false, timeout: 10000 });
			});
			setPoint(pos.coords.latitude, pos.coords.longitude);
			map?.flyTo({ center: [pos.coords.longitude, pos.coords.latitude], zoom: 15 });
		} catch (e) {
			geoError =
				e instanceof GeolocationPositionError
					? m('privacyZonePicker.geoDenied')
					: m('privacyZonePicker.geoError', { error: errorCopy(e, m, 'privacyZonePicker.geoError') });
		} finally {
			geoBusy = false;
		}
	}
</script>

{#if mapConsented}
	<div class="map-frame">
		<div class="map" bind:this={mapEl} role="region" aria-label={m('runMap.pickerLabel')} data-testid="{testid}-map"></div>
		<MapControlStack
			{idPrefix}
			onzoom={(d, press) => map && zoomStep(map, d, press)}
			onlocate={useCurrentLocation}
			locating={geoBusy}
		/>
	</div>
{:else}
	<div class="map map-consent" data-testid={testid}>
		<div class="map-consent-card">
			<h3>{m('runMap.consentTitle')}</h3>
			<p>
				{m('runMap.consentPrefix')}<strong>MapTiler</strong>{m('runMap.consentMiddle')}<strong>{m('runMap.loadMap')}</strong>{m('runMap.consentBeforeLink')}<a href="/cookie-notice">{m('runMap.cookieNotice')}</a>{m('runMap.consentSuffix')}
			</p>
			<button type="button" class="btn btn-primary" onclick={handsFocusToMap(loadMapNow, () => mapEl)}>
				{m('runMap.loadMap')}
			</button>
		</div>
	</div>
{/if}
{#if geoError}
	<p class="error">{geoError}</p>
{/if}

<style>
	.map-frame {
		position: relative;
	}

	.map {
		height: 22rem;
		width: 100%;
		border-radius: var(--radius-md);
		overflow: hidden;
		border: 1px solid var(--color-border);
	}

	.map-consent {
		display: flex;
		align-items: center;
		justify-content: center;
		background: var(--color-bg-secondary);
		padding: var(--space-md);
	}

	.map-consent-card {
		max-width: 28rem;
		text-align: center;
		padding: var(--space-lg) var(--space-xl);
		background: var(--color-surface);
		border: 1px solid var(--color-border);
		border-radius: var(--radius-md);
		box-shadow: var(--shadow-md);
		color: var(--color-text);
	}

	.map-consent-card h3 {
		margin: 0 0 var(--space-sm);
		font-size: 1.05rem;
	}

	.map-consent-card p {
		margin: 0 0 var(--space-md);
		color: var(--color-text-secondary);
		line-height: 1.5;
		font-size: 0.9rem;
	}

	.error {
		color: var(--color-danger-text);
		font-size: 0.85rem;
		margin: 0;
	}
</style>
