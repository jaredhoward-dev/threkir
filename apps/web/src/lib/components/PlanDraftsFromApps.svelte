<script lang="ts">
	// Whole plans a connected app (Claude) drafted, waiting for the runner to
	// start them here (issue #1672 C5/C8, decisions § 3115): a chat yes is
	// reported by the app and cannot be checked, so a whole plan needs a tap
	// in Threkir. Each card shows the plan, every reason it needs a yes and
	// every plan it would end; Start asks for that yes first. Renders nothing
	// when there is no draft.
	import ConfirmDialog from '#lib/components/ConfirmDialog.svelte';
	import {
		discardTrainingPlanDraft,
		fetchTrainingPlanDrafts,
		startDraftedPlan,
		type TrainingPlanDraft,
	} from '#lib/core/plan_app_changes.ts';
	import { formatDateRange, DATE_RANGE_SHORT } from '#lib/format/time.ts';
	import { fmtKm } from '#lib/format/units.svelte.ts';
	import { m } from '#lib/i18n/store.svelte.ts';
	import { errorCopy } from '#lib/i18n/error_copy.ts';
	import { showToast } from '#lib/stores/toast.svelte.ts';
	import { auth } from '#lib/stores/auth.svelte.ts';
	import { goalEventLabel, planLengthLabel } from '#lib/training/goal_event_label.ts';
	import {
		planDraftReasons,
		planDraftSummary,
		type PlanDraftReason,
		type PlanDraftSummary,
	} from '#lib/training/plan_draft_start.ts';
	import { parseISO } from '#lib/training/training.ts';
	import { activeFormatLocale } from '#lib/format/time.ts';
	import { handsFocus } from '#lib/util/focus_handoff.ts';

	interface Props {
		onstarted: (planId: string) => void | Promise<void>;
	}
	let { onstarted }: Props = $props();

	interface Card {
		draft: TrainingPlanDraft;
		app: string;
		summary: PlanDraftSummary;
		reasons: PlanDraftReason[];
	}

	let cards = $state<Card[]>([]);
	let failed = $state(false);
	let busy = $state(false);
	let confirmingStart = $state<Card | null>(null);
	let confirmingDiscard = $state<Card | null>(null);

	async function load(): Promise<void> {
		try {
			const drafts = await fetchTrainingPlanDrafts();
			cards = drafts.map((draft) => ({
				draft,
				app: draft.client_name ?? m('planAppChange.unknownApp'),
				summary: planDraftSummary(draft.plan, draft.weeks),
				reasons: planDraftReasons(draft.reasons),
			}));
			failed = false;
		} catch (e) {
			console.error('[plan draft] load failed', e);
			failed = true;
		}
	}

	$effect(() => {
		cards = [];
		failed = false;
		if (auth.user) void load();
	});

	function day(iso: string): string {
		return parseISO(iso).toLocaleDateString(activeFormatLocale(), { weekday: 'short', day: 'numeric', month: 'short' });
	}

	function reasonText(r: PlanDraftReason): string {
		switch (r.code) {
			case 'week_load_elevated':
				return m('planDraft.reasonWeekLoad', { week: r.week });
			case 'hard_days_adjacent':
				return m('planDraft.reasonHardDays', { first: day(r.first), second: day(r.second) });
			case 'history_too_short':
				return m('planDraft.reasonHistoryShort');
			case 'more_near_race':
				return m('planDraft.reasonMoreNearRace', { date: day(r.date) });
			case 'race_dropped':
				return m('planDraft.reasonRaceDropped', { date: day(r.date) });
			case 'race_moved':
				return m('planDraft.reasonRaceMoved', { from: day(r.from), to: day(r.to) });
			case 'replaces_plan':
				return m('planDraft.reasonReplaces', { name: r.name });
			case 'trims_plan':
				return r.endsOn
					? m('planDraft.reasonTrims', { name: r.name, date: day(r.endsOn) })
					: m('planDraft.reasonReplaces', { name: r.name });
			case 'other':
				return m('planDraft.reasonOther');
		}
	}

	function needsYes(card: Card): boolean {
		return card.draft.verdict !== 'ok' || card.reasons.length > 0;
	}

	async function start(card: Card, confirmed: boolean, applyWithoutCoach = false): Promise<void> {
		confirmingStart = null;
		if (busy) return;
		busy = true;
		try {
			const result = await startDraftedPlan(card.draft.id, confirmed, applyWithoutCoach);
			if (result.outcome === 'sent_to_coach' || !result.planId) {
				showToast(m('planDraft.sentToCoachToast'));
				await load();
				return;
			}
			showToast(m('planDraft.startedToast'));
			await onstarted(result.planId);
		} catch (e) {
			showToast(m('planDraft.startFailed', { error: errorCopy(e, m, 'plan draft start') }), 'error');
			await load();
		} finally {
			busy = false;
		}
	}

	async function discard(card: Card): Promise<void> {
		confirmingDiscard = null;
		if (busy) return;
		busy = true;
		try {
			await discardTrainingPlanDraft(card.draft.id);
			showToast(m('planDraft.discardedToast'));
			await load();
		} catch (e) {
			showToast(m('planAppChange.discardFailed', { error: errorCopy(e, m, 'plan draft discard') }), 'error');
		} finally {
			busy = false;
		}
	}

	function onStartClick(card: Card): void {
		if (busy) return;
		if (card.draft.status === 'sent_to_coach') confirmingStart = card;
		else if (needsYes(card)) confirmingStart = card;
		else void start(card, false);
	}

	const startMessage = $derived(
		confirmingStart
			? [
					confirmingStart.draft.status === 'sent_to_coach' ? m('planDraft.startMyselfHint') : null,
					...confirmingStart.reasons.map(reasonText),
				]
					.filter((x): x is string => !!x)
					.join(' ')
			: '',
	);
</script>

{#if failed}
	<p class="load-failed" role="alert" data-testid="plan-drafts-load-failed">
		{m('planDraft.loadFailed')}
		<button type="button" class="btn btn-secondary btn-sm" onclick={handsFocus(load, ['[data-testid="plan-drafts-load-failed"] button', '[data-testid="plan-drafts"] h2', '#main-content h1'])}>
			{m('planChange.retry')}
		</button>
	</p>
{:else if cards.length > 0}
	<section class="plan-drafts" aria-label={m('planDraft.title')} data-testid="plan-drafts">
		<h2 class="heading">{m('planDraft.title')}</h2>
		{#each cards as card (card.draft.id)}
			<article class="plan-draft" data-testid="plan-draft" data-status={card.draft.status}>
				<p class="badge">
					<span class="material-symbols" aria-hidden="true">auto_awesome</span>
					{m('planDraft.madeWith', { app: card.app })}
				</p>
				<h3 class="name">{card.summary.name || m('planDraft.unnamed')}</h3>
				<p class="meta">
					{#if card.summary.goalEvent}
						<span>{goalEventLabel(m, fmtKm, card.summary.goalEvent, card.summary.goalDistanceM)}</span>
					{/if}
					{#if card.summary.startDate && card.summary.endDate}
						<span>{formatDateRange(card.summary.startDate, card.summary.endDate, DATE_RANGE_SHORT)}</span>
					{/if}
					<span>{planLengthLabel(m, card.summary.weeks, card.summary.daysPerWeek)}</span>
					{#if card.summary.totalM > 0}
						<span>{m('planDraft.total', { distance: fmtKm(card.summary.totalM) })}</span>
					{/if}
				</p>
				{#if card.reasons.length > 0}
					<ul class="reasons" data-testid="plan-draft-reasons">
						{#each card.reasons as r, i (i)}
							<li>{reasonText(r)}</li>
						{/each}
					</ul>
				{/if}
				<p class="note">
					{card.draft.status === 'sent_to_coach' ? m('planDraft.sentToCoachHint') : m('planDraft.hint')}
				</p>
				<div class="actions">
					<button
						type="button"
						class="btn btn-secondary btn-sm"
						disabled={busy}
						onclick={() => (confirmingDiscard = card)}
						data-testid="plan-draft-discard"
					>
						{m('planAppChange.discard')}
					</button>
					<button
						type="button"
						class="btn btn-primary btn-sm"
						aria-disabled={busy}
						aria-busy={busy}
						onclick={() => onStartClick(card)}
						data-testid="plan-draft-start"
					>
						{card.draft.status === 'sent_to_coach' ? m('planDraft.startMyself') : m('planDraft.start')}
					</button>
				</div>
			</article>
		{/each}
	</section>
{/if}

<ConfirmDialog
	open={confirmingStart !== null}
	data-testid="plan-draft-start-confirm"
	title={m('planDraft.startConfirmTitle', { name: confirmingStart?.summary.name || m('planDraft.unnamed') })}
	message={startMessage}
	confirmLabel={m('planDraft.start')}
	cancelLabel={m('planChange.keep')}
	onconfirm={() => {
		const card = confirmingStart;
		if (card) return start(card, true, card.draft.status === 'sent_to_coach');
	}}
	oncancel={() => (confirmingStart = null)}
/>

<ConfirmDialog
	open={confirmingDiscard !== null}
	danger
	data-testid="plan-draft-discard-confirm"
	title={m('planDraft.discardConfirmTitle')}
	message={m('planAppChange.discardConfirmMessage')}
	confirmLabel={m('planAppChange.discard')}
	cancelLabel={m('planChange.keep')}
	onconfirm={() => {
		const card = confirmingDiscard;
		if (card) return discard(card);
	}}
	oncancel={() => (confirmingDiscard = null)}
/>

<style>
	.plan-drafts {
		display: flex;
		flex-direction: column;
		gap: 0.5rem;
		margin: 0.5rem 0 1rem;
	}
	.heading {
		font-size: 1rem;
		margin: 0;
	}
	.plan-draft {
		padding: 0.75rem;
		border: 1px dashed var(--color-border);
		border-radius: var(--radius-md);
		background: var(--color-bg);
		font-size: 0.9rem;
	}
	.badge {
		display: inline-flex;
		align-items: center;
		gap: 0.25rem;
		margin: 0;
		font-weight: 600;
	}
	.badge .material-symbols {
		font-size: 1.1rem;
	}
	.name {
		font-size: 1.05rem;
		margin: 0.25rem 0;
		overflow-wrap: anywhere;
	}
	.meta {
		display: flex;
		flex-wrap: wrap;
		gap: 0.25rem 0.75rem;
		color: var(--color-text-secondary);
		margin: 0 0 0.25rem;
	}
	.reasons {
		margin: 0.25rem 0;
		padding-inline-start: 1.25rem;
	}
	.note {
		color: var(--color-text-secondary);
		margin: 0.25rem 0;
	}
	.actions {
		display: flex;
		gap: 0.5rem;
		justify-content: flex-end;
		flex-wrap: wrap;
	}
	.load-failed {
		color: var(--color-danger-text);
		font-size: 0.9rem;
		display: flex;
		gap: 0.5rem;
		align-items: center;
		flex-wrap: wrap;
	}
</style>
