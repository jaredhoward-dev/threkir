<script lang="ts">
	import { untrack } from 'svelte';
	import { auth } from '#lib/stores/auth.svelte.ts';
	import { currentLocale, m } from '#lib/i18n/store.svelte.ts';
	import { formatDuration } from '#lib/format/time.ts';
	import { claimParkCourseEffort, fetchRunParkCoursesScored, fetchRunParkCourseTimes } from '#lib/core/data.ts';
	import {
		courseClaimAnnouncementKey,
		courseClaimCanRetry,
		courseClaimRefusalKey,
		courseTimeLabel,
		groupCourseTimes,
		withClaimOutcome,
	} from '#lib/parks/course_claim.ts';
	import {
		COURSE_TIME_RECHECK_INTERVAL_MS,
		courseLinkCheckAfter,
		type CourseLinkCheck,
	} from '#lib/parks/course_time_line.ts';
	import { startVisiblePoll } from '#lib/core/visible_poll.ts';
	import { readWithin } from '#lib/util/read_within.ts';
	import type { MessageKey } from '#lib/i18n/messages.ts';
	import { boardPeriodParam, COURSE_BOARD_HASH, regionSlug, type RunParkCourseTime } from '#lib/parks/park_courses.ts';
	import { monthName } from '#lib/format/calendar.ts';
	import AdminEffortLink from '#lib/components/AdminEffortLink.svelte';
	import { showToast } from '#lib/stores/toast.svelte.ts';
	import { handsFocus } from '#lib/util/focus_handoff.ts';

	interface Props {
		runId: string;
		runOwnerId: string;
		/// Bumped by the page when run detail's own scorer has written this
		/// run's efforts, so a course timed during this view shows up.
		refresh?: number;
		/// Hands each successful read to the page, for the "off the board"
		/// notes `RunParkCourseAttempts` shows (issue #1455), with the run id
		/// the read was made for so the page never pins one run's times on
		/// another.
		ontimes?: (times: RunParkCourseTime[], forRunId: string) => void;
		/// A new object each time the runner links this run to a route, which
		/// can put one of its times on the board (decisions § 3498).
		linked?: { runId: string } | null;
		/// Called after each read that follows a link, so what the page shows
		/// beside the times can read again.
		onlinkcheck?: (forRunId: string) => void;
		/// Called once Add to board moved a time, for the same reason.
		onclaimed?: (forRunId: string) => void;
	}
	let { runId, runOwnerId, refresh = 0, ontimes, linked = null, onlinkcheck, onclaimed }: Props = $props();

	const isOwner = $derived(auth.user?.id === runOwnerId);

	let times = $state<RunParkCourseTime[]>([]);
	let failed = $state(false);
	let loading = $state(false);

	/// The page's scorer can start a reload while a Retry is in flight. Only
	/// the latest read lands, and the error line stays mounted until a read
	/// succeeds, so a Retry press never lands on a button that is unmounting.
	let latest = 0;

	/// True when this read is the one on screen.
	async function load(): Promise<boolean> {
		const seq = ++latest;
		const forRunId = runId;
		loading = true;
		try {
			const next = await readWithin(fetchRunParkCourseTimes(forRunId));
			if (seq !== latest) return false;
			times = next;
			failed = false;
			ontimes?.(next, forRunId);
			return true;
		} catch (e) {
			if (seq !== latest) return false;
			console.warn('run park course times read failed', e);
			failed = true;
			return false;
		} finally {
			if (seq === latest) loading = false;
		}
	}

	// Derived, so the page re-reading the same run is not a change of run: the
	// page asks for a re-read through `refresh`, once a re-score has landed.
	const shownRunId = $derived(runId);

	$effect(() => {
		void refresh;
		void shownRunId;
		if (isOwner) untrack(() => void load());
	});

	let linkCheck = $state<CourseLinkCheck>('settled');

	$effect(() => {
		if (!isOwner || linked?.runId !== shownRunId) {
			linkCheck = 'settled';
			return;
		}
		const forRunId = shownRunId;
		return untrack(() => checkAfterLink(forRunId));
	});

	/// The times read before the link may still offer Add to board on one the
	/// link has put there, so none is offered until a read is known to follow it.
	function checkAfterLink(forRunId: string): () => void {
		linkCheck = 'checking';
		let checks = 0;
		let reading = false;
		let stopped = false;
		const check = async () => {
			if (reading || stopped) return;
			reading = true;
			let scored = false;
			try {
				scored = await readWithin(fetchRunParkCoursesScored(forRunId));
			} catch (e) {
				console.warn('run park courses scored read failed after a link', e);
			}
			if (stopped) return;
			const timesRead = await load();
			reading = false;
			if (stopped) return;
			onlinkcheck?.(forRunId);
			linkCheck = courseLinkCheckAfter({ scored, timesRead, checks: ++checks });
			if (linkCheck !== 'checking') stop();
		};
		const stopPoll = startVisiblePoll(() => void check(), COURSE_TIME_RECHECK_INTERVAL_MS);
		const stop = () => {
			stopped = true;
			stopPoll();
		};
		void check();
		return stop;
	}

	const groups = $derived(groupCourseTimes(times));

	// Retry and Add to board each go away when they work: focus lands on the
	// time's chip, else the first chip or Add to board that is left.
	const COURSE_TIMES_FOCUS = ['[data-testid="run-park-course-chip"]', '[data-testid="run-course-claim-add"]'];

	/// Add to board (issue #1661): one claim at a time, and a refusal stays
	/// under its own time until the next press.
	let claiming = $state<string | null>(null);
	let claimRefused = $state<Record<string, MessageKey>>({});

	async function addToBoard(t: RunParkCourseTime) {
		if (claiming !== null || linkCheck !== 'settled') return;
		claiming = t.effort_id;
		const forRunId = runId;
		claimRefused = Object.fromEntries(Object.entries(claimRefused).filter(([id]) => id !== t.effort_id));
		try {
			const outcome = await claimParkCourseEffort(t.effort_id);
			if (forRunId !== runId) return;
			times = withClaimOutcome(times, t.effort_id, outcome);
			ontimes?.(times, forRunId);
			onclaimed?.(forRunId);
			await load();
			if (forRunId !== runId) return;
			showToast(
				m(courseClaimAnnouncementKey(times.find((time) => time.effort_id === t.effort_id)), { course: courseTimeLabel(t) }),
				'success',
			);
		} catch (e) {
			console.warn('add to board failed', e);
			if (forRunId === runId) claimRefused = { ...claimRefused, [t.effort_id]: courseClaimRefusalKey(e) };
		} finally {
			claiming = null;
		}
	}

	/// The course on the effort's month board, the place the chip names first.
	function href(t: RunParkCourseTime): string {
		const period = boardPeriodParam({ kind: 'month', season: t.season, month: t.month });
		return `/parks/${regionSlug(t.region_code)}/${t.park_slug}/${t.course_slug}?period=${period}#${COURSE_BOARD_HASH}`;
	}

	/// "#2 in November, #9 in 2026": the place on the effort's month board
	/// where the park is, then on its season's, each when it holds one. Only an `ok` time has a place.
	function rank(t: RunParkCourseTime): string | null {
		if (t.state !== 'ok') return null;
		const locale = currentLocale();
		const nf = new Intl.NumberFormat(locale, { useGrouping: false });
		const month = monthName(t.month - 1, locale);
		if (t.month_rank != null && t.season_rank != null) {
			return m('runDetail.parkCourseRanks', {
				monthRank: nf.format(t.month_rank),
				month,
				seasonRank: nf.format(t.season_rank),
				season: nf.format(t.season),
			});
		}
		if (t.month_rank != null) return m('runDetail.parkCourseMonthRank', { rank: nf.format(t.month_rank), month });
		if (t.season_rank != null) {
			return m('runDetail.parkCourseRank', { rank: nf.format(t.season_rank), season: nf.format(t.season) });
		}
		return null;
	}
</script>

<div class="live-region" role="status">
	{#if isOwner && failed}
		<p class="park-course-error" data-testid="run-park-courses-error">
			<span>{m('runDetail.parkCoursesLoadFailed')}</span>
			<button type="button" class="retry" onclick={handsFocus(() => (loading ? undefined : load()), COURSE_TIMES_FOCUS)} aria-disabled={loading} aria-busy={loading}>{m('runs.retry')}</button>
		</p>
	{/if}
</div>
{#if isOwner}
	{#if failed}
		<!-- Said in the live region above. -->
	{:else}
		{#if groups.listed.length > 0}
			<ul class="park-course-chips" aria-label={m('runDetail.parkCourses')} data-testid="run-park-courses">
				{#each groups.listed as t (t.effort_id)}
					<li>
						<a class="park-course-chip" href={href(t)} data-effort-id={t.effort_id} data-testid="run-park-course-chip">
							<span class="material-symbols" aria-hidden="true">park</span>
							<span class="name">{courseTimeLabel(t)}</span>
							<span class="time">{formatDuration(t.time_seconds)}</span>
							{#if rank(t)}
								<span class="rank">{rank(t)}</span>
							{/if}
						</a>
						<AdminEffortLink effortId={t.effort_id} />
					</li>
				{/each}
			</ul>
		{/if}
		{#if groups.unclaimed.length > 0}
			<ul class="course-claims" data-testid="run-course-claims">
				{#each groups.unclaimed as t, i (t.effort_id)}
					{const refused = $derived(claimRefused[t.effort_id])}
					<li data-testid="run-course-claim">
						<div class="claim-row">
							<span class="claim-text">
								{m('courseClaim.line', { course: courseTimeLabel(t), time: formatDuration(t.time_seconds) })}
							</span>
							{#if linkCheck === 'settled' && (!refused || courseClaimCanRetry(refused))}
								<button
									type="button"
									class="btn btn-secondary claim-add"
									aria-disabled={claiming !== null}
									aria-busy={claiming === t.effort_id}
									aria-label={m('courseClaim.addAria', { course: courseTimeLabel(t) })}
									data-testid="run-course-claim-add"
									onclick={handsFocus(() => addToBoard(t), [`[data-effort-id="${t.effort_id}"]`, ...COURSE_TIMES_FOCUS])}
								>{m('courseClaim.add')}</button>
							{/if}
							<AdminEffortLink effortId={t.effort_id} />
						</div>
						<!-- The same sentence stands on every row: one row says it. -->
						<div class="live-region" role={i === 0 ? 'status' : undefined}>
							{#if linkCheck !== 'settled'}
								<p class="claim-note" data-testid="run-course-claim-link-check">
									{linkCheck === 'slow' ? m('courseClaim.checkSlow') : m('courseClaim.checking')}
								</p>
							{/if}
						</div>
						{#if linkCheck !== 'settled'}
							<!-- Said in the live region above. -->
						{:else if refused}
							<p class="claim-refused" role="alert" data-testid="run-course-claim-refused">{m(refused)}</p>
						{:else}
							<p class="claim-note">{m('courseClaim.privateNote')}</p>
						{/if}
					</li>
				{/each}
			</ul>
		{/if}
	{/if}
{/if}

<style>
	.park-course-chips {
		list-style: none;
		display: flex;
		flex-wrap: wrap;
		gap: var(--space-sm);
		margin: 0;
		padding: var(--space-sm) 0;
	}
	.park-course-chips li {
		display: inline-flex;
		align-items: center;
		max-width: 100%;
		min-width: 0;
	}
	.park-course-chip {
		display: inline-flex;
		align-items: center;
		gap: 0.4rem;
		min-height: 2.75rem;
		padding: 0.35rem 0.8rem;
		background: var(--color-bg-tertiary);
		border-radius: 999px;
		font-size: 0.85rem;
		color: var(--color-text);
		text-decoration: none;
		max-width: 100%;
		min-width: 0;
	}
	.park-course-chip:hover,
	.park-course-chip:focus-visible {
		background: var(--color-primary-light);
	}
	.park-course-chip .material-symbols {
		font-size: 0.95rem;
		color: var(--color-success-text);
		flex-shrink: 0;
	}
	.name {
		font-weight: 600;
		overflow: hidden;
		text-overflow: ellipsis;
		white-space: nowrap;
		min-width: 0;
	}
	.time {
		font-variant-numeric: tabular-nums;
		flex-shrink: 0;
	}
	.rank {
		color: var(--color-text-secondary);
		flex-shrink: 0;
	}
	.course-claims {
		list-style: none;
		display: flex;
		flex-direction: column;
		gap: var(--space-sm);
		margin: 0;
		padding: var(--space-sm) 0;
	}
	.claim-row {
		display: flex;
		flex-wrap: wrap;
		align-items: center;
		gap: var(--space-sm);
	}
	.claim-text {
		font-size: 0.9rem;
		color: var(--color-text);
		min-width: 0;
		overflow-wrap: anywhere;
	}
	.claim-add {
		min-height: 2.75rem;
	}
	.claim-note,
	.claim-refused {
		margin: 0.2rem 0 0;
		font-size: 0.8rem;
		color: var(--color-text-tertiary);
	}
	.claim-refused {
		color: var(--color-danger-text);
	}
	.park-course-error {
		display: flex;
		align-items: center;
		gap: var(--space-sm);
		margin: var(--space-sm) 0;
		color: var(--color-text-tertiary);
		font-size: 0.85rem;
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
	.material-symbols {
		font-family: 'Material Symbols Outlined', system-ui;
	}
</style>
