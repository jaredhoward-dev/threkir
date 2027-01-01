<script lang="ts">
	import { untrack, type Snippet } from 'svelte';
	import { m } from '#lib/i18n/store.svelte.ts';
	import { handsFocusOnLeave } from '#lib/util/focus_handoff.ts';
	import { pressMeaning, refuseHeldEnter } from '#lib/util/held_enter.ts';
	import type { PacingPhase } from '#lib/social/session_pacing.ts';
	import type { SessionStep } from '#lib/social/session_steps.ts';
	import { sessionAmount } from '#lib/social/session_step_label.ts';
	import {
		sessionPhaseLabel,
		sessionPhaseWord,
		sessionRepeatLine,
		type SessionPhaseWord
	} from '#lib/components/session_phase_line.ts';

	interface Props {
		step: SessionStep;
		next?: SessionStep | null;
		/** The step after `next`: what a coming rest leads to. */
		afterNext?: SessionStep | null;
		index: number;
		/** The phase on screen: while paused, the one the pause froze. */
		phase: PacingPhase;
		paused?: boolean;
		/** Seconds left on whatever is counting, else null. */
		remainingS: number | null;
		canPause?: boolean;
		/** Doing one movement again from the summary: its last step ends that,
		    not the session. */
		catchingUp?: boolean;
		/** Shows how a movement goes, above its name. The player is laid out to
		    look right without one. */
		demonstration?: Snippet<[SessionStep]>;
		onStart: () => void;
		onDone: () => void;
		onSkip: () => void;
		onPause: () => void;
	}

	let {
		step,
		next = null,
		afterNext = null,
		index,
		phase,
		paused = false,
		remainingS,
		canPause = false,
		catchingUp = false,
		demonstration,
		onStart,
		onDone,
		onSkip,
		onPause
	}: Props = $props();

	const isRest = $derived(step.kind === 'rest');
	const counting = $derived(phase === 'lead_in' || phase === 'switching');
	const isTimed = $derived(step.kind !== 'reps' && (step.durationS ?? 0) > 0);
	const waiting = $derived(phase === 'waiting');

	const mainPress = pressMeaning();
	const mainMeaning = $derived(`${index} ${waiting ? 'start' : 'done'}`);
	function onMainKeydown(e: KeyboardEvent) {
		refuseHeldEnter(e);
		if (e.key === ' ' && !e.repeat) mainPress.begin(mainMeaning);
		// Enter clicks at once, so a mouse press dragged off before it says nothing.
		if (e.key === 'Enter' && !e.repeat) mainPress.forget();
	}

	let mainButton = $state<HTMLButtonElement | null>(null);
	let skipButton = $state<HTMLButtonElement | null>(null);
	let pauseButton = $state<HTMLButtonElement | null>(null);
	// A rest has no Skip and a step that counts nothing no Pause, so the press
	// or the clock that brings one takes the button away under the focus.
	$effect.pre(() => {
		void isRest;
		void canPause;
		untrack(() => void handsFocusOnLeave([skipButton, pauseButton], () => mainButton));
	});

	const nameOf = (s: SessionStep) => s.movementName || m('session.rest');
	const sideOf = (s: SessionStep) =>
		s.side === 'left' ? m('session.run.leftSide') : s.side === 'right' ? m('session.run.rightSide') : '';
	const amountOf = (s: SessionStep) => sessionAmount(m, { ...s, perSide: false });

	const PILL: Record<SessionPhaseWord, { icon: string; tone: string }> = {
		paused: { icon: 'pause', tone: '' },
		ready: { icon: 'pause', tone: '' },
		getReady: { icon: 'timer', tone: 'go' },
		switchSides: { icon: 'swap_horiz', tone: 'switch' },
		rest: { icon: 'hourglass_empty', tone: 'rest' },
		hold: { icon: 'play_arrow', tone: 'go' },
		go: { icon: 'play_arrow', tone: 'go' }
	};
	const word = $derived(sessionPhaseWord(step, phase, paused));
	const pill = $derived({ ...PILL[word], label: sessionPhaseLabel(m, word) });
	const repeatLine = $derived(sessionRepeatLine(m, step, next));

	/// The one number on screen: what is counting down, or how much of the
	/// movement there is to do before it starts.
	const clock = $derived.by((): { value: number; unit: string; testid: string } | null => {
		if (step.kind === 'reps') {
			const n = step.reps ?? 0;
			return n > 0 ? { value: n, unit: m('session.run.repsUnit', { n }), testid: 'session-target' } : null;
		}
		const value = remainingS ?? (isTimed ? step.durationS : null);
		if (value === null) return null;
		return {
			value,
			unit: m('session.run.secondsUnit', { n: value }),
			testid: counting ? 'session-lead-in-count' : waiting ? 'session-target' : 'session-remaining'
		};
	});

	// It ends this movement, not the workout, so it says which.
	const doneLabel = $derived(
		!next && !catchingUp ? m('session.run.finish') : isRest ? m('session.run.endRest') : m('session.run.done')
	);

	const nextLine = $derived.by(() => {
		if (!next) return m('session.run.summary');
		// The number and its unit stay on one line.
		const amount = amountOf(next).replaceAll(' ', '\u00a0');
		const parts = [nameOf(next), sideOf(next), amount];
		if (next.kind === 'rest' && afterNext) {
			parts.push(m('session.run.then', { step: nameOf(afterNext) }));
		}
		return parts.filter(Boolean).join(' · ');
	});
</script>

<div class="band" data-testid="session-execution-band" data-step={index}>
	<div class="scroll">
		{#if demonstration}
			<div class="figure" data-testid="session-demonstration">
				{@render demonstration(isRest && next ? next : step)}
			</div>
		{/if}
		<h2 class="movement" data-testid="session-step-name">{nameOf(step)}</h2>
		{#if step.side}
			<p class="under" data-testid="session-side">{sideOf(step)}</p>
		{/if}
		{#if isRest && next}
			<p class="under">{m('session.run.then', { step: nameOf(next) })}</p>
		{/if}
		{#if step.roundCount > 1}
			<p class="round" data-testid="session-round">
				{m('session.run.round', { round: step.round, total: step.roundCount })}
			</p>
		{/if}

		<div class="status">
			<p class="phase {pill.tone}" data-testid="session-phase">
				<span class="material-symbols" aria-hidden="true">{pill.icon}</span>{pill.label}
			</p>
			{#if repeatLine}
				<p class="repeat" data-testid="session-repeat-count">{repeatLine}</p>
			{/if}
		</div>

		{#if clock}
			<div
				class="clock"
				role={waiting || step.kind === 'reps' ? undefined : 'timer'}
				aria-live="off"
				data-phase={phase}
				data-testid={counting ? 'session-lead-in' : 'session-clock'}
			>
				<span class="value" data-testid={clock.testid}>{clock.value}</span>
				<span class="unit">{clock.unit}</span>
			</div>
		{/if}

		{#if step.cue}<p class="cue">{step.cue}</p>{/if}
		{#if step.tempo}<p class="cue">{step.tempo}</p>{/if}

		{#if canPause}
			<button type="button" class="btn btn-outline pause" bind:this={pauseButton} onclick={onPause} onkeydown={refuseHeldEnter} data-testid="session-pause">
				{paused ? m('session.run.resume') : m('session.run.pause')}
			</button>
		{/if}
	</div>

	<div class="controls">
		<div class="actions">
			<!-- Start is the one filled button while the step waits; a Done before
			     it has run would only record a skip. It is one button for both, so
			     that it keeps the focus when Start turns into Done. -->
			<button
				type="button"
				class="btn btn-primary"
				bind:this={mainButton}
				onclick={() => {
					if (mainPress.counts(mainMeaning)) (waiting ? onStart : onDone)();
				}}
				onkeydown={onMainKeydown}
				onpointerdown={() => mainPress.begin(mainMeaning)}
				onpointercancel={mainPress.forget}
				onblur={mainPress.forget}
				data-testid={waiting ? 'session-start-step' : 'session-done'}
			>
				{waiting ? m('session.run.startStep') : doneLabel}
			</button>
			{#if !isRest}
				<button type="button" class="btn btn-outline" bind:this={skipButton} onclick={onSkip} onkeydown={refuseHeldEnter} data-testid="session-skip">
					{m('session.run.skip')}
				</button>
			{/if}
		</div>
		<div class="next" data-testid="session-next">
			<span class="material-symbols" aria-hidden="true">skip_next</span>
			<span><small>{m('session.run.nextLabel')}</small>{nextLine}</span>
		</div>
	</div>
</div>

<style>
	.band {
		display: flex;
		flex: 1;
		flex-direction: column;
		width: 100%;
		min-height: 0;
	}
	/* Centred while it fits, scrolling when it does not. */
	.scroll {
		display: flex;
		flex: 1;
		flex-direction: column;
		align-items: center;
		gap: var(--space-sm);
		min-height: 0;
		padding: var(--space-md) var(--space-md);
		overflow-y: auto;
		text-align: center;
	}
	.scroll::before,
	.scroll::after {
		content: '';
		margin: auto;
	}
	.figure {
		display: grid;
		place-items: center;
		width: 100%;
	}
	.movement {
		margin: 0;
		font-size: 1.6rem;
		line-height: 1.2;
		overflow-wrap: anywhere;
	}
	.under,
	.round,
	.cue {
		margin: 0;
		color: var(--color-text-secondary);
	}
	.under {
		font-size: 1.125rem;
	}
	.cue {
		max-width: 28rem;
	}
	.status {
		display: flex;
		flex-wrap: wrap;
		align-items: center;
		justify-content: center;
		gap: var(--space-xs) var(--space-md);
		margin-top: var(--space-xs);
	}
	.repeat {
		margin: 0;
		font-size: 1.125rem;
		font-weight: 700;
	}
	.phase {
		display: inline-flex;
		align-items: center;
		gap: var(--space-sm);
		margin: 0;
		padding: var(--space-xs) var(--space-md);
		border: 1.5px solid var(--color-border);
		border-radius: 999px;
		font-size: 1.125rem;
		font-weight: 700;
	}
	.phase.go {
		border-color: var(--color-primary);
		background: var(--color-primary-light);
	}
	.phase.rest {
		background: var(--color-bg-tertiary);
	}
	.phase.switch {
		border-color: var(--color-text);
		background: var(--color-text);
		color: var(--color-bg);
	}
	.clock {
		display: flex;
		flex-direction: column;
	}
	.value {
		font-size: 5rem;
		font-weight: 700;
		font-variant-numeric: tabular-nums;
		line-height: 1.05;
	}
	.unit {
		color: var(--color-text-secondary);
	}
	.pause {
		min-height: var(--tap-target-min);
		margin-top: var(--space-xs);
	}
	.controls {
		display: flex;
		flex-direction: column;
		gap: var(--space-sm);
		padding: var(--space-sm) var(--space-md) calc(var(--space-md) + var(--safe-area-bottom));
	}
	.actions {
		display: flex;
		gap: var(--space-sm);
	}
	.actions .btn {
		min-height: 3.6rem;
		font-size: 1.15rem;
	}
	.actions .btn-primary {
		flex: 1;
	}
	.next {
		display: flex;
		align-items: center;
		gap: var(--space-sm);
		padding: var(--space-sm) var(--space-md);
		border: 1px solid var(--color-border);
		border-radius: var(--radius-lg);
		font-size: 0.95rem;
	}
	.next small {
		display: block;
		color: var(--color-text-secondary);
		font-size: 0.875rem;
	}
</style>
