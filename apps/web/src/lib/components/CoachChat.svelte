<script lang="ts">
	import { withinChars } from '#lib/util/char_limit.ts';
	import { charLimit, refuseTooLong } from '#lib/util/char_limit.svelte.ts';
	import { localStore } from '#lib/core/browser_storage.ts';
	import { activeFormatLocale } from '#lib/format/time.ts';
	import ProUpsellLink from '#lib/components/ProUpsellLink.svelte';
	import { compareOrdinal } from '#lib/util/ordinal_compare.ts';
	import { onMount, onDestroy, tick } from 'svelte';
	import { MediaQuery } from 'svelte/reactivity';
	import { componentLifetime } from '#lib/core/component_lifetime.ts';
	import { renderCoachMarkdown } from '#lib/coach/markdown.ts';
	import type { RealtimeChannel } from '@supabase/supabase-js';
	import { currentSession, sessionAccessToken } from '#lib/core/session.ts';
	import { supabase } from '#lib/core/supabase.ts';
	import { AI_DISCLOSURE_ERROR } from '#lib/core/ai_disclosure.ts';
	import { payloadSha256Hex } from '#lib/util/payload_hash.ts';
	import { TABLES } from '#lib/core/schema.ts';
	import { fmtKm } from '#lib/format/units.svelte.ts';
	import ConfirmDialog from '#lib/components/ConfirmDialog.svelte';
	import AiTag from '#lib/components/AiTag.svelte';
	import ChipDropdown from '#lib/components/ChipDropdown.svelte';
	import { TIER_LIMITS } from '#lib/coach/types.ts';
	import {
		askedAfter,
		answerArrived,
		answeredInView,
		askedQuestionId,
		COACH_ANSWER_POLL_MS,
		COACH_ANSWER_WAIT_MS,
		COACH_TURN_ANSWERED,
		isCutQuestion,
		liveRowIndex,
		mayHaveSaved,
		overdueQuestion,
		repeatedTurnId,
		savedQuestionId,
		stillCut,
		turnInHand,
		type AskedTurn,
		type CutAnswer,
	} from '#lib/coach/coach_turn.ts';
	import { aiPlanEnabled } from '#lib/training/ai_plan_flag.ts';
	import { aiPlanEditEnabled } from '#lib/training/ai_plan_edit_flag.ts';
	import { coachEnabled } from '#lib/coach/coach_flag.ts';
	import { planEditHandoff } from '#lib/coach/plan_edit_link.ts';
	import CoachPlanEditCard from '#lib/components/CoachPlanEditCard.svelte';
	import CoachShareDialog from '#lib/components/CoachShareDialog.svelte';
	import { fetchCoachShareEnabled, fetchMyCoaches, type CoachAthleteLink } from '#lib/core/data.ts';
	import { currentSeason, pickCurrentPlan } from '#lib/training/plan_current.ts';
	import { todayISO } from '#lib/training/training.ts';
	import { dbError, thrownMessage } from '#lib/core/supabase_error.ts';
	import { chunk, FEED_FOLLOWEE_CHUNK } from '#lib/social/feed_merge.ts';
	import type { CoachMessageRole, CoachPlanScope } from '#lib/coach/types.ts';
	import { m as t } from '#lib/i18n/store.svelte.ts';
	import { motion } from '#lib/motion/motion.svelte.ts';
	import type { TrainingPlan } from '#lib/types.ts';
	import { handsFocus, handsFocusOnLeave } from '#lib/util/focus_handoff.ts';

	const COACH_MESSAGE_MAX = 600;

	interface Props {
		/// The plan the thread is kept under. With `planScope` 'season' it is
		/// the season's first plan.
		planId: string | null;
		/// What the Coach reads: this plan, the season from it, or no plan.
		planScope?: CoachPlanScope;
		/// Optional list of the user's plans for the in-strip plan
		/// switcher. When omitted the chip falls back to read-only.
		plans?: TrainingPlan[];
		/// Called with the next plan id ('' for "no plan", 'season' for
		/// "My season") when the
		/// strip's plan-select changes. The host owns the URL + reload
		/// dance — see /coach/+page.svelte. Omitted on embedded surfaces
		/// (e.g. /plans/[id] inline coach) where the plan is fixed.
		onPlanChange?: (next: string) => void;
	}
	let { planId, planScope = 'plan', plans = [], onPlanChange }: Props = $props();
	// The plans "My season" would send, offered only when something is
	// queued behind the current plan; one plan alone is the plan option.
	let seasonPlans = $derived(
		currentSeason(
			plans.filter((p) => p.status === 'active'),
			todayISO(),
		),
	);
	let hasPlan = $derived(planId != null);

	const RUN_LIMIT_OPTIONS = [10, 20, 50, 100];
	let runsLimit = $state(20);

	interface Msg {
		// `id` is null for the streaming-in-flight assistant bubble or
		// optimistic user bubbles before the meta event lands. Once the
		// server returns the row id, we stitch it in so bubble actions
		// (regenerate / edit / react) can anchor on it.
		id: string | null;
		role: CoachMessageRole;
		content: string;
		reaction?: 'up' | 'down' | null;
		created_at?: string;
	}

	/// The active conversation, whatever is on screen: a reply and a live row
	/// go here even while an archive is open (decisions § 3519).
	let messages = $state<Msg[]>([]);
	let archiveMessages = $state<Msg[]>([]);
	/// The question whose answer stopped. The server has it, so it is answered
	/// again, never sent again.
	let cut = $state<CutAnswer | null>(null);
	/// A question that may still turn out to be saved: the request failed with
	/// no word on it. Looked up before the same text is sent again.
	let unsure: { text: string; known: ReadonlySet<string> } | null = null;
	/// The last ask that got no clear end. The same ask again is a retry and
	/// goes under the same id, so the server answers it once (decisions § 3653).
	let unsettled: AskedTurn | null = null;
	/// Questions that did not go while the composer held something newer.
	let unsent = $state<string[]>([]);
	/// Plan-edit proposals render as a card under the reply that links one
	/// (decisions § 2230), behind the same fail-closed gate as the plan page.
	const planEditCards = coachEnabled() && aiPlanEditEnabled();
	/// Replies that arrived in this session: their card proposes at once. An
	/// older reply's card waits for a tap, so reopening a thread spends nothing.
	let freshReplies = $state<string[]>([]);
	/// Set to the coach's completed reply when a stream finishes, so a
	/// visually-hidden aria-live region announces it once (WCAG 4.1.3).
	let liveAnnouncement = $state('');
	/// True once `loadThread` has finished its fetch. Gates the empty-
	/// state primer so saved threads don't render the welcome / suggestion
	/// block for a frame on reload before the rows arrive.
	let threadLoaded = $state(false);
	let draft = $state('');
	let busy = $state(false);
	let error = $state<string | null>(null);
	let scrollEl: HTMLDivElement | null = $state(null);
	let composerEl: HTMLTextAreaElement | null = $state(null);
	let usageEl: HTMLDivElement | null = $state(null);
	let composerHeight = $state(0);
	// A chat column too narrow for the list beside it, or a window so short that
	// a log of its own would be a few lines tall: the page scrolls instead and the
	// composer stays at its foot. The styles below ask the same query.
	const pageScrolls = new MediaQuery('(max-width: 75rem), (max-height: 38rem)');
	let showArchiveConfirm = $state(false);
	let deleteArchiveAt = $state<string | null>(null);
	let viewingArchiveAt = $state<string | null>(null);
	// id of the user message currently being edited (if any). The bubble
	// renders an inline textarea instead of its content while set.
	let editingId = $state<string | null>(null);
	let editingDraft = $state('');

	interface ArchiveSummary {
		archived_at: string;
		title: string;
		message_count: number;
	}
	let archives = $state<ArchiveSummary[]>([]);

	function legacyStorageKey(userId: string, plan: string | null): string {
		return `coach_chat:${userId}:${plan ?? 'no_plan'}`;
	}

	function planFilter<T>(q: T): T {
		const builder = q as unknown as { eq: (k: string, v: string) => T; is: (k: string, v: null) => T };
		return planId ? builder.eq('plan_id', planId) : builder.is('plan_id', null);
	}

	function activeRows(userId: string) {
		return planFilter(
			supabase
				.from('coach_messages')
				.select('id, role, content, reaction, created_at')
				.eq('user_id', userId)
				.is('archived_at', null)
				.order('created_at', { ascending: true }),
		);
	}

	/// Null when the conversation could not be read.
	async function rereadThread(): Promise<Msg[] | null> {
		if (!cachedUserId) return null;
		try {
			const { data, error: err } = await activeRows(cachedUserId);
			if (err) throw dbError(err);
			return (data ?? []) as Msg[];
		} catch (e) {
			console.error('[coach] thread re-read failed', thrownMessage(e));
			return null;
		}
	}

	async function loadThread(userId: string): Promise<boolean> {
		const { data, error: err } = await activeRows(userId);
		if (err) {
			console.error('[coach] load thread failed', err);
			return false;
		}
		const rows = (data ?? []) as Msg[];
		if (rows.length > 0) {
			messages = rows;
			const last = rows[rows.length - 1];
			cut = overdueQuestion(last, Date.parse(last.created_at ?? ''), Date.now()) ?? cut;
			threadLoaded = true;
			return true;
		}
		// One-time migration from the previous localStorage build.
		try {
			const raw = localStore()?.getItem(legacyStorageKey(userId, planId)) ?? null;
			if (!raw) {
				threadLoaded = true;
				return true;
			}
			const parsed = JSON.parse(raw) as { messages?: Msg[] };
			// Only the user's own turns are migrated. Since migration
			// 20261122_001 (XSS audit H1) a client can only insert
			// role='user' rows — assistant rows are written exclusively by
			// the coach handler via service-role. The old localStorage
			// assistant replies are ephemeral; the durable value is the
			// user's questions, which carry the thread's meaning.
			const legacy = (parsed?.messages ?? []).filter(
				(m) => m && m.role === 'user' && typeof m.content === 'string',
			);
			if (legacy.length === 0) {
				localStore()?.removeItem(legacyStorageKey(userId, planId));
				threadLoaded = true;
				return true;
			}
			const { error: insertErr } = await supabase.from('coach_messages').insert(
				legacy.map((m) => ({
					user_id: userId,
					plan_id: planId,
					role: m.role,
					content: m.content,
				})),
			);
			if (!insertErr) {
				const ok = await loadThread(userId);
				localStore()?.removeItem(legacyStorageKey(userId, planId));
				return ok;
			}
			threadLoaded = true;
			return true;
		} catch (_) {
			threadLoaded = true;
			return true;
		}
	}

	async function archiveCurrentThread() {
		openingArchiveAt = null;
		showArchiveConfirm = false;
		if (!cachedUserId) return;
		const ts = new Date().toISOString();
		const { error: err } = await planFilter(
			supabase
				.from('coach_messages')
				.update({ archived_at: ts })
				.eq('user_id', cachedUserId)
				.is('archived_at', null),
		);
		if (err) {
			console.error('[coach] archive failed', err);
			error = t('coachChat.errorArchive');
			return;
		}
		messages = [];
		cut = null;
		unsure = null;
		unsettled = null;
		viewingArchiveAt = null;
		await loadArchives();
	}

	async function loadArchives() {
		if (!cachedUserId) return;
		const { data, error: err } = await planFilter(
			supabase
				.from('coach_messages')
				.select('archived_at, role, content, created_at')
				.eq('user_id', cachedUserId)
				.not('archived_at', 'is', null)
				.order('created_at', { ascending: true }),
		);
		if (err) {
			console.error('[coach] load archives failed', err);
			return;
		}
		const groups = new Map<string, { count: number; firstUser: string | null }>();
		for (const row of (data ?? []) as { archived_at: string; role: CoachMessageRole; content: string }[]) {
			const g = groups.get(row.archived_at) ?? { count: 0, firstUser: null };
			g.count += 1;
			if (g.firstUser == null && row.role === 'user') g.firstUser = row.content;
			groups.set(row.archived_at, g);
		}
		archives = [...groups.entries()]
			.map(([archived_at, g]) => ({
				archived_at,
				title: titleFromMessage(g.firstUser),
				message_count: g.count,
			}))
			.sort((a, b) => compareOrdinal(b.archived_at, a.archived_at));
	}

	function titleFromMessage(content: string | null): string {
		if (!content) return t('coachChat.untitled');
		const trimmed = content.replace(/\s+/g, ' ').trim();
		if (trimmed.length <= 48) return trimmed;
		return trimmed.slice(0, 47).trimEnd() + '…';
	}

	let activeThreadTitle = $derived.by(() => {
		const firstUser = messages.find((m) => m.role === 'user');
		if (firstUser) return titleFromMessage(firstUser.content);
		return openFailed ? t('coachChat.coach') : t('coachChat.newConversation');
	});

	/// The past chat being read. One the reader has left meanwhile never opens.
	let openingArchiveAt: string | null = null;

	async function viewArchive(archivedAt: string) {
		if (!cachedUserId) return;
		openingArchiveAt = archivedAt;
		error = null;
		const { data, error: err } = await planFilter(
			supabase
				.from('coach_messages')
				.select('id, role, content, reaction')
				.eq('user_id', cachedUserId)
				.eq('archived_at', archivedAt)
				.order('created_at', { ascending: true }),
		);
		if (openingArchiveAt !== archivedAt) return;
		if (err) {
			console.error('[coach] view archive failed', err);
			error = t('coachChat.errorLoadArchive');
			return;
		}
		archiveMessages = (data ?? []) as Msg[];
		viewingArchiveAt = archivedAt;
		leaveList();
		await scrollToBottom({ force: true });
	}

	/// Where the list sits above the chat it has done its job once a chat is
	/// chosen; the button that opened it takes the focus it held.
	function leaveList() {
		openingArchiveAt = null;
		if (!pageScrolls.current || !sidebarOpen) return;
		toggleEl?.focus({ preventScroll: true });
		sidebarOpen = false;
	}

	async function toggleList() {
		sidebarOpen = !sidebarOpen;
		if (!sidebarOpen || !pageScrolls.current) return;
		await tick();
		sidebarEl?.scrollIntoView({ block: 'start' });
	}

	async function backToActive() {
		leaveList();
		viewingArchiveAt = null;
		error = null;
		// The reply being streamed is written into the list a read would replace.
		if (cachedUserId && !busy) {
			messages = [];
			threadLoaded = false;
			signInUnread = false;
			openFailed = !(await loadThread(cachedUserId));
			if (!openFailed && !lifetime.aborted) subscribeToThread();
		}
		await scrollToBottom({ force: true });
	}

	function askDeleteArchive(archivedAt: string, ev: Event) {
		ev.stopPropagation();
		deleteArchiveAt = archivedAt;
	}

	async function confirmDeleteArchive() {
		const archivedAt = deleteArchiveAt;
		if (!archivedAt || !cachedUserId) return;
		const { error: err } = await planFilter(
			supabase
				.from('coach_messages')
				.delete()
				.eq('user_id', cachedUserId)
				.eq('archived_at', archivedAt),
		);
		if (err) {
			console.error('[coach] delete archive failed', err);
			error = t('coachChat.deleteArchiveFailed');
			deleteArchiveAt = null;
			return;
		}
		archives = archives.filter((a) => a.archived_at !== archivedAt);
		if (openingArchiveAt === archivedAt) openingArchiveAt = null;
		deleteArchiveAt = null;
		if (viewingArchiveAt === archivedAt) await backToActive();
	}

	function formatArchiveDate(iso: string): string {
		const d = new Date(iso);
		const now = new Date();
		const diffMs = now.getTime() - d.getTime();
		const diffDays = Math.floor(diffMs / (1000 * 60 * 60 * 24));
		if (diffDays === 0) return t('coachChat.today');
		if (diffDays < 7) return t('coachChat.daysAgo', { n: diffDays });
		return d.toLocaleDateString(activeFormatLocale(), { month: 'short', day: 'numeric', year: 'numeric' });
	}

	let lastCache = $state<{ read: number; create: number; in: number; out: number } | null>(null);

	// Pre-handshake placeholder. Real value lands on the SSE `meta`
	// event from the server. Free cap is the conservative seed so the
	// composer never flashes "10 of 10" on a free user's first paint.
	let tier = $state<'free' | 'pro' | null>(null);
	let dailyLimit = $state<number>(TIER_LIMITS.free.dailyLimit);
	let usedToday = $state(0);
	/// False until the day's count has been read or the server has given it:
	/// an unread count is not a full allowance (decisions § 3672).
	let usageKnown = $state(false);
	/// True once something authoritative has answered which tier this is —
	/// the `is_pro` RPC, or the server on a send. Until then `dailyLimit` is
	/// only the conservative seed above, so it must not be quoted as fact or
	/// used to take the composer away: the free cap is lower than a Pro
	/// runner's real usage, and a failed lookup would otherwise read as
	/// "you're out of messages, upgrade" to someone who already has.
	/// /api/coach re-checks the tier server-side, so nothing is granted here.
	let tierKnown = $state(false);
	let limitReached = $derived(tierKnown && usedToday >= dailyLimit);
	// The day's last question takes the composer away while focus is in it.
	$effect.pre(() => {
		if (limitReached) void handsFocusOnLeave([composerEl], '.limit-bar');
	});
	let remaining = $derived(Math.max(0, dailyLimit - usedToday));

	interface ContextSummary {
		planName: string | null;
		planWeeks: number | null;
		/// Null when the runs or the settings could not be read.
		runCount: number | null;
		hrZonesLoaded: boolean | null;
		weeklyGoalMetres: number | null;
		/// The plan read failed: the strip says so instead of "No plan".
		planReadFailed: boolean;
	}
	let contextSummary = $state<ContextSummary | null>(null);

	let cachedUserId = $state<string | null>(null);

	// Share with coach (issue #1215 Phase 3): offered on an answer only while
	// the server gate is open and the runner has an active coach. Both reads
	// fail closed to "not offered"; neither blocks the chat.
	let shareCoaches = $state<CoachAthleteLink[]>([]);
	let shareTarget = $state<{ id: string; content: string } | null>(null);
	async function loadShareCoaches() {
		try {
			const [enabled, coaches] = await Promise.all([fetchCoachShareEnabled(), fetchMyCoaches()]);
			shareCoaches = enabled ? coaches : [];
		} catch (e) {
			console.error('[coach] share-with-coach lookup failed', thrownMessage(e));
		}
	}

	const lifetime = componentLifetime();
	/// The conversation was not read, so a blank one would say there is none, and
	/// a message sent now would go to the Coach without what came before it
	/// (decisions § 3486, § 3506). Stays up until a read lands.
	let openFailed = $state(false);
	/// It was the sign-in that could not be read, not the conversation.
	let signInUnread = $state(false);
	let reopening = $state(false);

	/// False when there is nobody to open a chat for, no telling who, or their
	/// conversation could not be read.
	async function readChat(): Promise<boolean> {
		let session: Awaited<ReturnType<typeof currentSession>>;
		try {
			session = await currentSession();
		} catch (e) {
			console.error('[coach] session read failed', thrownMessage(e));
			signInUnread = true;
			openFailed = true;
			return false;
		}
		signInUnread = false;
		if (!session) {
			openFailed = false;
			return false;
		}
		cachedUserId = session.user.id;
		void loadShareCoaches();
		openFailed = !(await loadThread(session.user.id));
		await loadArchives();
		const [, proRes] = await Promise.all([
			loadUsage(session.user.id),
			supabase.rpc('is_pro', undefined, { get: true }),
		]);
		if (proRes.error) {
			// A failed lookup is not evidence of a free account. Treating it
			// as one downgraded the badge to Free and, because the seeded
			// free cap sits below a Pro runner's real usage, swapped their
			// composer for an upgrade prompt over a transient blip.
			console.warn('[coach] tier lookup failed', proRes.error);
		} else {
			tier = proRes.data === true ? 'pro' : 'free';
			dailyLimit = TIER_LIMITS[tier].dailyLimit;
			tierKnown = true;
		}

		await loadContextSummary(session.user.id);
		return !openFailed;
	}

	async function loadUsage(userId: string) {
		const { data, error: err } = await supabase.rpc('get_coach_usage', { p_user_id: userId }, { get: true });
		if (err || typeof data !== 'number') {
			console.warn('[coach] usage read failed', err);
			return;
		}
		usedToday = data;
		usageKnown = true;
	}

	onMount(async () => {
		if (!(await readChat())) return;
		// Closed while loading: onDestroy has already run, so a channel opened
		// now would outlive the chat.
		if (lifetime.aborted) return;
		subscribeToThread();
		await scrollToBottom({ force: true });
	});

	async function reopenChat() {
		// The reply being streamed is written into the list a read would replace.
		if (busy || reopening) return;
		reopening = true;
		try {
			if (!(await readChat()) || lifetime.aborted) return;
			subscribeToThread();
			await scrollToBottom({ force: true });
		} finally {
			reopening = false;
		}
	}

	$effect(() => {
		const _ = runsLimit;
		if (cachedUserId) loadContextSummary(cachedUserId);
	});

	async function loadContextSummary(userId: string) {
		let planName: string | null = null;
		let planWeeks: number | null = null;
		let planReadFailed = false;
		try {
			let plan: { id: string; name: string } | null = null;
			if (planScope === 'season') {
				const ids = seasonPlans.map((p) => p.id);
				planName = t('coachChat.mySeason');
				const pages = await Promise.all(
					chunk(ids, FEED_FOLLOWEE_CHUNK).map((part) =>
						supabase
							.from('plan_weeks')
							.select('id', { count: 'exact', head: true })
							.in('plan_id', part)
					)
				);
				const failed = pages.find((p) => p.error != null);
				if (failed?.error) throw dbError(failed.error);
				planWeeks = pages.reduce((n, p) => n + (p.count ?? 0), 0);
			} else if (planScope === 'none') {
				plan = null;
			} else if (planId) {
				const { data, error: err } = await supabase
					.from('training_plans')
					.select('id, name')
					.eq('id', planId)
					.maybeSingle();
				if (err) throw dbError(err);
				plan = data;
			} else {
				const { data, error: err } = await supabase
					.from('training_plans')
					.select('id, name, start_date, end_date')
					.eq('user_id', userId)
					.eq('status', 'active')
					.eq('is_template', false);
				if (err) throw dbError(err);
				const picked = pickCurrentPlan(data ?? [], todayISO());
				plan = picked.current ?? picked.upcoming;
			}
			if (plan) {
				planName = plan.name;
				const { count } = await supabase
					.from('plan_weeks')
					.select('id', { count: 'exact', head: true })
					.eq('plan_id', plan.id);
				planWeeks = count ?? null;
			}
		} catch (e) {
			console.error('[coach] plan context read failed', { message: thrownMessage(e) });
			planReadFailed = true;
		}

		const runs = await supabase
			.from(TABLES.runs)
			.select('id', { count: 'exact', head: true })
			.eq('user_id', userId);
		if (runs.error) console.warn('[coach] run count failed', runs.error);
		const runCount = runs.error ? null : Math.min(runs.count ?? 0, runsLimit);

		let hrZonesLoaded: boolean | null = null;
		let weeklyGoalMetres: number | null = null;
		const { data: row, error: settingsErr } = await supabase
			.from('user_settings')
			.select('prefs')
			.eq('user_id', userId)
			.maybeSingle();
		if (settingsErr) {
			console.warn('[coach] settings read failed', settingsErr);
		} else {
			const prefs = (row?.prefs ?? {}) as Record<string, unknown>;
			const zones = prefs.hr_zones as Record<string, number> | undefined;
			hrZonesLoaded =
				!!zones && [zones.z1, zones.z2, zones.z3, zones.z4, zones.z5].every((z) => typeof z === 'number' && z > 0);
			const goal = prefs.weekly_mileage_goal_m;
			if (typeof goal === 'number' && goal > 0) weeklyGoalMetres = goal;
		}

		contextSummary = { planName, planWeeks, runCount, hrZonesLoaded, weeklyGoalMetres, planReadFailed };
	}

	// With the AI plan assistant live, a plan request gets a chip of its own:
	// the coach answers it with a link into the assistant (system_prompt.ts
	// planHandoffAddendum). It takes the slot of the most generic question in
	// each set, so the primer stays at four.
	const planChips = aiPlanEnabled();
	let suggestions = $derived(
		contextSummary?.runCount === 0
			? planChips
				? [
						t('coachChat.suggestBuildPlanFirst5k'),
						t('coachChat.suggestNewFirstRun'),
						t('coachChat.suggestNewFirstFeel'),
						t('coachChat.suggestNewWalkRun')
					]
				: [
						t('coachChat.suggestNewFirstRun'),
						t('coachChat.suggestNewFirstFeel'),
						t('coachChat.suggestNewHowOften'),
						t('coachChat.suggestNewWalkRun')
					]
			: hasPlan
				? [
						t('coachChat.suggestPlanRestDay'),
						t('coachChat.suggestPlanGoalTime'),
						planChips ? t('coachChat.suggestBuildPlanNextRace') : t('coachChat.suggestPlanLongRun'),
						t('coachChat.suggestPlanTodayWorkout')
					]
				: planChips
					? [
							t('coachChat.suggestBuildPlanHalf'),
							t('coachChat.suggestNoPlanLastRun'),
							t('coachChat.suggestNoPlanEasyPace'),
							t('coachChat.suggestNoPlanWeekOff')
						]
					: [
							t('coachChat.suggestNoPlanLastRun'),
							t('coachChat.suggestNoPlanEasyPace'),
							t('coachChat.suggestNoPlanWeekOff'),
							t('coachChat.suggestNoPlanTempo')
						]
	);

	// Markdown rendering hoisted to #lib/coach/markdown so the DOMPurify
	// hook registers exactly once at module load.
	const renderMarkdown = renderCoachMarkdown;

	// ─────────────────────── Send / regenerate / edit ───────────────────────

	type CoachMode = 'send' | 'regenerate' | 'edit';

	async function send() {
		const text = draft.trim();
		if (!text || busy || openFailed || refuseTooLong([text, COACH_MESSAGE_MAX])) return;
		draft = '';
		await ask(text);
	}

	async function ask(text: string) {
		openingArchiveAt = null;
		if (unsure?.text === text && !(await wasNotSaved(unsure))) return;
		if (isCutQuestion(messages, cut, text)) {
			await retryAnswer(text);
			return;
		}
		await runTurn({ mode: 'send', userText: text });
	}

	/// True when the question can be sent again. When the server turns out to
	/// have it, its answer is asked for instead.
	async function wasNotSaved(q: { text: string; known: ReadonlySet<string> }): Promise<boolean> {
		const here = shownIds();
		busy = true;
		error = null;
		const rows = await rereadThread();
		busy = false;
		if (!rows) {
			error = t('coachChat.errorTransport');
			giveBack(q.text);
			return false;
		}
		unsure = null;
		const saved = savedQuestionId(rows, q.known, q.text);
		if (!saved) return true;
		adoptRows(rows, here);
		const turnId = unsettled?.text === q.text ? unsettled.turnId : null;
		cut = { questionId: saved, partial: '', turnId };
		if (stillCut(messages, cut)) await runTurn({ mode: 'regenerate', turnId });
		else unsettled = null;
		return false;
	}

	async function retryUnsent(text: string) {
		if (busy || openFailed) return;
		unsent = unsent.filter((u) => u !== text);
		await ask(text);
	}

	/// Asks for the answer that stopped. The conversation is read first: the
	/// server may have finished it after the connection dropped. `typed` is the
	/// question when it was typed again: with the first one gone, it is sent.
	async function retryAnswer(typed: string | null = null) {
		const stopped = cut;
		if (busy || openFailed || !stopped) return;
		const here = shownIds();
		busy = true;
		error = null;
		const rows = await rereadThread();
		busy = false;
		if (!rows) {
			error = t('coachChat.errorTransport');
			if (typed != null) giveBack(typed);
			return;
		}
		if (!rows.some((r) => r.id === stopped.questionId)) {
			if (typed != null) {
				adoptRows(rows, here);
				cut = null;
				unsettled = null;
				await runTurn({ mode: 'send', userText: typed });
				return;
			}
			error = t('coachChat.errorStaleThread');
			return;
		}
		adoptRows(rows, here);
		if (!stillCut(messages, stopped)) {
			unsettled = null;
			if (typed != null && askedAfter(messages, stopped.questionId)) giveBack(typed);
			return;
		}
		const last = messages[messages.length - 1];
		if (last.role === 'assistant' && last.id) await regenerate(last.id, stopped.turnId);
		else await runTurn({ mode: 'regenerate', turnId: stopped.turnId });
	}

	function shownIds(): Set<string> {
		return new Set(messages.flatMap((m) => (m.id ? [m.id] : [])));
	}

	/// Takes the server's account of the conversation, keeping what arrived
	/// live while it was being read. `known` is what was here before.
	function adoptRows(rows: Msg[], known: ReadonlySet<string>) {
		const read = new Set(rows.map((r) => r.id));
		messages = [
			...rows,
			...messages.filter((m) => m.id != null && !known.has(m.id) && !read.has(m.id)),
		];
	}

	/// Back in the composer, unless something newer is there: then it waits
	/// above it.
	function giveBack(text: string) {
		const typed = draft.trim();
		if (!typed) {
			draft = text;
			void tick().then(autoGrowComposer);
		} else if (typed !== text && !unsent.includes(text)) {
			unsent = [...unsent, text];
		}
	}

	async function regenerate(assistantId: string, turnId: string | null = null) {
		if (busy) return;
		const idx = messages.findIndex((m) => m.id === assistantId);
		if (idx === -1) return;
		// Lop off the assistant bubble and any trailing messages locally;
		// the server will mirror this with a delete and re-stream.
		await runTurn({ mode: 'regenerate', anchorId: assistantId, keep: messages.slice(0, idx), turnId });
	}

	function startEdit(userId: string, currentContent: string) {
		editingId = userId;
		editingDraft = currentContent;
	}

	function cancelEdit() {
		editingId = null;
		editingDraft = '';
	}

	async function commitEdit() {
		const newText = editingDraft.trim();
		const id = editingId;
		if (!id || !newText || busy || refuseTooLong([newText, COACH_MESSAGE_MAX])) return;
		const idx = messages.findIndex((m) => m.id === id);
		if (idx === -1) return;
		// Replace this user message + drop everything after, mirroring
		// the server's truncate-and-rerun.
		editingId = null;
		editingDraft = '';
		await runTurn({ mode: 'edit', userText: newText, anchorId: id, keep: messages.slice(0, idx) });
	}

	/// The reply streams for a while, so focus does not wait for it.
	function resendEdit() {
		void commitEdit();
	}

	interface Turn {
		mode: CoachMode;
		turnId: string;
		text: string | null;
		anchorId: string | null;
		/// The conversation as it was, for a turn the server refused.
		before: Msg[];
		known: ReadonlySet<string>;
		replyIdx: number;
		started: boolean;
		done: boolean;
		/// The server has answered this id, so a retry needs another.
		answered: boolean;
	}

	function retryId(turn: Turn): string | null {
		return turn.answered ? null : turn.turnId;
	}

	/// The server stored nothing, so the conversation is as it was.
	function withdrawTurn(turn: Turn) {
		messages = [...turn.before, ...messages.slice(turn.replyIdx + 1)];
		if (turn.text == null) {
			const last = turn.before[turn.before.length - 1];
			if (last?.role === 'user' && last.id) cut = { questionId: last.id, partial: '', turnId: retryId(turn) };
			return;
		}
		returnText(turn, turn.text);
	}

	function returnText(turn: Turn, text: string) {
		if (turn.mode === 'edit' && editingId == null && messages.some((m) => m.id === turn.anchorId)) {
			editingId = turn.anchorId;
			editingDraft = text;
		} else {
			giveBack(text);
		}
	}

	/// The request failed without saying whether the question was stored, so the
	/// server is asked before it is offered to be sent again.
	async function recoverTurn(turn: Turn) {
		const rows = await rereadThread();
		const bubble = messages[turn.replyIdx - 1];
		const live = turn.text != null && bubble?.role === 'user' ? bubble.id : null;
		if (!rows) {
			if (live) {
				messages = messages.filter((_, i) => i !== turn.replyIdx);
				cut = { questionId: live, partial: '', turnId: retryId(turn) };
				return;
			}
			if (turn.text != null) unsure = { text: turn.text, known: turn.known };
			withdrawTurn(turn);
			return;
		}
		const saved = live ?? (turn.text != null ? savedQuestionId(rows, turn.known, turn.text) : null);
		adoptRows(rows, turn.known);
		if (turn.answered) cut = null;
		if (answerArrived(rows, turn.known)) unsettled = null;
		if (turn.text != null && !saved) {
			unsure = { text: turn.text, known: turn.known };
			returnText(turn, turn.text);
			return;
		}
		if (saved) {
			error = null;
			cut = { questionId: saved, partial: '', turnId: retryId(turn) };
			return;
		}
		const last = messages[messages.length - 1];
		if (last?.role === 'user' && last.id) cut = { questionId: last.id, partial: '', turnId: retryId(turn) };
	}

	/// Another request has this question, so its answer is on its way and is
	/// waited for. A retry is offered once it is overdue.
	async function awaitAnswer(turn: Turn) {
		const until = Date.now() + COACH_ANSWER_WAIT_MS;
		while (!lifetime.aborted) {
			const rows = await rereadThread();
			if ((rows && answerArrived(rows, turn.known)) || Date.now() >= until) return;
			await new Promise((resolve) => setTimeout(resolve, COACH_ANSWER_POLL_MS));
		}
	}

	/// A stream that closed. One that did not finish leaves the question where
	/// the server has it, or gives it back when the server does not.
	async function settleStream(turn: Turn) {
		const reply = messages[turn.replyIdx]?.content ?? '';
		if (turn.done && reply) {
			unsettled = null;
			return;
		}
		if (!turn.started) {
			error = t('coachChat.errorTransport');
			await recoverTurn(turn);
			return;
		}
		const question = messages[turn.replyIdx - 1];
		if (!reply) messages = messages.filter((_, i) => i !== turn.replyIdx);
		if (question?.role === 'user' && question.id) {
			cut = { questionId: question.id, partial: reply, turnId: turn.turnId };
			return;
		}
		error = t('coachChat.errorStreamFailed');
		if (!reply && turn.text != null) {
			messages = messages.filter((_, i) => i !== turn.replyIdx - 1);
			giveBack(turn.text);
		}
	}

	async function runTurn(opts: {
		mode: CoachMode;
		userText?: string;
		anchorId?: string;
		keep?: Msg[];
		turnId?: string | null;
	}) {
		openingArchiveAt = null;
		busy = true;
		error = null;

		const before = messages;
		// The empty assistant bubble is what streamed tokens flow into.
		messages = [
			...(opts.keep ?? before),
			...(opts.userText ? [{ id: null, role: 'user' as const, content: opts.userText }] : []),
			{ id: null, role: 'assistant', content: '' },
		];
		const assistantIdx = messages.length - 1;
		const text = opts.userText ?? null;
		const ask = {
			text,
			anchorId: opts.anchorId ?? null,
			questionId: askedQuestionId(opts.keep ?? before, text),
			planId,
		};
		const turn: Turn = {
			mode: opts.mode,
			turnId: opts.turnId ?? repeatedTurnId(unsettled, ask) ?? crypto.randomUUID(),
			text,
			anchorId: ask.anchorId,
			before,
			known: new Set(before.flatMap((m) => (m.id ? [m.id] : []))),
			replyIdx: assistantIdx,
			started: false,
			done: false,
			answered: false,
		};
		unsettled = { ...ask, turnId: turn.turnId };
		await scrollToBottom({ force: true });

		try {
			// Snapshot the session token, then post. On 401 we refresh
			// once and replay; mid-session JWT expiry is the only
			// expected source of 401 here (handler.ts logs a tagged
			// error server-side either way). Audit/coach May 2026
			// Medium #10.
			async function postCoach(token: string): Promise<Response> {
				const payloadMessages = messages.slice(0, assistantIdx).map((m) => ({
					role: m.role,
					content: m.content,
				}));
				const body = JSON.stringify({
					messages: payloadMessages,
					plan_id: planId,
					plan_scope: planScope,
					recent_runs_limit: runsLimit,
					today: todayISO(),
					mode: opts.mode,
					anchor_message_id: opts.anchorId ?? null,
					turn_id: turn.turnId,
				});
				return fetch('/api/coach', {
					method: 'POST',
					headers: {
						'content-type': 'application/json',
						'X-Supabase-Authorization': `Bearer ${token}`,
						// CloudFront's Lambda OAC can't hash the body itself — the
						// client supplies the sigv4 payload hash or the Function URL
						// 403s (#590).
						'x-amz-content-sha256': await payloadSha256Hex(body),
					},
					body,
				});
			}

			const token = await sessionAccessToken();
			if (!token) {
				error = t('coachChat.errorSignInFirst');
				withdrawTurn(turn);
				return;
			}

			let res = await postCoach(token);

			if (res.status === 401) {
				// Stale JWT — refresh once + replay. If refresh itself
				// fails the second 401 falls through to the error branch
				// below with the standard "Please sign in" copy.
				let refreshed: string | null = null;
				try {
					refreshed = (await supabase.auth.refreshSession()).data.session?.access_token ?? token;
				} catch (_) {
					/* fall through to the error branch */
				}
				// Outside the catch: a replay that drops is not a refusal.
				if (refreshed) res = await postCoach(refreshed);
			}

			const ct = res.headers.get('content-type') ?? '';
			if (!res.ok || !ct.includes('event-stream')) {
				const j = await res.json().catch(() => ({}));
				if (turnInHand(res.status, j.code)) {
					turn.answered = j.code === COACH_TURN_ANSWERED;
					if (turn.answered) unsettled = null;
					else await awaitAnswer(turn);
					error = t('coachChat.errorUnavailable');
					await recoverTurn(turn);
					const seen = turn.answered
						? answeredInView(messages, turn.known, turn.text)
						: answerArrived(messages, turn.known);
					if (seen) error = null;
					return;
				}
				// Every status maps to catalogue copy: the server's `error` /
				// `message` fields are English and are for logs, not readers.
				if (res.status === 401) {
					error = t('coachChat.errorSessionExpired');
				} else if (res.status === 403 && j.code === AI_DISCLOSURE_ERROR) {
					error = t('coachChat.errorConsentRequired');
				} else if (res.status === 404) {
					error = t('coachChat.errorServerEndpoint');
				} else if (res.status === 409) {
					// The server refused a regenerate/edit it couldn't
					// truncate because our view of the thread is stale
					// (handler.ts fail-closed anchor-miss, issue #406).
					// Reload so the conversation re-syncs before retrying.
					error = t('coachChat.errorStaleThread');
				} else if (res.status === 429) {
					usedToday = j.used ?? dailyLimit;
					usageKnown = true;
					if (typeof j.tier === 'string') {
						tier = j.tier;
						tierKnown = true;
					}
					if (typeof j.limit === 'number') dailyLimit = j.limit;
					error = t('coachChat.errorDailyLimit', { count: dailyLimit });
				} else {
					error = res.status >= 500 ? t('coachChat.errorUnavailable') : t('coachChat.errorGeneric', { status: res.status });
				}
				if (mayHaveSaved(res.status)) await recoverTurn(turn);
				else withdrawTurn(turn);
				return;
			}

			usedToday++;
			await readSse(res, turn);
			await settleStream(turn);
			if (!usageKnown && cachedUserId) await loadUsage(cachedUserId);
		} catch (e) {
			// Transport-layer failure (DNS, TLS, abort). Map to a
			// user-actionable string; full detail goes to console for
			// triage. Audit/coach May 2026 Low #16.
			console.error('[coach] transport error', e);
			if (turn.started) {
				await settleStream(turn);
			} else {
				error = t('coachChat.errorTransport');
				await recoverTurn(turn);
			}
		} finally {
			busy = false;
			// The composer's prompt and the reply's buttons change height here.
			if (viewingArchiveAt == null) void scrollToBottom();
			await loadArchives();
		}
	}

	async function readSse(res: Response, turn: Turn) {
		if (!res.body) return;
		const reader = res.body.getReader();
		const decoder = new TextDecoder();
		let buffer = '';
		while (true) {
			const { value, done } = await reader.read();
			if (done) break;
			buffer += decoder.decode(value, { stream: true });
			let breakIdx: number;
			while ((breakIdx = buffer.indexOf('\n\n')) !== -1) {
				const eventBlock = buffer.slice(0, breakIdx);
				buffer = buffer.slice(breakIdx + 2);
				handleSseEvent(eventBlock, turn);
			}
		}
	}

	/// The row for a bubble may have arrived live first, as a message of its own.
	function claimRow(at: number, id: string) {
		messages = messages
			.map((m, i) => (i === at ? { ...m, id } : m))
			.filter((m, i) => i <= at || m.id !== id);
	}

	function handleSseEvent(block: string, turn: Turn) {
		const assistantIdx = turn.replyIdx;
		const lines = block.split('\n');
		let event = 'message';
		let data = '';
		for (const line of lines) {
			if (line.startsWith('event:')) event = line.slice(6).trim();
			else if (line.startsWith('data:')) data += line.slice(5).trim();
		}
		if (!data) return;
		let parsed: Record<string, unknown> = {};
		try {
			parsed = JSON.parse(data);
		} catch {
			return;
		}
		if (event === 'meta') {
			turn.started = true;
			const userMessageId = parsed.user_message_id as string | null;
			if (userMessageId) {
				// Stitch the new user-message id onto the most recent
				// non-id'd user bubble (assistant precedes it in messages
				// because we pushed it last).
				const userIdx = assistantIdx - 1;
				const m = messages[userIdx];
				if (m && m.role === 'user' && !m.id) {
					claimRow(userIdx, userMessageId);
				}
			}
			if (typeof parsed.tier === 'string') {
				tier = parsed.tier as 'free' | 'pro';
				tierKnown = true;
			}
			const limits = parsed.limits as { daily_limit: number } | undefined;
			if (limits && typeof limits.daily_limit === 'number') dailyLimit = limits.daily_limit;
		} else if (event === 'token') {
			const text = (parsed.text as string) ?? '';
			const cur = messages[assistantIdx];
			if (cur) {
				messages[assistantIdx] = { ...cur, content: cur.content + text };
			}
			if (viewingArchiveAt == null) scrollToBottom();
		} else if (event === 'done') {
			turn.done = true;
			const id = parsed.assistant_message_id as string | null;
			if (id) {
				if (messages[assistantIdx]) claimRow(assistantIdx, id);
				freshReplies = [...freshReplies, id];
			}
			// Announce the completed reply to assistive tech exactly once
			// (WCAG 4.1.3), via the visually-hidden polite region — not
			// the streaming log, which would interrupt per token.
			liveAnnouncement = messages[assistantIdx]?.content ?? '';
			const cache = parsed.cache as Record<string, number> | undefined;
			if (cache) {
				lastCache = {
					read: cache.cache_read_input_tokens ?? 0,
					create: cache.cache_creation_input_tokens ?? 0,
					in: cache.input_tokens ?? 0,
					out: cache.output_tokens ?? 0,
				};
			}
		} else if (event === 'error') {
			// The event's own text is never shown (§ 2509): settleStream says
			// what happened, in catalogue copy.
			// The server refunds the cap slot (refund_coach_usage_slot) when a
			// stream fails before any token is produced, but that corrected
			// count only reaches us on this `error` event — never via `done`.
			// Roll back the optimistic usedToday++ when no tokens streamed, so
			// a transient provider failure can't falsely lock the composer for
			// the rest of the session. (A page reload re-syncs the true count
			// regardless; a partial reply keeps the slot, matching the server.)
			if (!messages[assistantIdx]?.content) {
				usedToday = Math.max(0, usedToday - 1);
			}
		}
	}

	// ─────────────────────── Bubble actions ───────────────────────

	async function copyMessage(content: string) {
		try {
			await navigator.clipboard.writeText(content);
		} catch (e) {
			console.error('[coach] copy failed', e);
		}
	}

	async function reactTo(messageId: string, reaction: 'up' | 'down') {
		const idx = messages.findIndex((m) => m.id === messageId);
		if (idx === -1) return;
		const cur = messages[idx];
		// Toggle off if pressing the same reaction; otherwise set the new one.
		const next: 'up' | 'down' | null = cur.reaction === reaction ? null : reaction;
		messages[idx] = { ...cur, reaction: next };
		const { error: err } = await supabase
			.from('coach_messages')
			.update({ reaction: next })
			.eq('id', messageId);
		if (err) {
			console.error('[coach] react failed', err);
			messages[idx] = cur; // rollback
		}
	}

	// ─────────────────────── Composer helpers ───────────────────────

	// Stick-to-bottom: new content follows the reader down only while they
	// are already at the bottom. Scrolling up releases it, so a streaming
	// reply can be read from its start; reaching the bottom again, the jump
	// button, or the runner's own turn (`force`) re-engages it. Only an
	// upward move releases, so our own scroll-down — and a smooth one still
	// in flight — can never switch it off.
	const STICK_THRESHOLD_PX = 48;
	let stickToBottom = true;
	let lastScrollTop = 0;
	let hasUnseen = $state(false);

	// On a page that scrolls as one the composer covers what is under it, so the
	// end of the chat is where the usage line meets the foot of the screen.
	function belowFold(log: HTMLDivElement): number {
		if (!pageScrolls.current) return log.scrollHeight - log.scrollTop - log.clientHeight;
		return usageEl ? usageEl.getBoundingClientRect().top - window.innerHeight : 0;
	}

	function onScroll() {
		if (!scrollEl) return;
		const top = pageScrolls.current ? window.scrollY : scrollEl.scrollTop;
		if (belowFold(scrollEl) <= STICK_THRESHOLD_PX) {
			stickToBottom = true;
			hasUnseen = false;
		} else if (top < lastScrollTop) {
			stickToBottom = false;
		}
		lastScrollTop = top;
	}

	async function scrollToBottom(opts: { force?: boolean; smooth?: boolean } = {}) {
		if (opts.force) {
			stickToBottom = true;
			hasUnseen = false;
		}
		await tick();
		if (!scrollEl) return;
		if (!stickToBottom) {
			hasUnseen = true;
			return;
		}
		const behavior = opts.smooth && !motion.reduced ? 'smooth' : 'auto';
		if (pageScrolls.current) {
			if (shown.length > 0) window.scrollBy({ top: Math.max(belowFold(scrollEl), 0), behavior });
			return;
		}
		scrollEl.scrollTo({ top: scrollEl.scrollHeight, behavior });
	}

	function jumpToLatest() {
		scrollToBottom({ force: true, smooth: true });
	}

	const COMPOSER_MAX_PX = 160;

	let composerWidth = $state(0);
	const composerPrompt = $derived(busy ? t('coachChat.composerBusy') : t('coachChat.composerIdle'));
	/// The composer is one line until the runner types, so a longer prompt is cut.
	const promptFits = $derived.by(() => {
		const pen = composerEl && composerWidth && document.createElement('canvas').getContext('2d');
		if (!composerEl || !pen) return false;
		const style = getComputedStyle(composerEl);
		pen.font = style.font;
		return pen.measureText(composerPrompt).width < composerWidth - parseFloat(style.paddingLeft) - parseFloat(style.paddingRight);
	});

	function autoGrowComposer() {
		if (!composerEl) return;
		composerEl.style.height = 'auto';
		composerEl.style.height = `${Math.min(composerEl.scrollHeight, COMPOSER_MAX_PX)}px`;
	}

	function onComposerKeydown(e: KeyboardEvent) {
		if (e.key === 'Enter' && !e.shiftKey && !e.isComposing) {
			e.preventDefault();
			send();
		}
	}

	$effect(() => {
		if (draft === '') {
			tick().then(() => {
				if (composerEl) composerEl.style.height = '';
			});
		}
	});

	function use(s: string) {
		draft = s;
		tick().then(autoGrowComposer);
	}

	// Sidebar collapses by default — most conversations are single-thread
	// and the chat surface is the priority. Toggle persists through the
	// session via state, not localStorage (per-session is enough).
	let sidebarOpen = $state(false);
	let sidebarEl: HTMLElement | null = $state(null);
	let toggleEl: HTMLButtonElement | null = $state(null);

	// True when this tab is *itself* mid-request (busy) OR when the
	// persisted thread ends in a user message with no assistant follow-up.
	// The second case happens when the runner reloads mid-stream — the
	// in-flight server request is still running and will write the
	// assistant row when it completes; until then we show the typing
	// indicator and let the realtime subscription pick the reply up.
	let awaitingAssistant = $derived.by(() => {
		if (viewingArchiveAt != null) return false;
		if (busy) return true;
		const last = messages[messages.length - 1];
		return last?.role === 'user' && last.id != null && !answerCut;
	});
	let answerCut = $derived(!busy && stillCut(messages, cut));
	let shown = $derived(viewingArchiveAt == null ? messages : archiveMessages);
	/// A reply on its way would be stored in the conversation after this one.
	let newChatHeld = $derived(viewingArchiveAt == null && (busy || messages.length === 0));

	function newChat() {
		if (newChatHeld) return;
		if (viewingArchiveAt) void backToActive();
		else showArchiveConfirm = true;
	}

	// Realtime subscription — fires when a row is inserted into
	// coach_messages for the active thread (RLS scopes to the caller).
	// Cleared on unmount so we don't leak channels across navigations.
	let realtimeChannel: RealtimeChannel | null = null;

	function subscribeToThread() {
		if (!cachedUserId || realtimeChannel) return;
		// supabase.channel() hands back an existing channel on the same topic,
		// and the previous mount's channel stays listed until the server acks
		// its leave. A remount inside that window (the plan picker navigates)
		// got the joined channel and `.on()` threw, crashing the page. One
		// topic per mount never meets a channel still leaving.
		const channel = supabase
			.channel(`coach_messages:${cachedUserId}:${planId ?? 'no_plan'}:${crypto.randomUUID()}`)
			.on(
				'postgres_changes',
				{
					event: 'INSERT',
					schema: 'public',
					table: 'coach_messages',
					filter: `user_id=eq.${cachedUserId}`,
				},
				(payload: { new: Record<string, unknown> }) => {
					const row = payload.new as {
						id: string;
						role: CoachMessageRole;
						content: string;
						reaction: 'up' | 'down' | null;
						plan_id: string | null;
						archived_at: string | null;
					};
					// Filter to the active thread for the current plan-scope.
					if (row.archived_at != null) return;
					// The read that failed brings this row too, with the rest.
					if (openFailed) return;
					const expectedPlan = planId ?? null;
					if ((row.plan_id ?? null) !== expectedPlan) return;
					// The question that failed was saved after all.
					if (!busy && row.role === 'user' && row.content === unsure?.text && !unsure.known.has(row.id)) {
						const text = unsure.text;
						unsure = null;
						error = null;
						if (draft.trim() === text) draft = '';
						unsent = unsent.filter((u) => u !== text);
					}
					// A question asked after this one is a new one, whatever it says.
					if (row.role === 'assistant') unsettled = null;
					const at = liveRowIndex(messages, row);
					if (at !== -1) {
						const m = messages[at];
						// Tokens still on their way would be added after the full text.
						if (m.id == null) messages[at] = { ...m, id: row.id, content: busy ? m.content : row.content };
						return;
					}
					messages = [
						...messages,
						{ id: row.id, role: row.role, content: row.content, reaction: row.reaction },
					];
					if (viewingArchiveAt == null) scrollToBottom();
				},
			)
			.subscribe();
		realtimeChannel = channel;
	}

	onDestroy(() => {
		if (realtimeChannel) {
			void supabase.removeChannel(realtimeChannel);
			realtimeChannel = null;
		}
	});
</script>

<svelte:window onscroll={() => pageScrolls.current && onScroll()} />

<div class="shell" style:--composer-height="{composerHeight}px">
	<aside
		bind:this={sidebarEl}
		class={['sidebar', { collapsed: !sidebarOpen }]}
		aria-hidden={!sidebarOpen}
		inert={!sidebarOpen}
	>
		<div class="sidebar-header">
			<button
				type="button"
				class="header-btn primary-btn"
				onclick={newChat}
				aria-disabled={newChatHeld}
				title={t('coachChat.newChatTitle')}
			>
				<span class="material-symbols">add</span>
				{t('coachChat.newChat')}
			</button>
		</div>

		<nav class="thread-list" aria-label={t('coachChat.conversations')}>
			<button
				type="button"
				class={['thread-row', { active: viewingArchiveAt == null }]}
				onclick={() => (viewingArchiveAt ? backToActive() : leaveList())}
			>
				<span class="thread-title">{activeThreadTitle}</span>
				<span class="thread-meta">{t('coachChat.active')}{messages.length > 0 ? ` · ${messages.length}` : ''}</span>
			</button>
			{#each archives as a (a.archived_at)}
				<div
					class={[
						'thread-row archive-row',
						{ active: a.archived_at === viewingArchiveAt },
					]}
					role="button"
					tabindex="0"
					onclick={() => viewArchive(a.archived_at)}
					onkeydown={(e) => {
						if (e.key === 'Enter' || e.key === ' ') {
							e.preventDefault();
							viewArchive(a.archived_at);
						}
					}}
				>
					<span class="thread-title">{a.title}</span>
					<span class="thread-meta">{formatArchiveDate(a.archived_at)} · {a.message_count}</span>
					<button
						type="button"
						class="thread-delete"
						title={t('coachChat.deleteForever')}
						aria-label={t('coachChat.deleteArchive')}
						onclick={(e) => askDeleteArchive(a.archived_at, e)}
					>
						<span class="material-symbols">close</span>
					</button>
				</div>
			{/each}
		</nav>
	</aside>

	<div class="chat">
		<header>
			<div class="header-row">
				<h3>
					<button
						type="button"
						bind:this={toggleEl}
						class="sidebar-toggle"
						onclick={toggleList}
						title={sidebarOpen ? t('coachChat.hideConversations') : t('coachChat.showConversations')}
						aria-label={sidebarOpen ? t('coachChat.hideConversations') : t('coachChat.showConversations')}
						aria-expanded={sidebarOpen}
					>
						<span class="material-symbols">{sidebarOpen ? 'menu_open' : 'menu'}</span>
						{#if archives.length > 0 && !sidebarOpen}
							<span class="sidebar-toggle-count">{archives.length + 1}</span>
						{/if}
					</button>
					{t('coachChat.coach')}
					<span class="sub">
						{hasPlan ? t('coachChat.subWithPlan') : t('coachChat.subNoPlan')}
					</span>
				</h3>
				<!-- The plan picker does not wait for the context summary: until
				     that read lands the runner could not change scope at all. -->
				{#if contextSummary || (onPlanChange && plans.length > 0)}
					{const c = $derived(contextSummary)}
					{const planOptions = $derived([
						{ value: '', label: t('coachChat.noPlan'), sub: t('coachChat.recentRunsOnly') },
						...(seasonPlans.length > 1
							? [{ value: 'season', label: t('coachChat.mySeason'), sub: t('coachChat.mySeasonSub') }]
							: []),
						...plans.map((p) => ({
							value: p.id,
							label: p.name,
							sub:
								p.status === 'active'
									? t('coachChat.activePlan')
									: p.status === 'completed'
										? t('coachChat.completed')
										: p.status === 'paused'
											? t('plansPage.statusPaused')
											: t('plansPage.statusAbandoned'),
						})),
					])}
					{const runOptions = $derived(RUN_LIMIT_OPTIONS.map((n) => ({
						value: String(n),
						label: t('coachChat.lastN', { n }),
					})))}
					<!-- My season is only offered once a plan is queued behind the
					     current one, so with one plan the picker says how to get it. -->
					{#snippet seasonHint()}
						<p class="season-hint" data-testid="coach-season-hint">
							{t('coachChat.seasonHint')}
							<a href="/races">{t('coachChat.seasonHintAction')}</a>
						</p>
					{/snippet}
					<div class="context-strip" title={t('coachChat.contextStripTitle')}>
						{#if onPlanChange && plans.length > 0}
							<ChipDropdown
								value={planScope === 'season' ? 'season' : planScope === 'none' ? '' : (planId ?? '')}
								options={planOptions}
								onChange={onPlanChange}
								icon="calendar_month"
								ariaLabel={t('coachChat.planContext')}
								title={t('coachChat.planContextTitle')}
								suffix={c?.planWeeks ? `· ${t('coachChat.planWeeks', { weeks: c.planWeeks })}` : undefined}
								footer={seasonPlans.length === 1 ? seasonHint : undefined}
							/>
						{:else if c?.planReadFailed}
							<!-- An alert: it arrives with the strip that holds it (decisions § 736). -->
							<span class="chip chip-muted" role="alert" data-testid="coach-plan-read-failed">
								<span class="material-symbols" aria-hidden="true">error</span>
								{t('coachChat.planReadFailed')}
							</span>
						{:else if c?.planName}
							<span class="chip" title={t('coachChat.planLoaded')}>
								<span class="material-symbols">calendar_month</span>
								{c.planName}{#if c.planWeeks}<span class="chip-meta"> · {t('coachChat.planWeeks', { weeks: c.planWeeks })}</span>{/if}
							</span>
						{:else}
							<span class="chip chip-muted" title={t('coachChat.noActivePlanTitle')}>
								<span class="material-symbols">calendar_month</span>
								{t('coachChat.noPlan')}
							</span>
						{/if}
						{#if c}
							{#if c.runCount === 0}
								<span class="chip chip-muted" title={t('coachChat.noRunsTitle')}>
									<span class="material-symbols">directions_run</span>
									{t('coachChat.noRuns')}
								</span>
							{:else}
								<ChipDropdown
									value={String(runsLimit)}
									options={runOptions}
									onChange={(v) => (runsLimit = parseInt(v, 10))}
									icon="directions_run"
									ariaLabel={t('coachChat.recentRunsAria')}
									title={t('coachChat.recentRunsTitle')}
								/>
							{/if}
							{#if c.hrZonesLoaded}
								<a
									class="chip chip-link"
									href="/settings/training#heart-rate-zones"
									title={t('coachChat.hrZonesLoadedTitle')}
									aria-label={t('coachChat.hrZonesLoadedTitle')}
								>
									<span class="material-symbols" aria-hidden="true">monitor_heart</span>
								</a>
							{:else if c.hrZonesLoaded === false}
								<a
									class="chip chip-muted chip-link"
									href="/settings/training#heart-rate-zones"
									title={t('coachChat.noHrZonesTitle')}
									aria-label={t('coachChat.noHrZonesTitle')}
								>
									<span class="material-symbols" aria-hidden="true">monitor_heart</span>
								</a>
							{/if}
							{#if c.weeklyGoalMetres}
								<a
									class="chip chip-link"
									href="/settings/training#weekly-distance-goal"
									title={t('coachChat.weeklyGoalTitle')}
								>
									<span class="material-symbols">flag</span>
									{fmtKm(c.weeklyGoalMetres)}
								</a>
							{/if}
						{/if}
					</div>
				{/if}
			</div>
		</header>

		{#if viewingArchiveAt}
			<div class="archive-banner">
				<span class="material-symbols">history</span>
				<span>{t('coachChat.viewingArchive')} · {formatArchiveDate(viewingArchiveAt)} · {t('coachChat.readOnly')}</span>
				<button type="button" class="header-btn" onclick={backToActive}>
					<span class="material-symbols">arrow_back</span>
					{t('coachChat.backToActive')}
				</button>
			</div>
		{/if}

		<!-- Visually-hidden polite live region: announces the coach's
		     completed reply once, set on the SSE `done` event. Kept
		     separate from the streaming log so per-token DOM churn doesn't
		     fire hundreds of interruptions. WCAG 4.1.3. -->
		<div class="visually-hidden" aria-live="polite" role="status">{liveAnnouncement}</div>

		<!-- role="log" marks this as an append-only message log, but live
		     announcements are handled by the visually-hidden region above
		     (NOT here, where per-token streaming would interrupt on every
		     token and echo the user's own message). WCAG 4.1.3. -->
		<div class="scroll-wrap">
			<div class="scroll" bind:this={scrollEl} role="log" aria-live="off" onscroll={onScroll}>
				{#if threadLoaded && shown.length === 0}
					<div class="primer">
						<p>
							{#if hasPlan}
								{t('coachChat.primerWithPlan')}
							{:else}
								{t('coachChat.primerNoPlan')}
							{/if}
						</p>
						<div class="suggestions">
							{#each suggestions as s}
								<button class="suggest" onclick={() => use(s)}>{s}</button>
							{/each}
						</div>
					</div>
				{/if}
				{#each shown as m, i (i)}
					<div class={['bubble', { user: m.role === 'user' }]} data-role={m.role}>
						{#if m.role === 'assistant'}
							{@render aiByline()}
						{/if}
						{#if m.role === 'user' && editingId === m.id && m.id != null}
							<div class="edit-form">
								<textarea bind:value={editingDraft} rows="3" aria-label={t('coachChat.editMessageLabel')} {@attach charLimit(COACH_MESSAGE_MAX, () => editingDraft)}></textarea>
								<div class="edit-actions">
									<button type="button" class="btn-primary" onclick={handsFocus(resendEdit, () => composerEl ?? scrollEl)} disabled={!editingDraft.trim() || !withinChars(editingDraft.trim(), COACH_MESSAGE_MAX)}>
										{t('coachChat.saveAndResend')}
									</button>
									<button type="button" class="header-btn" onclick={handsFocus(cancelEdit, `#coach-edit-${m.id}`)}>{t('coachChat.cancel')}</button>
								</div>
							</div>
						{:else if m.role === 'assistant'}
							{#if !m.content && awaitingAssistant && i === shown.length - 1}
								<div class="typing-dots" aria-label={t('coachChat.coachThinking')}>
									<span></span><span></span><span></span>
								</div>
							{:else}
								<!-- eslint-disable-next-line svelte/no-at-html-tags -->
								<div class="md">{@html renderMarkdown(m.content)}</div>
								{#if planEditCards && m.id && !viewingArchiveAt}
									{const handoff = $derived(planEditHandoff(m.content))}
									{#if handoff}
										{#key m.id}
											<CoachPlanEditCard
												planId={handoff.planId}
												request={handoff.request}
												auto={freshReplies.includes(m.id)}
											/>
										{/key}
									{/if}
								{/if}
							{/if}
						{:else}
							<span>{m.content}</span>
						{/if}
						{#if !viewingArchiveAt && m.id && !(awaitingAssistant && i === shown.length - 1)}
							<div class="bubble-actions">
								<button
									type="button"
									class="bubble-action"
									title={t('coachChat.copyToClipboard')}
									aria-label={t('coachChat.copy')}
									onclick={() => copyMessage(m.content)}
								>
									<span class="material-symbols">content_copy</span>
								</button>
								{#if m.role === 'assistant'}
									<button
										type="button"
										class="bubble-action"
										title={t('coachChat.regenerateTitle')}
										aria-label={t('coachChat.regenerate')}
										onclick={() => regenerate(m.id!)}
									>
										<span class="material-symbols">refresh</span>
									</button>
									<button
										type="button"
										class={['bubble-action', { active: m.reaction === 'up' }]}
										title={t('coachChat.helpful')}
										aria-label={t('coachChat.thumbsUp')}
										aria-pressed={m.reaction === 'up'}
										onclick={() => reactTo(m.id!, 'up')}
									>
										<span class="material-symbols">thumb_up</span>
									</button>
									<button
										type="button"
										class={['bubble-action', { active: m.reaction === 'down' }]}
										title={t('coachChat.notUseful')}
										aria-label={t('coachChat.thumbsDown')}
										aria-pressed={m.reaction === 'down'}
										onclick={() => reactTo(m.id!, 'down')}
									>
										<span class="material-symbols">thumb_down</span>
									</button>
									{#if shareCoaches.length > 0}
										<button
											type="button"
											class="bubble-action"
											title={t('coachShare.action')}
											aria-label={t('coachShare.action')}
											data-testid="coach-share-action"
											onclick={() => (shareTarget = { id: m.id!, content: m.content })}
										>
											<span class="material-symbols">forward</span>
										</button>
									{/if}
								{:else}
									<button
										type="button"
										id="coach-edit-{m.id}"
										class="bubble-action"
										title={t('coachChat.editAndResend')}
										aria-label={t('coachChat.edit')}
										onclick={() => startEdit(m.id!, m.content)}
									>
										<span class="material-symbols">edit</span>
									</button>
								{/if}
							</div>
						{/if}
					</div>
				{/each}
				{#if awaitingAssistant && messages[messages.length - 1]?.role === 'user'}
					<div class="bubble" data-role="assistant">
						{@render aiByline()}
						<div class="typing-dots" aria-label={t('coachChat.coachThinking')}>
							<span></span><span></span><span></span>
						</div>
					</div>
				{/if}
			</div>
			{#if hasUnseen}
				<button type="button" class="jump-latest" onclick={jumpToLatest}>
					<span class="material-symbols" aria-hidden="true">arrow_downward</span>
					{t('coachChat.jumpToLatest')}
				</button>
			{/if}
		</div>

		{#if openFailed && !viewingArchiveAt}
			<p class="error" role="alert" data-testid="coach-open-failed">
				{signInUnread ? t('coachChat.errorSignInUnread') : t('coachChat.errorLoad')}
				<button
					type="button"
					class="btn btn-outline btn-sm"
					aria-disabled={reopening}
					onclick={handsFocus(reopenChat, '#main-content textarea')}
				>
					{reopening ? t('shell.loading') : t('coachChat.planEditRetry')}
				</button>
			</p>
		{/if}
		{#if error}
			<p class="error">{error}</p>
		{/if}
		{#if answerCut && !viewingArchiveAt}
			<p class="error" role="alert" data-testid="coach-answer-cut">
				{t('coachChat.errorStreamFailed')}
				{#if !limitReached}
					<button
						type="button"
						class="btn btn-outline btn-sm"
						onclick={handsFocus(() => void retryAnswer(), () => composerEl ?? scrollEl)}
					>
						{t('coachChat.planEditRetry')}
					</button>
				{/if}
			</p>
		{/if}
		{#if !viewingArchiveAt}
			{#each unsent as text (text)}
				<div class="unsent" data-testid="coach-unsent">
					<p>{text}</p>
					{#if !limitReached}
						<button
							type="button"
							class="btn btn-outline btn-sm"
							aria-disabled={busy || openFailed}
							onclick={handsFocus(() => void retryUnsent(text), () => composerEl ?? scrollEl)}
						>
							{t('coachChat.planEditRetry')}
						</button>
					{/if}
				</div>
			{/each}
			{#if limitReached && draft.trim()}
				<div class="unsent" data-testid="coach-unsent"><p>{draft.trim()}</p></div>
			{/if}
		{/if}

		{#if viewingArchiveAt}
			<!-- Composer suppressed in archive view. -->
		{:else if limitReached}
			<div class="limit-bar">
				<span class="material-symbols">schedule</span>
				{t('coachChat.limitReached', { count: dailyLimit })}{#if tier === 'free'} <ProUpsellLink message={t('coachChat.limitUpgrade')} />{:else} {t('coachChat.limitComeBack')}{/if}
			</div>
		{:else}
			<form
				class="composer"
				bind:offsetHeight={composerHeight}
				onsubmit={(e) => {
					e.preventDefault();
					send();
				}}
			>
				<textarea
					bind:this={composerEl}
					bind:clientWidth={composerWidth}
					placeholder={promptFits ? composerPrompt : t('messages.composerPlaceholder')}
					bind:value={draft}
					oninput={autoGrowComposer}
					onkeydown={onComposerKeydown}
					rows="1"
					{@attach charLimit(COACH_MESSAGE_MAX, () => draft)}
				></textarea>
				<button type="submit" class="btn-primary" aria-disabled={busy || openFailed || !draft.trim()}>
					{busy ? '…' : t('coachChat.send')}
				</button>
			</form>
		{/if}
		<div class="usage-bar" bind:this={usageEl}>
			<span class="usage-count">
				{#if tier === 'pro'}
					<span class="tier-badge tier-pro">Pro</span>
				{:else if tier === 'free'}
					<span class="tier-badge tier-free">{t('coachChat.tierFree')}</span>
				{/if}
				{#if tierKnown && usageKnown}{t('coachChat.messagesRemaining', { remaining, total: dailyLimit })}{#if tier === 'pro'}{' · '}{t('coachChat.priorityContext')}{/if}{:else}{t('coachChat.tierUnknown')}{/if}
			</span>
			{#if lastCache && (lastCache.read > 0 || lastCache.create > 0)}
				<span class="cache-note">
					{t('coachChat.cacheNote', { read: lastCache.read, wrote: lastCache.create, in: lastCache.in, out: lastCache.out })}
				</span>
			{:else if messages.length > 0}
				<span class="cache-note" title={t('coachChat.syncedTitle')}>
					<span class="material-symbols save-icon">cloud_done</span>
					{t('coachChat.synced')}
				</span>
			{/if}
		</div>
	</div>

	<!-- Every Coach message is labelled, not only the first (EU AI Act
	     Art. 50, decisions § 2227): an avatar, the Coach's name and the AI tag. -->
	{#snippet aiByline()}
		<div class="ai-byline" data-testid="coach-ai-byline">
			<span class="ai-avatar" aria-hidden="true"><span class="material-symbols">sports</span></span>
			<span class="ai-name">{t('nav.coach')}</span>
			<AiTag />
		</div>
	{/snippet}

	{#if shareTarget}
		<CoachShareDialog
			open={shareTarget !== null}
			messageId={shareTarget.id}
			content={shareTarget.content}
			coaches={shareCoaches}
			onclose={() => (shareTarget = null)}
		/>
	{/if}

	<ConfirmDialog
		open={showArchiveConfirm}
		title={t('coachChat.confirmTitle')}
		message={t('coachChat.confirmMessage')}
		confirmLabel={t('coachChat.confirmStart')}
		onconfirm={archiveCurrentThread}
		oncancel={() => (showArchiveConfirm = false)}
	/>

	<ConfirmDialog
		open={deleteArchiveAt !== null}
		title={t('coachChat.confirmDeleteArchiveTitle')}
		message={t('coachChat.confirmDeleteArchiveMessage')}
		confirmLabel={t('coachChat.deleteForever')}
		onconfirm={confirmDeleteArchive}
		oncancel={() => (deleteArchiveAt = null)}
		danger
	/>
</div>

<style>
	.ai-byline {
		display: flex;
		white-space: normal;
		align-items: center;
		gap: 0.35rem;
		margin-bottom: 0.3rem;
		font-size: var(--font-size-section-label);
		color: var(--color-text-secondary);
	}
	.ai-avatar {
		width: 1.35rem;
		height: 1.35rem;
		border-radius: 50%;
		display: inline-flex;
		align-items: center;
		justify-content: center;
		background: color-mix(in srgb, var(--section-coach) 14%, var(--color-surface));
		color: var(--section-coach-ink);
	}
	.ai-avatar .material-symbols {
		font-size: 0.85rem;
	}
	.ai-name {
		font-weight: 600;
	}
	.shell {
		display: flex;
		background: var(--color-surface);
		overflow: hidden;
		height: 100%;
		min-height: 0;
	}
	.sidebar {
		flex: 0 0 16rem;
		display: flex;
		flex-direction: column;
		background: var(--color-bg-secondary);
		border-inline-end: 1px solid var(--color-border);
		min-height: 0;
		overflow: hidden;
		transition: flex-basis var(--transition-fast);
	}
	.sidebar.collapsed {
		flex-basis: 0;
		border-inline-end: none;
	}
	.sidebar-header {
		display: flex;
		gap: 0.4rem;
		padding: var(--space-sm);
		border-bottom: 1px solid var(--color-border);
	}
	.thread-list {
		flex: 1;
		overflow-y: auto;
		padding: 0.4rem;
		display: flex;
		flex-direction: column;
		gap: 0.2rem;
	}
	.thread-row {
		display: grid;
		grid-template-columns: 1fr auto;
		grid-template-rows: auto auto;
		align-items: start;
		gap: 0.05rem 0.4rem;
		padding: 0.5rem 0.6rem;
		background: transparent;
		border: 1px solid transparent;
		border-radius: var(--radius-md);
		text-align: start;
		color: inherit;
		font: inherit;
		cursor: pointer;
		min-width: 0;
		position: relative;
	}
	.thread-row:hover {
		background: var(--color-surface);
	}
	.thread-row.active {
		background: var(--color-surface);
		border-color: var(--color-primary);
	}
	.thread-title {
		grid-column: 1;
		font-size: 0.85rem;
		font-weight: 600;
		color: var(--color-text);
		overflow: hidden;
		text-overflow: ellipsis;
		white-space: nowrap;
		min-width: 0;
	}
	.thread-meta {
		grid-column: 1 / -1;
		grid-row: 2;
		font-size: var(--font-size-section-label);
		color: var(--color-text-tertiary);
	}
	.thread-delete {
		grid-column: 2;
		grid-row: 1;
		background: transparent;
		border: none;
		color: var(--color-text-tertiary);
		padding: 0 0.2rem;
		cursor: pointer;
		opacity: 0;
		transition: opacity var(--transition-fast);
		border-radius: var(--radius-sm);
	}
	.archive-row:hover .thread-delete,
	.archive-row:focus-within .thread-delete {
		opacity: 1;
	}
	.thread-delete:hover { color: var(--color-danger-text); }
	.thread-delete .material-symbols { font-size: 1rem; line-height: 1; }
	.sidebar-toggle {
		display: inline-flex;
		align-items: center;
		gap: 0.3rem;
		background: transparent;
		border: 1px solid var(--color-border);
		border-radius: var(--radius-md);
		padding: 0.2rem 0.4rem;
		cursor: pointer;
		color: var(--color-text-secondary);
		font: inherit;
	}
	.sidebar-toggle:hover { color: var(--color-primary-text); border-color: var(--color-primary); }
	.sidebar-toggle .material-symbols { font-size: 1.1rem; line-height: 1; }
	.sidebar-toggle-count {
		min-width: 1.2rem;
		padding: 0 0.3rem;
		background: var(--color-bg-tertiary);
		border-radius: 9999px;
		font-size: var(--font-size-section-label);
		font-weight: 700;
		text-align: center;
		line-height: 1.4;
	}
	.chat {
		container-type: inline-size;
		flex: 1;
		display: flex;
		flex-direction: column;
		min-width: 0;
		min-height: 0;
	}
	header {
		padding: var(--space-sm) var(--space-md);
		border-bottom: 1px solid var(--color-border);
	}
	.header-row {
		display: flex;
		align-items: center;
		justify-content: space-between;
		gap: var(--space-sm);
	}
	header h3 {
		font-size: 0.95rem;
		font-weight: 600;
		margin: 0;
		display: inline-flex;
		align-items: center;
		gap: 0.5rem;
	}
	/* A chat column too narrow for both gives the chips a row of their own;
	   beside the title they were pushed past the edge and cut off. */
	@container (max-width: 30rem) {
		.header-row {
			flex-direction: column;
			align-items: stretch;
		}
		header h3 {
			flex-wrap: wrap;
		}
	}
	header .sub {
		color: var(--color-text-tertiary);
		font-size: 0.78rem;
		font-weight: 400;
	}
	.header-btn {
		display: inline-flex;
		align-items: center;
		gap: 0.3rem;
		background: transparent;
		border: 1px solid var(--color-border);
		color: var(--color-text-secondary);
		font-size: 0.75rem;
		font-weight: 500;
		padding: 0.25rem 0.55rem;
		border-radius: 9999px;
		cursor: pointer;
		transition: all var(--transition-fast);
	}
	.header-btn:hover {
		color: var(--color-primary-text);
		border-color: var(--color-primary);
	}
	.header-btn:disabled,
	.header-btn[aria-disabled='true'] { opacity: 0.5; cursor: not-allowed; }
	.header-btn.primary-btn {
		background: var(--color-primary);
		color: var(--color-on-primary);
		border-color: var(--color-primary);
		flex: 1;
	}
	.header-btn.primary-btn:hover { background: var(--color-primary-hover); filter: brightness(0.95); }
	.header-btn .material-symbols { font-size: 0.95rem; line-height: 1; }

	.context-strip { display: flex; flex-wrap: wrap; align-items: center; gap: 0.3rem; }
	.chip {
		display: inline-flex; align-items: center; gap: 0.25rem; padding: 0.15rem 0.5rem;
		background: var(--color-primary-light); color: var(--color-primary-text); border-radius: 999px;
		font-size: 0.72rem; font-weight: 500; line-height: 1.3;
	}
	.chip-muted { background: var(--color-bg-tertiary); color: var(--color-text-tertiary); }
	.chip .material-symbols { font-size: 0.85rem; line-height: 1; }
	.chip-meta { font-weight: 400; }
	/* Settings shortcuts (HR zones, weekly goal) render as anchors so
	   tapping the chip jumps to /settings/training with the right
	   anchor. Match .chip styling exactly — no link-default underline,
	   same colours, focus-visible outline for keyboard users. */
	.chip-link {
		text-decoration: none; cursor: pointer;
		transition: filter var(--transition-fast);
	}
	.chip-link:hover { filter: brightness(1.05); }
	.chip-link:focus-visible { outline: 2px solid var(--color-primary); outline-offset: 2px; }
	.season-hint { margin: 0; font-size: 0.72rem; line-height: 1.4; color: var(--color-text-secondary); }
	.season-hint a { color: var(--color-primary-text); font-weight: 500; }

	.scroll-wrap {
		position: relative; flex: 1; min-height: 0;
		display: flex; flex-direction: column;
	}
	.scroll {
		flex: 1; overflow-y: auto; padding: var(--space-md);
		display: flex; flex-direction: column; gap: 0.6rem;
	}
	.jump-latest {
		position: absolute; bottom: var(--space-sm); left: 50%; transform: translateX(-50%);
		display: inline-flex; align-items: center; gap: 0.3rem;
		min-height: 2.75rem; padding: 0 0.9rem;
		background: var(--color-surface); color: var(--color-primary-text);
		border: 1px solid var(--color-border); border-radius: 999px;
		box-shadow: var(--shadow-md);
		font: inherit; font-size: 0.82rem; font-weight: 600; cursor: pointer;
	}
	.jump-latest:hover { background: var(--color-bg-secondary); }
	.jump-latest:focus-visible { outline: 2px solid var(--color-primary); outline-offset: 2px; }
	.jump-latest .material-symbols { font-size: 1.05rem; line-height: 1; }
	.bubble {
		/* Cap at a comfortable reading measure rather than a percentage —
		   on a wide viewport, 85% becomes a wall-of-text line. ~64ch
		   keeps prose readable while still letting the chat fill the
		   horizontal space with whitespace on the right. */
		max-width: min(85%, 64ch);
		padding: 0.55rem 0.8rem;
		background: var(--color-bg-secondary); border-radius: var(--radius-md);
		white-space: pre-wrap; overflow-wrap: anywhere; word-break: break-word;
		align-self: flex-start; position: relative;
	}
	.bubble.user {
		background: var(--color-primary-light); color: var(--color-primary-text);
		align-self: flex-end;
	}
	.bubble-actions {
		display: flex; gap: 0.15rem;
		opacity: 0; transition: opacity var(--transition-fast);
		margin-top: 0.4rem; margin-inline-start: -0.2rem;
	}
	.bubble:hover .bubble-actions, .bubble:focus-within .bubble-actions { opacity: 1; }
	.bubble-action {
		background: transparent; border: 1px solid transparent; border-radius: var(--radius-sm);
		padding: 0.15rem 0.3rem; cursor: pointer; color: var(--color-text-tertiary);
		display: inline-flex; align-items: center; line-height: 1;
	}
	.bubble-action:hover { color: var(--color-primary-text); border-color: var(--color-border); }
	.bubble-action.active { color: var(--color-primary-text); }
	.bubble.user .bubble-action.active { color: var(--color-primary-text); opacity: 1; }
	.bubble-action .material-symbols { font-size: 0.95rem; line-height: 1; }

	.typing-dots {
		display: inline-flex;
		align-items: center;
		gap: 0.25rem;
		padding: 0.4rem 0.1rem;
	}
	.typing-dots span {
		width: 0.4rem;
		height: 0.4rem;
		border-radius: 50%;
		background: var(--color-text-tertiary);
		opacity: 0.4;
		animation: typing-bounce 1.3s infinite ease-in-out;
	}
	.typing-dots span:nth-child(2) { animation-delay: 0.18s; }
	.typing-dots span:nth-child(3) { animation-delay: 0.36s; }
	@keyframes typing-bounce {
		0%, 60%, 100% { opacity: 0.35; transform: translateY(0); }
		30%           { opacity: 1;    transform: translateY(-3px); }
	}
	@media (prefers-reduced-motion: reduce) {
		.typing-dots span { animation: none; opacity: 0.7; }
	}

	.md { white-space: normal; }
	.md :global(p) { margin: 0 0 0.4rem; }
	.md :global(p:last-child) { margin-bottom: 0; }
	.md :global(ul), .md :global(ol) { margin: 0.2rem 0 0.4rem 1.2rem; padding: 0; }
	.md :global(li) { margin-bottom: 0.15rem; }
	.md :global(strong) { font-weight: 700; }
	.md :global(em) { font-style: italic; }
	.md :global(code) {
		background: color-mix(in srgb, var(--color-text) 8%, transparent);
		padding: 0 0.25rem; border-radius: 3px;
		font-family: ui-monospace, SFMono-Regular, Menlo, monospace; font-size: 0.85em;
	}
	.md :global(pre) {
		background: var(--color-bg-tertiary); padding: 0.6rem 0.8rem;
		border-radius: var(--radius-md); overflow-x: auto;
		margin: 0.4rem 0;
	}
	.md :global(pre) :global(code) { background: transparent; padding: 0; font-size: 0.85em; }
	.md :global(a) { color: var(--color-primary-text); text-decoration: underline; }
	.md :global(blockquote) {
		border-inline-start: 3px solid var(--color-border); padding-inline-start: 0.8rem;
		margin: 0.4rem 0; color: var(--color-text-secondary);
	}

	.edit-form { display: flex; flex-direction: column; gap: 0.4rem; min-width: 16rem; }
	.edit-form textarea {
		background: var(--color-surface); border: 1px solid var(--color-border);
		border-radius: var(--radius-sm); padding: 0.4rem 0.5rem;
		color: inherit; font: inherit; resize: vertical;
	}
	.edit-actions { display: flex; gap: 0.4rem; justify-content: flex-end; }

	.primer { color: var(--color-text-secondary); }
	.suggestions { display: flex; flex-direction: column; gap: 0.4rem; margin-top: 0.6rem; }
	.suggest {
		text-align: start; background: var(--color-bg-secondary);
		border: 1px solid var(--color-border); padding: 0.45rem 0.7rem;
		border-radius: var(--radius-md); color: inherit; font: inherit; cursor: pointer;
	}
	.suggest:hover { border-color: var(--color-primary); color: var(--color-primary-text); }

	.composer {
		display: flex; gap: 0.5rem; padding: var(--space-sm);
		border-top: 1px solid var(--color-border); align-items: flex-end;
		flex-wrap: wrap; justify-content: flex-end;
	}
	.composer textarea {
		flex: 1 1 8rem; background: var(--color-bg-secondary);
		border: 1px solid var(--color-border); border-radius: var(--radius-md);
		padding: 0.5rem 0.75rem; color: inherit; font: inherit; line-height: 1.4;
		resize: none; min-height: 2.4rem; max-height: 10rem; overflow-y: auto;
	}
	.error {
		color: var(--color-danger-text); background: var(--color-danger-light);
		padding: 0.5rem 0.8rem; margin: 0.6rem; border-radius: var(--radius-md);
		font-size: 0.88rem;
	}
	.usage-bar {
		display: flex; flex-wrap: wrap; justify-content: space-between; align-items: center;
		gap: var(--space-2xs) var(--space-sm);
		padding: var(--space-xs) var(--space-sm);
		font-size: 0.72rem; color: var(--color-text-tertiary);
	}
	.usage-count { font-weight: 500; min-width: 0; overflow-wrap: anywhere; }
	.tier-badge {
		font-size: var(--font-size-section-label); font-weight: 700; text-transform: uppercase; letter-spacing: 0.05em;
		padding: 0.1rem 0.4rem; border-radius: 9999px;
		display: inline-block; margin-inline-end: 0.2rem;
	}
	.tier-pro { background: var(--color-primary-light); color: var(--color-primary-text); }
	.tier-free { background: var(--color-bg-tertiary); color: var(--color-text-secondary); }
	.cache-note { font-size: 0.72rem; color: var(--color-text-tertiary); }
	.save-icon { font-size: 0.85rem; line-height: 1; vertical-align: -2px; margin-inline-end: 0.15rem; }
	.unsent {
		display: flex; align-items: center; gap: var(--space-sm);
		padding: var(--space-sm) var(--space-md); margin: 0 var(--space-sm) var(--space-sm);
		border: 1px solid var(--color-border); border-radius: var(--radius-md);
		font-size: 0.88rem;
	}
	.unsent p { flex: 1; min-width: 0; margin: 0; overflow-wrap: anywhere; white-space: pre-wrap; }
	.limit-bar {
		display: flex; align-items: center; gap: 0.5rem;
		padding: var(--space-sm) var(--space-md);
		/* A spent allowance is a warning, not an error: nothing failed. */
		background: var(--color-warning-light);
		border: 1px solid color-mix(in srgb, var(--color-warning) 35%, transparent);
		border-radius: var(--radius-md); margin: 0 var(--space-sm) var(--space-sm);
		font-size: 0.82rem; color: var(--color-text-secondary);
	}
	.limit-bar .material-symbols { font-size: 1.1rem; color: var(--color-warning-text); }
	.archive-banner {
		display: flex; align-items: center; gap: 0.5rem;
		padding: 0.5rem 0.8rem; margin: 0 var(--space-sm);
		background: color-mix(in srgb, var(--color-primary) 8%, transparent);
		border: 1px solid color-mix(in srgb, var(--color-primary) 25%, var(--color-border));
		border-radius: var(--radius-md); font-size: 0.8rem; color: var(--color-text-secondary);
	}
	.archive-banner > span:nth-child(2) { flex: 1; }
	.archive-banner .material-symbols { font-size: 1rem; color: var(--color-primary); }

	.material-symbols { font-family: 'Material Symbols Outlined'; }

	@media (max-width: 48rem) {
		.bubble { max-width: 92%; }
	}

	/* The page scrolls as one (see `pageScrolls`). `clip` makes no scroller,
	   which the sticky composer would hold to. */
	@media (max-width: 75rem), (max-height: 38rem) {
		.shell {
			flex-direction: column;
			height: auto;
			overflow: clip;
		}
		.sidebar {
			flex: none; max-height: min(50vh, 100vh - var(--composer-height)); overflow-y: auto;
			border-inline-end: none; border-bottom: 1px solid var(--color-border);
		}
		.sidebar.collapsed { height: 0; overflow: hidden; border-bottom: none; }
		.thread-list { flex: none; overflow: visible; }
		.scroll { overflow: visible; }
		.scroll :global(:is(a, button)) { scroll-margin-bottom: calc(var(--composer-height) + 0.5rem); }
		.composer {
			position: sticky; bottom: 0;
			background: var(--color-surface);
		}
		.composer textarea { max-height: min(10rem, 40vh); }
		.jump-latest {
			position: sticky; bottom: calc(var(--composer-height) + 0.5rem); left: auto; transform: none;
			align-self: center; margin-top: -2.75rem;
		}
	}
	/* Where there is room to spare, the list's button and the plan stay in reach
	   however long the chat is. Narrower than this the header takes too many lines. */
	@media (max-width: 75rem) and (min-height: 38.01rem) {
		@container (min-width: 15.5rem) {
			.chat > header { position: sticky; top: 0; z-index: 2; background: var(--color-surface); }
			.scroll :global(:is(a, button)) { scroll-margin-top: 9rem; }
		}
	}
	@media (max-height: 12rem) {
		.composer { gap: var(--space-xs); padding: var(--space-xs); }
		.composer textarea { min-height: 0; padding: 0.2rem 0.5rem; }
	}
</style>
