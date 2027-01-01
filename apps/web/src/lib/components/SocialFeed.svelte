<script lang="ts">
	import { onMount } from 'svelte';
	import Avatar from '#lib/components/Avatar.svelte';
	import ListCard from '#lib/components/ListCard.svelte';
	import SkeletonBlock from '#lib/components/SkeletonBlock.svelte';
	import EmptyState from '#lib/components/EmptyState.svelte';
	import NearYouSection from '#lib/components/NearYouSection.svelte';
	import { activeFormatLocale, formatDuration, formatRelativeTime } from '#lib/format/time.ts';
	import { currentLocale, m } from '#lib/i18n/store.svelte.ts';
	import { errorCopy } from '#lib/i18n/error_copy.ts';
	import type { MessageKey } from '#lib/i18n/messages.ts';
	import {
		fetchFollowingActivityFeed,
		fetchEngagementSummaries,
		fetchFollowingBadgeAwards,
		giveKudos,
		rescindKudos,
		FEED_WINDOW_DAYS,
		type ActivityFeedEntry,
		type RunFeedEntry,
		type LiftFeedEntry,
		type BadgeAwardFeedEntry,
	} from '#lib/core/data.ts';
	import { dbError } from '#lib/core/supabase_error.ts';

	import { formatDistance, formatPace, formatWeight, getUnit } from '#lib/format/units.svelte.ts';
	import { auth } from '#lib/stores/auth.svelte.ts';
	import { showToast } from '#lib/stores/toast.svelte.ts';
	import RunTrackPreview from '#lib/components/RunTrackPreview.svelte';
	import { badgeWords, tierFor, type AchievementTier } from '#lib/social/badges.ts';
	import {
		groupHighlights,
		highlightsShowFor,
		interleaveHighlights,
		needsMoreHighlights,
		type FeedRow,
	} from '#lib/social/feed_highlights.ts';
	import { ACTIVITY_TYPE_ICONS, activityTypeKey } from '#lib/runs/activity_type.ts';
	import { handsFocus } from '#lib/util/focus_handoff.ts';

	// `all` and `lift` are not `activity_type` values — they are feed scopes, so
	// they keep their own keys. The four real activity values resolve through the
	// one vocabulary.
	const FEED_ACTIVITIES: { value: string; labelKey: MessageKey; icon: string }[] = [
		{ value: 'all', labelKey: 'socialFeed.activityAll', icon: 'apps' },
		...(['run', 'walk', 'cycle', 'hike'] as const).map((v) => ({
			value: v as string,
			labelKey: activityTypeKey(v),
			icon: ACTIVITY_TYPE_ICONS[v],
		})),
		{ value: 'lift', labelKey: 'socialFeed.activityLift', icon: 'fitness_center' },
	];

	/// The filter in force stands above every state of the feed.
	const ACTIVE_FILTER = '.activity-group [aria-pressed="true"]';
	const AFTER_RETRY = ['[data-testid="feed-load-error"] button', ACTIVE_FILTER];

	let entries = $state<ActivityFeedEntry[]>([]);
	let engagement = $state<
		Map<string, { kudos_count: number; viewer_has_kudos: boolean; comment_count: number }>
	>(new Map());
	let engagementFailed = $state(false);
	// A run that is not in `engagement` has not been read: its card says so
	// with a dash, never as 0 and "not given".
	let engagementUnread = $derived(engagementFailed && runIds(entries).some((id) => !engagement.has(id)));
	// The last read of the feed failed. Posts already read stay, and a filter
	// chosen since shows those of them it matches, never "No matches".
	let feedError = $state<string | null>(null);
	let loading = $state(false);
	let loaded = $state(false);
	let exhausted = $state(false);
	let loadingMore = $state(false);
	let kudosBusy = $state<Set<string>>(new Set());
	let activityFilter = $state<string>('all');
	let followingCount = $state<number | null>(null);
	let followingFailed = $state(false);
	// Badge awards from people you follow are rows in the feed, one per person
	// per day, placed by time (feed_highlights.ts). Their stream pages on its
	// own cursor and is read only as far back as the activity has loaded.
	const BADGE_PAGE = 20;
	const MAX_BADGE_PAGES_PER_READ = 5;
	let badgeAwards = $state<BadgeAwardFeedEntry[]>([]);
	let badgeAwardsExhausted = $state(false);
	let badgeAwardsFailed = $state(false);
	let badgeAwardsBusy = false;
	const badgeSince = new Date(Date.now() - FEED_WINDOW_DAYS * 24 * 60 * 60 * 1000).toISOString();

	let showHighlights = $derived(highlightsShowFor(activityFilter));
	let shownEntries = $derived(feedError === null ? entries : entries.filter(matchesFilter));
	let rows = $derived<FeedRow<ActivityFeedEntry, BadgeAwardFeedEntry>[]>(
		showHighlights
			? interleaveHighlights(shownEntries, (e) => e.started_at, groupHighlights(badgeAwards), exhausted)
			: shownEntries.map((entry) => ({ kind: 'entry' as const, entry }))
	);
	// Older posts follow on from an answered page of the filter in force.
	let moreToLoad = $derived(
		feedError === null &&
			!loading &&
			(!exhausted || (showHighlights && !badgeAwardsExhausted && !badgeAwardsFailed))
	);

	let mounted = false;

	onMount(async () => {
		for (let i = 0; i < 20 && (auth.loading || !auth.user); i++) {
			await new Promise((r) => setTimeout(r, 50));
		}
		mounted = true;
		await Promise.all([refreshFollowingCount(), load()]);
	});

	// A failed read is not "nobody earned a badge" (§ 2501): the feed says so
	// with a retry, and the activity rows are unaffected.
	async function topUpBadgeAwards() {
		if (badgeAwardsBusy || badgeAwardsFailed || !showHighlights) return;
		badgeAwardsBusy = true;
		try {
			for (let i = 0; i < MAX_BADGE_PAGES_PER_READ; i++) {
				const oldest = badgeAwards.at(-1)?.badge ?? null;
				const more = needsMoreHighlights({
					oldestAwardAt: oldest?.earned_at ?? null,
					awardsExhausted: badgeAwardsExhausted,
					oldestEntryAt: entries.at(-1)?.started_at ?? null,
					feedExhausted: exhausted,
				});
				if (!more) break;
				const page = await fetchFollowingBadgeAwards({
					limit: BADGE_PAGE,
					since: badgeSince,
					cursor: oldest ? { earned_at: oldest.earned_at, id: oldest.id } : null,
				});
				badgeAwards = [...badgeAwards, ...page];
				badgeAwardsExhausted = page.length < BADGE_PAGE;
			}
		} catch (e) {
			console.error('[feed] badge awards read failed', e);
			badgeAwardsFailed = true;
		} finally {
			badgeAwardsBusy = false;
		}
	}

	function retryBadgeAwards(): Promise<void> {
		badgeAwardsFailed = false;
		return topUpBadgeAwards();
	}

	function badgeLabel(b: BadgeAwardFeedEntry): string {
		const w = badgeWords(b.badge.badge_key, b.badge.tier as AchievementTier, m, getUnit(), activeFormatLocale());
		return w?.label ?? b.badge.badge_key;
	}
	function badgeIcon(b: BadgeAwardFeedEntry): string {
		const t = tierFor(b.badge.badge_key, b.badge.tier as AchievementTier);
		return t?.icon ?? 'military_tech';
	}
	function highlightHref(awards: BadgeAwardFeedEntry[]): string {
		const lead = awards[0];
		return awards.length === 1
			? `/u/${lead.authorId}?tab=achievements&badge=${lead.badge.id}`
			: `/u/${lead.authorId}?tab=achievements`;
	}
	function rowKey(row: FeedRow<ActivityFeedEntry, BadgeAwardFeedEntry>): string {
		return row.kind === 'entry' ? `e:${row.entry.id}` : `h:${row.highlight.key}`;
	}

	$effect(() => {
		const _ = activityFilter;
		if (mounted) load();
	});

	async function refreshFollowingCount() {
		const viewerId = auth.user?.id;
		if (!viewerId) {
			followingCount = 0;
			return;
		}
		try {
			const { count, error } = await (
				await import('#lib/core/supabase.ts')
			).supabase
				.from('user_follows')
				.select('followee_id', { count: 'exact', head: true })
				.eq('follower_id', viewerId);
			if (error) throw dbError(error);
			followingCount = count ?? 0;
			followingFailed = false;
		} catch (e) {
			console.error('[feed] follow count read failed', e);
			followingFailed = true;
		}
	}

	// Engagement (kudos / comments) only exists for runs — run_kudos /
	// run_comments key on a run id. Lift cards carry no engagement footer.
	function runIds(es: ActivityFeedEntry[]): string[] {
		return es.filter((e) => e.kind === 'run').map((e) => e.id);
	}

	function matchesFilter(e: ActivityFeedEntry): boolean {
		if (activityFilter === 'all') return true;
		return e.kind === 'lift' ? activityFilter === 'lift' : e.activity_type === activityFilter;
	}

	async function readEngagement() {
		const unread = runIds(entries).filter((id) => !engagement.has(id));
		try {
			const read = await fetchEngagementSummaries(unread);
			// What the reader has pressed since the read went out stands.
			engagement = new Map([...read, ...engagement]);
			// An older read answers for its own cards, not for a newer read that failed.
			if (runIds(entries).every((id) => engagement.has(id))) engagementFailed = false;
		} catch (e) {
			console.error('[feed] engagement read failed', e);
			engagementFailed = true;
		}
	}

	// Bumped by every read of the first page: an answer for a filter that has
	// since been changed is dropped.
	let loadTurn = 0;

	async function load() {
		const turn = ++loadTurn;
		loading = true;
		try {
			const read = await fetchFollowingActivityFeed({ limit: 20, activityType: activityFilter });
			if (turn !== loadTurn) return;
			entries = read;
			exhausted = read.length < 20;
			feedError = null;
			engagement = new Map();
			await readEngagement();
			await topUpBadgeAwards();
		} catch (e) {
			if (turn !== loadTurn) return;
			feedError = m('socialFeed.loadFeedError', { error: errorCopy(e, m, 'socialFeed.loadFeedError') });
		} finally {
			if (turn === loadTurn) {
				loading = false;
				loaded = true;
			}
		}
	}

	// Says it is loading again while a read is out, so a second failure changes
	// the alert's text and is announced like the first.
	const feedNotice = $derived(loading ? m('socialFeed.loadingFeed') : feedError);

	function retryFeed(): Promise<unknown> {
		return Promise.all([load(), followingFailed ? refreshFollowingCount() : null]);
	}

	let feedRows = $state<HTMLElement>();
	let shownBefore = new Set<string>();

	function firstAddedRow(): HTMLElement | null {
		const added = rows.findIndex((row) => !shownBefore.has(rowKey(row)));
		return (feedRows?.children.item(added < 0 ? rows.length - 1 : added) ?? null) as HTMLElement | null;
	}

	async function loadMore() {
		if (loadingMore) return;
		shownBefore = new Set(rows.map(rowKey));
		if (exhausted) {
			loadingMore = true;
			await topUpBadgeAwards();
			loadingMore = false;
			return;
		}
		if (entries.length === 0) return;
		const turn = loadTurn;
		loadingMore = true;
		try {
			const last = entries[entries.length - 1];
			const more = await fetchFollowingActivityFeed({
				limit: 20,
				cursor: { started_at: last.started_at, id: last.id },
				activityType: activityFilter,
			});
			if (turn !== loadTurn) return;
			entries = [...entries, ...more];
			exhausted = more.length < 20;
			await readEngagement();
			await topUpBadgeAwards();
		} catch (e) {
			if (turn !== loadTurn) return;
			// Without this catch, a network error on the explicit "load
			// more" scroll trigger left the user scrolling forever
			// waiting for entries that never arrived. Surface so they
			// know to retry.
			showToast(m('socialFeed.loadMoreError', { error: errorCopy(e, m, 'socialFeed.loadMoreError') }), 'error');
		} finally {
			loadingMore = false;
		}
	}

	async function toggleKudos(runId: string) {
		if (kudosBusy.has(runId)) return;
		const shown = engagement.get(runId);
		kudosBusy = new Set([...kudosBusy, runId]);
		try {
			const current = shown ?? (await fetchEngagementSummaries([runId])).get(runId);
			if (!current) return;
			if (!shown && current.viewer_has_kudos) {
				// The button offered to give. Kudos already given stays given.
				engagement = new Map(engagement).set(runId, current);
			} else if (current.viewer_has_kudos) {
				const removed = await rescindKudos(runId);
				engagement = new Map(engagement).set(runId, {
					...current,
					kudos_count: removed ? Math.max(current.kudos_count - 1, 0) : current.kudos_count,
					viewer_has_kudos: false,
				});
			} else {
				const added = await giveKudos(runId);
				engagement = new Map(engagement).set(runId, {
					...current,
					kudos_count: added ? current.kudos_count + 1 : current.kudos_count,
					viewer_has_kudos: true,
				});
			}
		} catch (e) {
			showToast(m('socialFeed.kudosError', { error: errorCopy(e, m, 'socialFeed.kudosError') }), 'error');
		} finally {
			const next = new Set(kudosBusy);
			next.delete(runId);
			kudosBusy = next;
		}
	}

	function pace(distance_m: number, duration_s: number): string {
		if (distance_m <= 0 || duration_s <= 0) return '—';
		return formatPace(duration_s, distance_m);
	}

	function runTitle(entry: RunFeedEntry): string {
		const t = (entry.metadata as Record<string, unknown> | null)?.title;
		return typeof t === 'string' ? t.trim() : '';
	}

	function liftTitle(entry: LiftFeedEntry): string {
		return entry.title?.trim() || m('socialFeed.liftUntitled');
	}

</script>

<div class="social-feed">
	<div class="feed-toolbar">
		<div class="activity-group" role="group" aria-label={m('socialFeed.activityTypeGroup')}>
			{#each FEED_ACTIVITIES as act}
				<button
					class={['activity-btn', { active: activityFilter === act.value }]}
					onclick={() => (activityFilter = act.value)}
					title={m(act.labelKey)}
					aria-label={m(act.labelKey)}
					aria-pressed={activityFilter === act.value}
					type="button"
				>
					<span class="material-symbols" aria-hidden="true">{act.icon}</span>
					<span class="activity-label">{m(act.labelKey)}</span>
				</button>
			{/each}
		</div>
		<span class="window-hint">{m('socialFeed.windowHint', { n: FEED_WINDOW_DAYS })}</span>
	</div>

	<!-- Badge awards are their own read: a failure shows even over an empty
	     feed, and never as "nobody earned a badge" (§ 2501). -->
	<div class="live-region" role="status">
		{#if badgeAwardsFailed && showHighlights}
			<p class="badge-strip-error" data-testid="feed-badges-error">
				<span>{m('badges.feedLoadFailed')}</span>
				<button type="button" class="btn btn-outline btn-sm" onclick={handsFocus(retryBadgeAwards, ['[data-testid="feed-badges-error"] button', ACTIVE_FILTER])}>{m('runs.retry')}</button>
			</p>
		{/if}
	</div>

	<div class="live-region" role="status">
		{#if engagementUnread}
			<p class="badge-strip-error" data-testid="feed-engagement-error">
				<span>{m('socialFeed.engagementLoadFailed')}</span>
				<button type="button" class="btn btn-outline btn-sm" onclick={handsFocus(readEngagement, ['[data-testid="feed-engagement-error"] button', ACTIVE_FILTER])}>{m('runs.retry')}</button>
			</p>
		{/if}
	</div>

	{#if feedError !== null && rows.length > 0}
		<p class="badge-strip-error" role="alert" data-testid="feed-load-error">
			<span>{feedNotice}</span>
			<button type="button" class="btn btn-outline btn-sm" onclick={handsFocus(retryFeed, AFTER_RETRY)}>{m('runs.retry')}</button>
		</p>
	{/if}

	{#if feedError === null && ((loading && (!loaded || rows.length === 0)) || (rows.length === 0 && followingCount === null && !followingFailed))}
		<div class="feed" aria-hidden="true">
			{#each Array(4) as _, i (i)}
				<div class="skel-card">
					<div class="skel-map"><SkeletonBlock height="100%" radius="0" /></div>
					<div class="skel-card-body">
						<SkeletonBlock height="0.75rem" width="60%" />
						<SkeletonBlock height="0.75rem" width="40%" />
					</div>
				</div>
			{/each}
		</div>
		<p class="visually-hidden" role="status">{m('socialFeed.loadingFeed')}</p>
	{:else if feedError !== null && rows.length === 0}
		<EmptyState icon={loading ? 'hourglass_empty' : 'error'} tone={loading ? undefined : 'danger'} title={feedNotice ?? ''} role="alert" data-testid="feed-load-error">
			{#snippet actions()}
				<button class="btn btn-outline" type="button" onclick={handsFocus(retryFeed, AFTER_RETRY)}>
					{m('runs.retry')}
				</button>
			{/snippet}
		</EmptyState>
	{:else if rows.length === 0}
		{#if followingCount === 0}
			<div class="feed-empty">
				<EmptyState
					icon="dynamic_feed"
					title={m('socialFeed.emptyTitle')}
					text={m('socialFeed.emptyText')}
					data-testid="feed-empty"
					mascot
				>
					{#snippet actions()}
						<a href="/social?tab=people" class="btn btn-primary">
							<span class="material-symbols" aria-hidden="true">person_search</span>
							{m('socialFeed.findPeople')}
						</a>
					{/snippet}
				</EmptyState>
				<NearYouSection />
			</div>
		{:else if activityFilter !== 'all'}
			<EmptyState
				icon="filter_alt_off"
				title={m('socialFeed.noMatchesTitle')}
				text={m('socialFeed.noMatchesText', { n: FEED_WINDOW_DAYS })}
			>
				{#snippet actions()}
					<button
						class="btn btn-primary"
						type="button"
						onclick={handsFocus(() => (activityFilter = 'all'), ACTIVE_FILTER)}
					>
						{m('socialFeed.clearFilters')}
					</button>
				{/snippet}
			</EmptyState>
		{:else if followingCount === null}
			<EmptyState
				icon="error"
				tone="danger"
				title={m('socialFeed.followingLoadFailed')}
				role="alert"
				data-testid="feed-following-error"
			>
				{#snippet actions()}
					<button
						class="btn btn-outline"
						type="button"
						onclick={handsFocus(refreshFollowingCount, ['[data-testid="feed-following-error"] button', ACTIVE_FILTER])}
					>
						{m('runs.retry')}
					</button>
				{/snippet}
			</EmptyState>
		{:else}
			<EmptyState
				icon="schedule"
				title={m('socialFeed.noActivityTitle')}
				text={m('socialFeed.noActivityText', { n: FEED_WINDOW_DAYS })}
			/>
		{/if}
	{:else}
		<div class="feed" bind:this={feedRows}>
			{#each rows as row (rowKey(row))}
				{#if row.kind === 'highlight'}
					{const h = $derived(row.highlight)}
					{const lead = $derived(h.awards[0])}
					{const name = $derived(lead.authorName ?? m('badges.aRunner'))}
					<ListCard
						class="feed-highlight"
						testid="feed-highlight"
						dense
						href={highlightHref(h.awards)}
						title={m('badges.feedEarned', { n: h.awards.length, name, badge: badgeLabel(lead) })}
						subtitle={h.awards.length > 1 ? h.awards.map(badgeLabel).join(' · ') : undefined}
					>
						{#snippet leading()}
							<Avatar url={lead.authorAvatarUrl} {name} size="2rem" font="0.85rem" bg="primary" />
						{/snippet}
						{#snippet meta()}
							<span class="when">{formatRelativeTime(h.at, undefined, currentLocale())}</span>
						{/snippet}
						{#snippet trailing()}
							<span class="material-symbols highlight-icon tier-{lead.badge.tier}" aria-hidden="true">{badgeIcon(lead)}</span>
						{/snippet}
					</ListCard>
				{:else}
				{const entry = $derived(row.entry)}
				<article class="entry">
					<header class="entry-head">
						<a href="/u/{entry.author.id}" class="author">
							<Avatar
								url={entry.author.avatar_url}
								name={entry.author.display_name}
								size="1.75rem"
								font="0.8rem"
								bg="primary"
							/>
							<span class="author-name">{entry.author.display_name ?? m('socialFeed.runnerFallback')}</span>
						</a>
						<span class="when">{formatRelativeTime(entry.started_at, undefined, currentLocale())}</span>
					</header>
					{#if entry.kind === 'lift'}
						<a class="entry-body" href="/share/workout/{entry.id}" data-testid="lift-card">
							<div class="entry-stats-wrap">
								<h3 class="entry-title lift-title">
									<span class="material-symbols lift-glyph" aria-hidden="true">fitness_center</span>
									{liftTitle(entry)}
								</h3>
								<div class="stats stats-2">
									<div class="stat">
										<span class="stat-num">{entry.set_count}</span>
										<span class="stat-label">{m('socialFeed.liftSetsLabel')}</span>
									</div>
									{#if entry.volume_kg > 0}
										<div class="stat">
											<span class="stat-num">{formatWeight(entry.volume_kg)}</span>
											<span class="stat-label">{m('socialFeed.liftVolume')}</span>
										</div>
									{/if}
								</div>
							</div>
						</a>
					{:else}
						{const eng = $derived(engagement.get(entry.id))}
						<!-- /runs/[id] reads owner-scoped (fetchRunById filters on the
						     viewer's user_id), so a followed runner's entry would open
						     a "Run not found" page. The public share page is the run
						     surface a non-owner can actually read — same target the
						     lift card above and mobile's PublicRunScreen use. -->
						<a class="entry-body" href="/runs/{entry.id}">
							{#if entry.has_track}
								<div class="entry-map">
									<!-- public_runs dropped track_url; the non-owner clip
									     path fetches by runId via clip-public-track. -->
									<RunTrackPreview
										runId={entry.id}
										trackUrl={null}
										ownerUserId={entry.author.id}
									/>
								</div>
							{/if}
							<div class="entry-stats-wrap">
								{#if runTitle(entry)}
									<h3 class="entry-title">{runTitle(entry)}</h3>
								{/if}
								<div class="stats">
									<div class="stat">
										<span class="stat-num">{formatDistance(entry.distance_m)}</span>
										<span class="stat-label">{m('socialFeed.statDistance')}</span>
									</div>
									<div class="stat">
										<span class="stat-num">{formatDuration(entry.duration_s)}</span>
										<span class="stat-label">{m('socialFeed.statTime')}</span>
									</div>
									<div class="stat">
										<span class="stat-num">{pace(entry.distance_m, entry.duration_s)}</span>
										<span class="stat-label">{m('socialFeed.statPace')}</span>
									</div>
								</div>
							</div>
						</a>
						<footer class="entry-foot">
							<button
								class={['kudos-pill', { given: eng?.viewer_has_kudos }]}
								type="button"
								aria-disabled={kudosBusy.has(entry.id)}
								onclick={() => toggleKudos(entry.id)}
								aria-label={eng?.viewer_has_kudos ? m('socialFeed.rescindKudos') : m('socialFeed.giveKudos')}
							>
								<span class="material-symbols" aria-hidden="true">
									{eng?.viewer_has_kudos ? 'favorite' : 'favorite_border'}
								</span>
								<span>{eng ? eng.kudos_count : '—'}</span>
							</button>
							<a class="comment-pill" href="/runs/{entry.id}" aria-label={m('socialFeed.viewComments')}>
								<span class="material-symbols" aria-hidden="true">chat_bubble_outline</span>
								<span>{eng ? eng.comment_count : '—'}</span>
							</a>
						</footer>
					{/if}
				</article>
				{/if}
			{/each}
		</div>

		{#if moreToLoad}
			<div class="load-more">
				<button class="btn btn-outline" onclick={handsFocus(loadMore, firstAddedRow)} aria-disabled={loadingMore} aria-busy={loadingMore}>
					{loadingMore ? m('shell.loading') : m('socialFeed.loadMore')}
				</button>
			</div>
		{/if}
	{/if}
</div>

<style>
	.feed-empty {
		display: flex;
		flex-direction: column;
		gap: var(--space-lg);
		min-width: 0;
	}
	.feed-empty :global(.empty-state) {
		padding: var(--space-lg);
	}
	.social-feed {
		display: flex;
		flex-direction: column;
		gap: var(--space-md);
	}
	.feed-toolbar {
		display: flex;
		align-items: center;
		justify-content: space-between;
		gap: var(--space-sm);
		flex-wrap: wrap;
	}
	.activity-group {
		display: inline-flex;
		gap: 0.3rem;
		flex-wrap: wrap;
	}
	.activity-btn {
		display: inline-flex;
		align-items: center;
		gap: 0.25rem;
		padding: 0.35rem 0.65rem;
		border: 1px solid var(--color-border);
		border-radius: 999px;
		background: var(--color-surface);
		color: var(--color-text-secondary);
		font-size: 0.85rem;
		font-weight: 500;
		cursor: pointer;
	}
	.activity-btn:hover {
		border-color: var(--color-primary);
		color: var(--color-text);
	}
	.activity-btn.active {
		background: var(--color-primary);
		color: var(--color-on-primary);
		border-color: var(--color-primary);
	}
	.activity-btn .material-symbols { font-size: 1rem; }
	.window-hint {
		font-size: 0.82rem;
		color: var(--color-text-tertiary);
	}
	.feed {
		display: grid;
		grid-template-columns: repeat(auto-fill, minmax(min(22rem, 100%), 1fr));
		gap: var(--space-md);
	}
	.entry {
		display: flex;
		flex-direction: column;
		background: var(--color-surface);
		border: 1px solid var(--color-border);
		border-radius: var(--radius-lg);
		overflow: hidden;
	}
	.entry-head {
		display: flex;
		align-items: center;
		justify-content: space-between;
		padding: var(--space-sm) var(--space-md);
		border-bottom: 1px solid var(--color-border);
	}
	.author {
		display: inline-flex;
		align-items: center;
		gap: 0.4rem;
		text-decoration: none;
		color: inherit;
		min-width: 0;
	}
	.author-name {
		font-weight: 600;
		font-size: 0.9rem;
		overflow: hidden;
		text-overflow: ellipsis;
		white-space: nowrap;
		min-width: 0;
	}
	.when {
		font-size: 0.78rem;
		color: var(--color-text-tertiary);
	}
	.entry-body {
		display: flex;
		flex-direction: column;
		text-align: start;
		background: transparent;
		border: none;
		padding: 0;
		text-decoration: none;
		color: inherit;
		cursor: pointer;
	}
	.entry-map {
		aspect-ratio: 16 / 9;
		background: var(--color-bg-tertiary);
	}
	.entry-stats-wrap {
		padding: var(--space-sm) var(--space-md);
	}
	.entry-title {
		margin: 0 0 var(--space-sm);
		font-size: 0.95rem;
		font-weight: 600;
		line-height: 1.3;
		color: var(--color-text);
		display: -webkit-box;
		-webkit-line-clamp: 2;
		line-clamp: 2;
		-webkit-box-orient: vertical;
		overflow: hidden;
	}
	.stats {
		display: grid;
		grid-template-columns: repeat(3, minmax(0, 1fr));
		gap: 0.5rem;
	}
	.stats-2 {
		grid-template-columns: repeat(2, minmax(0, 1fr));
	}
	.lift-title {
		display: flex;
		align-items: center;
		gap: 0.4rem;
	}
	.lift-glyph {
		font-family: 'Material Symbols Outlined';
		font-size: 1.1rem;
		color: var(--color-primary);
	}
	.stat {
		display: flex;
		flex-direction: column;
	}
	.stat-num {
		font-weight: 700;
		font-size: 1rem;
	}
	.stat-label {
		font-size: 0.75rem;
		color: var(--color-text-tertiary);
		text-transform: uppercase;
		letter-spacing: 0.05em;
	}
	.entry-foot {
		display: flex;
		gap: 0.4rem;
		padding: var(--space-sm) var(--space-md);
		border-top: 1px solid var(--color-border);
	}
	.kudos-pill,
	.comment-pill {
		display: inline-flex;
		align-items: center;
		gap: 0.25rem;
		padding: 0.25rem 0.65rem;
		font-size: 0.82rem;
		border: 1px solid var(--color-border);
		background: transparent;
		border-radius: 999px;
		cursor: pointer;
		color: var(--color-text-secondary);
		text-decoration: none;
	}
	.kudos-pill .material-symbols,
	.comment-pill .material-symbols { font-size: 1rem; }
	.kudos-pill.given {
		background: color-mix(in srgb, var(--color-danger) 12%, transparent);
		color: var(--color-danger-text);
		border-color: color-mix(in srgb, var(--color-danger) 40%, transparent);
	}
	.kudos-pill:disabled,
	.kudos-pill[aria-disabled='true'] { opacity: 0.6; cursor: progress; }
	.load-more {
		display: flex;
		justify-content: center;
	}
	.material-symbols { font-family: 'Material Symbols Outlined'; }
	.skel-card {
		background: var(--color-surface);
		border: 1px solid var(--color-border);
		border-radius: var(--radius-lg);
		overflow: hidden;
	}
	.skel-map {
		aspect-ratio: 16 / 9;
	}
	.skel-card-body {
		padding: var(--space-sm) var(--space-md);
		display: flex;
		flex-direction: column;
		gap: 0.4rem;
	}
	.badge-strip-error {
		display: flex;
		flex-wrap: wrap;
		align-items: center;
		gap: var(--space-sm);
		margin: 0 0 var(--space-md);
		color: var(--color-text-secondary);
		font-size: 0.875rem;
	}
	/* A highlight is one line or two, so it sits at the top of its grid cell
	   rather than stretching to a run card beside it. */
	.feed :global(.feed-highlight) {
		align-self: start;
		height: auto;
	}
	.highlight-icon {
		font-size: 1.5rem;
		color: var(--tier-color, var(--color-text-secondary));
	}
	.highlight-icon.tier-bronze {
		--tier-color: #b08d57;
	}
	.highlight-icon.tier-silver {
		--tier-color: #9aa3ad;
	}
	.highlight-icon.tier-gold {
		--tier-color: #d4af37;
	}
	.highlight-icon.tier-platinum {
		--tier-color: #7fd3e0;
	}
</style>
