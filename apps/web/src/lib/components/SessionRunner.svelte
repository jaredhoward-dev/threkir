<script lang="ts" module>
	import type { PacingOutcome, PacingPhase } from '#lib/social/session_pacing.ts';

	/** Where a resumed session picks up (session_resume.ts resolveResume). */
	export interface RunnerResume {
		index: number;
		outcomes: (PacingOutcome | null)[];
		activeMs: number;
		startedAtMs: number;
	}

	/** What the host persists after every transition and every few seconds. */
	export interface RunnerProgress {
		index: number;
		phase: PacingPhase;
		outcomes: (PacingOutcome | null)[];
		activeMs: number;
		startedAtMs: number;
	}
</script>

<script lang="ts">
	import { onDestroy, untrack } from 'svelte';
	import { m } from '#lib/i18n/store.svelte.ts';
	import ConfirmDialog from '#lib/components/ConfirmDialog.svelte';
	import SessionExecutionBand from '#lib/components/SessionExecutionBand.svelte';
	import {
		computeSessionAdherence,
		type SessionStep,
		type SessionStepResult,
		type SessionAdherence
	} from '#lib/social/session_steps.ts';
	import {
		DEFAULT_PACING,
		isTimedStep,
		pacingRemainingS,
		startPacing,
		tapPacing,
		tickPacing,
		type PacingConfig,
		type PacingState,
		type PacingStep,
		type PacingTap
	} from '#lib/social/session_pacing.ts';
	import {
		SESSION_RESUME_SAVE_EVERY_MS,
		accrueActiveMs,
		hasCompletedMovement,
		measuredDurationS,
		resumePacing,
		resumeResults,
		sessionIdleSinceMs
	} from '#lib/social/session_resume.ts';
	import type { SessionPlanWithItems } from '#lib/types.ts';

	interface Props {
		plan: SessionPlanWithItems;
		steps: SessionStep[];
		resumeFrom?: RunnerResume | null;
		onprogress?: (progress: RunnerProgress) => void;
		onfinish: (
			results: SessionStepResult[],
			adherence: SessionAdherence,
			durationS: number | null,
			startedAtMs: number
		) => void;
		/** Ended before the last step, with something done to save. */
		onendearly: (
			results: SessionStepResult[],
			durationS: number | null,
			startedAtMs: number
		) => void | Promise<void>;
		oncancel: () => void;
	}

	let { plan, steps, resumeFrom = null, onprogress, onfinish, onendearly, oncancel }: Props = $props();

	// Pacing runs on the monotonic clock, so a wall-clock jump (NTP, a manual
	// change, a DST-confused device) can't stretch or skip a step; only the
	// persisted anchors are wall clock (session_resume.ts).
	const clock = () => performance.now();

	const config: PacingConfig = $derived({
		...DEFAULT_PACING,
		waitBetweenSteps: plan.wait_between_steps
	});
	const pacingSteps: PacingStep[] = $derived(steps);

	let pacing = $state<PacingState>(
		untrack(() =>
			resumeFrom
				? resumePacing(steps, resumeFrom.index, resumeFrom.outcomes, clock())
				: startPacing(steps, clock(), {
						...DEFAULT_PACING,
						waitBetweenSteps: plan.wait_between_steps
					})
		)
	);
	let nowMs = $state(clock());
	const startedAtMs = untrack(() => resumeFrom?.startedAtMs ?? Date.now());
	let activeMs = untrack(() => resumeFrom?.activeMs ?? 0);
	let sampleMs = untrack(() => nowMs);
	let savedMs = untrack(() => nowMs);
	let confirmEnd = $state(false);
	let heldForDialog = false;
	let finished = false;

	let runnerEl = $state<HTMLDivElement | null>(null);
	let prevFocus: HTMLElement | null = null;

	const currentIndex = $derived(pacing.index);
	const current = $derived(currentIndex < steps.length ? steps[currentIndex] : null);
	const phase = $derived(pacing.phase);
	const shownPhase = $derived(phase === 'paused' ? pacing.pausedFrom : phase);
	const remainingS = $derived(pacingRemainingS(pacing, pacingSteps, nowMs, config));
	const stepRemainingS = $derived(shownPhase === 'running' ? remainingS : null);
	// Spoken once per phase change by the always-mounted status region; the
	// countdown itself is a silent role="timer" (decisions § 736).
	const leadInLabel = $derived(
		shownPhase === 'switching'
			? m('session.run.switchSides')
			: shownPhase === 'lead_in'
				? m('session.run.getReady')
				: ''
	);
	const canPause = $derived(
		phase === 'paused' ||
			phase === 'lead_in' ||
			phase === 'switching' ||
			(phase === 'running' && !!current && isTimedStep(current))
	);

	// The ticker only reads the clock; every transition is session_pacing's,
	// which places each phase boundary exactly, so a throttled background tab
	// can't stretch or shorten a step.
	const ticker = setInterval(() => {
		try {
			const before = pacing;
			advance(clock());
			pacing = tickPacing(pacing, pacingSteps, nowMs, config);
			if (
				pacing.index !== before.index ||
				pacing.phase !== before.phase ||
				nowMs - savedMs >= SESSION_RESUME_SAVE_EVERY_MS
			) {
				report();
			}
		} catch (e) {
			// L4 auxiliary: a tick failure must never wedge the runner; the
			// buttons still drive the state machine.
			console.error('session runner tick failed', e);
		}
	}, 250);

	function advance(now: number) {
		activeMs = accrueActiveMs(
			activeMs,
			pacing.phase,
			sampleMs,
			now,
			sessionIdleSinceMs(pacing, pacingSteps)
		);
		sampleMs = now;
		nowMs = now;
	}

	function report() {
		savedMs = nowMs;
		if (!onprogress) return;
		try {
			onprogress({
				index: pacing.index,
				phase: pacing.phase,
				outcomes: pacing.outcomes,
				activeMs: Math.round(activeMs),
				startedAtMs
			});
		} catch (e) {
			// L4 auxiliary: a failed save must never stop the workout.
			console.error('session runner progress save failed', e);
		}
	}

	function tap(kind: PacingTap) {
		advance(clock());
		pacing = tapPacing(pacing, pacingSteps, kind, nowMs, config);
		report();
	}

	$effect(() => {
		if (pacing.phase === 'done' && !finished) {
			finished = true;
			clearInterval(ticker);
			finish();
		}
	});

	function finish() {
		const results = resumeResults(steps, pacing.outcomes);
		onfinish(results, computeSessionAdherence(steps, results), measured(), startedAtMs);
	}

	const measured = () =>
		measuredDurationS(activeMs, steps.length > 0 ? steps[steps.length - 1].cumulativeS : 0);

	const canSave = $derived(hasCompletedMovement(resumeResults(steps, pacing.outcomes)));

	// The guard against a double tap must not swallow the hold the dialog
	// puts on the clock.
	function togglePauseUnguarded() {
		pacing = { ...pacing, lastTapMs: null };
		tap('pause');
	}

	// Held while the dialog is up: a step running out behind it would log
	// time nobody spent.
	function askEnd() {
		if (confirmEnd || finished) return;
		if (canPause && phase !== 'paused') {
			togglePauseUnguarded();
			heldForDialog = pacing.phase === 'paused';
		}
		if (pacing.phase !== 'done') confirmEnd = true;
	}

	function keepGoing() {
		confirmEnd = false;
		if (heldForDialog && pacing.phase === 'paused') togglePauseUnguarded();
		heldForDialog = false;
	}

	async function endEarly() {
		finished = true;
		clearInterval(ticker);
		await onendearly(resumeResults(steps, pacing.outcomes), measured(), startedAtMs);
	}

	function discard() {
		finished = true;
		clearInterval(ticker);
		confirmEnd = false;
		oncancel();
	}

	onDestroy(() => clearInterval(ticker));

	// A hidden tab may be frozen or discarded without another tick, so the
	// record is written the moment the page is hidden or unloaded.
	$effect(() => {
		const saveNow = () => {
			if (finished) return;
			advance(clock());
			report();
		};
		const onVisibility = () => {
			if (document.visibilityState === 'hidden') saveNow();
		};
		document.addEventListener('visibilitychange', onVisibility);
		window.addEventListener('pagehide', saveNow);
		return () => {
			document.removeEventListener('visibilitychange', onVisibility);
			window.removeEventListener('pagehide', saveNow);
		};
	});

	// The runner is a full-screen role="dialog" aria-modal overlay, but the host
	// page's controls stay mounted behind it, so manage focus like Modal.svelte:
	// save/restore focus, lock body scroll, trap Tab, and route Escape to the
	// end dialog (never a silent exit of a live workout).
	$effect(() => {
		prevFocus = document.activeElement as HTMLElement | null;
		const prevOverflow = document.body.style.overflow;
		document.body.style.overflow = 'hidden';

		const onKey = (e: KeyboardEvent) => {
			// While the end dialog is open its own Modal owns focus + Escape;
			// stand down so the two traps don't fight over the active element.
			if (confirmEnd) return;
			if (e.key === 'Escape') {
				e.stopPropagation();
				askEnd();
				return;
			}
			if (e.key !== 'Tab' || !runnerEl) return;
			const focusable = [
				...runnerEl.querySelectorAll<HTMLElement>(
					'a[href], button:not([disabled]), input:not([disabled]):not([type="hidden"]), ' +
						'select:not([disabled]), textarea:not([disabled]), [tabindex]:not([tabindex="-1"])'
				)
			].filter((el) => el.getClientRects().length > 0);
			if (focusable.length === 0) {
				e.preventDefault();
				runnerEl.focus();
				return;
			}
			const first = focusable[0];
			const last = focusable[focusable.length - 1];
			const active = document.activeElement as HTMLElement | null;
			const inside = active != null && runnerEl.contains(active);
			if (e.shiftKey) {
				if (!inside || active === first || active === runnerEl) {
					e.preventDefault();
					last.focus();
				}
			} else if (!inside || active === last) {
				e.preventDefault();
				first.focus();
			}
		};
		window.addEventListener('keydown', onKey);

		queueMicrotask(() => runnerEl?.focus());

		return () => {
			window.removeEventListener('keydown', onKey);
			document.body.style.overflow = prevOverflow;
			if (prevFocus && document.body.contains(prevFocus)) prevFocus.focus();
		};
	});
</script>

<div
	class="runner-overlay"
	data-testid="session-runner"
	role="dialog"
	aria-modal="true"
	aria-label={m('session.run.title')}
	bind:this={runnerEl}
	tabindex="-1"
>
	<div class="runner-body">
		<span class="visually-hidden" role="status" data-testid="session-phase-status">{leadInLabel}</span>
		{#if current}
			<SessionExecutionBand
				step={current}
				next={currentIndex + 1 < steps.length ? steps[currentIndex + 1] : null}
				index={currentIndex}
				total={steps.length}
				remainingS={stepRemainingS}
				waiting={shownPhase === 'waiting'}
				onDone={() => tap('done')}
				onSkip={() => tap('skip')}
				onEnd={askEnd}
			/>

			{#if shownPhase === 'waiting'}
				<button
					type="button"
					class="btn btn-primary start-step"
					onclick={() => tap('start')}
					data-testid="session-start-step"
				>
					{m('session.run.startStep')}
				</button>
			{:else if shownPhase === 'lead_in' || shownPhase === 'switching'}
				<div class="lead-in" role="timer" data-testid="session-lead-in" data-phase={shownPhase}>
					<p class="lead-in-label">{leadInLabel}</p>
					<p class="lead-in-count" data-testid="session-lead-in-count">{remainingS}</p>
				</div>
			{/if}

			<div class="transport">
				<button type="button" class="btn btn-secondary" onclick={() => tap('back')} data-testid="session-back">
					{m('session.run.back')}
				</button>
				<button type="button" class="btn btn-secondary" onclick={() => tap('restart')} data-testid="session-restart">
					{m('session.run.restart')}
				</button>
				{#if canPause}
					<button type="button" class="btn btn-secondary" onclick={() => tap('pause')} data-testid="session-pause">
						{phase === 'paused' ? m('session.run.resume') : m('session.run.pause')}
					</button>
				{/if}
			</div>
		{/if}
	</div>
</div>

<ConfirmDialog
	open={confirmEnd}
	title={canSave ? m('session.run.endTitle') : m('session.run.discardTitle')}
	message={canSave ? m('session.run.endBody') : m('session.run.discardBody')}
	cancelLabel={m('session.run.resume')}
	confirmLabel={canSave ? m('session.resume.savePartial') : m('session.run.discardConfirm')}
	danger={!canSave}
	onconfirm={canSave ? endEarly : discard}
	altLabel={canSave ? m('session.run.discardConfirm') : undefined}
	altDanger
	onalt={discard}
	oncancel={keepGoing}
	data-testid="session-abandon-dialog"
/>

<style>
	.runner-overlay {
		position: fixed;
		inset: 0;
		z-index: 50;
		background: var(--color-bg);
		display: flex;
		align-items: center;
		justify-content: center;
		padding: var(--space-xl);
	}
	.runner-body {
		display: flex;
		flex-direction: column;
		align-items: center;
		gap: var(--space-lg);
		width: 100%;
		max-width: 36rem;
	}
	.transport {
		display: flex;
		flex-wrap: wrap;
		gap: var(--space-sm);
		justify-content: center;
	}
	.start-step {
		min-width: 12rem;
		min-height: 3.5rem;
		font-size: 1.25rem;
	}
	.lead-in {
		text-align: center;
	}
	.lead-in-label {
		margin: 0;
		color: var(--color-text-secondary);
	}
	.lead-in-count {
		margin: 0;
		font-size: 3rem;
		font-weight: 700;
		font-variant-numeric: tabular-nums;
	}
</style>
