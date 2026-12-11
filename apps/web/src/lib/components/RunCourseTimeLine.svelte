<script lang="ts">
	import { m } from '#lib/i18n/store.svelte.ts';
	import type { CourseTimeStatus } from '#lib/parks/course_time_status.ts';
	import { courseTimeLineView } from '#lib/parks/course_time_line.ts';

	interface Props {
		status: CourseTimeStatus;
		/// The page's scoring pass for this run failed.
		failed?: boolean;
		onretry?: () => void;
	}
	let { status, failed = false, onretry }: Props = $props();

	const view = $derived(courseTimeLineView(status, failed));
</script>

{#if view}
	<p class="course-time" role="status" data-testid="run-course-time-line" data-status={view.state}>
		<span>{m(view.key)}</span>
		{#if view.retry && onretry}
			<button type="button" class="retry" onclick={onretry} data-testid="run-course-time-retry"
				>{m('runs.retry')}</button
			>
		{/if}
	</p>
{/if}

<style>
	.course-time {
		display: flex;
		align-items: center;
		flex-wrap: wrap;
		gap: var(--space-sm);
		margin: 0;
		padding: var(--space-sm) 0;
		font-size: 0.9rem;
		color: var(--color-text-secondary);
	}
	.retry {
		background: transparent;
		border: 1px solid var(--color-border);
		border-radius: 999px;
		padding: 0.2rem 0.7rem;
		font-size: 0.78rem;
		color: var(--color-text-secondary);
		cursor: pointer;
	}
</style>
