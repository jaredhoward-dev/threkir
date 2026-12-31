<!--
	Upcoming group runs that name a park course (issue #1627, decisions
	§ 3028, § 3339): the course page lists its own, the park page lists every
	course's and names the course on each row. An auxiliary read of its own:
	nothing renders until it answers, none and a failed read both leave the
	section out, and a row is a link to the run's page. Five show at first and
	"Show more" reveals the rest in place; when the read met the server's
	bound, a line at the end says there may be more (decisions § 3352).
-->
<script lang="ts">
	import { currentLocale, m } from '#lib/i18n/store.svelte.ts';
	import { auth } from '#lib/stores/auth.svelte.ts';
	import { supabase } from '#lib/core/supabase.ts';
	import { formatClubEventStart } from '#lib/explore/club_events.ts';
	import {
		COURSE_GROUP_RUNS_SHOWN,
		courseGroupRunsMore,
		fetchCourseGroupRuns,
		type CourseGroupRun,
	} from '#lib/parks/course_group_runs.ts';
	import { handsFocus } from '#lib/util/focus_handoff.ts';
	import SectionHeader from '#lib/components/SectionHeader.svelte';
	import UnverifiedTag from '#lib/components/UnverifiedTag.svelte';

	let {
		courses,
		scope,
		class: extra = '',
	}: {
		courses: readonly { id: string; name: string }[];
		/** `park` names the course on every row. */
		scope: 'course' | 'park';
		class?: string;
	} = $props();

	let runs = $state<CourseGroupRun[]>([]);
	let capped = $state(false);
	let shown = $state(COURSE_GROUP_RUNS_SHOWN);
	let list = $state<HTMLUListElement>();
	let firstRevealed = 0;
	const more = $derived(courseGroupRunsMore(runs.length, shown));
	const idsKey = $derived(courses.map((c) => c.id).join(','));
	const courseNames = $derived(new Map(courses.map((c) => [c.id, c.name])));
	const headingId = $derived(`park-group-runs-title-${scope}`);

	$effect(() => {
		const ids = idsKey ? idsKey.split(',') : [];
		let live = true;
		runs = [];
		capped = false;
		shown = COURSE_GROUP_RUNS_SHOWN;
		if (ids.length === 0) return;
		(async () => {
			await auth.ready();
			try {
				const next = await fetchCourseGroupRuns(supabase, ids);
				if (live) ({ runs, capped } = next);
			} catch (e) {
				console.error('course group runs read failed', e);
			}
		})();
		return () => {
			live = false;
		};
	});

	function showMore() {
		firstRevealed = shown;
		shown += more;
	}
</script>

{#if runs.length > 0}
	<section class="group-runs {extra}" aria-labelledby={headingId} data-testid="park-group-runs">
		<SectionHeader
			title
			label={m(scope === 'park' ? 'parks.groupRuns.parkTitle' : 'parks.groupRuns.courseTitle')}
			id={headingId}
		/>
		<ul class="runs" bind:this={list}>
			{#each runs.slice(0, shown) as run (run.id)}
				{const courseName = $derived(scope === 'park' ? courseNames.get(run.courseId) : undefined)}
				<li>
					<a class="run" href={run.href} data-testid="park-group-run">
						<span class="run-text">
							<span class="run-title">
								<span data-testid="park-group-run-title">{run.title}</span>
								{#if run.hostRun}<UnverifiedTag testid="park-group-run-unverified" />{/if}
							</span>
							<span class="run-when" data-testid="park-group-run-when">
								{formatClubEventStart(run, currentLocale())}
							</span>
							<span class="run-meta">
								{#if courseName}
									<span data-testid="park-group-run-course">{m('parks.groupRuns.onCourse', { course: courseName })}</span>
								{/if}
								<span data-testid="park-group-run-host">
									{m(run.hostRun ? 'parks.groupRuns.postedBy' : 'parks.groupRuns.hostedBy', { name: run.hostName })}
								</span>
							</span>
						</span>
					</a>
				</li>
			{/each}
		</ul>
		{#if more > 0}
			<button
				type="button"
				class="btn btn-outline more"
				onclick={handsFocus(showMore, () => list?.querySelectorAll<HTMLElement>('a.run')[firstRevealed])}
				data-testid="park-group-runs-more"
			>{m('runs.showMore', { count: more })}</button>
		{:else if capped}
			<p class="capped" data-testid="park-group-runs-capped">{m('parks.groupRuns.capped')}</p>
		{/if}
	</section>
{/if}

<style>
	.runs {
		display: flex;
		flex-direction: column;
		gap: var(--space-sm);
		margin: 0;
		padding: 0;
		list-style: none;
	}
	.more {
		margin-top: var(--space-sm);
	}
	.capped {
		margin: var(--space-sm) 0 0;
		font-size: 0.85rem;
		color: var(--color-text-secondary);
	}
	.run {
		display: flex;
		align-items: center;
		gap: var(--space-sm);
		min-height: var(--tap-target-min);
		padding: var(--space-sm) var(--space-md);
		border: 1px solid var(--color-border);
		border-radius: var(--radius-md);
		background: var(--color-surface);
		color: var(--color-text);
		text-decoration: none;
	}
	.run:hover {
		border-color: var(--color-primary);
	}
	.run-text {
		display: flex;
		flex: 1;
		flex-direction: column;
		gap: 0.15rem;
		min-width: 0;
	}
	.run-title {
		display: flex;
		flex-wrap: wrap;
		align-items: center;
		gap: var(--space-xs);
		font-weight: 600;
		overflow-wrap: anywhere;
	}
	.run-when {
		font-size: 0.9rem;
		font-variant-numeric: tabular-nums;
	}
	.run-meta {
		display: flex;
		flex-wrap: wrap;
		column-gap: var(--space-sm);
		font-size: 0.85rem;
		color: var(--color-text-secondary);
		overflow-wrap: anywhere;
	}
</style>
