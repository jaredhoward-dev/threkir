<script lang="ts">
	import OfficialBadge from '#lib/components/OfficialBadge.svelte';
	import PageHeader from '#lib/components/PageHeader.svelte';
	import OrganiserDisputeAction from '#lib/components/OrganiserDisputeAction.svelte';
	import { auth } from '#lib/stores/auth.svelte.ts';
	import MyClubsRead from '#lib/components/MyClubsRead.svelte';
	import { organiserClubsOf } from '#lib/integrations/race_course_access.ts';
	import ActionMenu from '#lib/components/ActionMenu.svelte';
	import type { ActionMenuItem } from '#lib/util/action_menu.ts';
	import { organiserDisputeMenuItems } from '#lib/social/organiser_dispute.ts';
	import { onMount } from 'svelte';
	import { page } from '$app/state';
	import { goto } from '$app/navigation';
	import { componentLifetime } from '#lib/core/component_lifetime.ts';
	import { formatISO } from '#lib/training/training.ts';
	import {
		fetchPlan,
		fetchPublicPlanLibrary,
		clonePublicPlan,
		fetchMyOverlappingActivePlans,
		publicPlanShareEnabled,
		type PlanOverlapChoice,
	} from '#lib/core/data.ts';
	import { buildPlanShareCanonical } from '#lib/share/share_plan_meta.ts';
	import { shareRefFromSearch, withShareRef } from '#lib/share/share_ref.ts';
	import { attributeShareStart, ownShareRef } from '#lib/share/share_attribution.ts';
	import PlanOverlapDialog, { trimBlockedMessage } from '#lib/components/PlanOverlapDialog.svelte';
	import { attemptPlanCreate, clonedPlanEndIso, type OverlapPlan } from '#lib/training/plan_overlap.ts';
	import { formatDistance } from '#lib/format/units.svelte.ts';
	import type { MessageKey } from '#lib/i18n/messages.ts';
	import { m } from '#lib/i18n/store.svelte.ts';
	import { handsFocus } from '#lib/util/focus_handoff.ts';
	import { errorCopy, loadFailedKey } from '#lib/i18n/error_copy.ts';
	import { goalEventLabel, planLengthLabel } from '#lib/training/goal_event_label.ts';
	import { showToast } from '#lib/stores/toast.svelte.ts';
	import type { ClubWithMeta, TrainingPlan, PlanWeek, PlanWorkout } from '#lib/types.ts';

	const lifetime = componentLifetime();

	const planId = page.params.id ?? '';
	// The ref a creator's link carried here, through sign-up if need be; a
	// copy started from it is attributed to that link (decisions § 2268).
	const arrivedRef = shareRefFromSearch(page.url.search);

	let plan = $state<TrainingPlan | null>(null);
	let weeks = $state<PlanWeek[]>([]);
	let workouts = $state<PlanWorkout[]>([]);
	let authorHandle = $state<string | null>(null);
	let loading = $state(true);
	let loadError = $state<MessageKey | null>(null);
	let notFound = $state(false);
	let cloning = $state(false);
	let dispute = $state<ReturnType<typeof OrganiserDisputeAction> | null>(null);
	let disputeAvailable = $state(false);
	let myClubs = $state<ClubWithMeta[] | null>(null);
	const organiserClubs = $derived(organiserClubsOf(myClubs ?? []));
	let shareEnabled = $state(false);
	// The actions about the page, in the header's menu (issue #1631 rule 5).
	const pageActions = $derived<ActionMenuItem[]>([
		...(shareEnabled
			? [
					{
						id: 'share',
						label: m('session.copyShareLink'),
						icon: 'link',
						onSelect: () => void copyShareLink(),
						testid: 'plan-library-copy-share',
					},
				]
			: []),
		...organiserDisputeMenuItems(disputeAvailable, m, () => dispute?.open()),
	]);
	let shareRef = $state<string | null>(null);
	let startDate = $state(defaultStartDate());

	function defaultStartDate(): string {
		const d = new Date();
		const offset = (8 - d.getDay()) % 7;
		d.setDate(d.getDate() + (offset === 0 ? 7 : offset));
		return formatISO(d);
	}

	/// What a week asks of the runner: its running days and their planned
	/// distance. Rest rows are skipped — the generator writes one per day, so
	/// a raw row count reads 7 for every week.
	function weekSummary(weekId: string): string {
		const runs = (workoutsByWeek.get(weekId) ?? []).filter((w) => w.kind !== 'rest');
		const metres = runs.reduce((sum, w) => sum + (w.target_distance_m ?? 0), 0);
		const count = m('planLibrary.previewWeekRuns', { n: runs.length });
		return metres > 0 ? `${count} · ${formatDistance(metres)}` : count;
	}

	const workoutsByWeek = $derived.by(() => {
		const map = new Map<string, PlanWorkout[]>();
		for (const w of workouts) {
			const list = map.get(w.week_id) ?? [];
			list.push(w);
			map.set(w.week_id, list);
		}
		return map;
	});

	async function load() {
		loading = true;
		loadError = null;
		notFound = false;
		const res = await fetchPlan(planId);
		if (res.error) {
			loadError = loadFailedKey(res.error, 'planLibrary.planLoadError');
			loading = false;
			return;
		}
		// fetchPlan honours RLS: a non-public plan the viewer doesn't own
		// returns null. The dedicated public-library entry also confirms
		// the row is actually published (a viewer's own private plan id
		// could otherwise sneak through fetchPlan).
		if (!res.plan || !res.plan.is_public_template) {
			notFound = true;
			loading = false;
			return;
		}
		plan = res.plan;
		weeks = res.weeks;
		workouts = res.workouts;
		const lib = await fetchPublicPlanLibrary('');
		authorHandle = lib.plans.find((p) => p.id === planId)?.author_handle ?? null;
		loading = false;
		shareEnabled = await publicPlanShareEnabled();
		if (shareEnabled) shareRef = await ownShareRef(res.plan.user_id);
	}

	async function copyShareLink() {
		// The CURRENT origin, so a preview-host reader copies a preview link.
		const url = withShareRef(buildPlanShareCanonical(location.origin, planId), shareRef);
		try {
			await navigator.clipboard.writeText(url);
			showToast(m('session.shareLinkCopied'), 'success');
		} catch (e) {
			console.error('copy plan share link failed', e);
			showToast(m('session.shareLinkError'), 'error');
		}
	}

	// The clone asks the server to refuse an overlap and, when it does, names
	// the plans in the way before the runner chooses (decisions § 2050).
	let overlapping = $state<OverlapPlan[]>([]);
	let overlapStart = $state('');

	async function clone(overlap: PlanOverlapChoice = 'refuse') {
		if (!plan || cloning) return;
		const source = plan;
		const start = overlap === 'refuse' ? startDate : overlapStart;
		overlapping = [];
		cloning = true;
		try {
			const outcome = await attemptPlanCreate(
				() => clonePublicPlan(source.id, start, overlap),
				() => fetchMyOverlappingActivePlans(start, clonedPlanEndIso(source, start))
			);
			if (outcome.kind === 'overlap') {
				overlapStart = start;
				overlapping = outcome.overlapping;
				return;
			}
			if (outcome.kind === 'trimBlocked') {
				showToast(trimBlockedMessage(outcome.overlapping, start), 'error');
				return;
			}
			if (arrivedRef) await attributeShareStart('plan', outcome.value, arrivedRef);
			showToast(m('planLibrary.cloneSuccess'));
			if (!lifetime.aborted) await goto(`/plans/${outcome.value}`);
		} catch (e) {
			showToast(m('planLibrary.cloneFailed', { error: errorCopy(e, m, 'planLibrary.cloneFailed') }), 'error');
		} finally {
			cloning = false;
		}
	}

	onMount(load);
</script>

<svelte:head>
	<title>{plan ? plan.name : m('planLibrary.heading')}</title>
</svelte:head>

<div class="preview">
	<a class="back" href="/plans/library">{m('planLibrary.backToLibrary')}</a>

	{#if loading}
		<p class="state">{m('planLibrary.loading')}</p>
	{:else if loadError}
		<div class="state error">
			<p>{m(loadError)}</p>
			<button class="btn btn-outline" type="button" onclick={handsFocus(load, ['.state.error button', '#main-content h1'])}>
				{m('planLibrary.retry')}
			</button>
		</div>
	{:else if notFound || !plan}
		<p class="state">{m('planLibrary.notFound')}</p>
	{:else}
		{#snippet headerActions()}
			<ActionMenu items={pageActions} label={m('session.menu')} icon="more_horiz" testid="plan-library-actions" />
		{/snippet}
		<PageHeader
			flush
			actions={pageActions.length > 0 ? headerActions : undefined}
			title={plan.name}
			subtitle={m('planLibrary.byAuthor', {
				author: authorHandle ?? m('planLibrary.anonymousAuthor'),
			})}
		>
			{#snippet badge()}{#if plan?.is_official}<OfficialBadge size={18} />{/if}{/snippet}
			<div class="chips">
				<span class="chip">{goalEventLabel(m, formatDistance, plan.goal_event, plan.goal_distance_m)}</span>
				<span class="chip">{planLengthLabel(m, weeks.length, plan.days_per_week)}</span>
			</div>
		</PageHeader>

		<section class="clone-row">
			<label class="start">
				<span>{m('planLibrary.startDateLabel')}</span>
				<input type="date" bind:value={startDate} />
			</label>
			<button class="btn btn-primary" type="button" aria-disabled={cloning} onclick={() => clone()}>
				{cloning ? m('planLibrary.cloning') : m('planLibrary.clone')}
			</button>
			<OrganiserDisputeAction
				bind:this={dispute}
				bind:available={disputeAvailable}
				menuRow
				targetKind="training_plan"
				targetId={plan.id}
				targetLabel={plan.name}
				targetClubId={plan.club_id ?? null}
				ownerId={plan.user_id}
				{organiserClubs}
			/>
		</section>

		<MyClubsRead bind:clubs={myClubs} wanted={auth.loggedIn && auth.user?.id !== plan.user_id} />

		<section class="weeks">
			<h2>{m('planLibrary.previewWeeks')}</h2>
			<ol>
				{#each weeks as w (w.id)}
					<li>
						<span class="week-label">{m('planLibrary.previewWeek', { n: w.week_index + 1 })}</span>
						<span class="week-count">{weekSummary(w.id)}</span>
					</li>
				{/each}
			</ol>
		</section>
	{/if}
</div>

<PlanOverlapDialog
	{overlapping}
	startDate={overlapStart}
	onchoose={(choice) => clone(choice)}
	oncancel={() => (overlapping = [])}
/>

<style>
	.preview {
		max-width: 720px;
		margin: 0 auto;
		padding: 1rem;
	}
	.back {
		font-size: 0.85rem;
		color: var(--color-text-secondary);
		text-decoration: none;
	}
	.state {
		text-align: center;
		color: var(--color-text-secondary);
		padding: 2rem 0;
	}
	.state.error {
		display: flex;
		flex-direction: column;
		gap: 0.75rem;
		align-items: center;
	}
	.chips {
		display: flex;
		flex-wrap: wrap;
		gap: 0.35rem;
	}
	.chip {
		font-size: 0.75rem;
		padding: 0.15rem 0.5rem;
		border-radius: 1rem;
		background: var(--chip-bg);
		color: var(--chip-fg);
	}
	.clone-row {
		display: flex;
		align-items: flex-end;
		gap: 0.75rem;
		margin: 1.25rem 0;
		flex-wrap: wrap;
	}
	.start {
		display: flex;
		flex-direction: column;
		gap: 0.25rem;
		font-size: 0.85rem;
	}
	.start input {
		padding: 0.5rem;
		border: 1px solid var(--color-border);
		border-radius: 0.5rem;
	}
	.weeks ol {
		list-style: none;
		padding: 0;
		margin: 0;
		display: flex;
		flex-direction: column;
		gap: 0.4rem;
	}
	.weeks li {
		display: flex;
		justify-content: space-between;
		padding: 0.6rem 0.75rem;
		border: 1px solid var(--color-border);
		border-radius: 0.5rem;
	}
	.week-count {
		color: var(--color-text-secondary);
		font-variant-numeric: tabular-nums;
	}
</style>
