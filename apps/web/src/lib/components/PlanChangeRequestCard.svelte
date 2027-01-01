<script lang="ts">
	// One suggested change to a coach-assigned plan (issue #1215 Phase 2,
	// decisions § 2382), shown to its athlete and its coach as a system card:
	// a structured before → after diff, never AI text. The coach approves all
	// of it or the lines they keep ticked, or declines with an optional note;
	// the athlete can withdraw it or apply it themselves. Every write is an RPC
	// that re-checks the caller and the change.
	import { charLimit, refuseTooLong } from '#lib/util/char_limit.svelte.ts';
	import ConfirmDialog from '#lib/components/ConfirmDialog.svelte';
	import {
		applyPlanChangeMyself,
		decidePlanChange,
		withdrawPlanChange,
		type PlanChangeRequest,
	} from '#lib/core/data.ts';
	import { fmtKm } from '#lib/format/units.svelte.ts';
	import { m } from '#lib/i18n/store.svelte.ts';
	import { handsFocus } from '#lib/util/focus_handoff.ts';
	import { errorCopy } from '#lib/i18n/error_copy.ts';
	import { showToast } from '#lib/stores/toast.svelte.ts';
	import {
		parsePlanChangeStatus,
		planChangeRaceLines,
		type PlanChangeLines,
		type PlanChangeWarnings,
		type PlanChangeWorkoutState,
	} from '#lib/training/plan_change.ts';
	import { planAppChangeLineTexts, planChangeWarningText, planDayLabel } from '#lib/training/plan_app_change_text.ts';
	import { todayISO } from '#lib/training/training.ts';
	import { workoutKindLabel } from '#lib/training/workout_labels.ts';

	const PLAN_CHANGE_NOTE_MAX = 500;

	interface Props {
		request: PlanChangeRequest;
		lines: PlanChangeLines;
		/// The load check, for the coach of a pending request; null otherwise,
		/// and until the first one answers.
		warnings: PlanChangeWarnings | null;
		checking: boolean;
		viewerId: string;
		onchanged: () => void | Promise<void>;
		onrecheck: () => void | Promise<void>;
	}
	let { request, lines, warnings, checking, viewerId, onchanged, onrecheck }: Props = $props();

	const status = $derived(parsePlanChangeStatus(request.status));
	const isCoach = $derived(viewerId === request.coach_id);
	const pending = $derived(status === 'pending');

	let excluded = $state<Set<string>>(new Set());
	let note = $state('');
	let busy = $state(false);
	let confirmWithdraw = $state(false);
	// An answer takes the buttons away and changes this line.
	let statusEl = $state<HTMLElement>();

	const totalLines = $derived(lines.workouts.length + lines.weeks.length);
	const race = $derived(planChangeRaceLines(request.race));
	const canApprove = $derived(race ? race.unreadable === 0 : totalLines > excluded.size);

	function statusLabel(): string {
		switch (status) {
			case 'pending':
				return isCoach ? m('planChange.waitingForYou') : m('planChange.waitingForCoach');
			case 'approved':
				return request.edited_by_coach ? m('planChange.approvedInPartByCoach') : m('planChange.approvedByCoach');
			case 'declined':
				return m('planChange.declinedByCoach');
			case 'withdrawn':
				return m('planChange.withdrawnByAthlete');
			case 'overridden':
				return m('planChange.appliedByAthlete');
			default:
				return '';
		}
	}

	function describe(s: PlanChangeWorkoutState): string {
		const size =
			s.distanceM != null && s.distanceM > 0
				? ` · ${fmtKm(s.distanceM)}`
				: s.durationS != null && s.durationS > 0
					? ` · ${m('planChange.minutes', { n: Math.round(s.durationS / 60) })}`
					: '';
		return `${planDayLabel(s.scheduledDate)} · ${workoutKindLabel(s.kind)}${size}`;
	}

	function toggle(id: string, keep: boolean): void {
		const next = new Set(excluded);
		if (keep) next.delete(id);
		else next.add(id);
		excluded = next;
	}

	async function run(action: () => Promise<void>, done: string): Promise<void> {
		if (busy) return;
		busy = true;
		try {
			await action();
			showToast(done);
			await onchanged();
		} catch (e) {
			const stale = race !== null && (e as { code?: unknown } | null)?.code === '55000';
			showToast(
				stale ? m('planChange.planChangedSince') : m('planChange.failed', { error: errorCopy(e, m, 'plan change request') }),
				'error',
			);
		} finally {
			busy = false;
		}
	}

	async function approve(): Promise<void> {
		if (refuseTooLong([note, PLAN_CHANGE_NOTE_MAX])) return;
		if (busy) return;
		const partial = excluded.size > 0;
		const workoutIds = partial ? lines.workouts.map((l) => l.workoutId).filter((id) => !excluded.has(id)) : null;
		const weekIds = partial ? lines.weeks.map((l) => l.weekId).filter((id) => !excluded.has(id)) : null;
		await run(
			() => decidePlanChange(request.id, true, todayISO(), workoutIds, weekIds, note.trim() || null, race !== null),
			m('planChange.approvedToast'),
		);
	}

	async function decline(): Promise<void> {
		if (refuseTooLong([note, PLAN_CHANGE_NOTE_MAX])) return;
		if (busy) return;
		await run(
			() => decidePlanChange(request.id, false, todayISO(), null, null, note.trim() || null, false),
			m('planChange.declinedToast'),
		);
	}

	async function recheck(): Promise<void> {
		if (checking) return;
		await onrecheck();
	}

	function withdraw(): Promise<void> {
		confirmWithdraw = false;
		return run(() => withdrawPlanChange(request.id), m('planChange.withdrawnToast'));
	}

	async function applyMyself(): Promise<void> {
		if (busy) return;
		await run(() => applyPlanChangeMyself(request.id, todayISO()), m('planChange.appliedToast'));
	}
</script>

<section
	class={['plan-change', { pending }]}
	aria-label={m('planChange.title')}
	data-testid="plan-change-request"
	data-status={request.status}
>
	<p class="title">
		<span class="material-symbols" aria-hidden="true">tune</span>
		{m('planChange.title')}
	</p>
	<p class="status" bind:this={statusEl} data-testid="plan-change-status">{statusLabel()}</p>

	<ul class="diff">
		{#each race ? planAppChangeLineTexts(race) : [] as text, i (i)}
			<li data-testid="plan-change-race">{text}</li>
		{/each}
		{#each lines.workouts as l (l.workoutId)}
			<li>
				{#if isCoach && pending}
					<input
						type="checkbox"
						checked={!excluded.has(l.workoutId)}
						onchange={(e) => toggle(l.workoutId, e.currentTarget.checked)}
						aria-label={m('planChange.includeLine', { line: describe(l.before) })}
						disabled={busy}
						data-testid="plan-change-line-toggle"
					/>
				{/if}
				<span class="before">{describe(l.before)}</span>
				<span class="material-symbols" aria-hidden="true">arrow_forward</span>
				<span class="after">{l.after.skipped ? m('planChange.skipped') : describe(l.after)}</span>
			</li>
		{/each}
		{#each lines.weeks as w (w.weekId)}
			<li>
				{#if isCoach && pending}
					<input
						type="checkbox"
						checked={!excluded.has(w.weekId)}
						onchange={(e) => toggle(w.weekId, e.currentTarget.checked)}
						aria-label={m('planChange.includeLine', { line: m('planChange.weekLabel', { n: w.weekIndex + 1 }) })}
						disabled={busy}
						data-testid="plan-change-line-toggle"
					/>
				{/if}
				{m('planChange.weekTarget', {
					n: w.weekIndex + 1,
					from: fmtKm(w.beforeM ?? 0),
					to: fmtKm(w.afterM ?? 0),
				})}
			</li>
		{/each}
	</ul>
	{#if lines.unreadable > 0 || (race && race.unreadable > 0)}
		<p class="note">{m('planChange.unreadable')}</p>
	{/if}
	{#if request.coach_note}
		<p class="coach-note" data-testid="plan-change-note">{m('planChange.coachNote', { note: request.coach_note })}</p>
	{/if}

	{#if pending && isCoach}
		<div class="load-check">
			<div role="status">
				{#if checking}
					<p data-testid="plan-change-checking">{m('clubVerification.checking')}</p>
				{:else if warnings && !warnings.checked}
					<p data-testid="plan-change-unchecked">{m('planChange.warnUnchecked')}</p>
				{:else if warnings}
					{#if warnings.leftOut}
						<p data-testid="plan-change-left-out">{m('planChange.warnLeftOut')}</p>
					{/if}
					{#if warnings.warnings.length > 0}
						<div class="warnings" data-testid="plan-change-warnings">
							<p>{warnings.leftOut ? m('planChange.warnTitleRest') : m('planChange.warnTitle')}</p>
							<ul>
								{#each warnings.warnings as w, i (i)}
									<li>{planChangeWarningText(w)}</li>
								{/each}
							</ul>
						</div>
					{/if}
				{/if}
			</div>
			{#if warnings && !warnings.checked}
				<button
					type="button"
					class="btn btn-secondary btn-sm"
					onclick={handsFocus(recheck, () => statusEl)}
					aria-disabled={checking}
					data-testid="plan-change-recheck"
				>
					{m('planChange.retry')}
				</button>
			{/if}
		</div>
		<label class="note-field">
			<span>{m('planChange.noteLabel')}</span>
			<textarea
				bind:value={note}
				rows="2"
				{@attach charLimit(PLAN_CHANGE_NOTE_MAX, () => note)}
				placeholder={m('planChange.notePlaceholder')}
				readonly={busy}
				data-testid="plan-change-note-input"
			></textarea>
		</label>
		<div class="actions">
			<button type="button" class="btn btn-secondary btn-sm" onclick={handsFocus(decline, () => statusEl)} aria-disabled={busy} data-testid="plan-change-decline">
				{m('planChange.decline')}
			</button>
			<button
				type="button"
				class="btn btn-primary btn-sm"
				onclick={handsFocus(approve, () => statusEl)}
				disabled={!canApprove}
				aria-disabled={busy}
				aria-busy={busy}
				data-testid="plan-change-approve"
			>
				{excluded.size > 0 ? m('planChange.approveSelected') : m('planChange.approve')}
			</button>
		</div>
	{:else if pending}
		<p class="note">{m('planChange.applyMyselfHint')}</p>
		<div class="actions">
			<button
				type="button"
				class="btn btn-secondary btn-sm"
				onclick={() => (busy ? undefined : (confirmWithdraw = true))}
				aria-disabled={busy}
				data-testid="plan-change-withdraw"
			>
				{m('planChange.withdraw')}
			</button>
			<button
				type="button"
				class="btn btn-outline btn-sm"
				onclick={handsFocus(applyMyself, () => statusEl)}
				aria-disabled={busy}
				aria-busy={busy}
				data-testid="plan-change-apply-myself"
			>
				{m('planChange.applyMyself')}
			</button>
		</div>
	{/if}
</section>

<ConfirmDialog
	open={confirmWithdraw}
	danger
	data-testid="plan-change-withdraw-confirm"
	title={m('planChange.withdrawConfirmTitle')}
	message={m('planChange.withdrawConfirmMessage')}
	confirmLabel={m('planChange.withdraw')}
	cancelLabel={m('planChange.keep')}
	onconfirm={withdraw}
	oncancel={() => (confirmWithdraw = false)}
	returnFocus={() => statusEl}
/>

<style>
	.plan-change {
		padding: 0.75rem;
		border: 1px solid var(--color-border);
		border-radius: var(--radius-md);
		background: var(--color-bg);
		font-size: 0.9rem;
	}
	.title {
		display: flex;
		align-items: center;
		gap: 0.35rem;
		font-weight: 600;
		margin: 0;
	}
	.title .material-symbols {
		flex-shrink: 0;
		font-size: 1.1rem;
	}
	.status {
		margin: 0.2rem 0 0.4rem;
		color: var(--color-text-secondary);
		font-size: 0.85rem;
	}
	/* The lines are flex rows, which draw no bullet to indent for. */
	.diff {
		margin: 0;
		padding: 0;
	}
	.diff li {
		display: flex;
		flex-wrap: wrap;
		align-items: center;
		gap: 0.35rem;
		padding: 0.15rem 0;
		overflow-wrap: anywhere;
	}
	.diff .before {
		color: var(--color-text-secondary);
		text-decoration: line-through;
	}
	.diff .material-symbols {
		font-size: 1rem;
		color: var(--color-text-secondary);
	}
	.note {
		font-size: 0.85rem;
		color: var(--color-text-secondary);
		margin: 0.4rem 0;
	}
	.load-check {
		display: flex;
		flex-wrap: wrap;
		align-items: center;
		gap: 0.5rem;
	}
	.load-check p {
		margin: 0.5rem 0 0;
	}
	.warnings {
		margin-top: 0.5rem;
		padding-inline-start: 0.6rem;
		border-inline-start: 3px solid var(--color-warning);
	}
	.load-check .warnings p {
		margin: 0;
		font-weight: 600;
	}
	.warnings ul {
		margin: 0.2rem 0 0;
		padding-inline-start: 1.1rem;
	}
	.coach-note {
		margin: 0.4rem 0;
		white-space: pre-wrap;
		overflow-wrap: anywhere;
	}
	.note-field {
		display: flex;
		flex-direction: column;
		gap: 0.25rem;
		margin-top: 0.5rem;
		font-size: 0.85rem;
	}
	.note-field textarea {
		width: 100%;
		font: inherit;
	}
	.actions {
		display: flex;
		gap: 0.5rem;
		justify-content: flex-end;
		flex-wrap: wrap;
		margin-top: 0.5rem;
	}
</style>
