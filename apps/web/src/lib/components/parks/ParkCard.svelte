<script lang="ts">
	import { m } from '#lib/i18n/store.svelte.ts';
	import type { Park, ParkCourseSummary } from '#lib/core/data.ts';
	import { regionSlug } from '#lib/parks/park_courses.ts';
	import { courseSearch } from '#lib/parks/course_preview.ts';
	import { parkTypeKey } from '#lib/parks/park_labels.ts';
	import { fmtCourseDistanceRange } from '#lib/parks/course_distance_format.ts';
	import ParkCourseLinesThumb from '#lib/components/parks/ParkCourseLinesThumb.svelte';
	import type { TrackPoint } from '#lib/types.ts';
	import { nearViewport } from '#lib/util/near_viewport.ts';

	// One park as a card that opens its page: the course lines, the agency (or "Trail"), and
	// how many courses at what distances. `courses` is empty while the course
	// read is out or after it failed, which leaves the name and agency. The
	// lines are the courses' stored previews, already cut to what a thumbnail
	// draws (decisions § 2706). The link and its text render at once; only the
	// thumbnail waits until the card nears the viewport, so a list of every
	// park draws a screenful of lines rather than the whole catalogue's
	// (decisions § 2733).
	let {
		park,
		courses,
		courseSlug = null,
		done = false,
	}: {
		park: Park;
		courses: readonly ParkCourseSummary[];
		/** The course a search found by name; the park opens showing it. */
		courseSlug?: string | null;
		/** The signed-in reader has run a collection course here (issue #1586 S4). */
		done?: boolean;
	} = $props();

	let near = $state(false);

	const agencyKey = $derived(parkTypeKey(park.kind, park.agency));
	const range = $derived(fmtCourseDistanceRange(courses.map((c) => c.segment.distance_m)));
	const lines = $derived<TrackPoint[][]>(courses.map((c) => c.segment.preview?.line ?? []));
</script>

<a href="/parks/{regionSlug(park.region_code)}/{park.slug}{courseSearch('', courseSlug)}" class="park-card" data-testid="park-card">
	<span class="thumb" aria-hidden="true" data-testid="park-card-thumb" {@attach nearViewport(() => (near = true))}>
		{#if !near}
			<!-- The box keeps its 2:1 shape, so nothing moves when it draws. -->
		{:else if lines.some((l) => l.length >= 2)}
			<ParkCourseLinesThumb {lines} />
		{:else}
			<span class="material-symbols thumb-icon">park</span>
		{/if}
	</span>
	<span class="park-text">
		<span class="park-name">
			{park.name}
			{#if done}
				<span class="material-symbols park-done" aria-hidden="true" data-testid="park-card-done">check_circle</span>
				<span class="visually-hidden">{m('collections.unitDone')}</span>
			{/if}
		</span>
		{#if agencyKey}<span class="park-agency">{m(agencyKey)}</span>{/if}
		{#if courses.length > 0}
			<span class="park-facts" data-testid="park-card-facts">
				{m('parks.courseCount', { n: courses.length })}{#if range}&nbsp;·&nbsp;{range}{/if}
			</span>
		{/if}
	</span>
</a>

<style>
	.park-card {
		display: flex;
		flex-direction: column;
		height: 100%;
		border: 1px solid var(--color-border);
		border-radius: var(--radius-md);
		background: var(--color-surface);
		color: var(--color-text);
		text-decoration: none;
		overflow: hidden;
	}
	.park-card:hover,
	.park-card:focus-visible {
		border-color: var(--color-primary);
	}
	.thumb {
		display: flex;
		align-items: center;
		justify-content: center;
		aspect-ratio: 2 / 1;
		background: var(--color-fill-subtle);
	}
	.thumb-icon {
		font-size: 2.5rem;
		color: var(--color-text-tertiary);
	}
	.park-text {
		display: flex;
		flex-direction: column;
		gap: 0.15rem;
		padding: var(--space-sm) var(--space-md) var(--space-md);
		min-width: 0;
	}
	.park-done {
		font-size: 1rem;
		vertical-align: -0.15em;
		color: var(--color-success-text);
	}
	.park-name {
		font-weight: 600;
		font-size: 1.05rem;
	}
	.park-agency {
		font-size: 0.8rem;
		color: var(--color-text-tertiary);
	}
	.park-facts {
		margin-top: var(--space-xs);
		font-size: 0.875rem;
		font-weight: 600;
		color: var(--color-text-secondary);
		font-variant-numeric: tabular-nums;
	}
</style>
