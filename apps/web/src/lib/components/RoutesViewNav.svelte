<script lang="ts">
	import { m } from '#lib/i18n/store.svelte.ts';
	import { ROUTES_TAB_EXPLORE_ROUTES, ROUTES_TAB_EXPLORE_SEGMENTS } from '#lib/explore/legacy_redirects.ts';
	import RoutesViewMenu from './RoutesViewMenu.svelte';

	// Routes' views, under the run-surface strip: Mine · Explore, and in Explore
	// Routes · Segments (issue #1374, owner decision 1). The segment catalogue
	// was a run-surface tab of its own; it is Explore's Segments view now, as on
	// mobile, where the same two rows are the Routes tab's view row and
	// Explore's chips. Explore's Routes is the Explore map (issue #1558); the
	// segment catalogue is the list at `/segments`. The Routes · Segments row
	// shows under Mine as well: Explore's map carries no copy of this nav, so
	// it is the wide screen's only door to the catalogue from the run surface
	// (decisions § 677), as the phone menu's Segments entry is.
	//
	// Since issue #1642 Explore carries this nav too, on a wide screen, when it
	// is opened from here (`under=routes`): Routes and Segments are then the
	// same list-and-map page, and the catalogue is a link from the Segments
	// view. `view` is `routes` or `explore-segments` there; `segments` is the
	// catalogue page. Each view is its own URL,
	// so these are links, like RunSurfaceTabs, not an ARIA tablist. At phone
	// width the two rows give way to one menu (RoutesViewMenu, decisions
	// § 2611).
	let { view }: { view: 'mine' | 'routes' | 'segments' | 'explore-segments' } = $props();

	const segments = $derived(view === 'segments' || view === 'explore-segments');

	const explore = $derived(view !== 'mine');
</script>

<div class="narrow-menu"><RoutesViewMenu view={segments ? 'segments' : view === 'routes' ? 'routes' : 'mine'} /></div>

<div class="wide">
<nav class="view-tabs" aria-label={m('routesPage.sectionLabel')} data-testid="routes-view-nav">
	<a
		class={['view-tab', { active: !explore }]}
		href="/routes"
		aria-current={view === 'mine' ? 'page' : undefined}
	>
		{m('routesPage.tabMine')}
	</a>
	<a
		class={['view-tab', { active: explore }]}
		href={ROUTES_TAB_EXPLORE_ROUTES}
		aria-current={explore ? 'true' : undefined}
	>
		{m('routesPage.tabExplore')}
	</a>
</nav>

<div class="explore-row">
	<nav class="seg-group" aria-label={m('routesPage.tabExplore')} data-testid="routes-explore-kind">
		<a
			class={['seg-btn', { active: view === 'routes' }]}
			href={ROUTES_TAB_EXPLORE_ROUTES}
			aria-current={view === 'routes' ? 'page' : undefined}
			data-testid="routes-explore-routes"
		>
			{m('runSurface.tabRoutes')}
		</a>
		<a
			class={['seg-btn', { active: segments }]}
			href={ROUTES_TAB_EXPLORE_SEGMENTS}
			aria-current={view === 'explore-segments' ? 'page' : view === 'segments' ? 'true' : undefined}
			data-testid="routes-explore-segments"
		>
			{m('runSurface.tabSegments')}
		</a>
	</nav>
	{#if view === 'explore-segments'}
		<a class="btn btn-outline btn-sm" href="/segments" data-testid="routes-segment-catalogue">
			<span class="material-symbols" aria-hidden="true">list</span>
			{m('segments.browseTitle')}
		</a>
	{/if}
</div>
</div>

<style>
	.narrow-menu {
		display: none;
		margin-bottom: var(--space-md);
	}

	@media (max-width: 40rem) {
		.narrow-menu {
			display: block;
		}
		.wide {
			display: none;
		}
	}

	.view-tabs {
		display: flex;
		gap: 0.5rem;
		border-bottom: 1px solid var(--color-border);
		/* One underlined baseline, so the row scrolls rather than wraps. */
		max-width: 100%;
		overflow-x: auto;
		margin-bottom: var(--space-md);
	}

	.view-tab {
		flex: 0 0 auto;
		padding: 0.6rem 0.2rem;
		margin-inline-end: 1rem;
		font-size: 0.95rem;
		font-weight: 500;
		color: var(--color-text-secondary);
		border-bottom: 2px solid transparent;
		text-decoration: none;
	}

	.view-tab:hover {
		color: var(--color-text);
	}

	.view-tab.active {
		color: var(--color-primary-text);
		border-bottom-color: var(--color-primary);
	}

	.explore-row {
		display: flex;
		flex-wrap: wrap;
		align-items: center;
		gap: var(--space-sm);
		margin-bottom: var(--space-lg);
	}

	.seg-group {
		display: inline-flex;
		border: 1px solid var(--color-border);
		border-radius: var(--radius-md);
		background: var(--color-bg-secondary);
		padding: var(--space-2xs);
		gap: var(--space-2xs);
		max-width: 100%;
		overflow-x: auto;
	}

	.seg-btn {
		flex: 0 0 auto;
		display: inline-flex;
		align-items: center;
		min-height: var(--tap-target-min);
		padding: var(--space-xs) var(--space-md);
		border-radius: var(--radius-sm);
		font-size: 0.9rem;
		font-weight: 600;
		color: var(--color-text-secondary);
		text-decoration: none;
		transition: background var(--transition-fast), color var(--transition-fast),
			box-shadow var(--transition-fast);
	}

	.seg-btn:hover {
		color: var(--color-text);
	}

	.seg-btn.active {
		background: var(--color-surface);
		color: var(--color-primary-text);
		box-shadow: var(--shadow-sm);
	}

	.seg-btn:focus-visible {
		outline: 2px solid var(--color-primary);
		outline-offset: 1px;
	}
</style>
