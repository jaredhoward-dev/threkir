<script lang="ts">
	import { m } from '#lib/i18n/store.svelte.ts';
	import type { CourseTimeStatus } from '#lib/parks/course_time_status.ts';
	import { courseTimeLineView } from '#lib/parks/course_time_line.ts';

	interface Props {
		status: CourseTimeStatus;
	}
	let { status }: Props = $props();

	const view = $derived(courseTimeLineView(status));
</script>

<div class="live-region" role="status">
	{#if view}
		<p class="course-time" data-testid="run-course-time-line" data-status={view.state}>
			<span>{m(view.key)}</span>
		</p>
	{/if}
</div>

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
</style>
