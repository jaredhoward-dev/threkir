<script lang="ts">
	import { untrack } from 'svelte';
	import { handsFocus } from '#lib/util/focus_handoff.ts';
	import { m } from '#lib/i18n/store.svelte.ts';
	import { errorCopy } from '#lib/i18n/error_copy.ts';
	import { formatDateShort } from '#lib/format/time.ts';
	import { fmtKm } from '#lib/format/units.svelte.ts';
	import { isPro } from '#lib/settings/features.ts';
	import { showToast } from '#lib/stores/toast.svelte.ts';
	import { thrownMessage } from '#lib/core/supabase_error.ts';
	import {
		autoAdjustPlan,
		type AutoAdjustResult,
		type AutoAdjustTrigger,
		type AutoAdjustWorkoutState
	} from '#lib/training/plan_auto_adjust.ts';
	import {
		adjustErrorKind,
		adjustmentCoversRecentMiss,
		createApplyAttempts,
		handledOccurrenceKeys,
		headlineChange,
		latestAdjustment,
		occurrenceHandled,
		resultAdjustmentLines,
		returnForEngine,
		revertOutcome,
		stretchedLongIds,
		type AdjustmentLine,
		type AdjustmentRow,
		type AdjustmentView
	} from '#lib/training/plan_adjust_view.ts';
	import {
		applyPlanAdjustment,
		coachLinkIsActive,
		listPlanAdjustments,
		planReturnState,
		revertPlanAdjustment
	} from '#lib/training/plan_adjustments_client.ts';
	import type { ReplanWeek } from '#lib/training/plan_replan.ts';
	import { workoutKindLabel } from '#lib/training/workout_labels.ts';
	import ProUpsellLink from '#lib/components/ProUpsellLink.svelte';
	import HelpLink from '#lib/components/help/HelpLink.svelte';

	/// The plan that adjusts itself (issue #1753). On open it runs the engine
	/// over the host's re-plan input. For a Pro runner a result is applied once
	/// and the card says what changed and why, with Keep the original week; a
	/// free runner's plan is not written and one line says what Pro would have
	/// changed. Auxiliary (L4): nothing here can fail the plan page.
	interface Props {
		planId: string;
		today: string;
		/// The host's gate: the viewer's own active, unfinished, non-template
		/// plan, from a coach or not, its runs read, and no break offer
		/// showing or pending (the offer outranks this card).
		active: boolean;
		weeks: () => ReplanWeek[];
		/// The workouts whose miss the runner already answered
		/// (`answeredWorkoutIds`): the engine starts nothing for them.
		answeredIds: string[];
		/// The plan's stored steps by workout id.
		structures: () => Record<string, unknown>;
		/// The pause the runner has just come back from (`autoAdjustPause`).
		pause?: { fromIso: string; untilIso: string } | null;
		/// The pause that counts once the one stored on the plan row is spent.
		pauseIfSpent?: { fromIso: string; untilIso: string } | null;
		/// The plan's rows changed on the server: read them again, in place.
		onchanged: () => void | Promise<void>;
		/// `covers`: this card answers the miss the missed-workout prompt
		/// would ask about, or may be about to. `checked`: the check for the
		/// plan as it stands has finished, so `covers` is its answer.
		oncovers: (covers: boolean, checked: boolean) => void;
		/// The long runs an adjustment made longer and nobody put back, whenever
		/// the rows are read: the host's own re-plan stretches none of them again.
		onstretched?: (workoutIds: string[]) => void;
		/// The coach who assigned the plan, when one did and it is not the
		/// runner. While their link is active the server tells them of each
		/// adjustment and lets them read it, and the card says so.
		coachId?: string | null;
	}
	let {
		planId,
		today,
		active,
		weeks,
		answeredIds,
		structures,
		pause = null,
		pauseIfSpent = null,
		onchanged,
		oncovers,
		onstretched,
		coachId = null
	}: Props = $props();

	// Each a memoised copy: the host's `plan.id` getter fires on every reload
	// of the plan, and the check must only start again when a value changes.
	const id = $derived(planId);
	const day = $derived(today);
	const pauseFrom = $derived(pause?.fromIso ?? null);
	const pauseUntil = $derived(pause?.untilIso ?? null);
	const spentUntil = $derived(pauseIfSpent?.untilIso ?? null);
	const pro = $derived(isPro());
	const answeredKey = $derived(answeredIds.join(' '));

	let view = $state<AdjustmentView | null>(null);
	let wouldChange = $state<{ trigger: AutoAdjustTrigger; lines: AdjustmentLine[] } | null>(null);
	let checkFailed = $state(false);
	let checking = $state(false);
	let checked = $state(false);
	let busy = $state(false);

	const coach = $derived(coachId);
	let coachTold = $state(false);
	$effect(() => {
		const who = coach;
		coachTold = false;
		if (!active || !who) return;
		// Fails closed: when the link cannot be read the sentence stays away.
		coachLinkIsActive(who)
			.then((linked) => {
				if (coach === who) coachTold = linked;
			})
			.catch((e) => console.error('plan adjust: the coach link read failed', { message: thrownMessage(e) }));
	});

	const attempts = createApplyAttempts();
	let run = 0;

	function describe(result: AutoAdjustResult): void {
		const lines = resultAdjustmentLines(result);
		wouldChange = lines.length > 0 ? { trigger: result.trigger, lines } : null;
	}

	/// A stretch the runner put back is theirs to ask for again by hand.
	function tellStretched(rows: AdjustmentRow[]): void {
		onstretched?.(stretchedLongIds(rows.filter((r) => r.reverted_at == null)));
	}

	async function check(): Promise<void> {
		const mine = ++run;
		checking = true;
		checked = false;
		checkFailed = false;
		try {
			let rows: AdjustmentRow[] = await listPlanAdjustments(planId);
			if (mine !== run) return;
			tellStretched(rows);
			const back = await returnForEngine({
				pause,
				pauseIfSpent,
				todayIso: today,
				ask: () => planReturnState(planId),
				onError: (e) => console.error('plan adjust: the return state read failed', { message: thrownMessage(e) })
			});
			if (mine !== run) return;
			let result: AutoAdjustResult | null = null;
			try {
				result = autoAdjustPlan({
					planId,
					weeks: weeks(),
					todayIso: today,
					...back,
					handledKeys: handledOccurrenceKeys(rows),
					answeredIds,
					stretchedIds: stretchedLongIds(rows),
					structures: structures()
				});
			} catch (e) {
				console.error('plan adjust: the engine failed', { message: thrownMessage(e) });
			}
			let described: AutoAdjustResult | null = null;
			if (result && result.changes.length > 0 && !occurrenceHandled(rows, result.occurrenceKey)) {
				const key = `${planId}:${result.occurrenceKey}`;
				if (!isPro()) {
					described = result;
				} else if (attempts.mayApply(key)) {
					attempts.begin(key);
					try {
						await applyPlanAdjustment(planId, result);
						await onchanged();
						rows = await listPlanAdjustments(planId);
					} catch (e) {
						const kind = adjustErrorKind(e);
						if (kind === 'pro_required') {
							described = result;
						} else if (kind === 'stale') {
							// Freed before the plan is read again: whichever check
							// runs next, this one or one the reload starts, retries.
							const again = attempts.stale(key);
							await onchanged();
							if (mine === run && again) return await check();
						} else if (kind === 'failed') {
							attempts.failed(key);
							throw e;
						} else if (kind === 'refused') {
							console.error('plan adjust: the server refused the change', { message: thrownMessage(e) });
						}
					}
				}
			}
			if (mine !== run) return;
			tellStretched(rows);
			view = latestAdjustment(rows, Date.now());
			if (described) describe(described);
			else wouldChange = null;
		} catch (e) {
			if (mine !== run) return;
			console.error('plan adjust: the check failed', { message: thrownMessage(e) });
			checkFailed = true;
		} finally {
			if (mine === run) {
				checking = false;
				checked = true;
			}
		}
	}

	$effect(() => {
		void id;
		void day;
		void pauseFrom;
		void pauseUntil;
		void spentUntil;
		void pro;
		void answeredKey;
		if (active) {
			untrack(() => void check());
		} else {
			run++;
			view = null;
			wouldChange = null;
			checkFailed = false;
			checking = false;
			checked = false;
		}
	});

	$effect(() => {
		const covers = active && (checking || adjustmentCoversRecentMiss(view, Date.now()));
		const done = active && checked;
		untrack(() => oncovers(covers, done));
	});

	async function keepOriginal(): Promise<void> {
		const shown = view;
		if (!shown || busy) return;
		busy = true;
		try {
			const restored = await revertPlanAdjustment(shown.id);
			view = null;
			const outcome = revertOutcome(restored, shown.changeCount);
			showToast(
				outcome === 'all'
					? m('planAdjust.kept')
					: outcome === 'some'
						? m('planAdjust.keptSome', { n: restored, total: shown.changeCount })
						: m('planAdjust.keptNone')
			);
			await onchanged();
			await check();
		} catch (e) {
			showToast(m('planAdjust.keepFailed', { error: errorCopy(e, m, 'planAdjust.keepFailed') }), 'error');
		} finally {
			busy = false;
		}
	}

	const wouldLine = $derived(wouldChange ? proText(wouldChange) : null);

	function stateText(s: AutoAdjustWorkoutState): string {
		const date = formatDateShort(s.scheduledDate);
		const kind = workoutKindLabel(s.kind);
		return s.targetDistanceM != null && s.targetDistanceM > 0
			? m('planAdjust.state', { date, kind, distance: fmtKm(s.targetDistanceM) })
			: m('planAdjust.stateNoDistance', { date, kind });
	}

	function whyText(trigger: AutoAdjustTrigger): string {
		switch (trigger) {
			case 'missed_session':
				return m('planAdjust.whyMissedSession');
			case 'missed_long_run':
				return m('planAdjust.whyMissedLongRun');
			case 'missed_days':
				return m('planAdjust.whyMissedDays');
			case 'pause_return':
				return m('planAdjust.whyPauseReturn');
		}
	}

	function proText(would: { trigger: AutoAdjustTrigger; lines: AdjustmentLine[] }): string | null {
		const head = headlineChange(would.trigger, would.lines);
		if (!head) return null;
		const before = stateText(head.line.before);
		const after = stateText(head.line.after);
		return head.others > 0
			? m('planAdjust.proChanges', { before, after, n: head.others })
			: m('planAdjust.proChange', { before, after });
	}
</script>

<div class="live-region" role="status">
	{#if active && checkFailed && !view && !wouldLine}
		<p class="plan-adjust-pro" data-testid="plan-adjust-failed">
			<span>{m('planAdjust.checkFailed')}</span>
			<button type="button" class="btn btn-outline btn-sm" onclick={handsFocus(() => check())}>
				{m('planAdjust.retry')}
			</button>
		</p>
	{/if}
</div>
{#if active && view}
	<section class="plan-adjust" aria-labelledby="plan-adjust-title" data-testid="plan-adjust-card">
		<span class="material-symbols plan-adjust-icon" aria-hidden="true">event_repeat</span>
		<div class="plan-adjust-body">
			<h3 id="plan-adjust-title">{m('planAdjust.title')}</h3>
			<p data-testid="plan-adjust-why">{whyText(view.trigger)}</p>
			<ul class="plan-adjust-lines" aria-label={m('planAdjust.changesLabel')}>
				{#each view.lines as line (line.workoutId)}
					<li data-testid="plan-adjust-line">
						<span class="plan-adjust-before">{stateText(line.before)}</span>
						<span aria-hidden="true">→</span>
						<span class="visually-hidden">{m('planAdjust.becomes')}</span>
						<span class="plan-adjust-after">{stateText(line.after)}</span>
					</li>
				{/each}
			</ul>
			{#if coachTold}
				<p data-testid="plan-adjust-coach-told">{m('planAdjust.coachTold')}</p>
			{/if}
			<div class="plan-adjust-actions">
				<button
					type="button"
					class="btn btn-outline btn-sm"
					aria-disabled={busy}
					data-testid="plan-adjust-keep"
					onclick={handsFocus(keepOriginal)}
				>
					{m('planAdjust.keep')}
				</button>
				<HelpLink guide="your-plan-adjusts-when-you-miss-a-session" />
			</div>
		</div>
	</section>
{:else if active && wouldLine}
	<p class="plan-adjust-pro">
		<ProUpsellLink message={wouldLine} testid="plan-adjust-pro-line" />
	</p>
{/if}

<style>
	.plan-adjust {
		display: flex;
		align-items: flex-start;
		gap: var(--space-md);
		margin: var(--space-md) 0;
		padding: var(--space-md) var(--space-lg);
		background: var(--color-surface);
		border: 1px solid var(--color-border);
		border-radius: var(--radius-md);
		color: var(--color-text);
	}
	.plan-adjust-icon {
		color: var(--color-primary);
	}
	.plan-adjust-body {
		flex: 1;
		min-width: 0;
	}
	.plan-adjust-body h3 {
		margin: 0;
		font-size: 1rem;
	}
	.plan-adjust-body p {
		margin: var(--space-xs) 0 0;
		color: var(--color-text-secondary);
	}
	.plan-adjust-lines {
		margin: var(--space-sm) 0 0;
		padding: 0;
		list-style: none;
	}
	.plan-adjust-lines li {
		display: flex;
		flex-wrap: wrap;
		gap: 0 var(--space-sm);
		padding: var(--space-xs) 0;
		overflow-wrap: anywhere;
	}
	.plan-adjust-before {
		color: var(--color-text-secondary);
	}
	.plan-adjust-after {
		font-weight: 600;
	}
	.plan-adjust-actions {
		display: flex;
		flex-wrap: wrap;
		align-items: center;
		gap: var(--space-sm);
		margin-top: var(--space-md);
	}
	.plan-adjust-pro {
		display: flex;
		flex-wrap: wrap;
		align-items: center;
		gap: var(--space-xs) var(--space-sm);
		margin: var(--space-sm) 0;
		color: var(--color-text-secondary);
	}
</style>
