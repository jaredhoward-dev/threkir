<script lang="ts">
	import type * as GeoJSON from 'geojson';
	import type maplibregl from '#lib/routes/maplibre.ts';
	import MapPointPicker from '#lib/components/MapPointPicker.svelte';
	import { PUBLIC_MAPTILER_KEY as PUBLIC_MAPTILER_KEY_ENV } from '$app/env/public';
	const PUBLIC_MAPTILER_KEY = PUBLIC_MAPTILER_KEY_ENV ?? '';
	import { basemapIsDarkFromEnv } from '#lib/routes/map-style.svelte.ts';
	import { mapZoneBoundary } from '#lib/routes/basemap_contrast.ts';
	import type { PrivacyZone } from '#lib/routes/privacy.ts';
	import { m } from '#lib/i18n/store.svelte.ts';
	import { aroundSlot } from '#lib/i18n/slot_parts.ts';

	interface Props {
		oncreated: (zone: PrivacyZone) => void;
		oncancel: () => void;
	}
	let { oncreated, oncancel }: Props = $props();

	// The map, its consent gate, the pin and "where I am" are MapPointPicker's;
	// this adds the zone's circle and radius.
	let map: maplibregl.Map | null = null;

	let lat = $state<number | null>(null);
	let lng = $state<number | null>(null);
	let radius = $state(250);
	const radiusParts = $derived(aroundSlot((slot) => m('common.labelValue', { label: m('privacyZonePicker.radiusLabel'), value: slot })));

	const prefersDark =
		typeof window !== 'undefined' &&
		window.matchMedia('(prefers-color-scheme: dark)').matches;

	// The ground the zone circle is drawn over, which is the basemap and not
	// the OS theme — the map-style preference decouples the two in both
	// directions (§ 526). Read at draw time rather than at module scope: the
	// preference signal is set by the root layout on mount.
	const darkBasemap = $derived(basemapIsDarkFromEnv(PUBLIC_MAPTILER_KEY, prefersDark));

	function mapReady(next: maplibregl.Map) {
		map = next;
		next.on('load', drawCircle);
	}

	/// Render a translucent circle around the marker. Re-runs whenever
	/// lat/lng/radius change. Uses turf-style geometry but inline so we
	/// don't pull in another dependency.
	function drawCircle() {
		if (!map || !map.isStyleLoaded() || lat == null || lng == null) return;
		const points: [number, number][] = [];
		const steps = 64;
		const earthRadiusM = 6371000;
		const latRad = (lat * Math.PI) / 180;
		const dLat = (radius / earthRadiusM) * (180 / Math.PI);
		const dLng = ((radius / earthRadiusM) * (180 / Math.PI)) / Math.cos(latRad);
		for (let i = 0; i <= steps; i++) {
			const angle = (i / steps) * Math.PI * 2;
			points.push([lng + dLng * Math.cos(angle), lat + dLat * Math.sin(angle)]);
		}
		const data: GeoJSON.Feature<GeoJSON.Polygon> = {
			type: 'Feature',
			properties: {},
			geometry: { type: 'Polygon', coordinates: [points] },
		};

		const src = map.getSource('zone-circle') as maplibregl.GeoJSONSource | undefined;
		if (src) {
			src.setData(data);
		} else {
			map.addSource('zone-circle', { type: 'geojson', data });
			map.addLayer({
				id: 'zone-circle-fill',
				type: 'fill',
				source: 'zone-circle',
				paint: {
					'fill-color': mapZoneBoundary(darkBasemap),
					'fill-opacity': 0.18,
				},
			});
			map.addLayer({
				id: 'zone-circle-line',
				type: 'line',
				source: 'zone-circle',
				paint: {
					'line-color': mapZoneBoundary(darkBasemap),
					'line-width': 2,
				},
			});
		}
	}

	$effect(() => {
		// Re-render when the centre or the radius changes.
		lat;
		lng;
		radius;
		drawCircle();
	});

	function save() {
		if (lat == null || lng == null) return;
		oncreated({ lat, lng, radius_m: radius });
	}
</script>

<div class="picker">
	<p class="hint">{m('privacyZonePicker.hint')}</p>

	<MapPointPicker bind:lat bind:lng idPrefix="privacy-zone" testid="privacy-zone-consent" onready={mapReady} />

	<div class="controls">
		<label class="radius">
			<span>{radiusParts.before}<strong>{m('privacyZonePicker.radiusMeters', { meters: radius })}</strong>{radiusParts.after}</span>
			<input
				type="range"
				min="100"
				max="1000"
				step="50"
				bind:value={radius}
				aria-valuetext={m('privacyZonePicker.radiusMeters', { meters: radius })}
			/>
		</label>
	</div>

	<div class="actions">
		<button type="button" class="btn btn-outline" onclick={oncancel}>{m('privacyZonePicker.cancel')}</button>
		<button type="button" class="btn btn-primary" onclick={save} disabled={lat == null}>
			{m('privacyZonePicker.addZone')}
		</button>
	</div>
</div>

<style>
	.picker {
		display: flex;
		flex-direction: column;
		gap: var(--space-md);
	}

	.hint {
		margin: 0;
		color: var(--color-text-secondary);
		font-size: 0.9rem;
	}

	.controls {
		display: flex;
		flex-wrap: wrap;
		gap: var(--space-md);
		align-items: center;
	}

	.radius {
		flex: 1;
		display: flex;
		flex-direction: column;
		gap: 0.25rem;
		min-width: 14rem;
	}

	.radius input {
		width: 100%;
	}

	.actions {
		display: flex;
		justify-content: flex-end;
		gap: var(--space-sm);
	}
</style>
