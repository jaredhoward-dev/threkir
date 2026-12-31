<script lang="ts" module>
	import type { PacingOutcome, PacingPhase } from '#lib/social/session_pacing.ts';
	import type { CatchUpPlace } from '#lib/social/session_resume.ts';

	/** Where a resumed session picks up (session_resume.ts resolveResume). */
	export interface RunnerResume {
		index: number;
		outcomes: (PacingOutcome | null)[];
		activeMs: number;
		startedAtMs: number;
		catchUp: CatchUpPlace | null;
	}

	/** What the host persists after every transition and every few seconds. */
	export interface RunnerProgress {
		index: number;
		phase: PacingPhase;
		outcomes: (PacingOutcome | null)[];
		activeMs: number;
		startedAtMs: number;
		catchUp: CatchUpPlace | null;
	}
</script>

<script lang="ts">
	import { onDestroy, tick, untrack, type Snippet } from 'svelte';
	import { m } from '#lib/i18n/store.svelte.ts';
	import { auth } from '#lib/stores/auth.svelte.ts';
	import ConfirmDialog from '#lib/components/ConfirmDialog.svelte';
	import SessionEndDialog from '#lib/components/SessionEndDialog.svelte';
	import ActionMenu from '#lib/components/ActionMenu.svelte';
	import ExerciseDemo from '#lib/components/ExerciseDemo.svelte';
	import SessionExecutionBand from '#lib/components/SessionExecutionBand.svelte';
	import SessionProgressStrip from '#lib/components/SessionProgressStrip.svelte';
	import SessionSummary from '#lib/components/SessionSummary.svelte';
	import SessionVoiceButton from '#lib/components/SessionVoiceButton.svelte';
	import SessionVoiceNote from '#lib/components/SessionVoiceNote.svelte';
	import { sessionPhaseStatus } from '#lib/components/session_phase_line.ts';
	import { sessionProgress, type SessionOutlineBlock } from '#lib/social/session_outline.ts';
	import type { ActionMenuItem } from '#lib/util/action_menu.ts';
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
		resumeResults,
		sessionIdleSinceMs
	} from '#lib/social/session_resume.ts';
	import { SessionVoice } from '#lib/social/session_voice_player.svelte.ts';
	import {
		beginCatchUp,
		beginSession,
		continueSession,
		endCatchUp,
		playOutcomes,
		playPlace,
		resumeCatchUp,
		type SessionPlay
	} from '#lib/social/session_catch_up.ts';
	import { loadExerciseDemos } from '#lib/exercise_demos/load.ts';
	import { matchExerciseDemo, type DemoLibrary } from '#lib/exercise_demos/match.ts';
	import type { SessionPlanWithItems } from '#lib/types.ts';

	interface Props {
		plan: SessionPlanWithItems;
		steps: SessionStep[];
		outline: SessionOutlineBlock[];
		/** The score given before starting, null when it may not be shown. */
		checkinScore?: number | null;
		/** How a movement goes, drawn above its name when there is one. */
		demonstration?: Snippet<[SessionStep]>;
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
		/** Stop now and carry on later: closes the player, unless the place could
		    not be kept, which the host says. */
		onstop: (progress: RunnerProgress) => void;
		oncancel: () => void;
	}

	let {
		plan,
		steps: planSteps,
		outline,
		checkinScore = null,
		demonstration,
		resumeFrom = null,
		onprogress,
		onfinish,
		onendearly,
		onstop,
		oncancel
	}: Props = $props();

	// Pacing runs on the monotonic clock, so a wall-clock jump (NTP, a manual
	// change, a DST-confused device) can't stretch or skip a step; only the
	// persisted anchors are wall clock (session_resume.ts).
	const clock = () => performance.now();

	const config: PacingConfig = $derived({
		...DEFAULT_PACING,
		waitBetweenSteps: plan.wait_between_steps
	});

	const opening = untrack((): SessionPlay => {
		const now = clock();
		if (!resumeFrom) return beginSession(planSteps, now, config);
		const { index, outcomes, catchUp } = resumeFrom;
		return catchUp
			? resumeCatchUp(planSteps, index, outcomes, catchUp, now)
			: continueSession(planSteps, index, outcomes, now);
	});
	/// What is being played: the session, or one movement of it again from the
	/// summary. `steps` and `pacing` count in it, `planSteps` in the plan.
	let leg = $state.raw(opening.leg);
	let pacing = $state<PacingState>(opening.pacing);
	const steps = $derived(leg.order.map((i) => planSteps[i]));
	const pacingSteps: PacingStep[] = $derived(steps);
	const catchingUp = $derived(leg.session !== null);
	const outcomes = $derived(playOutcomes({ leg, pacing }, planSteps));
	const place = $derived(playPlace({ leg, pacing }, planSteps));
	let nowMs = $state(clock());
	const startedAtMs = untrack(() => resumeFrom?.startedAtMs ?? Date.now());
	let activeMs = $state(untrack(() => resumeFrom?.activeMs ?? 0));
	let sampleMs = untrack(() => nowMs);
	let savedMs = untrack(() => nowMs);
	let confirmEnd = $state(false);
	let confirmDiscard = $state(false);
	let heldForDialog = false;
	/// The run is over for this player: logged or thrown away.
	let finished = false;
	/// The summary is up, after the last step or from End session. Nothing is
	/// logged until Save session.
	let summary = $state<'complete' | 'early' | null>(null);
	let saving = $state(false);
	let summaryHeading = $state<HTMLHeadingElement | null>(null);
	let caughtUpMs: number | null = null;
	/// The summary up now came from doing one movement again.
	let caughtUp = $state(false);

	let runnerEl = $state<HTMLDivElement | null>(null);
	let prevFocus: HTMLElement | null = null;

	const currentIndex = $derived(pacing.index);
	const current = $derived(currentIndex < steps.length ? steps[currentIndex] : null);
	const phase = $derived(pacing.phase);

	// L4 auxiliary: the figure and how-to text for a movement. Off, unmatched
	// or failing, the player is laid out exactly as it is without them.
	let demoLibrary = $state<DemoLibrary | null>(null);
	let demoFailed = $state(false);
	// A rest shows the movement it leads to, as the band does.
	const demoStep = $derived(
		current?.kind === 'rest' ? (steps[currentIndex + 1] ?? current) : current
	);
	// Asked for when the player opens, so every later step has the library in
	// memory. A load that failed is asked for again at each step until it lands.
	let demoLibraryFor: string | null | undefined;
	$effect(() => {
		const userId = auth.user?.id ?? null;
		void demoStep;
		if (demoLibraryFor !== userId) demoLibrary = null;
		else if (untrack(() => demoLibrary)) return;
		demoLibraryFor = userId;
		let live = true;
		loadExerciseDemos(userId).then(
			(library) => {
				if (live) demoLibrary = library;
			},
			(e) => console.warn('exercise demos failed to load', e)
		);
		return () => {
			live = false;
		};
	});
	const demo = $derived.by(() => {
		if (!demoLibrary || demoFailed || !demoStep) return null;
		try {
			return matchExerciseDemo(demoLibrary, demoStep.movementName);
		} catch (e) {
			console.warn('exercise demo match failed', e);
			return null;
		}
	});
	function onDemoError(e: unknown) {
		console.warn('exercise demo failed', e);
		demoFailed = true;
	}
	const shownPhase = $derived(phase === 'paused' ? pacing.pausedFrom : phase);
	const remainingS = $derived(pacingRemainingS(pacing, pacingSteps, nowMs, config));
	const voice = new SessionVoice(() =>
		summary === 'early' || caughtUp
			? null
			: {
					leg,
					ending: catchingUp || !canSave ? 'summary' : 'complete',
					steps,
					pacing,
					remainingS
				}
	);
	// Spoken once per phase change by the always-mounted status region; the
	// countdown itself is a silent role="timer" (decisions § 736).
	// A movement with repeats also says each hold and rest with its repeat.
	// Empty while the voice is heard: it says the same, and the two would talk
	// over each other (decisions § 3644).
	const phaseStatus = $derived(
		voice.audible
			? ''
			: sessionPhaseStatus(m, current, steps[currentIndex + 1] ?? null, shownPhase)
	);
	const progress = $derived(
		sessionProgress(outline, planSteps, outcomes, summary === null ? place.index : null)
	);
	/// The same counts with nothing current, for the choice to end here.
	const soFar = $derived(sessionProgress(outline, planSteps, outcomes, null));
	const stripLabel = $derived(
		[
			summary === null
				? m('session.run.progressAria', {
						index: progress.currentNumber,
						total: progress.total,
						done: progress.done,
						skipped: progress.skipped
					})
				: m('session.run.summaryAria', {
						done: progress.done,
						skipped: progress.skipped,
						left: progress.notReached
					}),
			progress.partial > 0 ? m('session.run.partialAria', { n: progress.partial }) : ''
		]
			.filter(Boolean)
			.join(' ')
	);
	const menuItems = $derived<ActionMenuItem[]>([
		{
			id: 'restart',
			label: m('session.run.restart'),
			description: m('session.run.restartHint'),
			icon: 'replay',
			onSelect: () => tap('restart'),
			testid: 'session-restart'
		},
		{
			id: 'back',
			label: m('session.run.back'),
			description: m('session.run.backHint'),
			icon: 'undo',
			onSelect: () => tap('back'),
			testid: 'session-back'
		},
		catchingUp
			? {
					id: 'summary',
					label: m('session.run.backToSummary'),
					description: m('session.run.backToSummaryHint'),
					icon: 'arrow_back',
					onSelect: leaveCatchUp,
					testid: 'session-catch-up-end'
				}
			: {
					id: 'end',
					label: m('session.run.abandon'),
					description: m('session.run.endHint'),
					icon: 'close',
					onSelect: askEnd,
					testid: 'session-end'
				}
	]);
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
		if (summary !== null) return;
		try {
			const before = pacing;
			advance(clock());
			pacing = tickPacing(pacing, pacingSteps, nowMs, config);
			if (catchingUp && pacing.phase === 'done') return finishCatchUp();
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

	const progressNow = (): RunnerProgress => ({
		...place,
		phase: pacing.phase,
		outcomes,
		activeMs: Math.round(activeMs),
		startedAtMs
	});

	function report() {
		savedMs = nowMs;
		if (!onprogress) return;
		try {
			onprogress(progressNow());
		} catch (e) {
			// L4 auxiliary: a failed save must never stop the workout.
			console.error('session runner progress save failed', e);
		}
	}

	function tap(kind: PacingTap) {
		advance(clock());
		pacing = tapPacing(pacing, pacingSteps, kind, nowMs, config);
		if (catchingUp && pacing.phase === 'done') return finishCatchUp();
		report();
	}

	function play(next: SessionPlay) {
		({ leg, pacing } = next);
	}

	/// The time spent reading the summary is not counted.
	function catchUp(itemId: string) {
		if (saving || finished) return;
		nowMs = clock();
		sampleMs = nowMs;
		play(beginCatchUp({ leg, pacing }, planSteps, itemId, nowMs, config));
		summary = null;
		caughtUp = false;
		report();
		runnerEl?.focus();
	}

	function finishCatchUp() {
		if (pacing.phase === 'done') voice.catchLine();
		else voice.stop();
		play(endCatchUp({ leg, pacing }, planSteps, nowMs));
		caughtUpMs = nowMs;
		caughtUp = true;
		report();
		void showSummary(pacing.phase === 'done' ? 'complete' : 'early');
	}

	function leaveCatchUp() {
		advance(clock());
		finishCatchUp();
	}

	$effect(() => {
		if (pacing.phase === 'done' && !finished && summary === null) void showSummary('complete');
	});

	async function showSummary(kind: 'complete' | 'early') {
		confirmEnd = false;
		summary = kind;
		await tick();
		// The heading and the voice say the same words.
		(kind === 'complete' && voice.audible && !caughtUp ? runnerEl : summaryHeading)?.focus();
	}

	/// Back from an early summary: the time spent reading it is not counted.
	function returnToRun() {
		if (saving || finished) return;
		summary = null;
		caughtUp = false;
		nowMs = clock();
		sampleMs = nowMs;
		keepGoing();
		runnerEl?.focus();
	}

	/// The host logs the session and closes the player, whether or not the
	/// save lands: a failed one is retried from the plan page.
	async function save() {
		if (saving || !canSave) return;
		// A movement that ran out puts Save session where Finish move was.
		if (caughtUpMs !== null && clock() - caughtUpMs < config.doubleTapMs) return;
		saving = true;
		finished = true;
		const results = resumeResults(planSteps, outcomes);
		if (summary === 'early') await onendearly(results, measured(), startedAtMs);
		else onfinish(results, computeSessionAdherence(planSteps, results), measured(), startedAtMs);
	}

	const plannedS = $derived(planSteps.at(-1)?.cumulativeS ?? 0);
	const measured = () => measuredDurationS(activeMs, plannedS);

	const canSave = $derived(hasCompletedMovement(resumeResults(planSteps, outcomes)));

	// The guard against a double tap must not swallow the hold the dialog
	// puts on the clock.
	function togglePauseUnguarded() {
		pacing = { ...pacing, lastTapMs: null };
		tap('pause');
	}

	// Held while the dialog is up: a step running out behind it would log
	// time nobody spent.
	function askEnd() {
		if (confirmEnd || finished || summary !== null) return;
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

	/// With nothing done there is nothing to lose, so nothing to ask.
	function askDiscard() {
		if (saving) return;
		if (canSave) confirmDiscard = true;
		else discard();
	}

	function discard() {
		finished = true;
		clearInterval(ticker);
		confirmEnd = false;
		confirmDiscard = false;
		oncancel();
	}

	onDestroy(() => clearInterval(ticker));

	// A hidden tab may be frozen or discarded without another tick, so the
	// record is written the moment the page is hidden or unloaded.
	$effect(() => {
		const saveNow = () => {
			if (finished || summary !== null) return;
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
			if (confirmEnd || confirmDiscard) return;
			if (e.key === 'Escape') {
				// An open menu takes Escape itself.
				if (runnerEl?.querySelector('[role="menu"]')) return;
				e.stopPropagation();
				if (summary === null && catchingUp) leaveCatchUp();
				else if (summary === 'early') returnToRun();
				else if (summary === 'complete') askDiscard();
				else askEnd();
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
		// Captured, so it still sees an open menu that is about to close.
		window.addEventListener('keydown', onKey, true);

		queueMicrotask(() => runnerEl?.focus());

		return () => {
			window.removeEventListener('keydown', onKey, true);
			document.body.style.overflow = prevOverflow;
			if (prevFocus && document.body.contains(prevFocus)) prevFocus.focus();
		};
	});
</script>

{#snippet exerciseDemo()}
	{#if demo}
		<svelte:boundary onerror={onDemoError}>
			<ExerciseDemo howto={demo.howto} movement={demo.movement} />
			{#snippet failed()}{/snippet}
		</svelte:boundary>
	{/if}
{/snippet}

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
		<span class="visually-hidden" role="status" data-testid="session-phase-status">{phaseStatus}</span>
		{#if summary !== null}
			<header class="bar">
				{#if summary === 'early'}
					<button
						type="button"
						class="bar-btn"
						aria-label={m('session.run.keepGoing')}
						title={m('session.run.keepGoing')}
						onclick={returnToRun}
						aria-disabled={saving}
						data-testid="session-summary-back"
					>
						<span class="material-symbols" aria-hidden="true">arrow_back</span>
					</button>
				{/if}
				<h2 class="summary-title" tabindex="-1" bind:this={summaryHeading}>
					{progress.done === progress.total
						? m('session.run.complete')
						: canSave
							? m('session.run.statusPartial')
							: m('session.run.summary')}
				</h2>
			</header>
		{:else}
			<header class="bar">
				{#if catchingUp}
					<button
						type="button"
						class="bar-btn"
						aria-label={m('session.run.backToSummary')}
						title={m('session.run.backToSummary')}
						onclick={leaveCatchUp}
						data-testid="session-catch-up-back"
					>
						<span class="material-symbols" aria-hidden="true">arrow_back</span>
					</button>
				{:else}
					<button
						type="button"
						class="bar-btn"
						aria-label={m('session.run.abandon')}
						title={m('session.run.abandon')}
						onclick={askEnd}
						data-testid="session-abandon"
					>
						<span class="material-symbols" aria-hidden="true">close</span>
					</button>
				{/if}
				<p class="count" data-testid="session-movement-count">
					{m('session.run.movementCount', {
						index: progress.currentNumber,
						total: progress.total
					})}
				</p>
				<SessionVoiceButton {voice} />
				<ActionMenu
					items={menuItems}
					label={m('session.run.menu')}
					icon="more_vert"
					iconOnly
					testid="session-menu"
				/>
			</header>
			<SessionVoiceNote problem={voice.problem} />
		{/if}
		<div class="strip"><SessionProgressStrip {progress} label={stripLabel} /></div>

		{#if summary !== null}
			<SessionSummary
				{progress}
				activeS={measured() ?? 0}
				{plannedS}
				{checkinScore}
				oncatchup={catchUp}
			/>
			{#if !canSave}
				<p class="nothing" data-testid="session-summary-nothing">{m('session.run.nothingDone')}</p>
			{/if}
			<div class="summary-actions">
				<button
					type="button"
					class="btn btn-outline"
					onclick={askDiscard}
					aria-disabled={saving}
					data-testid="session-summary-discard"
				>
					{m('session.run.discardConfirm')}
				</button>
				{#if canSave}
					<button
						type="button"
						class="btn btn-primary"
						onclick={save}
						aria-disabled={saving}
						data-testid="session-summary-save"
					>
						{m('session.run.save')}
					</button>
				{/if}
			</div>
		{:else if current}
			<SessionExecutionBand
				step={current}
				next={steps[currentIndex + 1] ?? null}
				afterNext={steps[currentIndex + 2] ?? null}
				index={currentIndex}
				phase={shownPhase ?? 'running'}
				paused={phase === 'paused'}
				{remainingS}
				{canPause}
				{catchingUp}
				demonstration={demonstration ?? (demo ? exerciseDemo : undefined)}
				onStart={() => tap('start')}
				onDone={() => tap('done')}
				onSkip={() => tap('skip')}
				onPause={() => tap('pause')}
			/>
		{/if}
	</div>
</div>

<SessionEndDialog
	open={confirmEnd}
	done={soFar.done + soFar.partial}
	total={soFar.total}
	{canSave}
	onreview={() => {
		voice.stop();
		void showSummary('early');
	}}
	onstop={() => {
		voice.stop();
		onstop(progressNow());
	}}
	onkeepgoing={keepGoing}
	ondiscard={discard}
/>

<ConfirmDialog
	open={confirmDiscard}
	title={m('session.run.discardTitle')}
	message={m('session.run.discardBody')}
	confirmLabel={m('session.run.discardConfirm')}
	danger
	onconfirm={discard}
	oncancel={() => (confirmDiscard = false)}
	data-testid="session-discard-dialog"
/>

<style>
	.runner-overlay {
		position: fixed;
		inset: 0;
		z-index: 50;
		display: flex;
		justify-content: center;
		background: var(--color-bg);
	}
	.runner-overlay:focus:not(:focus-visible) {
		outline: none;
	}
	.runner-body {
		display: flex;
		flex-direction: column;
		width: 100%;
		max-width: 36rem;
		height: 100%;
	}
	.bar {
		display: flex;
		align-items: center;
		gap: var(--space-xs);
		min-height: 3.5rem;
		padding: var(--space-xs) var(--space-sm);
	}
	/* The menu's trigger is the shared icon button, at this bar's tap size. */
	.bar :global(:is(.bar-btn, .icon-trigger)) {
		display: grid;
		place-items: center;
		width: var(--tap-target-min);
		height: var(--tap-target-min);
		padding: 0;
		border: none;
		border-radius: var(--radius-md);
		background: none;
		color: var(--color-text);
		cursor: pointer;
	}
	.bar :global(:is(.bar-btn, .icon-trigger):hover) {
		background: var(--color-bg-tertiary);
	}
	.bar :global(:is(.bar-btn, .icon-trigger):focus-visible) {
		outline: 2px solid var(--color-primary);
		outline-offset: 1px;
	}
	.count {
		flex: 1;
		margin: 0;
		font-weight: 700;
		text-align: center;
	}
	/* In large text on a narrow phone the count takes the line under the
	   buttons, which no longer leave it a word's width. */
	@media (max-width: 14rem) {
		.bar:has(.count) {
			flex-wrap: wrap;
		}
		.count {
			order: 1;
			flex-basis: 100%;
		}
		.bar > .bar-btn:first-child {
			margin-inline-end: auto;
		}
	}
	.summary-title {
		margin: 0;
		padding: 0 var(--space-sm);
		font-size: 1.3rem;
	}
	.strip {
		padding: 0 var(--space-md);
	}
	.summary-actions {
		display: flex;
		gap: var(--space-sm);
		padding: var(--space-sm) var(--space-md) calc(var(--space-md) + var(--safe-area-bottom));
		border-top: 1px solid var(--color-border);
	}
	.nothing {
		margin: 0;
		padding: var(--space-sm) var(--space-md);
		text-align: center;
	}
	.summary-actions .btn {
		min-height: 3.25rem;
	}
	.summary-actions :is(.btn-primary, .btn:only-child) {
		flex: 1;
	}
</style>
