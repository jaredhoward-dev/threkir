<script lang="ts">
	/// A moving figure and the how-to text for one movement
	/// (docs/features/exercise_demos.md). The figure is drawn from pose data
	/// that ships with the app. With reduced motion it is the one pose at
	/// `still_at`, and the loop stops while the figure is off screen or the
	/// tab is hidden. The how-to text is English content, not catalogue text.
	import { untrack } from 'svelte';
	import { m } from '#lib/i18n/store.svelte.ts';
	import { howtoReviewed, type ExerciseHowto } from '#lib/exercise_demos/match.ts';
	import {
		DEMO_BACKDROP_WIDTH,
		DEMO_VIEW_HEIGHT,
		DEMO_VIEW_WIDTH,
		demoDrawing,
		demoPoseAt,
		type DemoMovement
	} from '#lib/exercise_demos/pose.ts';

	interface Props {
		howto: ExerciseHowto;
		movement: DemoMovement;
		/// Start with the how-to text open: for a surface the reader opened to
		/// read it (`ExerciseDemoLink`), not the session player.
		expanded?: boolean;
	}

	let { howto, movement, expanded = false }: Props = $props();

	let svgEl = $state<SVGSVGElement | null>(null);
	let at = $state(untrack(() => movement.still_at));
	let moving = $state(false);

	const drawing = $derived(demoDrawing(movement, demoPoseAt(movement, at)));

	$effect(() => {
		const mv = movement;
		const el = svgEl;
		if (!el) return;
		const reduce = window.matchMedia('(prefers-reduced-motion: reduce)');
		let frame = 0;
		let onScreen = true;
		let position = reduce.matches ? mv.still_at : 0;

		const run = () => {
			cancelAnimationFrame(frame);
			frame = 0;
			if (reduce.matches) {
				position = mv.still_at;
				at = position;
				moving = false;
				return;
			}
			moving = onScreen && document.visibilityState !== 'hidden';
			if (!moving) return;
			let origin: number | null = null;
			const from = position;
			const step = (now: number) => {
				origin ??= now - from * mv.duration_ms;
				const elapsed = (now - origin) / mv.duration_ms;
				position = elapsed - Math.floor(elapsed);
				at = position;
				frame = requestAnimationFrame(step);
			};
			frame = requestAnimationFrame(step);
		};

		const seen = new IntersectionObserver((entries) => {
			onScreen = entries[entries.length - 1].isIntersecting;
			run();
		});
		seen.observe(el);
		reduce.addEventListener('change', run);
		document.addEventListener('visibilitychange', run);
		at = position;
		run();

		return () => {
			cancelAnimationFrame(frame);
			seen.disconnect();
			reduce.removeEventListener('change', run);
			document.removeEventListener('visibilitychange', run);
		};
	});
</script>

<div class="exercise-demo" data-testid="exercise-demo" data-demo={movement.id} data-moving={moving}>
	<svg
		bind:this={svgEl}
		class="art"
		viewBox="0 0 {DEMO_VIEW_WIDTH} {DEMO_VIEW_HEIGHT}"
		role="img"
		aria-label={howto.figure_label}
		data-testid="exercise-demo-figure"
		data-at={at}
	>
		{#each drawing.backdrop as s, i (i)}
			<line class={s.tone} x1={s.from[0]} y1={s.from[1]} x2={s.to[0]} y2={s.to[1]} stroke-width={s.width} />
		{/each}
		{#each drawing.backdropRects as r, i (i)}
			<rect class="muted" x={r.x} y={r.y} width={r.w} height={r.h} stroke-width={DEMO_BACKDROP_WIDTH} />
		{/each}
		{#each [...drawing.behind, ...drawing.body] as s, i (i)}
			<line class={s.tone} x1={s.from[0]} y1={s.from[1]} x2={s.to[0]} y2={s.to[1]} stroke-width={s.width} />
		{/each}
		<circle
			class="head"
			cx={drawing.head.centre[0]}
			cy={drawing.head.centre[1]}
			r={drawing.head.radius}
			stroke-width={drawing.head.width}
		/>
	</svg>

	<details class="howto" data-testid="exercise-demo-howto" open={expanded}>
		<summary>{m('session.demo.howTo')}</summary>
		<p class="title">{howto.title}</p>
		{#if !howtoReviewed(howto)}
			<p class="unchecked" data-testid="exercise-demo-unchecked">{m('session.demo.notReviewed')}</p>
		{/if}
		<dl>
			<dt>{m('session.demo.setup')}</dt>
			<dd>{howto.setup}</dd>
			<dt>{m('session.demo.steps')}</dt>
			<dd>
				<ol>
					{#each howto.steps as step, i (i)}
						<li>{step}</li>
					{/each}
				</ol>
			</dd>
			<dt>{m('session.demo.feel')}</dt>
			<dd>{howto.feel}</dd>
			<dt>{m('session.demo.avoid')}</dt>
			<dd>{howto.avoid}</dd>
			<dt>{m('session.demo.easier')}</dt>
			<dd>{howto.easier}</dd>
			<dt>{m('session.demo.sides')}</dt>
			<dd>{howto.sides}</dd>
		</dl>
	</details>
</div>

<style>
	.exercise-demo {
		display: flex;
		flex-direction: column;
		align-items: center;
		gap: var(--space-xs);
		width: 100%;
		max-width: 28rem;
		color: var(--color-text);
	}
	.art {
		display: block;
		width: 100%;
		max-width: 18rem;
		height: auto;
		max-height: 11rem;
		border: 1px solid var(--color-border);
		border-radius: var(--radius-md);
		background: var(--color-surface);
		fill: none;
		stroke-linecap: round;
		stroke-linejoin: round;
	}
	.ink {
		stroke: currentColor;
	}
	.muted {
		stroke: var(--color-text-tertiary);
	}
	.accent {
		stroke: var(--color-primary);
	}
	.head {
		fill: var(--color-surface);
		stroke: currentColor;
	}
	.howto {
		width: 100%;
		text-align: start;
	}
	summary {
		box-sizing: border-box;
		min-height: var(--tap-target-min);
		padding-block: var(--space-sm);
		text-align: center;
		border-radius: var(--radius-sm);
		color: var(--color-text-secondary);
		font-weight: 700;
		cursor: pointer;
	}
	summary:focus-visible {
		outline: 2px solid var(--color-primary);
		outline-offset: 2px;
	}
	.title {
		margin: 0;
		font-weight: 700;
	}
	.unchecked {
		margin: var(--space-2xs) 0 0;
		color: var(--color-text-secondary);
		font-size: 0.875rem;
	}
	dl {
		margin: var(--space-sm) 0 0;
	}
	dt {
		margin-top: var(--space-sm);
		color: var(--color-text-secondary);
		font-size: 0.875rem;
		font-weight: 700;
	}
	dd {
		margin: 0;
		overflow-wrap: anywhere;
	}
	ol {
		margin: 0;
		padding-inline-start: 1.5rem;
	}
</style>
