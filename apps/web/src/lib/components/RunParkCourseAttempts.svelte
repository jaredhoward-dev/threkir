<script lang="ts">
	import { currentLocale, m } from '#lib/i18n/store.svelte.ts';
	import { getUnit } from '#lib/format/units.svelte.ts';
	import { attemptCard } from '#lib/parks/park_course_attempts.ts';
	import { appealView, type StandingNote } from '#lib/parks/park_course_standing.ts';
	import type { ParkCourseAttempt } from '#lib/types.ts';
	import { handsFocus, handsFocusOnLeave } from '#lib/util/focus_handoff.ts';

	interface Props {
		attempts: ParkCourseAttempt[];
		/// Why a time the run did set is off the board, and what to do
		/// (`parkCourseStandingNotes`, issue #1455).
		notes?: StandingNote[];
		/// Efforts the runner asked for a review of on this page.
		appealed?: ReadonlySet<string>;
		/// The note's self-fix (decisions § 2635): ask for a review of a time,
		/// or change the run's activity type. Absent, the notes offer nothing.
		onappeal?: (effortId: string, label: string) => void;
		onactivity?: () => void;
		/// The sentence asking the owner of a private run to show its counted
		/// course time on the board (`boardPromptTime`, issue #1588); null for
		/// no prompt. Make public opens the page's own confirm.
		boardPrompt?: string | null;
		onmakepublic?: () => void;
		ondismissprompt?: () => void;
	}
	let {
		attempts,
		notes = [],
		appealed = new Set(),
		onappeal,
		onactivity,
		boardPrompt = null,
		onmakepublic,
		ondismissprompt,
	}: Props = $props();

	const cards = $derived(
		attempts.map((a) => ({ id: a.parkCourseId, ...attemptCard(a, getUnit(), currentLocale(), m) })),
	);

	const AFTER_LEAVING = [
		'#park-course-standing-heading',
		'[data-testid="run-park-course-chip"]',
		'#park-course-attempts-heading',
		'#main-content h1',
	];

	let promptEl = $state<HTMLElement | null>(null);
	let notesEl = $state<HTMLElement | null>(null);

	// Make public ends the prompt only once its confirm has closed and the
	// save has answered, and a note can go with a reload long after its dialog
	// handed focus back to it, so neither has a press to wrap.
	$effect.pre(() => {
		void boardPrompt;
		void notes;
		void handsFocusOnLeave([promptEl, notesEl], AFTER_LEAVING);
	});
</script>

{#if boardPrompt && onmakepublic && ondismissprompt}
	<section bind:this={promptEl} class="attempts" aria-labelledby="run-board-prompt-heading" data-testid="run-board-prompt">
		<div class="note">
			<h3 id="run-board-prompt-heading" class="prompt-title">{m('runDetail.boardPromptTitle')}</h3>
			<span>{boardPrompt}</span>
			<div class="prompt-actions">
				<button type="button" class="btn btn-primary btn-sm fix" onclick={onmakepublic} data-testid="run-board-prompt-make-public"
					>{m('runDetail.makePublic')}</button
				>
				<button type="button" class="btn btn-secondary btn-sm fix" onclick={handsFocus(ondismissprompt, AFTER_LEAVING)} data-testid="run-board-prompt-dismiss"
					>{m('runDetail.boardPromptNotNow')}</button
				>
			</div>
		</div>
	</section>
{/if}

{#if notes.length > 0}
	<section bind:this={notesEl} class="attempts" aria-labelledby="park-course-standing-heading" data-testid="run-park-course-standing">
		<h3 id="park-course-standing-heading">{m('runDetail.parkCourseStanding')}</h3>
		<ul>
			{#each notes as n (n.id)}
				<li class="note" data-testid="run-park-course-standing-note">
					<span>{n.text}</span>
					{#if n.action?.kind === 'appeal' && onappeal}
						{const action = $derived(n.action)}
						{const view = $derived(appealView(n, appealed))}
						{#if view === 'reviewed'}
							<span class="requested" data-testid="run-park-course-appeal-reviewed">{m('runDetail.parkCourseAppealReviewed')}</span>
						{:else if view === 'requested'}
							<span class="requested" data-testid="run-park-course-appeal-requested">{m('runDetail.parkCourseAppealRequested')}</span>
						{:else}
							<button
								type="button"
								class="btn btn-secondary btn-sm fix"
								onclick={() => onappeal?.(action.effortId, action.label)}
								data-testid="run-park-course-appeal">{m('runDetail.parkCourseAppealAction')}</button
							>
						{/if}
					{:else if n.action?.kind === 'activity' && onactivity}
						<button
							type="button"
							class="btn btn-secondary btn-sm fix"
							onclick={onactivity}
							data-testid="run-park-course-activity">{m('runDetail.parkCourseActivityAction')}</button
						>
					{/if}
				</li>
			{/each}
		</ul>
	</section>
{/if}

{#if cards.length > 0}
	<section class="attempts" aria-labelledby="park-course-attempts-heading" data-testid="run-park-course-attempts">
		<h3 id="park-course-attempts-heading">{m('runDetail.parkCourseAttempts')}</h3>
		<ul>
			{#each cards as c (c.id)}
				<li>
					<a class="attempt" href={c.href} data-testid="run-park-course-attempt">
						<span class="reason">{c.reason}</span>
						<span
							class="bar"
							role="progressbar"
							aria-label={c.barLabel}
							aria-valuemin={0}
							aria-valuemax={100}
							aria-valuenow={Math.round(c.fraction * 100)}
							aria-valuetext={c.progress}
						>
							<span class="fill" style:width="{c.fraction * 100}%"></span>
						</span>
						<span class="progress">{c.progress}</span>
					</a>
				</li>
			{/each}
		</ul>
	</section>
{/if}

<style>
	.attempts {
		padding: var(--space-sm) 0;
	}
	h3 {
		margin: 0 0 var(--space-sm);
		font-size: 0.85rem;
		font-weight: 600;
		color: var(--color-text-secondary);
	}
	ul {
		list-style: none;
		margin: 0;
		padding: 0;
		display: flex;
		flex-direction: column;
		gap: var(--space-sm);
	}
	.attempt {
		display: flex;
		flex-direction: column;
		gap: 0.5rem;
		padding: 0.75rem 1rem;
		background: var(--color-bg-tertiary);
		border-radius: var(--radius-lg);
		color: var(--color-text);
		text-decoration: none;
	}
	.note {
		display: flex;
		flex-direction: column;
		align-items: flex-start;
		gap: 0.5rem;
		padding: 0.75rem 1rem;
		background: var(--color-bg-tertiary);
		border-radius: var(--radius-lg);
		font-size: 1rem;
		line-height: 1.4;
	}
	.fix {
		min-height: 44px;
	}
	.prompt-title {
		margin: 0;
		font-size: 1rem;
		color: var(--color-text);
	}
	.prompt-actions {
		display: flex;
		flex-wrap: wrap;
		gap: var(--space-sm);
	}
	.requested {
		font-size: 0.85rem;
		font-weight: 600;
		color: var(--color-text-secondary);
	}
	.attempt:hover,
	.attempt:focus-visible {
		background: var(--color-primary-light);
	}
	.reason {
		font-size: 1rem;
		font-weight: 600;
		line-height: 1.4;
	}
	.bar {
		display: block;
		height: 0.5rem;
		border-radius: 999px;
		background: var(--color-fill-subtle);
		overflow: hidden;
	}
	.fill {
		display: block;
		height: 100%;
		background: var(--color-primary);
	}
	.progress {
		font-size: 0.85rem;
		color: var(--color-text-secondary);
		font-variant-numeric: tabular-nums;
	}
</style>
