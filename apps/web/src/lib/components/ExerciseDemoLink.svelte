<script lang="ts">
	/// The way to a movement's demonstration from a place that lists or names
	/// movements (docs/features/exercise_demos.md § Where a movement is
	/// picked). Renders nothing while the library is null (gate off, not
	/// loaded) or the name matches no drawing. The figure is mounted only
	/// while the dialog is open, so nothing animates in a list.
	import ExerciseDemo from '#lib/components/ExerciseDemo.svelte';
	import Modal from '#lib/components/Modal.svelte';
	import { exerciseDemoFor, type DemoLibrary } from '#lib/exercise_demos/match.ts';
	import { m } from '#lib/i18n/store.svelte.ts';

	interface Props {
		library: DemoLibrary | null;
		/// The movement as the surface names it: free text, matched exactly.
		name: string;
	}

	let { library, name }: Props = $props();

	let open = $state(false);
	let failed = $state(false);

	const demo = $derived(failed ? null : exerciseDemoFor(library, name));

	function onDemoError(e: unknown) {
		console.warn('exercise demo failed', e);
		failed = true;
		open = false;
	}
</script>

{#if demo}
	<button
		type="button"
		class="demo-link"
		onclick={() => (open = true)}
		data-testid="exercise-demo-link"
		aria-label={m('session.demo.howToFor', { name: demo.howto.title })}
	>
		{m('session.demo.howTo')}
	</button>
	{#if open}
		<Modal open onclose={() => (open = false)} title={demo.howto.title} narrow data-testid="exercise-demo-dialog">
			<svelte:boundary onerror={onDemoError}>
				<ExerciseDemo howto={demo.howto} movement={demo.movement} expanded />
			</svelte:boundary>
		</Modal>
	{/if}
{/if}

<style>
	.demo-link {
		position: relative;
		flex-shrink: 0;
		box-sizing: border-box;
		min-height: var(--tap-target-min);
		padding: var(--space-xs) var(--space-sm);
		border: 0;
		border-radius: var(--radius-sm);
		background: none;
		color: var(--color-text);
		font: inherit;
		font-size: 0.875rem;
		font-weight: 700;
		text-decoration: underline;
		cursor: pointer;
	}
	.demo-link:hover {
		text-decoration-thickness: 2px;
	}
	.demo-link:focus-visible {
		outline: 2px solid var(--color-primary);
		outline-offset: 2px;
	}
</style>
