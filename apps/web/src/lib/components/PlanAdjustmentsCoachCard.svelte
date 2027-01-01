<script lang="ts">
	import { untrack } from 'svelte';
	import { handsFocus } from '#lib/util/focus_handoff.ts';
	import { m } from '#lib/i18n/store.svelte.ts';
	import { formatDateShort } from '#lib/format/time.ts';
	import { fmtKm } from '#lib/format/units.svelte.ts';
	import { thrownMessage } from '#lib/core/supabase_error.ts';
	import type { AutoAdjustTrigger, AutoAdjustWorkoutState } from '#lib/training/plan_auto_adjust.ts';
	import {
		coachAdjustmentViews,
		coachCardState,
		type CoachAdjustmentView,
		type CoachRevert
	} from '#lib/training/plan_adjust_coach_view.ts';
	import { listPlanAdjustments } from '#lib/training/plan_adjustments_client.ts';
	import { workoutKindLabel } from '#lib/training/workout_labels.ts';

	/// What a plan the viewer assigned changed about itself (issue #1753,
	/// decisions § 3612). Read only: the coach can neither apply nor take
	/// back an adjustment, so the card has no action but Try again.
	/// Auxiliary (L4): nothing here can fail the plan page.
	interface Props {
		planId: string;
	}
	let { planId }: Props = $props();

	const id = $derived(planId);

	let views = $state<CoachAdjustmentView[]>([]);
	let loading = $state(false);
	let loaded = $state(false);
	let failed = $state(false);
	let run = 0;

	async function read(): Promise<void> {
		const mine = ++run;
		loading = true;
		failed = false;
		try {
			const rows = await listPlanAdjustments(planId);
			if (mine !== run) return;
			views = coachAdjustmentViews(rows);
			loaded = true;
		} catch (e) {
			if (mine !== run) return;
			console.error('plan adjust: the coach read failed', { message: thrownMessage(e) });
			views = [];
			failed = true;
		} finally {
			if (mine === run) loading = false;
		}
	}

	$effect(() => {
		void id;
		untrack(() => {
			views = [];
			loaded = false;
			void read();
		});
	});

	const shown = $derived(coachCardState({ loading, failed, loaded, count: views.length }));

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
				return m('planAdjust.coachWhyMissedSession');
			case 'missed_long_run':
				return m('planAdjust.coachWhyMissedLongRun');
			case 'missed_days':
				return m('planAdjust.coachWhyMissedDays');
			case 'pause_return':
				return m('planAdjust.coachWhyPauseReturn');
		}
	}

	function revertText(revert: CoachRevert): string {
		switch (revert.outcome) {
			case 'some':
				return m('planAdjust.coachRevertedSome', { n: revert.restored, total: revert.total });
			case 'none':
				return m('planAdjust.coachRevertedNone');
			case 'all':
			case 'unknown':
				return m('planAdjust.coachReverted');
		}
	}

	function dayText(ms: number): string {
		const d = new Date(ms);
		const iso = `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`;
		return m('planAdjust.coachWhen', { date: formatDateShort(iso) });
	}
</script>

<section
	class="coach-adjust"
	aria-labelledby="coach-adjust-title"
	aria-busy={loading && shown !== 'loading'}
	data-testid="coach-adjust-card"
	data-state={shown}
>
	<span class="material-symbols coach-adjust-icon" aria-hidden="true">event_repeat</span>
	<div class="coach-adjust-body">
		<h3 id="coach-adjust-title">{m('planAdjust.coachTitle')}</h3>
		<div class="live-region" role="status">
			{#if shown === 'failed'}
				<p class="coach-adjust-note" data-testid="coach-adjust-failed">
					<span>{m('planAdjust.coachFailed')}</span>
					<button type="button" class="btn btn-outline btn-sm" onclick={handsFocus(() => read())}>
						{m('planAdjust.retry')}
					</button>
				</p>
			{:else if shown === 'loading'}
				<p class="coach-adjust-note" data-testid="coach-adjust-loading">
					{m('planAdjust.coachLoading')}
				</p>
			{/if}
		</div>
		{#if shown === 'failed'}
			<!-- Said in the live region above. -->
		{:else if shown === 'loading'}
			<!-- Said in the live region above. -->
		{:else if shown === 'none'}
			<p class="coach-adjust-note" data-testid="coach-adjust-none">{m('planAdjust.coachNone')}</p>
		{:else}
			<p class="coach-adjust-note">{m('planAdjust.coachIntro')}</p>
			<ol class="coach-adjust-list">
				{#each views as view (view.id)}
					<li class={['coach-adjust-item', { reverted: view.revert !== null }]} data-testid="coach-adjust-item">
						<p class="coach-adjust-when">{dayText(view.createdAtMs)}</p>
						<p data-testid="coach-adjust-why">{whyText(view.trigger)}</p>
						<ul class="coach-adjust-lines" aria-label={m('planAdjust.changesLabel')}>
							{#each view.lines as line (line.workoutId)}
								<li data-testid="coach-adjust-line">
									<span class="coach-adjust-before">{stateText(line.before)}</span>
									<span aria-hidden="true">→</span>
									<span class="visually-hidden">{m('planAdjust.becomes')}</span>
									<span class="coach-adjust-after">{stateText(line.after)}</span>
								</li>
							{/each}
						</ul>
						{#if view.revert}
							<p class="coach-adjust-reverted" data-testid="coach-adjust-reverted">
								{revertText(view.revert)}
							</p>
						{/if}
					</li>
				{/each}
			</ol>
		{/if}
	</div>
</section>

<style>
	.coach-adjust {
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
	.coach-adjust-icon {
		color: var(--color-primary);
	}
	.coach-adjust-body {
		flex: 1;
		min-width: 0;
	}
	.coach-adjust-body h3 {
		margin: 0;
		font-size: 1rem;
	}
	.coach-adjust-body p {
		margin: var(--space-xs) 0 0;
		color: var(--color-text-secondary);
	}
	.coach-adjust-note {
		display: flex;
		flex-wrap: wrap;
		align-items: center;
		gap: var(--space-xs) var(--space-sm);
	}
	.coach-adjust-list {
		margin: var(--space-sm) 0 0;
		padding: 0;
		list-style: none;
	}
	.coach-adjust-item {
		padding: var(--space-sm) 0;
		border-top: 1px solid var(--color-border);
	}
	.coach-adjust-body .coach-adjust-when {
		margin: 0;
		font-weight: 600;
		color: var(--color-text);
	}
	.coach-adjust-lines {
		margin: var(--space-xs) 0 0;
		padding: 0;
		list-style: none;
	}
	.coach-adjust-lines li {
		display: flex;
		flex-wrap: wrap;
		gap: 0 var(--space-sm);
		padding: var(--space-xs) 0;
		overflow-wrap: anywhere;
	}
	.coach-adjust-before {
		color: var(--color-text-secondary);
	}
	.coach-adjust-after {
		font-weight: 600;
	}
	.coach-adjust-item.reverted .coach-adjust-after {
		font-weight: 400;
	}
</style>
