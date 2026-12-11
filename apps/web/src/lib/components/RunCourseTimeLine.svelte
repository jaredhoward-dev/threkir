<script lang="ts">
	import { m } from '#lib/i18n/store.svelte.ts';
	import { courseTimeLineKey, type CourseTimeStatus } from '#lib/parks/course_time_status.ts';

	interface Props {
		status: CourseTimeStatus;
	}
	let { status }: Props = $props();

	const key = $derived(courseTimeLineKey(status));
</script>

{#if key}
	<p class="course-time" role="status" data-testid="run-course-time-line" data-status={status}>{m(key)}</p>
{/if}

<style>
	.course-time {
		margin: 0;
		padding: var(--space-sm) 0;
		font-size: 0.9rem;
		color: var(--color-text-secondary);
	}
</style>
