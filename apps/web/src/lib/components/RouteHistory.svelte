<script lang="ts">
	import { onMount } from 'svelte';
	import { formatDuration } from '#lib/format/time.ts';
	import { fetchRouteById, fetchRunsOnRoute } from '#lib/core/data.ts';
	import { auth } from '#lib/stores/auth.svelte.ts';
	import { coversRoute, routeCoverage } from '#lib/routes/route_coverage.ts';
	import type { TrackPoint } from '#lib/types.ts';
	import { m } from '#lib/i18n/store.svelte.ts';
	
	import {
		qualifyingAttempts,
		summariseHistory,
		formatSignedDelta,
		type RouteHistoryRun,
	} from '#lib/routes/route_history.ts';

	interface Props {
		currentRunId: string;
		routeId: string;
		distanceM: number;
		durationS: number;
		activityType: string | null;
		/// The run's stored track, to judge this run before the server has.
		track?: TrackPoint[];
		routeName?: string;
	}
	let {
		currentRunId,
		routeId,
		distanceM,
		durationS,
		activityType,
		track = [],
		routeName,
	}: Props = $props();

	let attempts = $state<RouteHistoryRun[]>([]);
	let loading = $state(true);

	onMount(async () => {
		try {
			const rows = await fetchRunsOnRoute(routeId);
			const mine = rows.find((r) => r.id === currentRunId);
			const me: RouteHistoryRun = {
				id: currentRunId,
				route_id: routeId,
				distance_m: distanceM,
				duration_s: durationS,
				activity_type: activityType,
				covers_route: mine?.covers_route ?? false,
			};
			// A run just saved waits a moment for the server's pass. Until then
			// it is judged here by the same measure, against the route's own
			// line: only its owner holds that line unclipped, so a run on
			// someone else's route waits for the server.
			if (mine && !mine.scored && track.length >= 2) {
				const route = await fetchRouteById(routeId);
				if (route && !route.viewer_unread && route.user_id === auth.user?.id) {
					me.covers_route = coversRoute(routeCoverage(route.waypoints, track));
				}
			}
			attempts = qualifyingAttempts(
				me,
				rows.map((r) => (r.id === currentRunId ? { ...r, covers_route: me.covers_route } : r)),
			);
		} catch (e) {
			// Enhancement panel: on failure it self-hides (never renders a
			// wrong "past efforts" summary). Clearing loading in finally
			// avoids the stuck-loading + unhandled-rejection the no-catch
			// load had.
			console.warn('route history load failed', e);
		} finally {
			loading = false;
		}
	});

	let summary = $derived(summariseHistory(currentRunId, attempts));
</script>

{#if !loading && summary}
	<div class={['route-history', { 'is-pb': summary.isPb }]}>
		<div class="row">
			<span class="icon" aria-hidden="true">
				{summary.isPb ? '🏆' : '⏱'}
			</span>
			<span class="headline">
				{#if summary.isPb}
					{m('routeHistory.personalBest', { route: routeName ?? m('routeHistory.thisRoute') })}
				{:else}
					{m('routeHistory.behindPb', { delta: formatSignedDelta(summary.deltaSeconds) })}
				{/if}
			</span>
		</div>
		<div class="meta">
			{m('routeHistory.attemptMeta', {
				rank: summary.rank,
				total: summary.total,
				pb: formatDuration(summary.pb.duration_s),
			})}
		</div>
	</div>
{/if}

<style>
	.route-history {
		padding: 1rem;
		border: 1px solid var(--color-border);
		border-radius: 0.5rem;
		background: var(--color-surface);
	}
	.route-history.is-pb {
		border-color: var(--color-crown);
		background: color-mix(in srgb, var(--color-crown) 8%, transparent);
	}
	.row {
		display: flex;
		align-items: center;
		gap: 0.5rem;
		font-weight: 600;
	}
	.icon {
		font-size: 1.1rem;
	}
	.is-pb .headline {
		color: var(--color-crown);
	}
	.meta {
		margin-top: 0.25rem;
		color: var(--color-text-secondary);
		font-size: 0.875rem;
	}
</style>
