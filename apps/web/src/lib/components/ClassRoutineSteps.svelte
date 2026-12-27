<script lang="ts">
	/// The movements of the gym routine a class event carries. A component of
	/// its own so the demonstrations library is read only where a routine is
	/// drawn, not on every event page.
	import ExerciseDemoLink from '#lib/components/ExerciseDemoLink.svelte';
	import { exerciseDemoLibrary } from '#lib/exercise_demos/use_library.svelte.ts';
	import type { GymRoutineExercise } from '#lib/core/data.ts';
	import { m } from '#lib/i18n/store.svelte.ts';

	let { exercises }: { exercises: GymRoutineExercise[] } = $props();

	const demos = exerciseDemoLibrary();
</script>

<ol>
	{#each exercises as ex (ex.id)}
		<li>
			<span class="head">
				<span>{ex.exercise_name}</span>
				<ExerciseDemoLink library={demos.current} name={ex.exercise_name} />
			</span>
			<span class="sets">{m('clubEvent.gymRoutineSets', { n: ex.sets.length })}</span>
		</li>
	{/each}
</ol>

<style>
	ol {
		display: flex;
		flex-direction: column;
		gap: var(--space-2xs);
		padding-inline-start: var(--space-lg);
		margin: 0;
	}
	li {
		display: flex;
		flex-direction: column;
	}
	.head {
		display: flex;
		flex-wrap: wrap;
		align-items: center;
		column-gap: var(--space-sm);
	}
	.sets {
		font-size: 0.85rem;
		color: var(--color-text-tertiary);
	}
</style>
