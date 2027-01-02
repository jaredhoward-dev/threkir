<script lang="ts">
	import { untrack } from 'svelte';
	import PageHeader from '#lib/components/PageHeader.svelte';
	import EmptyState from '#lib/components/EmptyState.svelte';
	import { loadFailedKey } from '#lib/i18n/error_copy.ts';
	import type { MessageKey } from '#lib/i18n/messages.ts';
	import { m } from '#lib/i18n/store.svelte.ts';
	import { auth } from '#lib/stores/auth.svelte.ts';
	import { handsFocus } from '#lib/util/focus_handoff.ts';
	import { formatDate } from '#lib/format/time.ts';
	import {
		fetchParkCollectionTicks,
		fetchParkCollectionUnits,
		fetchParkCollections,
		fetchParks,
		type ParkCollection,
	} from '#lib/core/data.ts';
	import { regionName, regionSlug } from '#lib/parks/park_courses.ts';
	import { checklistUnits, collectionProgress, type ChecklistUnit } from '#lib/parks/park_collections.ts';

	// The checklist: every unit of the collection, ticked or not. Signed in the
	// ticks come from `park_collection_ticks()` (owner only, computed on read);
	// signed out the list is the membership view with nothing ticked. A ticked
	// unit links the park the tick was earned in.

	let { data } = $props();

	let collection = $state<ParkCollection | null>(null);
	let units = $state<ChecklistUnit[]>([]);
	let loading = $state(true);
	let loadFailed = $state<MessageKey | null>(null);
	let ticksFailed = $state(false);

	const progress = $derived(collectionProgress(units));
	const showTicks = $derived(auth.loggedIn && !ticksFailed);

	let loadSeq = 0;
	async function load() {
		const seq = ++loadSeq;
		const slug = data.slug;
		loading = true;
		loadFailed = null;
		ticksFailed = false;
		try {
			await auth.ready();
			const [collections, rows, parks] = await Promise.all([
				fetchParkCollections(),
				fetchParkCollectionUnits(slug),
				fetchParks(),
			]);
			if (seq !== loadSeq) return;
			collection = collections.find((c) => c.slug === slug) ?? null;
			if (!collection) return;
			let ticks: Awaited<ReturnType<typeof fetchParkCollectionTicks>> = [];
			if (auth.loggedIn) {
				try {
					ticks = await fetchParkCollectionTicks();
				} catch (e) {
					if (seq !== loadSeq) return;
					console.error('park collection ticks read failed', e);
					ticksFailed = true;
				}
			}
			if (seq !== loadSeq) return;
			units = checklistUnits(collection.id, rows, parks, ticks);
		} catch (e) {
			if (seq !== loadSeq) return;
			console.error('park collection read failed', e);
			loadFailed = loadFailedKey(e, 'collections.detailLoadFailed');
		} finally {
			if (seq === loadSeq) loading = false;
		}
	}

	$effect(() => {
		void data.slug;
		untrack(() => void load());
	});
</script>

<svelte:head><title>{collection?.title ?? m('collections.title')}</title></svelte:head>

<div class="page">
	<a href="/collections" class="back-link" data-testid="collection-back">
		<span class="material-symbols" aria-hidden="true">arrow_back</span>
		{m('collections.title')}
	</a>

	{#if loading}
		<h1 class="visually-hidden">{m('collections.title')}</h1>
		<p class="state-msg">{m('collections.loading')}</p>
	{:else if loadFailed}
		<h1 class="visually-hidden">{m('collections.title')}</h1>
		<EmptyState icon="error" tone="danger" title={m('collections.detailLoadFailed')} text={loadFailed === 'collections.detailLoadFailed' ? undefined : m(loadFailed)} role="alert" data-testid="collection-load-error">
			{#snippet actions()}
				<button type="button" class="btn btn-outline" onclick={handsFocus(load, ['[data-testid="collection-load-error"] button', '[data-testid="collection-not-found"] .empty-state-title', '#main-content h1'])}>{m('parks.retry')}</button>
			{/snippet}
		</EmptyState>
	{:else if !collection}
		<h1 class="visually-hidden">{m('collections.title')}</h1>
		<EmptyState icon="park" title={m('collections.notFound')} data-testid="collection-not-found" />
	{:else}
		<PageHeader
			title={collection.title}
			subtitle={showTicks
				? m('collections.progress', { done: progress.done, total: progress.total })
				: m('collections.unitCount', { n: progress.total })}
			titleTestid="collection-title"
		/>
		{#if collection.description}<p class="description">{collection.description}</p>{/if}
		{#if ticksFailed}
			<!-- An alert: it arrives with the page it belongs to (decisions § 736). -->
			<p class="state-msg" role="alert" data-testid="collection-ticks-failed">{m('collections.ticksFailed')}</p>
		{:else if !auth.loggedIn}
			<p class="state-msg" data-testid="collection-sign-in">
				<a href="/login">{m('collections.signInToTick')}</a>
			</p>
		{/if}
		{#if units.length === 0}
			<EmptyState icon="park" title={m('collections.noUnits')} data-testid="collection-no-units" />
		{:else}
			<ul class="checklist" data-testid="collection-checklist">
				{#each units as unit (unit.unitKey)}
					{const done = $derived(showTicks && unit.doneAt !== null)}
					<li class={['unit', { done, closed: !unit.hasOpenCourse && !unit.doneAt }]} data-testid="collection-unit" data-done={done}>
						<span class="material-symbols tick" aria-hidden="true">{done ? 'check_circle' : 'radio_button_unchecked'}</span>
						<span class="visually-hidden">{done ? m('collections.unitDone') : m('collections.unitNotDone')}</span>
						<span class="unit-text">
							{#if unit.linkPark}
								<a href="/parks/{regionSlug(unit.linkPark.region_code)}/{unit.linkPark.slug}" class="unit-name" data-testid="collection-unit-link">{unit.name}</a>
							{:else}
								<span class="unit-name">{unit.name}</span>
							{/if}
							<span class="unit-facts">
								{#if unit.linkPark}{regionName(unit.linkPark.region_code)}{/if}
								{#if unit.parks.length > 1}&nbsp;·&nbsp;{m('collections.unitAreas', { n: unit.parks.length })}{/if}
								{#if done && unit.doneAt}&nbsp;·&nbsp;{m('collections.unitDoneOn', { date: formatDate(unit.doneAt) })}{/if}
								{#if !unit.hasOpenCourse && !unit.doneAt}&nbsp;·&nbsp;{m('collections.unitClosed')}{/if}
							</span>
						</span>
					</li>
				{/each}
			</ul>
		{/if}
	{/if}
</div>

<style>
	.page {
		padding: var(--page-padding-y) var(--page-padding-x);
	}
	.description {
		color: var(--color-text-secondary);
	}
	.checklist {
		list-style: none;
		margin: 0;
		padding: 0;
		display: flex;
		flex-direction: column;
		gap: 0.5rem;
	}
	.unit {
		display: flex;
		gap: 0.75rem;
		align-items: flex-start;
		padding: 0.75rem 0;
		border-bottom: 1px solid var(--color-border);
	}
	.tick {
		color: var(--color-text-secondary);
	}
	.unit.done .tick {
		color: var(--color-success-text);
	}
	.unit.closed .unit-name {
		color: var(--color-text-secondary);
	}
	.unit-text {
		display: flex;
		flex-direction: column;
		gap: 0.15rem;
	}
	.unit-name {
		font-weight: 600;
		color: inherit;
	}
	.unit-facts {
		color: var(--color-text-secondary);
		font-size: 0.9rem;
	}
</style>
