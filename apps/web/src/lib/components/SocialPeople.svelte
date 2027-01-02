<script lang="ts">
	import { handsFocus } from '#lib/util/focus_handoff.ts';
	import { onMount } from 'svelte';
	import Avatar from '#lib/components/Avatar.svelte';
	import SkeletonBlock from '#lib/components/SkeletonBlock.svelte';
	import EmptyState from '#lib/components/EmptyState.svelte';
	import SectionHeader from '#lib/components/SectionHeader.svelte';
	import AppSearchField from '#lib/components/AppSearchField.svelte';
	import { hashHue } from '#lib/format/avatar.ts';
	import {
		searchPeople,
		fetchSuggestedPeople,
		fetchNearbyRunners,
		followUser,
		unfollowUser,
		type PeopleSuggestion,
		type NearbyRunner,
	} from '#lib/core/data.ts';
	import { NEARBY_RUNNERS_ENABLED } from '#lib/social/nearby_flag.ts';
	import { NEARBY_BUCKET_BOUNDS_M, nearbyBucketUpperBoundM } from '#lib/social/nearby.ts';
	import { fmtCompactDistance } from '#lib/format/units.svelte.ts';
	import { auth } from '#lib/stores/auth.svelte.ts';
	import { showToast } from '#lib/stores/toast.svelte.ts';
	import type { MessageKey } from '#lib/i18n/messages.ts';
	import { m } from '#lib/i18n/store.svelte.ts';
	import { errorCopy, loadFailedKey } from '#lib/i18n/error_copy.ts';

	let query = $state('');
	let results = $state<PeopleSuggestion[]>([]);
	let suggestions = $state<PeopleSuggestion[]>([]);
	let nearby = $state<NearbyRunner[]>([]);
	let loadingNearby = $state(NEARBY_RUNNERS_ENABLED);
	let searching = $state(false);
	let loadingSuggestions = $state(true);
	let rowBusy = $state<Set<string>>(new Set());

	function bucketLabel(bucket: number): string {
		const bound = nearbyBucketUpperBoundM(bucket);
		return bound == null
			? m('socialNearby.beyond', {
					d: fmtCompactDistance(NEARBY_BUCKET_BOUNDS_M[NEARBY_BUCKET_BOUNDS_M.length - 1]),
				})
			: m('socialNearby.within', { d: fmtCompactDistance(bound) });
	}

	let searchTimer: ReturnType<typeof setTimeout> | null = null;
	let searchGen = 0;
	let searchError = $state<string | null>(null);

	let hasQuery = $derived(query.trim().length > 0);
	let visible = $derived(hasQuery ? results : suggestions);

	// Neither list is drawn as "nobody" when its read failed (decisions § 3436).
	let suggestionsFailed = $state<MessageKey | null>(null);
	let nearbyFailed = $state<MessageKey | null>(null);

	async function loadSuggestions() {
		try {
			suggestions = await fetchSuggestedPeople(12);
			suggestionsFailed = null;
		} catch (e) {
			console.warn('suggested people read failed', e);
			suggestionsFailed = loadFailedKey(e, 'profile.sectionLoadError');
		} finally {
			loadingSuggestions = false;
		}
	}

	async function loadNearby() {
		try {
			nearby = await fetchNearbyRunners();
			nearbyFailed = null;
		} catch (e) {
			console.warn('nearby runners read failed', e);
			nearbyFailed = loadFailedKey(e, 'profile.sectionLoadError');
		} finally {
			loadingNearby = false;
		}
	}

	onMount(async () => {
		for (let i = 0; i < 20 && (auth.loading || !auth.user); i++) {
			await new Promise((r) => setTimeout(r, 50));
		}
		await loadSuggestions();
		// Opt-in "runners nearby" — only when the surface flag is on (default
		// off pending owner + CISO/counsel sign-off). Inert otherwise.
		if (NEARBY_RUNNERS_ENABLED) await loadNearby();
	});

	function onSearchInput() {
		if (searchTimer) clearTimeout(searchTimer);
		searchTimer = setTimeout(runSearch, 300);
	}

	async function runSearch() {
		const term = query.trim();
		const gen = ++searchGen;
		if (!term) {
			results = [];
			searching = false;
			return;
		}
		searching = true;
		try {
			const next = await searchPeople(term, 20);
			if (gen !== searchGen) return;
			results = next;
			searchError = null;
		} catch (e) {
			if (gen === searchGen) {
				results = [];
				searchError = errorCopy(e, m, 'socialPeople.searchFailed');
			}
		} finally {
			if (gen === searchGen) searching = false;
		}
	}

	function clearSearch() {
		query = '';
		results = [];
		searchError = null;
		searchGen++;
	}

	async function toggleFollow(
		target: { id: string; viewer_follows: boolean; display_name: string | null },
		e: MouseEvent
	) {
		e.preventDefault();
		e.stopPropagation();
		if (!auth.loggedIn || rowBusy.has(target.id)) return;
		const wasFollowing = target.viewer_follows;
		rowBusy = new Set([...rowBusy, target.id]);
		// Optimistic flip across both result + suggestion lists.
		flipFollow(target.id, !wasFollowing);
		try {
			if (wasFollowing) await unfollowUser(target.id);
			else if ((await followUser(target.id)) === 'requested') {
				// A private profile: a request went out, nothing is followed yet.
				flipFollow(target.id, false);
				showToast(m('socialPeople.requestSent'), 'success');
			}
		} catch (err) {
			flipFollow(target.id, wasFollowing);
			showToast(m('socialPeople.followFailed', { error: errorCopy(err, m, 'socialPeople.followFailed') }), 'error');
		} finally {
			const next = new Set(rowBusy);
			next.delete(target.id);
			rowBusy = next;
		}
	}

	function flipFollow(id: string, viewer_follows: boolean) {
		results = results.map((r) => (r.id === id ? { ...r, viewer_follows } : r));
		suggestions = suggestions.map((r) => (r.id === id ? { ...r, viewer_follows } : r));
		nearby = nearby.map((r) => (r.id === id ? { ...r, viewer_follows } : r));
	}


</script>

{#snippet listFailed(why: MessageKey, retry: () => Promise<void>, testid: string)}
	<EmptyState icon="cloud_off" tone="danger" headingLevel={3} title={m('profile.sectionLoadError')} text={why === 'profile.sectionLoadError' ? undefined : m(why)} role="alert" data-testid={testid}>
		{#snippet actions()}
			<button class="btn btn-primary" type="button" onclick={handsFocus(retry, `[data-testid="${testid}"] button`)}>
				{m('clubHome.retry')}
			</button>
		{/snippet}
	</EmptyState>
{/snippet}

<div class="people">
	<div class="search-wrap">
		<AppSearchField
			bind:value={query}
			label={m('socialPeople.searchAriaLabel')}
			placeholder={m('socialPeople.searchPlaceholder')}
			clearLabel={m('socialPeople.clearSearch')}
			testid="people-search"
			oninput={(v) => (v === '' ? clearSearch() : onSearchInput())}
		/>
	</div>

	{#if hasQuery}
		<SectionHeader label={m('socialPeople.searchResults')} flush />
	{/if}
	<div class="live-region" role="status">
		{#if hasQuery && searching}
			<p class="muted">{m('socialPeople.searching')}</p>
		{/if}
	</div>
	{#if hasQuery}
		{#if searching}
			<!-- Said in the live region above. -->
		{:else if searchError !== null}
			<EmptyState
				icon="cloud_off"
				tone="danger"
				headingLevel={3}
				title={m('socialPeople.searchFailed', { error: searchError })}
				role="alert"
				data-testid="people-search-error"
			>
				{#snippet actions()}
					<button class="btn btn-primary" type="button" onclick={handsFocus(runSearch, ['[data-testid="people-search-error"] button', '[data-testid="people-search"]'])}>
						{m('clubHome.retry')}
					</button>
				{/snippet}
			</EmptyState>
		{:else if results.length === 0}
			<EmptyState
				icon="search_off"
				headingLevel={3}
				title={m('socialPeople.noMatch', { query: query.trim() })}
				text={m('socialPeople.noMatchHelp')}
			/>
		{/if}
	{:else}
		<SectionHeader label={m('socialPeople.suggestedForYou')} flush />
		{#if loadingSuggestions}
			<div class="grid" aria-hidden="true">
				{#each Array(4) as _, i (i)}
					<div class="skel-row">
						<SkeletonBlock height="2.5rem" width="2.5rem" radius="50%" />
						<div class="skel-row-body">
							<SkeletonBlock height="0.75rem" width="60%" />
							<SkeletonBlock height="0.75rem" width="40%" />
						</div>
						<SkeletonBlock height="1.75rem" width="5.5rem" radius="999px" />
					</div>
				{/each}
			</div>
			<p class="visually-hidden" role="status">{m('socialPeople.loadingSuggestions')}</p>
		{:else if suggestionsFailed}
			{@render listFailed(suggestionsFailed, loadSuggestions, 'people-suggestions-error')}
		{:else if suggestions.length === 0}
			<EmptyState
				icon="groups"
				headingLevel={3}
				title={m('socialPeople.noSuggestions')}
				text={m('socialPeople.noSuggestionsHelp')}
			>
				{#snippet actions()}
					<a class="btn btn-primary" href="/social?tab=clubs">
						<span class="material-symbols" aria-hidden="true">groups</span>
						{m('socialPeople.browseClubs')}
					</a>
				{/snippet}
			</EmptyState>
		{/if}
	{/if}

	{#if visible.length > 0}
		<div class="grid">
			{#each visible as person (person.id)}
				<a class="person-row" href="/u/{person.id}">
					<Avatar
						url={person.avatar_url}
						name={person.display_name}
						size="2.5rem"
						font="1.05rem"
						bg="seed"
						seedHue={hashHue(person.id)}
					/>
					<div class="person-body">
						<span class="person-name">{person.display_name ?? m('socialPeople.runnerFallback')}</span>
						{#if person.handle}
							<span class="person-handle">@{person.handle}</span>
						{/if}
						<span class="person-meta">
							{m('socialPeople.publicRuns', { n: person.public_runs_count })}
							{#if person.shared_clubs > 0}
								<span class="dot">·</span>
								{m('socialPeople.sharedClubs', { n: person.shared_clubs })}
							{/if}
						</span>
					</div>
					{#if auth.loggedIn}
						<button
							type="button"
							class={['follow-btn', { following: person.viewer_follows }]}
							aria-disabled={rowBusy.has(person.id)}
							onclick={(e) => toggleFollow(person, e)}
							aria-label={person.viewer_follows
								? m('socialPeople.unfollowName', { name: person.display_name ?? m('socialPeople.runnerFallbackLower') })
								: m('socialPeople.followName', { name: person.display_name ?? m('socialPeople.runnerFallbackLower') })}
						>
							<span class="material-symbols" aria-hidden="true">
								{person.viewer_follows ? 'check' : 'person_add'}
							</span>
							<span class="follow-label">
								{person.viewer_follows ? m('socialPeople.following') : m('socialPeople.follow')}
							</span>
						</button>
					{/if}
				</a>
			{/each}
		</div>
	{/if}

	{#if NEARBY_RUNNERS_ENABLED && !hasQuery}
		<section class="nearby" aria-labelledby="nearby-heading">
			<SectionHeader label={m('socialNearby.heading')} id="nearby-heading" flush />
			<p class="muted nearby-subtitle">{m('socialNearby.subtitle')}</p>
			<div class="live-region" role="status">
				{#if loadingNearby}
					<p class="muted">{m('socialNearby.loading')}</p>
				{/if}
			</div>
			{#if loadingNearby}
				<!-- Said in the live region above. -->
			{:else if nearbyFailed}
				{@render listFailed(nearbyFailed, loadNearby, 'people-nearby-error')}
			{:else if nearby.length === 0}
				<EmptyState
					icon="near_me"
					headingLevel={3}
					title={m('socialNearby.empty')}
					text={m('socialNearby.emptyHelp')}
				>
					{#snippet actions()}
						<a class="btn btn-outline" href="/settings/privacy">
							<span class="material-symbols" aria-hidden="true">settings</span>
							{m('settingsLayout.tabPrivacy')}
						</a>
					{/snippet}
				</EmptyState>
			{:else}
				<div class="grid">
					{#each nearby as person (person.id)}
						<a class="person-row" href="/u/{person.id}">
							<Avatar
								url={person.avatar_url}
								name={person.display_name}
								size="2.5rem"
								font="1.05rem"
								bg="seed"
								seedHue={hashHue(person.id)}
							/>
							<div class="person-body">
								<span class="person-name">{person.display_name ?? m('socialPeople.runnerFallback')}</span>
								<span class="person-meta">{bucketLabel(person.bucket)}</span>
							</div>
							{#if auth.loggedIn}
								<button
									type="button"
									class={['follow-btn', { following: person.viewer_follows }]}
									aria-disabled={rowBusy.has(person.id)}
									onclick={(e) => toggleFollow(person, e)}
									aria-label={person.viewer_follows
										? m('socialPeople.unfollowName', { name: person.display_name ?? m('socialPeople.runnerFallbackLower') })
										: m('socialPeople.followName', { name: person.display_name ?? m('socialPeople.runnerFallbackLower') })}
								>
									<span class="material-symbols" aria-hidden="true">
										{person.viewer_follows ? 'check' : 'person_add'}
									</span>
									<span class="follow-label">
										{person.viewer_follows ? m('socialPeople.following') : m('socialPeople.follow')}
									</span>
								</button>
							{/if}
						</a>
					{/each}
				</div>
			{/if}
		</section>
	{/if}
</div>

<style>
	.nearby {
		display: flex;
		flex-direction: column;
		gap: var(--space-sm);
		margin-top: var(--space-md);
	}
	.nearby-subtitle {
		margin: 0;
		font-size: 0.85rem;
	}
	.people {
		display: flex;
		flex-direction: column;
		gap: var(--space-md);
	}
	.search-wrap {
		display: flex;
		max-width: 32rem;
	}
	.muted {
		color: var(--color-text-tertiary);
		font-size: 0.9rem;
	}
	.grid {
		display: grid;
		grid-template-columns: repeat(auto-fill, minmax(min(22rem, 100%), 1fr));
		gap: var(--space-sm);
	}
	.person-row {
		display: flex;
		align-items: center;
		gap: var(--space-sm);
		padding: var(--space-sm) var(--space-md);
		background: var(--color-surface);
		border: 1px solid var(--color-border);
		border-radius: var(--radius-md);
		text-decoration: none;
		color: inherit;
		transition: transform var(--transition-base), border-color var(--transition-base);
	}
	.person-row:hover {
		transform: translateY(-1px);
		border-color: color-mix(in srgb, var(--color-primary) 35%, var(--color-border));
	}
	.person-body {
		flex: 1;
		display: flex;
		flex-direction: column;
		min-width: 0;
	}
	.person-name {
		font-weight: 600;
		color: var(--color-text);
		overflow: hidden;
		text-overflow: ellipsis;
		white-space: nowrap;
	}
	.person-handle {
		font-size: 0.82rem;
		color: var(--color-text-secondary);
		overflow: hidden;
		text-overflow: ellipsis;
		white-space: nowrap;
	}
	.person-meta {
		font-size: 0.82rem;
		color: var(--color-text-tertiary);
		display: inline-flex;
		gap: 0.3rem;
		align-items: center;
	}
	.dot {
		opacity: 0.6;
	}
	.follow-btn {
		display: inline-flex;
		align-items: center;
		gap: 0.3rem;
		padding: 0.3rem 0.75rem;
		font-size: 0.82rem;
		font-weight: 600;
		border-radius: 999px;
		border: 1px solid var(--color-primary);
		background: var(--color-primary);
		color: var(--color-on-primary);
		cursor: pointer;
	}
	.follow-btn .material-symbols {
		font-size: 1rem;
	}
	.follow-btn.following {
		background: transparent;
		color: var(--color-primary-text);
	}
	.follow-btn:disabled,
	.follow-btn[aria-disabled='true'] {
		opacity: 0.6;
		cursor: progress;
	}
	.material-symbols {
		font-family: 'Material Symbols Outlined';
	}
	.skel-row {
		display: flex;
		align-items: center;
		gap: var(--space-sm);
		padding: var(--space-sm) var(--space-md);
		background: var(--color-surface);
		border: 1px solid var(--color-border);
		border-radius: var(--radius-md);
	}
	.skel-row-body {
		flex: 1;
		display: flex;
		flex-direction: column;
		gap: 0.4rem;
	}
</style>
