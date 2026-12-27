<script lang="ts">
	// What connected apps (Claude) did to this plan, issue #1672 J4 and
	// decisions § 3116: each open draft with Discard, and each saved change
	// labelled with the app's name, its before → after lines, and Undo. Undo
	// and Discard are RPCs that re-check the caller; a refused undo says why.
	// Renders nothing when no app has touched the plan.
	import ConfirmDialog from '#lib/components/ConfirmDialog.svelte';
	import {
		discardPlanAppChangeDraft,
		fetchPlanAppChanges,
		undoPlanAppChange,
		type PlanAppChange,
		type PlanAppChangeDraft,
	} from '#lib/core/plan_app_changes.ts';
	import { AppError } from '#lib/core/app_error.ts';
	import { activeFormatLocale } from '#lib/format/time.ts';
	import { fmtKm } from '#lib/format/units.svelte.ts';
	import { m } from '#lib/i18n/store.svelte.ts';
	import { errorCopy } from '#lib/i18n/error_copy.ts';
	import { showToast } from '#lib/stores/toast.svelte.ts';
	import { auth } from '#lib/stores/auth.svelte.ts';
	import {
		appNameFor,
		planAppChangeLines,
		type PlanAppChangeLine,
		type PlanAppChangeLines,
		type PlanAppGoalChange,
		type PlanAppWorkoutState,
	} from '#lib/training/plan_app_change.ts';
	import { fmtHms, parseISO } from '#lib/training/training.ts';
	import { workoutKindLabel } from '#lib/training/workout_labels.ts';
	import { handsFocus } from '#lib/util/focus_handoff.ts';

	interface Props {
		planId: string;
		onchanged?: () => void | Promise<void>;
	}
	let { planId, onchanged }: Props = $props();

	type Card =
		| { kind: 'plan-draft'; row: PlanAppChangeDraft; app: string; lines: PlanAppChangeLines }
		| { kind: 'saved'; row: PlanAppChange; app: string; lines: PlanAppChangeLines };

	let cards = $state<Card[]>([]);
	let failed = $state(false);
	let busy = $state(false);
	let confirming = $state<Card | null>(null);
	let refusals = $state<Record<string, string>>({});

	async function load(id: string): Promise<void> {
		try {
			const { drafts, changes, appNames } = await fetchPlanAppChanges(id);
			if (id !== planId) return;
			const name = (clientId: string | null, clientName: string | null) =>
				appNameFor(clientId, clientName, appNames) ?? m('planAppChange.unknownApp');
			cards = [
				...drafts.map(
					(row): Card => ({ kind: 'plan-draft', row, app: name(row.client_id, null), lines: planAppChangeLines(row.changes, row.goal) }),
				),
				...changes.map(
					(row): Card => ({
						kind: 'saved',
						row,
						app: name(row.client_id, row.client_name),
						lines: planAppChangeLines(row.changes, row.goal),
					}),
				),
			];
			failed = false;
		} catch (e) {
			if (id !== planId) return;
			console.error('[plan app change] load failed', e);
			failed = true;
		}
	}

	// Derived, so the page re-reading the same plan is not a change of plan.
	const shownPlanId = $derived(planId);

	$effect(() => {
		const id = shownPlanId;
		cards = [];
		failed = false;
		refusals = {};
		if (auth.user) void load(id);
	});

	function dayLabel(iso: string): string {
		return parseISO(iso).toLocaleDateString(activeFormatLocale(), {
			weekday: 'short',
			day: 'numeric',
			month: 'short',
		});
	}

	function when(iso: string): string {
		return new Date(iso).toLocaleString(activeFormatLocale(), {
			day: 'numeric',
			month: 'short',
			hour: 'numeric',
			minute: '2-digit',
		});
	}

	/// A race's time is its goal, so it is said beside the distance; any other
	/// workout has one size.
	function describe(s: PlanAppWorkoutState): string {
		const parts: (string | null)[] = [dayLabel(s.scheduledDate), workoutKindLabel(s.kind)];
		const distance = s.distanceM === null ? null : fmtKm(s.distanceM);
		if (s.kind === 'race') {
			parts.push(
				s.raceName,
				distance,
				s.durationS === null ? null : m('planAppChange.raceGoal', { time: fmtHms(s.durationS) }),
				s.racePriority === null ? null : m('planAppChange.racePriority', { priority: s.racePriority }),
			);
		} else {
			parts.push(distance ?? (s.durationS === null ? null : m('planChange.minutes', { n: Math.round(s.durationS / 60) })));
		}
		return parts.filter((p) => p !== null).join(' · ');
	}

	function goalText(g: PlanAppGoalChange): string {
		const time = (s: number | null) => (s === null ? m('planAppChange.goalNone') : fmtHms(s));
		return m('planAppChange.lineGoal', { from: time(g.beforeS), to: time(g.afterS) });
	}

	function lineText(l: PlanAppChangeLine): string {
		switch (l.kind) {
			case 'added':
				return m('planAppChange.lineAdded', { line: describe(l.after) });
			case 'skipped':
				return m('planAppChange.lineSkipped', { line: describe(l.after) });
			case 'unskipped':
				return m('planAppChange.lineUnskipped', { line: describe(l.after) });
			case 'moved':
				return m('planAppChange.lineMoved', { from: describe(l.before), to: dayLabel(l.after.scheduledDate) });
			case 'changed':
				return m('planAppChange.lineChanged', { from: describe(l.before), to: describe(l.after) });
		}
	}

	/// The sentence for a refused undo, naming the day the database named.
	function refusalText(e: unknown): string | null {
		if (!(e instanceof AppError) || !e.key.startsWith('planAppChange.undoRefused')) return null;
		const date = e.params?.date;
		return m(e.key, { date: typeof date === 'string' ? dayLabel(date) : m('planAppChange.aDay') });
	}

	async function act(card: Card): Promise<void> {
		confirming = null;
		if (busy) return;
		busy = true;
		try {
			if (card.kind === 'saved') {
				await undoPlanAppChange(card.row.id);
				showToast(m('planAppChange.undoneToast'));
			} else {
				await discardPlanAppChangeDraft(card.row.id);
				showToast(m('planAppChange.discardedToast'));
			}
			await load(planId);
			await onchanged?.();
		} catch (e) {
			const refusal = card.kind === 'saved' ? refusalText(e) : null;
			if (refusal) {
				refusals = { ...refusals, [card.row.id]: refusal };
			} else if (e instanceof AppError && e.key === 'planAppChange.discardRefusedGone') {
				showToast(m(e.key));
				await onchanged?.();
			} else {
				showToast(
					card.kind === 'saved'
						? m('planAppChange.undoFailed', { error: errorCopy(e, m, 'plan app change undo') })
						: m('planAppChange.discardFailed', { error: errorCopy(e, m, 'plan app change discard') }),
					'error',
				);
			}
			await load(planId);
		} finally {
			busy = false;
		}
	}
</script>

{#if failed}
	<p class="load-failed" role="alert" data-testid="plan-app-changes-load-failed">
		{m('planAppChange.loadFailed')}
		<button type="button" class="btn btn-secondary btn-sm" onclick={handsFocus(() => load(planId), ['[data-testid="plan-app-changes-load-failed"] button', '[data-testid="plan-app-changes"] h2', '#main-content h1'])}>
			{m('planChange.retry')}
		</button>
	</p>
{:else if cards.length > 0}
	<section class="app-changes" aria-label={m('planAppChange.title')} data-testid="plan-app-changes">
		<h2 class="heading">{m('planAppChange.title')}</h2>
		{#each cards as card (card.kind + card.row.id)}
			<article
				class="app-change"
				class:plan-draft={card.kind === 'plan-draft'}
				data-testid={card.kind === 'plan-draft' ? 'plan-app-change-draft' : 'plan-app-change'}
				data-undone={card.kind === 'saved' && card.row.undone_at ? 'true' : undefined}
			>
				<p class="title">
					<span class="badge" data-testid="plan-app-change-badge">
						<span class="material-symbols" aria-hidden="true">auto_awesome</span>
						{card.kind === 'plan-draft'
							? m('planAppChange.draftTitle', { app: card.app })
							: m('planAppChange.madeWith', { app: card.app })}
					</span>
					<time datetime={card.row.created_at}>{when(card.row.created_at)}</time>
				</p>
				<ul class="diff">
					{#if card.lines.goal}
						<li data-testid="plan-app-change-goal">{goalText(card.lines.goal)}</li>
						{#if card.lines.goal.pacesFollow}
							<li>{m('planAppChange.lineGoalPaces')}</li>
						{/if}
					{/if}
					{#each card.lines.lines as l, i (i)}
						<li>{lineText(l)}</li>
					{/each}
				</ul>
				{#if card.lines.unreadable > 0}
					<p class="note">{m('planChange.unreadable')}</p>
				{/if}
				{#if card.kind === 'plan-draft'}
					<p class="note">{m('planAppChange.draftHint', { app: card.app })}</p>
					<div class="actions">
						<button
							type="button"
							class="btn btn-secondary btn-sm"
							disabled={busy}
							onclick={() => (confirming = card)}
							data-testid="plan-app-change-discard"
						>
							{m('planAppChange.discard')}
						</button>
					</div>
				{:else if card.row.undone_at}
					<p class="note" data-testid="plan-app-change-undone">
						{m('planAppChange.undoneAt', { when: when(card.row.undone_at) })}
					</p>
				{:else}
					{#if refusals[card.row.id]}
						<p class="refusal" role="alert" data-testid="plan-app-change-refusal">{refusals[card.row.id]}</p>
					{/if}
					<div class="actions">
						<button
							type="button"
							class="btn btn-outline btn-sm"
							disabled={busy}
							aria-busy={busy}
							onclick={() => (confirming = card)}
							data-testid="plan-app-change-undo"
						>
							<span class="material-symbols" aria-hidden="true">undo</span>
							{m('planAppChange.undo')}
						</button>
					</div>
				{/if}
			</article>
		{/each}
	</section>
{/if}

<ConfirmDialog
	open={confirming !== null}
	danger={confirming?.kind === 'plan-draft'}
	data-testid="plan-app-change-confirm"
	title={confirming?.kind === 'plan-draft'
		? m('planAppChange.discardConfirmTitle')
		: m('planAppChange.undoConfirmTitle', { app: confirming?.app ?? '' })}
	message={confirming?.kind === 'plan-draft'
		? m('planAppChange.discardConfirmMessage')
		: m('planAppChange.undoConfirmMessage')}
	confirmLabel={confirming?.kind === 'plan-draft' ? m('planAppChange.discard') : m('planAppChange.undo')}
	cancelLabel={m('planChange.keep')}
	onconfirm={() => {
		if (confirming) return act(confirming);
	}}
	oncancel={() => (confirming = null)}
/>

<style>
	.app-changes {
		display: flex;
		flex-direction: column;
		gap: 0.5rem;
		margin: 0.5rem 0;
	}
	.heading {
		font-size: 1rem;
		margin: 0;
	}
	.app-change {
		padding: 0.75rem;
		border: 1px solid var(--color-border);
		border-radius: var(--radius-md);
		background: var(--color-bg);
		font-size: 0.9rem;
	}
	.app-change.plan-draft {
		border-style: dashed;
	}
	.title {
		display: flex;
		flex-wrap: wrap;
		gap: 0.5rem;
		align-items: center;
		justify-content: space-between;
		margin: 0 0 0.25rem;
	}
	.badge {
		display: inline-flex;
		align-items: center;
		gap: 0.25rem;
		font-weight: 600;
	}
	.badge .material-symbols {
		font-size: 1.1rem;
	}
	time {
		color: var(--color-text-secondary);
		font-size: 0.85rem;
	}
	.diff {
		margin: 0.25rem 0;
		padding-inline-start: 1.25rem;
		overflow-wrap: anywhere;
	}
	.note {
		color: var(--color-text-secondary);
		margin: 0.25rem 0;
	}
	.refusal {
		color: var(--color-danger-text);
		margin: 0.25rem 0;
	}
	.actions {
		display: flex;
		gap: 0.5rem;
		justify-content: flex-end;
		flex-wrap: wrap;
	}
	.actions .material-symbols {
		font-size: 1.1rem;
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
