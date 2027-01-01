<script lang="ts">
	import SectionHeader from '#lib/components/SectionHeader.svelte';
	import PageHeader from '#lib/components/PageHeader.svelte';
	import InfoTip from '#lib/components/InfoTip.svelte';
	import SignInUnread from '#lib/components/SignInUnread.svelte';
	import { onMount, untrack } from 'svelte';
	import { page } from '$app/state';
	import { m } from '#lib/i18n/store.svelte.ts';
	import { handsFocus } from '#lib/util/focus_handoff.ts';
	import EmptyState from '#lib/components/EmptyState.svelte';
	import { auth } from '#lib/stores/auth.svelte.ts';
	import { isSignInUnread } from '#lib/core/supabase_error.ts';
	import { fetchAllParkCourses, fetchParkTicks, fetchParks, type Park, type ParkCourseSummary } from '#lib/core/data.ts';
	import { tickedParkIds } from '#lib/parks/park_collections.ts';
	import { groupParksByRegion, regionName } from '#lib/parks/park_courses.ts';
	import ParkCard from '#lib/components/parks/ParkCard.svelte';
	import AppSearchField from '#lib/components/AppSearchField.svelte';
	import { parkSearchMatches, parkSearchTerms } from '#lib/parks/any_time_courses.ts';
	import { searchedCourseSlug } from '#lib/parks/course_preview.ts';
	import { ANY_FACETS, browseHref } from '#lib/explore/map_browse.ts';

	// The parks list (`?view=list`): every park as a card, grouped by state.
	// The map of them is Explore's (issue #1558), which plain `/parks` opens.

	let parks = $state<Park[]>([]);
	let loading = $state(true);
	let loadFailed = $state(false);
	// The courses are an auxiliary read: when it fails the parks still list,
	// without their course count, distances and thumbnail, and the failure says
	// so with its own retry, so a course search that finds nothing is not
	// mistaken for a park without courses.
	let courses = $state<ParkCourseSummary[]>([]);
	let coursesState = $state<'loading' | 'ok' | 'failed'>('loading');
	// The parks the reader has done (`park_ticks()`), a third auxiliary read:
	// signed out or failed, no card carries a tick, and a failure says so.
	let ticked = $state<Set<string>>(new Set());
	let ticksUnread = $state(false);
	let ticksFailed = $state(false);
	async function loadTicks() {
		ticksUnread = false;
		ticksFailed = false;
		if (!auth.loggedIn) return;
		try {
			ticked = tickedParkIds(await fetchParkTicks());
		} catch (e) {
			console.error('park ticks read failed', e);
			ticksUnread = isSignInUnread(e);
			ticksFailed = !ticksUnread;
		}
	}
	$effect(() => {
		if (auth.user && untrack(() => ticksUnread)) void untrack(loadTicks);
	});

	// The search once typing pauses. Every park and course is already loaded,
	// so it is matched on the list. A park is found by its own name and place,
	// or by any of its courses' names, so a course name leads to its park.
	let query = $state(page.url.searchParams.get('q') ?? '');
	let settledQuery = $state(page.url.searchParams.get('q') ?? '');
	let queryTimer: ReturnType<typeof setTimeout> | undefined;
	$effect(() => {
		const next = query;
		clearTimeout(queryTimer);
		queryTimer = setTimeout(() => (settledQuery = next), 250);
		return () => clearTimeout(queryTimer);
	});
	const terms = $derived(parkSearchTerms(settledQuery));

	function clearSearch() {
		clearTimeout(queryTimer);
		query = '';
		settledQuery = '';
	}

	const byPark = $derived.by(() => {
		const out = new Map<string, ParkCourseSummary[]>();
		for (const c of courses) {
			const list = out.get(c.park_id);
			if (list) list.push(c);
			else out.set(c.park_id, [c]);
		}
		return out;
	});

	const shownParks = $derived(
		terms.length === 0
			? parks
			: parks.filter(
					(p) =>
						parkSearchMatches(terms, { parkName: p.name, regionCode: p.region_code }) ||
						(byPark.get(p.id) ?? []).some((c) =>
							parkSearchMatches(terms, {
								courseName: c.segment.name,
								parkName: p.name,
								regionCode: p.region_code,
							}),
						),
				),
	);

	// A park found by one course's name opens showing that course.
	const searchedSlug = (p: Park) =>
		searchedCourseSlug(
			terms,
			{ name: p.name, regionCode: p.region_code },
			(byPark.get(p.id) ?? []).map((c) => ({ slug: c.slug, name: c.segment.name })),
		);

	const groups = $derived(groupParksByRegion(shownParks));

	const mapHref = $derived(
		browseHref('/explore', new URLSearchParams(), { layers: ['parks'], facets: ANY_FACETS, query, list: false }),
	);

	async function loadCourses() {
		coursesState = 'loading';
		try {
			courses = await fetchAllParkCourses();
			coursesState = 'ok';
		} catch (e) {
			console.error('park courses read failed', e);
			coursesState = 'failed';
		}
	}

	async function load() {
		loading = true;
		loadFailed = false;
		const coursesRead = loadCourses();
		const ticksRead = loadTicks();
		try {
			parks = await fetchParks();
		} catch (e) {
			console.error('fetchParks failed', e);
			loadFailed = true;
		} finally {
			loading = false;
		}
		await Promise.all([coursesRead, ticksRead]);
	}

	onMount(async () => {
		await auth.ready();
		await load();
	});
</script>

<svelte:head><title>{m('parks.title')}</title></svelte:head>

<div class="page">
	<a href="/races" class="back-link" data-testid="parks-back-to-races">
		<span class="material-symbols" aria-hidden="true">arrow_back</span>
		{m('races.pageTitle')}
	</a>
	<PageHeader title={m('parks.title')} flush>
		{#snippet help()}
			<InfoTip
				label={m('parks.howItWorks')}
				title={m('parks.howItWorks')}
				body={m('parks.intro')}
				guide="park-courses"
				testId="parks-how-it-works"
			/>
		{/snippet}
	</PageHeader>

	{#if loading}
		<p class="state-msg">{m('parks.loading')}</p>
	{:else if loadFailed}
		<EmptyState icon="error" tone="danger" title={m('parks.loadFailed')} role="alert" data-testid="parks-load-error">
			{#snippet actions()}
				<button
					type="button"
					class="btn btn-outline"
					onclick={handsFocus(load, ['[data-testid="parks-load-error"] button', '[data-testid="parks-list"]', '#main-content h1'])}
				>{m('parks.retry')}</button>
			{/snippet}
		</EmptyState>
	{:else if parks.length === 0}
		<EmptyState icon="park" title={m('parks.empty')} text={m('parks.intro')} data-testid="parks-empty">
			{#snippet actions()}
				<a class="btn btn-outline" href="/segments">
					<span class="material-symbols" aria-hidden="true">terrain</span>
					{m('runSurface.tabSegments')}
				</a>
			{/snippet}
		</EmptyState>
	{:else}
		<div class="parks-search">
			<div class="search-field">
				<AppSearchField bind:value={query} label={m('parks.searchPlaceholder')} testid="parks-search" />
			</div>
			<a class="btn btn-outline btn-sm map-button" href={mapHref} data-testid="parks-map-button">
				<span class="material-symbols" aria-hidden="true">map</span>
				{m('parks.showMap')}
			</a>
		</div>
		{#if auth.signInUnread || ticksUnread}
			<SignInUnread missing={m('collections.ticksFailed')} />
		{/if}
		<div class="live-region" role="status">
			{#if coursesState === 'failed'}
				<p class="courses-failed" data-testid="parks-courses-failed">
					<span>{m('parks.coursesFailed')}</span>
					<button type="button" class="btn btn-outline btn-sm" onclick={handsFocus(loadCourses, ['[data-testid="parks-courses-retry"]', '[data-testid="parks-list"]'])} data-testid="parks-courses-retry">
						{m('parks.retry')}
					</button>
				</p>
			{/if}
			{#if ticksFailed}
				<p class="courses-failed" data-testid="parks-ticks-failed">
					<span>{m('collections.ticksFailed')}</span>
					<button type="button" class="btn btn-outline btn-sm" onclick={handsFocus(loadTicks, ['[data-testid="parks-ticks-failed"] button', '[data-testid="parks-search"]'])}>
						{m('parks.retry')}
					</button>
				</p>
			{/if}
		</div>

		<section class="list-pane" aria-labelledby="parks-list-title" data-testid="parks-list">
			<h2 id="parks-list-title" class="visually-hidden">{m('parks.title')}</h2>
			{#if groups.length === 0}
				<EmptyState icon="search_off" title={m('parks.noMatch', { query: settledQuery.trim() })} data-testid="parks-no-match">
					{#snippet actions()}
						<button type="button" class="btn btn-outline" onclick={handsFocus(clearSearch, '[data-testid="parks-search"]')} data-testid="parks-clear-search">
							{m('filterBar.clearSearch')}
						</button>
					{/snippet}
				</EmptyState>
			{/if}
			{#each groups as group (group.regionCode)}
				<section class="region" data-testid="parks-region" aria-labelledby="region-{group.regionCode}">
					<SectionHeader label={regionName(group.regionCode)} id="region-{group.regionCode}" class="parks-region-head" />
					<ul class="park-grid">
						{#each group.parks as park (park.id)}
							<li><ParkCard {park} courses={byPark.get(park.id) ?? []} courseSlug={searchedSlug(park)} done={ticked.has(park.id)} /></li>
						{/each}
					</ul>
				</section>
			{/each}
		</section>
	{/if}
</div>

<style>
	.page {
		padding: var(--page-padding-y) var(--page-padding-x);
	}
	.back-link {
		display: inline-flex;
		align-items: center;
		gap: 0.3rem;
		min-height: var(--tap-target-min);
		color: var(--color-text-secondary);
		font-size: 0.85rem;
		text-decoration: none;
	}
	.state-msg {
		color: var(--color-text-tertiary);
	}
	.parks-search {
		display: flex;
		flex-wrap: wrap;
		align-items: center;
		gap: var(--space-sm);
		margin-top: var(--space-md);
	}
	.search-field {
		flex: 1 1 16rem;
		max-width: 32rem;
	}
	.map-button {
		display: inline-flex;
		align-items: center;
		gap: var(--space-xs);
		min-height: var(--tap-target-min);
	}
	.courses-failed {
		display: flex;
		flex-wrap: wrap;
		align-items: center;
		gap: var(--space-xs) var(--space-sm);
		margin: var(--space-sm) 0 0;
		font-size: 0.85rem;
	}
	:global(.parks-region-head) {
		margin-top: var(--space-lg);
	}
	.park-grid {
		list-style: none;
		margin: 0;
		padding: 0;
		display: grid;
		grid-template-columns: repeat(auto-fill, minmax(min(20rem, 100%), 1fr));
		gap: var(--space-md);
	}
</style>
