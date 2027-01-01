<script lang="ts">
	import { untrack } from 'svelte';
	import { appendPage, type KeysetCursor } from '#lib/core/keyset_page.ts';
	import { siteOrigin } from '#lib/core/site_url.ts';
	import { page } from '$app/state';
	import { handleTablistKeydown } from '#lib/util/tablist.ts';
	import Avatar from '#lib/components/Avatar.svelte';
	import SkeletonBlock from '#lib/components/SkeletonBlock.svelte';
	import EmptyState from '#lib/components/EmptyState.svelte';
	import { formatDuration, activeFormatLocale } from '#lib/format/time.ts';
	import { m } from '#lib/i18n/store.svelte.ts';
	import { errorCopy } from '#lib/i18n/error_copy.ts';
	import { handsFocus } from '#lib/util/focus_handoff.ts';
	import { goto } from '$app/navigation';
	import { supabase } from '#lib/core/supabase.ts';
	import { queryChunked } from '#lib/social/feed_merge.ts';
	import {
		fetchPublicProfile,
		fetchPublicRunsByUser,
		fetchProfileRunCounts,
		fetchFollowers,
		fetchFollowing,
		FOLLOW_PAGE_SIZE,
		followUser,
		unfollowUser,
		cancelFollowRequest,
		blockUser,
		unblockUser,
		isBlockedByViewer,
		fetchUserBadges,
		setBadgeVisibility,
		type ProfileRunCounts,
		type ProfileSummary,
		type PublicProfile,
	} from '#lib/core/data.ts';
	import BadgeGrid from '#lib/components/BadgeGrid.svelte';
	import type { Achievement } from '#lib/types.ts';
	import type { Snapshot } from './$types';
	
	import { formatDistance, formatPace } from '#lib/format/units.svelte.ts';
	import { auth } from '#lib/stores/auth.svelte.ts';
	import { showToast } from '#lib/stores/toast.svelte.ts';
	import { PUBLIC_SITE_URL } from '$app/env/public';
	import { buildBadgeShareCanonical } from '#lib/share/share_badge_meta.ts';
	import { buildProfileShareCanonical } from '#lib/share/share_profile_meta.ts';
	import { withShareRef } from '#lib/share/share_ref.ts';
	import { ownShareRef } from '#lib/share/share_attribution.ts';
	import RunShareView from '#lib/components/RunShareView.svelte';
	import RunTrackPreview from '#lib/components/RunTrackPreview.svelte';
	import NotificationsList from '#lib/components/NotificationsList.svelte';
	import Modal from '#lib/components/Modal.svelte';
	import ConfirmDialog from '#lib/components/ConfirmDialog.svelte';
	import ReportDialog from '#lib/components/ReportDialog.svelte';
	import { notificationStore } from '#lib/stores/notifications.svelte.ts';
	import type { Run } from '#lib/types.ts';
	import { referrerBack } from '#lib/util/referrer_back.svelte.ts';

	let userId = $derived(page.params.id as string);
	// Fold this in-app (CSR, often login-gated) profile onto the public,
	// crawlable /share/profile/[id] twin so search engines consolidate
	// ranking signal there rather than splitting it across two URLs.
	let canonicalUrl = $derived(
		buildProfileShareCanonical(siteOrigin(PUBLIC_SITE_URL), userId)
	);
	let profile = $state<ProfileSummary | null>(null);
	let loadError = $state<string | null>(null);
	let runs = $state<Run[]>([]);
	let runCounts = $state<ProfileRunCounts | null>(null);
	let followers = $state<PublicProfile[]>([]);
	let following = $state<PublicProfile[]>([]);
	let followersHasMore = $state(false);
	let followingHasMore = $state(false);
	// The keyset cursor for each tab's next page (see fetchFollowers).
	let followersNext = $state<KeysetCursor | null>(null);
	let followingNext = $state<KeysetCursor | null>(null);
	let followersLoadingMore = $state(false);
	let followingLoadingMore = $state(false);
	// Each independent section owns its own loading + error so a failure in one
	// (a broken runs query, a stale followers page) scopes to that tab's error +
	// retry instead of blanking the whole profile. Only the header summary
	// (`loading` / `loadError`) — which is structurally required to render
	// anything — gates the page. Mirrors the mobile fix in #508.
	let runsLoading = $state(true);
	let runsError = $state<string | null>(null);
	let followersLoading = $state(true);
	let followersError = $state<string | null>(null);
	let followingLoading = $state(true);
	let followingError = $state<string | null>(null);
	let loading = $state(true);
	let busy = $state(false);
	let tab = $state<
		'runs' | 'achievements' | 'followers' | 'following' | 'notifications'
	>('runs');

	let isSelf = $derived(auth.user?.id === userId);
	let openRunId = $state<string | null>(null);

	// Per-row follow state for the Followers / Following lists. Keys are
	// target user IDs the viewer currently follows. Hydrated from one
	// `user_follows` query that intersects the loaded list with the
	// viewer's outbound edges — no per-row round-trip.
	let viewerFollows = $state<Set<string>>(new Set());
	// The rows that query has answered for. A row outside it gets no Follow
	// button, because which of the two it should say is not known.
	let viewerFollowsKnown = $state<Set<string>>(new Set());
	let viewerFollowsFailed = $state(false);
	let rowBusy = $state<Set<string>>(new Set());
	let showReportDialog = $state(false);
	// Block state — see migration 20261012_001_user_blocks.sql. We
	// track whether the viewer has blocked the target so the same
	// button toggles between Block and Unblock; a confirm dialog
	// gates the destructive direction (block drains follows on both
	// sides, so it's not a no-cost click).
	// Null until it has been read. Block stays on offer then, because a second
	// block changes nothing, but the button claims no state.
	let viewerHasBlocked = $state<boolean | null>(null);
	let blockCheckFailed = $state(false);
	let blockBusy = $state(false);
	let showBlockConfirm = $state(false);

	// ── Achievements state ─────────────────────────────────────────
	// RLS returns all of the owner's rows (incl. private) and only public
	// rows for a non-owner; the query is identical either way. Hydrates
	// lazily when the viewer first lands on the Achievements tab.
	let badges = $state<Achievement[]>([]);
	// The profile these badges belong to, not a plain loaded flag: your own
	// badges include private ones, which must never show under another name.
	let badgesFor = $state<string | null>(null);
	// A load *failure* is kept distinct from the genuinely-no-badges state so a
	// broken fetch surfaces an error + retry instead of rendering the same empty
	// grid a badge-less runner sees (issue #357).
	let badgesError = $state<string | null>(null);

	async function loadBadges() {
		if (badgesFor === userId && badgesError === null) return;
		badgesError = null;
		// Capture the id this request was for: a slow answer, or a slow failure,
		// must not land under a profile the viewer has since navigated away from.
		const forUser = userId;
		try {
			const rows = await fetchUserBadges(forUser);
			if (forUser !== userId) return;
			badges = rows;
			badgesFor = forUser;
		} catch (e) {
			if (forUser !== userId) return;
			badgesError = errorCopy(e, m, 'u/[id]: badgesError');
		}
	}

	async function toggleBadgeVisibility(b: Achievement) {
		const next = !b.is_public;
		try {
			await setBadgeVisibility(b.id, next);
			badges = badges.map((x) => (x.id === b.id ? { ...x, is_public: next } : x));
		} catch {
			showToast(m('badges.toggleError'), 'error');
		}
	}

	function shareBadge(b: Achievement) {
		const url = buildBadgeShareCanonical(location.origin, b.id);
		navigator.clipboard?.writeText(url).then(
			() => showToast(m('badges.shareLinkCopied'), 'success'),
			() => showToast(m('profile.copyLinkError'), 'error')
		);
	}

	// The sections have no heading of their own; the selected tab names the one
	// a Retry brought back.
	const SECTION_FOCUS = [
		'[data-testid="profile-section-error"] button',
		'[data-testid="profile-tabs"] [aria-selected="true"]',
	];

	// Resolves with the summary alone: it is what the page's Retry waits on.
	function load(): Promise<void> {
		followsGen++;
		viewerFollows = new Set();
		viewerFollowsKnown = new Set();
		viewerFollowsFailed = false;
		const summary = loadSummary();
		loadRuns();
		loadFollowers();
		loadFollowing();
		return summary;
	}

	// The header summary is the only fetch that gates the page — nothing renders
	// without it. The block-state check rides along here (the header's Block /
	// Unblock button needs it) but must never gate the page, so its failure is
	// told on a line of its own.
	async function loadSummary() {
		loading = true;
		loadError = null;
		try {
			const p = await fetchPublicProfile(userId);
			profile = p.profile;
			loadError = p.error ? errorCopy(p.error, m, 'u/[id]: loadError') : null;
			if (auth.loggedIn && auth.user?.id !== userId) {
				await loadBlockState();
			}
		} catch (e) {
			// A rejected fetch would otherwise leave the profile stuck on its
			// loading skeleton forever — surface it with a retry instead.
			loadError = errorCopy(e, m, 'u/[id]: loadError');
		} finally {
			loading = false;
		}
	}

	// Bumped by a completed block or unblock, so a read that started before it
	// cannot undo what the viewer just did.
	let blockVersion = 0;

	async function loadBlockState() {
		const forUser = userId;
		const versionAtStart = blockVersion;
		try {
			const blocked = await isBlockedByViewer(forUser);
			if (forUser !== userId || versionAtStart !== blockVersion) return;
			viewerHasBlocked = blocked;
			blockCheckFailed = false;
		} catch (e) {
			console.warn('profile block check failed', e);
			if (forUser === userId) blockCheckFailed = viewerHasBlocked === null;
		}
	}

	async function loadRuns() {
		runsLoading = true;
		runsError = null;
		try {
			runs = await fetchPublicRunsByUser(userId, 20);
		} catch (e) {
			runsError = errorCopy(e, m, 'u/[id]: runsError');
		} finally {
			runsLoading = false;
		}
	}

	async function loadFollowers() {
		followersLoading = true;
		followersError = null;
		try {
			const fr = await fetchFollowers(userId, { limit: FOLLOW_PAGE_SIZE });
			followers = fr.rows;
			followersNext = fr.next;
			followersHasMore = fr.next !== null;
		} catch (e) {
			followersError = errorCopy(e, m, 'u/[id]: followersError');
		} finally {
			followersLoading = false;
		}
	}

	async function loadFollowing() {
		followingLoading = true;
		followingError = null;
		try {
			const fg = await fetchFollowing(userId, { limit: FOLLOW_PAGE_SIZE });
			following = fg.rows;
			followingNext = fg.next;
			followingHasMore = fg.next !== null;
		} catch (e) {
			followingError = errorCopy(e, m, 'u/[id]: followingError');
		} finally {
			followingLoading = false;
		}
	}

	let peopleShown = 0;
	const firstAddedPerson = () => document.querySelectorAll<HTMLElement>('.people-list .person-main')[peopleShown];

	async function loadMoreFollowers() {
		if (followersLoadingMore || !followersHasMore || !followersNext) return;
		followersLoadingMore = true;
		peopleShown = followers.length;
		try {
			const more = await fetchFollowers(userId, {
				limit: FOLLOW_PAGE_SIZE,
				after: followersNext,
			});
			followers = appendPage(followers, more.rows, (p) => p.id);
			followersNext = more.next;
			followersHasMore = more.next !== null;
		} catch (e) {
			showToast(m('profile.loadMoreFollowersError', { error: errorCopy(e, m, 'profile.loadMoreFollowersError') }), 'error');
		} finally {
			followersLoadingMore = false;
		}
	}

	async function loadMoreFollowing() {
		if (followingLoadingMore || !followingHasMore || !followingNext) return;
		followingLoadingMore = true;
		peopleShown = following.length;
		try {
			const more = await fetchFollowing(userId, {
				limit: FOLLOW_PAGE_SIZE,
				after: followingNext,
			});
			following = appendPage(following, more.rows, (p) => p.id);
			followingNext = more.next;
			followingHasMore = more.next !== null;
		} catch (e) {
			showToast(m('profile.loadMoreError', { error: errorCopy(e, m, 'profile.loadMoreError') }), 'error');
		} finally {
			followingLoadingMore = false;
		}
	}

	// Bumped by every load, so an answer for the profile just left cannot land
	// on the one now shown.
	let followsGen = 0;

	const FOLLOWS_FOCUS = ['[data-testid="profile-follows-unknown"] button', '.people-list .person-main'];

	const unreadFollows = (people: PublicProfile[]) =>
		people.filter((p) => p.id !== auth.user?.id && !viewerFollowsKnown.has(p.id));

	// One batched lookup of viewer→target edges over the loaded rows it has not
	// answered for yet (minus self, which is never followed anyway), so a row
	// the viewer has since toggled is not read over. Never blocks first paint.
	async function hydrateViewerFollows() {
		const viewerId = auth.user?.id;
		if (!viewerId) return;
		const gen = followsGen;
		const ids = [...new Set(unreadFollows([...followers, ...following]).map((p) => p.id))];
		if (ids.length === 0) return;
		// Followers + Following both page in on demand, so the union outgrows
		// one `in` filter (decisions § 653) — read it in bounded chunks.
		const { data, error } = await queryChunked(ids, (part) =>
			supabase
				.from('user_follows')
				.select('followee_id')
				.eq('follower_id', viewerId)
				.in('followee_id', part)
		);
		if (gen !== followsGen) return;
		if (error) {
			console.warn('profile follow check failed', error);
		} else {
			// A row another read answered meanwhile may have been toggled since.
			const fresh = new Set(ids.filter((id) => !viewerFollowsKnown.has(id)));
			const followed = (data ?? []).map((r) => r.followee_id as string).filter((id) => fresh.has(id));
			viewerFollows = new Set([...viewerFollows, ...followed]);
			viewerFollowsKnown = new Set([...viewerFollowsKnown, ...fresh]);
		}
		const left = unreadFollows([...followers, ...following]).length > 0;
		viewerFollowsFailed = left && (error !== null || viewerFollowsFailed);
	}

	$effect(() => {
		if (auth.user && followers.length + following.length > 0) untrack(hydrateViewerFollows);
	});

	$effect(() => {
		if (userId) load();
	});

	// Its own effect so it re-runs once auth hydrates and `isSelf` flips. The
	// header falls back to the loaded page's length if the count fails.
	$effect(() => {
		const id = userId;
		const self = isSelf;
		if (!id) return;
		fetchProfileRunCounts(id, self).then(
			(c) => {
				if (id === userId) runCounts = c;
			},
			(e) => {
				console.warn('profile run counts failed', e);
				runCounts = null;
			},
		);
	});

	// Deep-link the followers / following / notifications tab via
	// `?tab=…`. The activity feed used to live here too as a self-only
	// tab — it's now hosted at /social?tab=feed, so any legacy ?tab=feed
	// link bounces over there.
	$effect(() => {
		const t = page.url.searchParams.get('tab');
		if (t === 'feed') {
			// Out-of-band navigation — defer so we don't fire during the
			// initial $effect chain.
			queueMicrotask(() => goto('/social?tab=feed', { replace: true }));
			return;
		}
		if (t === 'followers' || t === 'following' || t === 'runs' || t === 'achievements') tab = t;
		else if (t === 'notifications' && isSelf) tab = 'notifications';
	});

	// Lazy-load badges when the viewer first lands on the Achievements tab.
	$effect(() => {
		if (tab !== 'achievements') return;
		// Read userId so the effect re-runs on navigation — loadBadges' early
		// return would otherwise consume it before it became a dependency.
		void userId;
		loadBadges();
	});

	// Three states, not two: following, a pending request to a private profile,
	// or neither. Unfollowing a private profile closes its content again, so
	// the sections reload rather than keep what an approved follower saw.
	async function toggleFollow() {
		if (!profile || !auth.loggedIn || isSelf || busy) return;
		busy = true;
		try {
			if (profile.viewer_follows) {
				await unfollowUser(profile.id);
				profile = {
					...profile,
					viewer_follows: false,
					follower_count: Math.max(profile.follower_count - 1, 0),
					content_visible: !profile.profile_private,
				};
				if (profile.profile_private) {
					runs = [];
					followers = [];
					following = [];
				}
			} else if (profile.viewer_requested) {
				await cancelFollowRequest(profile.id);
				profile = { ...profile, viewer_requested: false };
				showToast(m('profile.requestWithdrawn'), 'success');
			} else {
				const outcome = await followUser(profile.id);
				if (outcome === 'requested') {
					profile = { ...profile, viewer_requested: true };
					showToast(m('profile.requestSent'), 'success');
				} else {
					profile = {
						...profile,
						viewer_follows: true,
						follower_count: profile.follower_count + 1,
					};
				}
			}
		} catch (e) {
			showToast(m('profile.updateFollowError', { error: errorCopy(e, m, 'profile.updateFollowError') }), 'error');
		} finally {
			busy = false;
		}
	}

	async function confirmBlock() {
		showBlockConfirm = false;
		if (!profile || !auth.loggedIn || isSelf || blockBusy) return;
		blockBusy = true;
		try {
			await blockUser(profile.id);
			blockVersion++;
			viewerHasBlocked = true;
			blockCheckFailed = false;
			// Block subsumes unfollow on both sides — the RPC also
			// drains existing follow rows, so the local follow state
			// must reflect that or the Follow button would lie until
			// reload.
			profile = {
				...profile,
				viewer_follows: false,
				follower_count: Math.max(profile.follower_count - (profile.viewer_follows ? 1 : 0), 0),
			};
			showToast(m('profile.blockedToast', { name: profile.display_name ?? m('profile.thisRunner') }), 'success');
		} catch (e) {
			showToast(m('profile.blockError', { error: errorCopy(e, m, 'profile.blockError') }), 'error');
		} finally {
			blockBusy = false;
		}
	}

	async function unblock() {
		if (!profile || !auth.loggedIn || isSelf || blockBusy) return;
		blockBusy = true;
		try {
			await unblockUser(profile.id);
			blockVersion++;
			viewerHasBlocked = false;
			showToast(m('profile.unblockedToast', { name: profile.display_name ?? m('profile.thisRunner') }), 'success');
		} catch (e) {
			showToast(m('profile.unblockError', { error: errorCopy(e, m, 'profile.unblockError') }), 'error');
		} finally {
			blockBusy = false;
		}
	}

	async function toggleRowFollow(targetId: string) {
		if (!auth.loggedIn || targetId === auth.user?.id) return;
		if (rowBusy.has(targetId)) return;
		const wasFollowing = viewerFollows.has(targetId);
		rowBusy = new Set([...rowBusy, targetId]);
		// Optimistic flip of the row's follow state.
		const next = new Set(viewerFollows);
		if (wasFollowing) next.delete(targetId);
		else next.add(targetId);
		viewerFollows = next;
		// When viewing our OWN profile, a row toggle changes OUR following
		// count — reflect it in the header immediately (the followers/following
		// lists on the own profile are exactly the viewer's own graph), or the
		// count stays frozen until a reload.
		if (isSelf && profile) {
			profile.following_count = wasFollowing
				? Math.max(profile.following_count - 1, 0)
				: profile.following_count + 1;
		}
		try {
			if (wasFollowing) await unfollowUser(targetId);
			else if ((await followUser(targetId)) === 'requested') {
				// A private profile: nothing is followed yet, so undo the
				// optimistic flip and say a request went out instead.
				const pending = new Set(viewerFollows);
				pending.delete(targetId);
				viewerFollows = pending;
				if (isSelf && profile) {
					profile.following_count = Math.max(profile.following_count - 1, 0);
				}
				showToast(m('profile.requestSent'), 'success');
			}
		} catch (e) {
			// Roll back the optimistic flip.
			const rollback = new Set(viewerFollows);
			if (wasFollowing) rollback.add(targetId);
			else rollback.delete(targetId);
			viewerFollows = rollback;
			if (isSelf && profile) {
				profile.following_count = wasFollowing
					? profile.following_count + 1
					: Math.max(profile.following_count - 1, 0);
			}
			showToast(m('profile.updateFollowError', { error: errorCopy(e, m, 'profile.updateFollowError') }), 'error');
		} finally {
			const done = new Set(rowBusy);
			done.delete(targetId);
			rowBusy = done;
		}
	}

	function fmtDate(iso: string): string {
		return new Date(iso).toLocaleDateString(activeFormatLocale(), {
			month: 'short',
			day: 'numeric',
			year: 'numeric',
		});
	}

	function pace(distance_m: number, duration_s: number): string {
		if (distance_m <= 0 || duration_s <= 0) return '—';
		return formatPace(duration_s, distance_m);
	}

	/// A profile is reached from many places (the feed, kudos, club members,
	/// another profile's followers). The target is kept per history entry, as
	/// this page stays mounted from one runner to the next.
	const back = referrerBack({ href: '/dashboard', place: 'previous' });

	// A followers list opens the next profile; Back returns to that list
	// (decisions § 3455).
	export const snapshot: Snapshot<typeof tab> = {
		capture: () => tab,
		restore: (t) => {
			if (t !== 'notifications' || isSelf) tab = t;
		},
	};

	function setTab(t: typeof tab) {
		tab = t;
	}

	async function shareProfile() {
		// Your own profile, shared with attribution live, goes out as the public
		// share page carrying your ref, which counts its visits and sign-ups
		// (decisions § 2268); anyone else's stays the in-app profile link.
		const ref = await ownShareRef(userId);
		const url = ref
			? withShareRef(buildProfileShareCanonical(location.origin, userId), ref)
			: new URL(`/u/${userId}`, location.origin).toString();
		const title = profile?.display_name ?? m('profile.runnerFallback');
		// Try the OS share sheet first (mobile + Safari desktop). Fall
		// back to clipboard copy on everything else.
		try {
			if (navigator.share) {
				await navigator.share({ title, url });
				return;
			}
		} catch {
			// User dismissed the share sheet — silent.
			return;
		}
		try {
			await navigator.clipboard.writeText(url);
			showToast(m('profile.linkCopied'), 'success');
		} catch {
			showToast(m('profile.copyLinkError'), 'error');
		}
	}
</script>

<svelte:head>
	<title>{profile?.display_name ?? m('profile.runnerFallback')} — Threkir</title>
	<link rel="canonical" href={canonicalUrl} />
</svelte:head>

{#snippet sectionError(detail: string, retry: () => Promise<void>)}
	<div class="error-banner" role="alert" data-testid="profile-section-error">
		<span class="material-symbols" aria-hidden="true">error</span>
		<div>
			<strong>{m('profile.sectionLoadError')}</strong>
			{#if detail}<span class="error-detail">{detail}</span>{/if}
		</div>
		<button class="btn btn-outline" onclick={handsFocus(retry, SECTION_FOCUS)}>{m('profile.retry')}</button>
	</div>
{/snippet}

{#snippet followsUnknown(people: PublicProfile[])}
	<div class="live-region" role="status">
		{#if viewerFollowsFailed && unreadFollows(people).length > 0}
			<p class="check-failed" data-testid="profile-follows-unknown">
				{m('profile.followCheckFailed')}
				<button type="button" class="btn btn-outline btn-sm" onclick={handsFocus(hydrateViewerFollows, FOLLOWS_FOCUS)}>
					{m('profile.retry')}
				</button>
			</p>
		{/if}
	</div>
{/snippet}

{#snippet sectionLoading()}
	<div class="section-loading" aria-hidden="true">
		<SkeletonBlock height="0.85rem" width="60%" />
		<SkeletonBlock height="0.85rem" width="40%" />
		<SkeletonBlock height="0.85rem" width="50%" />
	</div>
	<p class="visually-hidden" role="status">{m('profile.loadingShort')}</p>
{/snippet}

<div class="page">
	<a class="back-link" href={back.href} onclick={back.handle}>
		<span class="material-symbols" aria-hidden="true">arrow_back</span>
		{m('profile.back')}
	</a>

	{#if loading}
		<div class="profile-head skel-head" aria-hidden="true">
			<SkeletonBlock height="6rem" width="6rem" radius="50%" />
			<div class="skel-info">
				<SkeletonBlock height="0.85rem" width="50%" />
				<SkeletonBlock height="0.85rem" width="40%" />
			</div>
		</div>
		<p class="visually-hidden" role="status">{m('profile.loadingProfile')}</p>
	{:else if loadError !== null}
		<div class="error-banner" role="alert" data-testid="profile-load-error">
			<span class="material-symbols" aria-hidden="true">error</span>
			<div>
				<strong>{m('profile.loadError')}</strong>
				{#if loadError}<span class="error-detail">{loadError}</span>{/if}
			</div>
			<button class="btn btn-outline" onclick={handsFocus(load, ['[data-testid="profile-load-error"] button', '#main-content h1', '#main-content .empty-state-title'])}>{m('profile.retry')}</button>
		</div>
	{:else if !profile}
		<EmptyState icon="person_off" title={m('profile.notFoundTitle')} text={m('profile.notFoundText')}>
			{#snippet actions()}
				<a href="/dashboard" class="btn btn-primary">{m('profile.backToDashboard')}</a>
			{/snippet}
		</EmptyState>
	{:else}
		<header class="profile-head">
			<div class="avatar-xl" aria-hidden="true">
				{#if profile.avatar_url}
					<img src={profile.avatar_url} alt="" />
				{:else}
					{(profile.display_name?.[0] ?? '?').toUpperCase()}
				{/if}
			</div>
			<div class="profile-info">
				<h1>
					{profile.display_name ?? m('profile.runnerFallback')}
					{#if profile.profile_private}
						<span
							class="material-symbols private-mark"
							title={m('profile.privateBadge')}
							aria-label={m('profile.privateBadge')}
							role="img">lock</span
						>
					{/if}
				</h1>
				<div class="counts">
					<button class="count" type="button" onclick={() => setTab('runs')}>
						<span class="count-num" data-testid="profile-run-count">{runCounts?.publicCount ?? runs.length}</span>
						<span class="count-label">{m('profile.tabRuns')}</span>
					</button>
					<button class="count" type="button" onclick={() => setTab('followers')}>
						<span class="count-num">{profile.follower_count}</span>
						<span class="count-label">{m('profile.tabFollowers')}</span>
					</button>
					<button class="count" type="button" onclick={() => setTab('following')}>
						<span class="count-num">{profile.following_count}</span>
						<span class="count-label">{m('profile.tabFollowing')}</span>
					</button>
				</div>
			</div>
			<div class="head-actions">
				{#if !isSelf && auth.loggedIn}
					<button
						class="btn {profile.viewer_follows || profile.viewer_requested ? 'btn-outline' : 'btn-primary'} btn-follow"
						type="button"
						aria-disabled={busy}
						onclick={toggleFollow}
						data-testid="profile-follow-button"
						aria-label={profile.viewer_follows
							? m('profile.unfollow')
							: profile.viewer_requested
								? m('profile.withdrawRequest')
								: profile.profile_private
									? m('profile.requestToFollow')
									: m('profile.follow')}
					>
						<span class="material-symbols" aria-hidden="true">
							{profile.viewer_follows ? 'check' : profile.viewer_requested ? 'schedule' : 'person_add'}
						</span>
						<span>
							{profile.viewer_follows
								? m('profile.following')
								: profile.viewer_requested
									? m('profile.requested')
									: profile.profile_private
										? m('profile.requestToFollow')
										: m('profile.follow')}
						</span>
					</button>
					<a
						class="btn btn-outline btn-message"
						href={`/messages/${userId}`}
						aria-label={m('profile.message')}
						title={m('profile.message')}
					>
						<span class="material-symbols" aria-hidden="true">chat_bubble</span>
						<span>{m('profile.message')}</span>
					</a>
				{/if}
				<button
					class="btn btn-outline btn-icon-only"
					type="button"
					onclick={shareProfile}
					aria-label={m('profile.shareProfile')}
					title={m('profile.shareProfile')}
				>
					<span class="material-symbols" aria-hidden="true">share</span>
				</button>
				{#if !isSelf && auth.loggedIn}
					<button
						class="btn btn-outline btn-icon-only"
						type="button"
						onclick={() => (showReportDialog = true)}
						aria-label={m('profile.reportProfile')}
						title={m('profile.reportProfile')}
					>
						<span class="material-symbols" aria-hidden="true">flag</span>
					</button>
					<button
						class={[
							'btn btn-outline btn-icon-only btn-block',
							{ active: viewerHasBlocked === true },
						]}
						type="button"
						aria-disabled={blockBusy}
						onclick={() => {
							if (blockBusy) return;
							if (viewerHasBlocked) void unblock();
							else showBlockConfirm = true;
						}}
						aria-label={viewerHasBlocked ? m('profile.unblockProfile') : m('profile.blockProfile')}
						title={viewerHasBlocked ? m('profile.unblockProfile') : m('profile.blockProfile')}
						aria-pressed={viewerHasBlocked ?? undefined}
						data-testid="profile-block-toggle"
					>
						<span class="material-symbols" aria-hidden="true">block</span>
					</button>
				{/if}
				{#if isSelf}
					<a
						href="/settings/account"
						class="btn btn-outline btn-icon-only"
						aria-label={m('profile.editProfile')}
						title={m('profile.editProfile')}
					>
						<span class="material-symbols" aria-hidden="true">edit</span>
					</a>
				{/if}
			</div>
		</header>

		<!-- An alert: it arrives with the profile (decisions § 736). -->
		{#if blockCheckFailed}
			<p class="check-failed" role="alert" data-testid="profile-block-unknown">
				{m('profile.blockCheckFailed')}
				<button
					type="button"
					class="btn btn-outline btn-sm"
					onclick={handsFocus(loadBlockState, ['[data-testid="profile-block-unknown"] button', '[data-testid="profile-block-toggle"]'])}
				>
					{m('profile.retry')}
				</button>
			</p>
		{/if}

		<!-- tabindex=-1: keydown bubbles here from the focused tab; the tabs
		     carry the roving tabindex. Satisfies a11y_interactive_supports_focus. -->
		<div class="tabs" data-testid="profile-tabs" role="tablist" aria-label={m('profile.sectionsLabel')} tabindex={-1} onkeydown={handleTablistKeydown}>
			<button
				role="tab"
				class={['tab', { active: tab === 'runs' }]}
				aria-selected={tab === 'runs'}
				tabindex={tab === 'runs' ? 0 : -1}
				onclick={() => setTab('runs')}
			>
				{m('profile.tabRuns')}
			</button>
			<button
				role="tab"
				class={['tab', { active: tab === 'achievements' }]}
				aria-selected={tab === 'achievements'}
				tabindex={tab === 'achievements' ? 0 : -1}
				onclick={() => setTab('achievements')}
			>
				{m('badges.section.title')}
			</button>
			<button
				role="tab"
				class={['tab', { active: tab === 'followers' }]}
				aria-selected={tab === 'followers'}
				tabindex={tab === 'followers' ? 0 : -1}
				onclick={() => setTab('followers')}
			>
				{m('profile.tabFollowers')}
			</button>
			<button
				role="tab"
				class={['tab', { active: tab === 'following' }]}
				aria-selected={tab === 'following'}
				tabindex={tab === 'following' ? 0 : -1}
				onclick={() => setTab('following')}
			>
				{m('profile.tabFollowing')}
			</button>
			{#if isSelf}
				<button
					role="tab"
					class={['tab', { active: tab === 'notifications' }]}
					aria-selected={tab === 'notifications'}
					tabindex={tab === 'notifications' ? 0 : -1}
					onclick={() => setTab('notifications')}
				>
					{m('profile.tabNotifications')}
					{#if notificationStore.unreadCount > 0}
						<span class="tab-badge">{notificationStore.unreadCount}</span>
					{/if}
				</button>
			{/if}
		</div>

		{#if !profile.content_visible && tab !== 'notifications'}
			<EmptyState
				icon="lock"
				title={m('profile.privateTitle')}
				text={profile.viewer_requested
					? m('profile.privateRequestedText')
					: m('profile.privateText', { name: profile.display_name ?? m('profile.thisRunner') })}
				data-testid="profile-private-panel"
			/>
		{:else if tab === 'runs'}
			{#if isSelf && runCounts?.privateCount}
				<p class="private-runs-note" data-testid="profile-private-runs-note">
					<span class="material-symbols" aria-hidden="true">lock</span>
					<span>
						{m('profile.privateRunsNote', { n: runCounts.privateCount })}
						<a href="/runs?view=list">{m('profile.privateRunsNoteLink')}</a>
					</span>
				</p>
			{/if}
			{#if runsError !== null}
				{@render sectionError(runsError, loadRuns)}
			{:else if runsLoading}
				{@render sectionLoading()}
			{:else if runs.length === 0}
				{#if isSelf}
					<EmptyState
						icon="directions_run"
						title={m('profile.runsEmptySelfTitle')}
						text={m('profile.runsEmptySelfText')}
					>
						{#snippet actions()}
							<a href="/runs" class="btn btn-primary">
								<span class="material-symbols" aria-hidden="true">history</span>
								{m('profile.openRunHistory')}
							</a>
							<a href="/settings?tab=integrations" class="btn btn-outline">
								<span class="material-symbols" aria-hidden="true">sync</span>
								{m('profile.connectIntegration')}
							</a>
						{/snippet}
					</EmptyState>
				{:else}
					<EmptyState
						icon="directions_run"
						title={m('profile.runsEmptyTitle')}
						text={m('profile.runsEmptyTextPrefix', { name: profile.display_name ?? m('profile.thisRunnerCap') })}
					/>
				{/if}
			{:else}
				<div class="run-grid">
					{#each runs as r (r.id)}
						<button type="button" class="run-card" onclick={() => (openRunId = r.id)}>
							{#if r.has_track}
								<div class="run-map-placeholder">
									<!-- public_runs dropped track_url; clip path fetches by runId. -->
									<RunTrackPreview
										runId={r.id}
										trackUrl={null}
										ownerUserId={userId}
									/>
								</div>
							{/if}
							<div class="run-details">
								<div class="run-top">
									<span class="run-date">{fmtDate(r.started_at)}</span>
								</div>
								<div class="run-stats">
									<div class="run-stat">
										<span class="run-stat-value">{formatDistance(r.distance_m)}</span>
										<span class="run-stat-label section-label">{m('profile.statDistance')}</span>
									</div>
									<div class="run-stat">
										<span class="run-stat-value">{formatDuration(r.duration_s)}</span>
										<span class="run-stat-label section-label">{m('profile.statTime')}</span>
									</div>
									<div class="run-stat">
										<span class="run-stat-value">{pace(r.distance_m, r.duration_s)}</span>
										<span class="run-stat-label section-label">{m('profile.statPace')}</span>
									</div>
								</div>
							</div>
						</button>
					{/each}
				</div>
			{/if}
		{:else if tab === 'achievements'}
			{#if badgesError !== null}
				<div class="error-banner" role="alert" data-testid="profile-section-error">
					<span class="material-symbols" aria-hidden="true">error</span>
					<div>
						<strong>{m('badges.loadFailed')}</strong>
						{#if badgesError}<span class="error-detail">{badgesError}</span>{/if}
					</div>
					<button class="btn btn-outline" onclick={handsFocus(loadBadges, SECTION_FOCUS)}>{m('profile.retry')}</button>
				</div>
			{:else if badgesFor !== userId}
				{@render sectionLoading()}
			{:else}
				<BadgeGrid
					{badges}
					isOwner={isSelf}
					onToggleVisibility={toggleBadgeVisibility}
					onShare={shareBadge}
					focusId={page.url.searchParams.get('badge')}
				/>
			{/if}
		{:else if tab === 'followers'}
			{#if followersError !== null}
				{@render sectionError(followersError, loadFollowers)}
			{:else if followersLoading}
				{@render sectionLoading()}
			{:else if followers.length === 0}
				<EmptyState
					icon="group_add"
					title={m('profile.followersEmptyTitle')}
					text={isSelf
						? m('profile.followersEmptySelfText')
						: m('profile.followersEmptyTextPrefix', { name: profile.display_name ?? m('profile.thisRunnerCap') })}
				>
					{#snippet actions()}
						{#if isSelf}
							<a href="/clubs" class="btn btn-primary">
								<span class="material-symbols" aria-hidden="true">groups</span>
								{m('profile.findClub')}
							</a>
						{/if}
					{/snippet}
				</EmptyState>
			{:else}
				{@render followsUnknown(followers)}
				<div class="people-list">
					{#each followers as p (p.id)}
						{const viewerFollowsRow = $derived(viewerFollows.has(p.id))}
						<div class="person-row">
							<a href="/u/{p.id}" class="person-main">
								<Avatar url={p.avatar_url} name={p.display_name} size="2rem" font="0.85rem" />
								<span class="person-name">{p.display_name ?? m('profile.runnerFallback')}</span>
							</a>
							{#if viewerFollowsKnown.has(p.id)}
								<button
									type="button"
									class="btn btn-sm {viewerFollowsRow ? 'btn-outline' : 'btn-primary'} person-toggle"
									aria-disabled={rowBusy.has(p.id)}
									onclick={() => toggleRowFollow(p.id)}
									aria-label={viewerFollowsRow
										? m('profile.unfollowName', { name: p.display_name ?? m('profile.runnerLower') })
										: m('profile.followName', { name: p.display_name ?? m('profile.runnerLower') })}
								>
									<span class="material-symbols" aria-hidden="true">
										{viewerFollowsRow ? 'check' : 'person_add'}
									</span>
									<span class="toggle-label">
										{viewerFollowsRow ? m('profile.following') : m('profile.follow')}
									</span>
								</button>
							{/if}
						</div>
					{/each}
				</div>
				{#if followersHasMore}
					<div class="load-more">
						<button class="btn btn-outline" onclick={handsFocus(loadMoreFollowers, firstAddedPerson)} aria-disabled={followersLoadingMore}>
							{followersLoadingMore ? m('profile.loadingShort') : m('profile.loadMore')}
						</button>
					</div>
				{/if}
			{/if}
		{:else if tab === 'following'}
			{#if followingError !== null}
				{@render sectionError(followingError, loadFollowing)}
			{:else if followingLoading}
				{@render sectionLoading()}
			{:else if following.length === 0}
				<EmptyState
					icon="person_search"
					title={isSelf ? m('profile.followingEmptySelfTitle') : m('profile.followingEmptyTitle')}
					text={isSelf
						? m('profile.followingEmptySelfText')
						: m('profile.followingEmptyTextPrefix', { name: profile.display_name ?? m('profile.thisRunnerCap') })}
				>
					{#snippet actions()}
						{#if isSelf}
							<a href="/clubs" class="btn btn-primary">
								<span class="material-symbols" aria-hidden="true">groups</span>
								{m('profile.browseClubs')}
							</a>
						{/if}
					{/snippet}
				</EmptyState>
			{:else}
				{@render followsUnknown(following)}
				<div class="people-list">
					{#each following as p (p.id)}
						{const viewerFollowsRow = $derived(viewerFollows.has(p.id))}
						<div class="person-row">
							<a href="/u/{p.id}" class="person-main">
								<Avatar url={p.avatar_url} name={p.display_name} size="2rem" font="0.85rem" />
								<span class="person-name">{p.display_name ?? m('profile.runnerFallback')}</span>
							</a>
							{#if viewerFollowsKnown.has(p.id)}
								<button
									type="button"
									class="btn btn-sm {viewerFollowsRow ? 'btn-outline' : 'btn-primary'} person-toggle"
									aria-disabled={rowBusy.has(p.id)}
									onclick={() => toggleRowFollow(p.id)}
									aria-label={viewerFollowsRow
										? m('profile.unfollowName', { name: p.display_name ?? m('profile.runnerLower') })
										: m('profile.followName', { name: p.display_name ?? m('profile.runnerLower') })}
								>
									<span class="material-symbols" aria-hidden="true">
										{viewerFollowsRow ? 'check' : 'person_add'}
									</span>
									<span class="toggle-label">
										{viewerFollowsRow ? m('profile.following') : m('profile.follow')}
									</span>
								</button>
							{/if}
						</div>
					{/each}
				</div>
				{#if followingHasMore}
					<div class="load-more">
						<button class="btn btn-outline" onclick={handsFocus(loadMoreFollowing, firstAddedPerson)} aria-disabled={followingLoadingMore}>
							{followingLoadingMore ? m('profile.loadingShort') : m('profile.loadMore')}
						</button>
					</div>
				{/if}
			{/if}
		{:else if tab === 'notifications' && isSelf}
			<NotificationsList />
		{/if}
	{/if}
</div>

<Modal open={openRunId !== null} onclose={() => (openRunId = null)} title={m('profile.runModalTitle')} wide>
	{#if openRunId}
		{#key openRunId}
			<RunShareView runId={openRunId} compact />
		{/key}
	{/if}
</Modal>

<ReportDialog
	open={showReportDialog}
	targetKind="user"
	targetId={userId}
	targetLabel={profile?.display_name ?? undefined}
	onclose={() => (showReportDialog = false)}
/>

<ConfirmDialog
	open={showBlockConfirm}
	title={m('profile.blockConfirmTitle', { name: profile?.display_name ?? m('profile.thisRunner') })}
	message={m('profile.blockConfirmMessage')}
	confirmLabel={m('profile.blockConfirmLabel')}
	cancelLabel={m('profile.cancel')}
	danger
	onconfirm={confirmBlock}
	oncancel={() => (showBlockConfirm = false)}
/>

<style>
	.check-failed {
		display: flex;
		flex-wrap: wrap;
		align-items: center;
		gap: var(--space-sm);
		margin: 0 0 var(--space-md);
		color: var(--color-text-secondary);
		font-size: 0.875rem;
	}
	.page {
		padding: var(--page-padding-y) var(--page-padding-x);
	}

	.back-link {
		display: inline-flex;
		align-items: center;
		gap: var(--space-xs);
		margin-bottom: var(--space-md);
		padding: 0.4rem 0.55rem 0.4rem 0.35rem;
		background: none;
		border: none;
		font-size: 0.9rem;
		font-weight: 500;
		color: var(--color-text-secondary);
		cursor: pointer;
		border-radius: var(--radius-md);
		transition: color var(--transition-fast), background var(--transition-fast);
	}

	.back-link:hover {
		color: var(--color-primary-text);
		background: color-mix(in srgb, var(--color-primary) 8%, transparent);
	}

	.back-link .material-symbols {
		font-family: 'Material Symbols Outlined';
		font-size: 1.1rem;
	}

	.profile-head {
		display: flex;
		align-items: center;
		gap: var(--space-xl);
		margin-bottom: var(--space-xl);
		flex-wrap: wrap;
	}

	.avatar-xl {
		width: 6rem;
		height: 6rem;
		border-radius: 50%;
		background: var(--gradient-primary);
		color: white;
		display: grid;
		place-items: center;
		font-size: 2rem;
		font-weight: 700;
		overflow: hidden;
		flex-shrink: 0;
	}

	.avatar-xl img {
		width: 100%;
		height: 100%;
		object-fit: cover;
	}

	.profile-info {
		flex: 1;
		min-width: 0;
	}

	h1 {
		font-size: 1.75rem;
		font-weight: 700;
		margin: 0 0 var(--space-sm) 0;
	}

	.private-mark {
		font-size: 1.1rem;
		vertical-align: middle;
		color: var(--color-text-secondary);
	}

	.counts {
		display: flex;
		flex-wrap: wrap;
		gap: var(--space-sm) var(--space-lg);
	}

	.count {
		background: none;
		border: none;
		padding: 0;
		cursor: pointer;
		display: flex;
		flex-direction: column;
		align-items: flex-start;
	}

	.count-num {
		font-size: 1.25rem;
		font-weight: 700;
		color: var(--color-text);
		font-variant-numeric: tabular-nums;
	}

	.count-label {
		font-size: 0.85rem;
		color: var(--color-text-secondary);
	}

	.head-actions {
		display: inline-flex;
		flex-wrap: wrap;
		align-items: center;
		gap: var(--space-sm);
		margin-inline-start: auto;
	}

	.btn-follow {
		display: inline-flex;
		align-items: center;
		gap: 0.4rem;
	}

	.btn-follow .material-symbols {
		font-size: 1.1rem;
	}

	/* Icon-only action button — same height as `.btn-follow` so the
	   share / edit pair sits on the same baseline as Follow. */
	.btn-icon-only {
		display: inline-grid;
		place-items: center;
		width: 2.4rem;
		height: 2.4rem;
		padding: 0;
		flex-shrink: 0;
	}

	.btn-icon-only .material-symbols {
		font-size: 1.15rem;
	}

	/* Block button: outline by default, switches to a red-tinted fill
	   when the viewer has the target blocked. The colour cue is the
	   only signal that the toggle is in the active state — the icon
	   stays the same (Material `block`). Both tints mix against an
	   OPAQUE surface, not `transparent`: the label is
	   --color-danger-text, and over the darker page background the 22%
	   hover tint drops it to 4.250:1, under AA (§ 503). */
	.btn-block.active {
		background: color-mix(in srgb, var(--color-danger) 14%, var(--color-surface));
		border-color: var(--color-danger);
		color: var(--color-danger-text);
	}

	.btn-block.active:hover {
		background: color-mix(in srgb, var(--color-danger) 22%, var(--color-surface));
	}

	.tabs {
		display: flex;
		gap: 0.5rem;
		margin-bottom: var(--space-md);
		border-bottom: 1px solid var(--color-border);
		flex-wrap: wrap;
	}

	.tab {
		background: none;
		border: none;
		padding: 0.6rem 0.2rem;
		margin-inline-end: 1rem;
		font-size: 0.95rem;
		color: var(--color-text-secondary);
		border-bottom: 2px solid transparent;
		cursor: pointer;
		font-weight: 500;
		display: inline-flex;
		align-items: center;
		gap: 0.4rem;
	}

	.tab:hover {
		color: var(--color-text);
	}

	.tab.active {
		color: var(--color-primary-text);
		border-bottom-color: var(--color-primary);
	}

	/* Quieter pill than the brand-saturated primary fill — sits beside
	   the tab label without competing with the active underline. */
	.tab-badge {
		display: inline-grid;
		place-items: center;
		min-width: 1.2rem;
		height: 1.2rem;
		padding: 0 0.4rem;
		background: color-mix(in srgb, var(--color-primary) 14%, transparent);
		color: var(--color-primary-text);
		font-size: var(--font-size-section-label);
		font-weight: 700;
		border-radius: 9999px;
		font-variant-numeric: tabular-nums;
	}

	.tab.active .tab-badge {
		background: var(--color-primary);
		color: var(--color-on-primary);
	}

	/* Runs tab — card grid that mirrors /runs, so the two read as one product. */
	.run-grid {
		display: grid;
		grid-template-columns: repeat(auto-fill, minmax(min(22rem, 100%), 1fr));
		gap: var(--space-md);
	}

	.run-card {
		display: flex;
		flex-direction: column;
		background: var(--color-surface);
		border: 1px solid var(--color-border);
		border-radius: var(--radius-lg);
		overflow: hidden;
		transition: border-color var(--transition-fast), box-shadow var(--transition-fast);
		text-align: start;
		font: inherit;
		color: inherit;
		cursor: pointer;
		padding: 0;
	}

	.run-card:hover {
		border-color: var(--color-primary);
		box-shadow: var(--shadow-md);
	}

	.run-map-placeholder {
		width: 100%;
		height: 8rem;
		background: var(--color-bg-tertiary);
		display: flex;
		align-items: center;
		justify-content: center;
	}

	.run-details {
		flex: 1;
		min-width: 0;
		padding: var(--space-md) var(--space-lg);
	}

	.run-top {
		display: flex;
		justify-content: space-between;
		align-items: center;
		margin-bottom: var(--space-sm);
		gap: var(--space-sm);
	}

	.run-date {
		font-size: 0.85rem;
		color: var(--color-text-secondary);
		font-weight: 500;
	}

	.run-stats {
		display: flex;
		justify-content: space-between;
		gap: var(--space-md);
	}

	.run-stat {
		display: flex;
		flex-direction: column;
		gap: var(--space-2xs);
	}

	.run-stat-value {
		font-weight: 700;
		font-size: 1.15rem;
		color: var(--color-text);
		font-variant-numeric: tabular-nums;
		line-height: 1.1;
	}

	.run-stat:first-child .run-stat-value {
		font-size: 1.3rem;
		color: var(--color-primary-text);
	}

	.run-stat-label {
		font-size: var(--font-size-section-label);
		color: var(--color-text-tertiary);
		text-transform: uppercase;
		letter-spacing: 0.05em;
	}

	.people-list {
		display: grid;
		grid-template-columns: repeat(auto-fill, minmax(min(18rem, 100%), 1fr));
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
		transition: border-color var(--transition-fast);
	}

	.person-row:hover {
		border-color: var(--color-primary);
	}

	.person-main {
		display: flex;
		align-items: center;
		gap: var(--space-sm);
		flex: 1;
		min-width: 0;
		text-decoration: none;
		color: inherit;
	}

	.person-name {
		flex: 1;
		min-width: 0;
		overflow: hidden;
		text-overflow: ellipsis;
		white-space: nowrap;
		font-weight: 500;
	}

	.person-toggle {
		display: inline-flex;
		align-items: center;
		gap: 0.3rem;
		flex-shrink: 0;
	}

	.person-toggle .material-symbols {
		font-size: 1rem;
	}

	@media (max-width: 30rem) {
		.toggle-label {
			display: none;
		}
		.person-toggle {
			padding: 0.35rem 0.55rem;
		}
	}

	/* Empty-state card — same shape as /clubs, /routes, /runs. Card with
	   icon (or brand mark) + h3 + explainer + CTA. */
	.private-runs-note {
		display: flex;
		align-items: flex-start;
		gap: var(--space-xs);
		margin: 0 0 var(--space-md);
		font-size: 0.9rem;
		color: var(--color-text-secondary);
		line-height: 1.5;
	}
	.private-runs-note .material-symbols {
		font-size: 1.1rem;
		line-height: 1.4;
		color: var(--color-text-tertiary);
	}

	.load-more {
		text-align: center;
		padding: var(--space-xl);
	}

	/* Skeleton layout; the blocks are SkeletonBlock. */
	.skel-head {
		pointer-events: none;
	}

	.skel-info {
		display: flex;
		flex-direction: column;
		gap: 0.6rem;
		flex: 1;
		min-width: 0;
	}

	.section-loading {
		display: flex;
		flex-direction: column;
		gap: 0.6rem;
		padding: var(--space-lg) 0;
	}

	@media (max-width: 50rem) {
		.profile-head {
			gap: var(--space-md);
		}
		.avatar-xl {
			width: 4.5rem;
			height: 4.5rem;
			font-size: 1.6rem;
		}
		h1 {
			font-size: 1.4rem;
		}
		/* Under 8rem beside the avatar the name and counts take a line of their own. */
		.profile-info {
			flex-basis: 8rem;
		}
		.head-actions {
			margin-inline-start: 0;
			width: 100%;
		}
		.btn-follow {
			flex: 1;
			justify-content: center;
		}
	}
	.error-banner {
		display: flex;
		align-items: center;
		gap: var(--space-md);
		padding: var(--space-md) var(--space-lg);
		background: rgba(239, 68, 68, 0.08);
		border: 1px solid rgba(239, 68, 68, 0.3);
		border-radius: var(--radius-md);
		color: var(--color-text);
	}
	.error-banner > div {
		flex: 1;
		display: flex;
		flex-direction: column;
		gap: 0.15rem;
	}
	.error-detail {
		font-size: 0.78rem;
		color: var(--color-text-tertiary);
	}
	.error-banner .material-symbols {
		color: var(--color-danger-text);
		font-size: 1.4rem;
	}
</style>
