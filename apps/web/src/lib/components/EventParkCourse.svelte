<script lang="ts">
	import Avatar from '#lib/components/Avatar.svelte';
	import { fetchGroupProfiles } from '#lib/core/data.ts';
	import { supabase } from '#lib/core/supabase.ts';
	import { hashHue } from '#lib/format/avatar.ts';
	import { activeFormatLocale, formatDuration } from '#lib/format/time.ts';
	import { formatDistance } from '#lib/format/units.svelte.ts';
	import { m } from '#lib/i18n/store.svelte.ts';
	import {
		fetchEventCourseDistanceM,
		fetchEventCourseTimes,
		type EventCourseTimeEntry,
	} from '#lib/social/event_course_times.ts';
	import { eventCourseClosure, eventParkCourseHref, type EventParkCourse } from '#lib/social/event_park_course.ts';
	import { runnerHandle } from '#lib/social/runner_handle.ts';
	import { handsFocus } from '#lib/util/focus_handoff.ts';

	// The park course a group run says it runs (issue #1627): the link, the
	// course's length when the event gives no distance, its closure, and the
	// course times set at the occurrence on screen. Times are per occurrence
	// and are course efforts, never race results.
	let {
		eventId,
		course,
		ownDistanceM,
		instanceStart,
	}: {
		eventId: string;
		course: EventParkCourse;
		ownDistanceM: number | null;
		instanceStart: string | null;
	} = $props();

	let closure = $derived(eventCourseClosure(course, activeFormatLocale()));

	let courseDistanceM = $state<number | null>(null);
	let times = $state<EventCourseTimeEntry[]>([]);
	let timesState = $state<'loading' | 'ready' | 'failed'>('loading');

	$effect(() => {
		const id = eventId;
		const own = ownDistanceM;
		let stale = false;
		courseDistanceM = own == null ? course.distanceM : null;
		fetchEventCourseDistanceM(supabase, id, own)
			.then((metres) => {
				if (!stale) courseDistanceM = metres;
			})
			.catch(() => {
				// The course's own length, already shown, stands.
			});
		return () => {
			stale = true;
		};
	});

	let timesRead = 0;

	async function loadTimes(id: string, instance: string | null) {
		const read = ++timesRead;
		times = [];
		if (!instance) {
			timesState = 'ready';
			return;
		}
		timesState = 'loading';
		try {
			const rows = await fetchEventCourseTimes(supabase, fetchGroupProfiles, id, instance);
			if (read !== timesRead) return;
			times = rows;
			timesState = 'ready';
		} catch {
			if (read === timesRead) timesState = 'failed';
		}
	}

	$effect(() => {
		void loadTimes(eventId, instanceStart);
		return () => {
			timesRead += 1;
		};
	});

	const AFTER_TIMES_RETRY = [
		'[data-testid="event-course-times"]',
		'[data-testid="event-course-times-retry"]',
		'[data-testid="event-course-times-status"]',
	];

	function shownName(name: string | null, userId: string): string {
		return (
			name ??
			runnerHandle(userId, {
				handle: (slug) => m('live.runnerHandle', { slug }),
				anonymous: m('live.runnerAnonymous'),
			})
		);
	}
</script>

<section class="event-course" data-testid="event-park-course" aria-labelledby="event-course-heading-{eventId}">
	<h3 id="event-course-heading-{eventId}" class="runs">
		<span class="material-symbols" aria-hidden="true">forest</span>
		<a href={eventParkCourseHref(course)} data-testid="event-park-course-link">
			{m('eventCourse.page.runs', { course: course.name })}
		</a>
	</h3>
	<p class="where">
		<span data-testid="event-park-course-park">{course.parkName}</span>
		{#if courseDistanceM != null}
			<span data-testid="event-park-course-distance">
				&middot; {m('eventCourse.page.distance', { distance: formatDistance(courseDistanceM) })}
			</span>
		{/if}
	</p>
	{#if closure}
		<p class="closure" role="status" data-testid="event-park-course-closure">
			<span class="material-symbols" aria-hidden="true">block</span>
			{#if closure.kind === 'closed'}
				{m('eventCourse.page.closed')}
			{:else if closure.reopens}
				{m('eventCourse.page.seasonalReopens', { date: closure.reopens })}
			{:else}
				{m('eventCourse.page.seasonal')}
			{/if}
		</p>
	{/if}

	<h4 id="event-course-times-heading-{eventId}">{m('eventCourse.page.timesTitle')}</h4>
	<!-- On the page before it has anything to say, so a failure is a change
	     inside it and is announced (decisions § 736). -->
	<div aria-live="polite" data-testid="event-course-times-status">
		{#if timesState === 'loading'}
			<p class="note" aria-busy="true">{m('eventCourse.page.timesLoading')}</p>
		{:else if timesState === 'failed'}
			<p class="note" data-testid="event-course-times-failed">{m('eventCourse.page.timesFailed')}</p>
			<button
				class="btn btn-outline btn-sm"
				onclick={handsFocus(() => loadTimes(eventId, instanceStart), AFTER_TIMES_RETRY)}
				data-testid="event-course-times-retry"
			>
				{m('eventCourse.page.timesRetry')}
			</button>
		{:else if times.length === 0}
			<p class="note" data-testid="event-course-times-empty">{m('eventCourse.page.timesEmpty')}</p>
		{/if}
	</div>
	{#if timesState === 'ready' && times.length > 0}
		<ol class="times" data-testid="event-course-times" aria-labelledby="event-course-times-heading-{eventId}">
			{#each times as t (t.effortId)}
				{const name = $derived(shownName(t.name, t.userId))}
				<li>
					<a href="/runs/{t.runId}" data-testid="event-course-time">
						<Avatar url={t.avatarUrl} {name} size="2rem" font="0.85rem" bg="seed" seedHue={hashHue(t.userId)} />
						<span class="who">{name}</span>
						<span class="time">{formatDuration(Math.round(t.seconds))}</span>
					</a>
				</li>
			{/each}
		</ol>
	{/if}
</section>

<style>
	.event-course {
		background: var(--color-surface);
		border: 1px solid var(--color-border);
		border-radius: var(--radius-lg);
		padding: var(--space-md);
		margin-bottom: var(--space-md);
	}

	.runs {
		display: flex;
		align-items: center;
		gap: 0.4rem;
		margin: 0;
		font-size: 1.05rem;
	}

	.runs a {
		color: inherit;
		text-decoration: underline;
		text-underline-offset: 0.15em;
	}

	.where {
		margin: 0.25rem 0 0;
		color: var(--color-text-secondary);
	}

	.closure {
		display: flex;
		align-items: flex-start;
		gap: 0.4rem;
		margin: 0.6rem 0 0;
		font-weight: 600;
	}

	h4 {
		margin: var(--space-md) 0 0.4rem;
		font-size: 1rem;
	}

	.note {
		margin: 0;
		color: var(--color-text-secondary);
	}

	.times {
		list-style: none;
		margin: 0;
		padding: 0;
	}

	.times a {
		display: flex;
		align-items: center;
		gap: 0.6rem;
		min-height: 2.75rem;
		padding: 0.25rem 0;
		color: inherit;
		text-decoration: none;
	}

	.times a:hover .who,
	.times a:focus-visible .who {
		text-decoration: underline;
	}

	.who {
		flex: 1;
		min-width: 0;
		overflow-wrap: anywhere;
	}

	.time {
		font-variant-numeric: tabular-nums;
		font-weight: 600;
	}
</style>
