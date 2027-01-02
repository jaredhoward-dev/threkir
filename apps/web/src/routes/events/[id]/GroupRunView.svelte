<script lang="ts">
	import { onMount } from 'svelte';
	import { goto } from '$app/navigation';
	import ActionMenu from '#lib/components/ActionMenu.svelte';
	import ConfirmDialog from '#lib/components/ConfirmDialog.svelte';
	import EmptyState from '#lib/components/EmptyState.svelte';
	import EventMeetPoint from '#lib/components/EventMeetPoint.svelte';
	import EventParkCourse from '#lib/components/EventParkCourse.svelte';
	import GroupRunForm from '#lib/components/GroupRunForm.svelte';
	import Modal from '#lib/components/Modal.svelte';
	import ReportDialog from '#lib/components/ReportDialog.svelte';
	import SkeletonBlock from '#lib/components/SkeletonBlock.svelte';
	import UnverifiedTag from '#lib/components/UnverifiedTag.svelte';
	import {
		canReadEvent,
		clearRsvp,
		deleteEvent,
		fetchClubNames,
		fetchEventById,
		fetchEventMeetPoint,
		isOccurrenceCalledOff,
		rsvpEvent,
		PAID_EVENT_DELETE_REFUSAL,
	} from '#lib/core/data.ts';
	import { componentLifetime } from '#lib/core/component_lifetime.ts';
	import { currentSession } from '#lib/core/session.ts';
	import { activeFormatLocale } from '#lib/format/time.ts';
	import { fmtPace, formatDistance } from '#lib/format/units.svelte.ts';
	import { errorCopy } from '#lib/i18n/error_copy.ts';
	import { currentLocale, m } from '#lib/i18n/store.svelte.ts';
	import { courseTimesOccurrence } from '#lib/social/event_park_course.ts';
	import { describeRecurrence } from '#lib/social/recurrence.ts';
	import { ReadOrder } from '#lib/runs/change_reads.ts';
	import { startEventCheck } from '#lib/social/event_check.ts';
	import { isPaidPlaceRefusal, sendRsvp } from '#lib/social/rsvp_send.ts';
	import { unreadEventReads } from '#lib/social/event_unread.ts';
	import { isKnownTimeZone } from '#lib/social/zoned_time.ts';
	import { auth } from '#lib/stores/auth.svelte.ts';
	import { showToast } from '#lib/stores/toast.svelte.ts';
	import { handsFocus } from '#lib/util/focus_handoff.ts';
	import type { ActionMenuItem } from '#lib/util/action_menu.ts';
	import type { EventWithMeta } from '#lib/types.ts';

	// A runner's posted group run (issue #1623, decisions § 2982,
	// docs/features/clubless_group_runs.md). The run is an ordinary event in a
	// hidden host club, so it reads, RSVPs, reports, edits and deletes through
	// the event paths a club event uses; this page shows only those, with none
	// of a club's (join, members, posts, roles, results, races).

	let { id }: { id: string } = $props();

	let event = $state<EventWithMeta | null>(null);
	let hostName = $state<string | null>(null);
	let meetPoint = $state<{ lat: number; lng: number } | null>(null);
	let meetFailed = $state(false);
	let loading = $state(true);
	let loadError = $state<string | null>(null);
	let rsvpBusy = $state(false);
	let rsvpError = $state<string | null>(null);
	let showEdit = $state(false);
	let showDelete = $state(false);
	let deleting = $state(false);
	let showReport = $state(false);

	// A read that worked no longer found the run this page is showing (decisions
	// § 3480): deleted, hidden, or readable only while the viewer was going.
	let gone = $state(false);
	const reads = new ReadOrder();
	const lifetime = componentLifetime();

	const myId = $derived(auth.user?.id ?? null);
	const isHost = $derived(event != null && myId != null && event.author_id === myId);
	const canReport = $derived(event != null && myId != null && !isHost);
	const pageActions = $derived<ActionMenuItem[]>([
		...(isHost && !meetFailed
			? [
					{
						id: 'edit',
						label: m('groupRun.edit'),
						icon: 'edit',
						onSelect: () => (showEdit = true),
						disabled: gone,
						testid: 'group-run-edit',
					},
				]
			: []),
		...(isHost
			? [
					{
						id: 'delete',
						label: m('groupRun.delete'),
						icon: 'delete',
						onSelect: () => (showDelete = true),
						destructive: true,
						disabled: gone,
						testid: 'group-run-delete',
					},
				]
			: []),
		...(canReport
			? [
					{
						id: 'report',
						label: m('reportDialog.titleEvent'),
						icon: 'flag',
						onSelect: () => (showReport = true),
						destructive: true,
						testid: 'report-event',
					},
				]
			: []),
	]);
	const going = $derived(event?.viewer_rsvp === 'going');
	const unread = $derived(
		event ? unreadEventReads(event, { signedIn: !!myId }) : { count: false, answer: false, calledOff: false },
	);
	const recurrence = $derived(
		event ? describeRecurrence(event.recurrence_freq, event.recurrence_byday, m, currentLocale()) : '',
	);

	async function load() {
		loading = event === null;
		loadError = null;
		try {
			const turn = reads.begin();
			const ev = await fetchEventById(id);
			if (!ev) {
				// A sign-in that could not be refreshed reads as nobody, who may
				// not see the run: that throws here and is told as a failed read.
				await currentSession();
				if (reads.lands('run', turn)) gone = event !== null;
				return;
			}
			// The page appears only once the meeting point has been asked for, and
			// Edit only once it was read: an edit without it would carry no pin
			// and could not save.
			const [names] = await Promise.all([fetchClubNames([ev.club_id]), loadMeetPoint(ev.id)]);
			hostName = names[ev.club_id] ?? null;
			// A later check found it gone.
			if (!reads.lands('run', turn) && gone) return;
			event = ev;
			gone = false;
		} catch (e) {
			const copy = errorCopy(e, m, 'events/[id]: group run load', 'clubEvent.loadError');
			if (event === null) loadError = copy;
			else showToast(copy, 'error');
		} finally {
			loading = false;
		}
	}

	async function loadMeetPoint(eventId: string) {
		try {
			meetPoint = await fetchEventMeetPoint(eventId);
			meetFailed = false;
		} catch (e) {
			console.warn('events/[id]: meeting point read failed', e);
			meetFailed = true;
		}
	}

	onMount(async () => {
		// The viewer's RSVP is read against their identity; wait for the
		// session to settle so a member is not shown as not going.
		for (let i = 0; i < 20 && auth.loading; i++) {
			await new Promise((r) => setTimeout(r, 50));
		}
		await load();
		if (lifetime.aborted) return;
		document.addEventListener(
			'visibilitychange',
			() => {
				if (document.visibilityState === 'visible') void checkStillThere();
			},
			{ signal: lifetime },
		);
		const stop = startEventCheck({
			askedAt: () => askedAt,
			ask: async () => {
				if (!gone) await askStillThere();
			},
		});
		lifetime.addEventListener('abort', stop);
	});

	let askedAt = 0;
	async function askStillThere() {
		if (!event || loading) return;
		askedAt = Date.now();
		const turn = reads.begin();
		const there = await canReadEvent(event.id);
		if (lifetime.aborted || !reads.lands('run', turn)) return;
		if (there && gone) await load();
		else if (!there) gone = true;
	}

	/// Asked on the way back to the tab and after a refused write. A check that
	/// fails is no answer and says nothing.
	async function checkStillThere() {
		try {
			await askStillThere();
		} catch (e) {
			console.warn('events/[id]: run check failed', e);
		}
	}

	async function checkGoneAgain() {
		await load();
		if (gone) showToast(m('clubEvent.eventGone'), 'error');
	}

	/** "Saturday 19 December, 08:00" on the run's own clock. */
	function when(iso: string): string {
		const zone = event && isKnownTimeZone(event.timezone) ? event.timezone : undefined;
		return new Date(iso).toLocaleString(activeFormatLocale(), {
			weekday: 'long',
			month: 'long',
			day: 'numeric',
			hour: 'numeric',
			minute: '2-digit',
			timeZone: zone,
		});
	}

	async function toggleGoing() {
		if (!event?.next_instance_start || rsvpBusy || gone) return;
		const answered = event;
		const dropped = going;
		rsvpBusy = true;
		rsvpError = null;
		try {
			const { id: eventId, next_instance_start: instance } = event;
			if (dropped) await clearRsvp(eventId, instance);
			else {
				const sent = await sendRsvp({
					status: 'going',
					calledOff: event.cancellations_known ? false : null,
					check: () => isOccurrenceCalledOff(eventId, instance),
					send: () => rsvpEvent(eventId, 'going', instance),
				});
				if (sent === 'called_off') {
					showToast(m(event.recurrence_freq ? 'clubEvent.occurrenceCancelled' : 'clubEvent.eventCancelled'), 'error');
				} else if (sent === 'date_gone') {
					showToast(m('clubEvent.occurrenceMoved'), 'error');
				}
			}
			try {
				// A blocked runner's RSVP is what kept the run readable (decisions
				// § 3367), so the re-read may find no run. The answer went in
				// either way.
				const turn = reads.begin();
				const fresh = await fetchEventById(eventId);
				if (!fresh) await currentSession();
				const newest = reads.lands('run', turn);
				if (fresh) event = fresh;
				else {
					if (dropped) {
						event = { ...answered, viewer_rsvp: null, attendee_count: answered.attendee_count === null ? null : Math.max(0, answered.attendee_count - 1) };
					}
					if (newest) gone = true;
				}
			} catch (e) {
				// The answer was saved; only what it is now could not be read.
				console.warn('events/[id]: re-read after rsvp failed', e);
				event = { ...answered, viewer_rsvp_known: false };
			}
		} catch (e) {
			rsvpError = isPaidPlaceRefusal(e)
				? m('clubEvent.paidPlaceKept')
				: errorCopy(e, m, 'events/[id]: group run rsvp', 'clubEvent.rsvpFailed');
			void checkStillThere();
		} finally {
			rsvpBusy = false;
		}
	}

	async function confirmDelete() {
		if (!event || deleting) return;
		deleting = true;
		try {
			await deleteEvent(event.id);
		} catch (e) {
			deleting = false;
			showDelete = false;
			void checkStillThere();
			showToast(
				e instanceof Error && e.message === PAID_EVENT_DELETE_REFUSAL
					? m('groupRun.deleteHasPayments')
					: errorCopy(e, m, 'events/[id]: group run delete', 'groupRun.deleteFailed'),
				'error',
			);
			return;
		}
		showDelete = false;
		showToast(m('groupRun.deleted'), 'success');
		await goto('/dashboard', { replace: true });
	}
</script>

<svelte:head>
	<title>{event?.title ?? m('clubEvent.notFoundTitle')}</title>
</svelte:head>

<div class="page" data-testid="group-run-page">
	{#if loading}
		<div class="skel-stack" aria-hidden="true">
			<SkeletonBlock height="2rem" width="60%" />
			<SkeletonBlock height="1rem" width="40%" />
			<SkeletonBlock height="10rem" />
		</div>
		<p class="visually-hidden" role="status">{m('clubEvent.loadingEventStatus')}</p>
	{:else if loadError !== null}
		<div class="error-banner" role="alert" data-testid="group-run-load-error">
			<span class="material-symbols" aria-hidden="true">error</span>
			<div>
				<strong>{m('clubEvent.loadError')}</strong>
				{#if loadError}<span class="error-detail">{loadError}</span>{/if}
			</div>
			<button class="btn btn-outline" onclick={handsFocus(load, ['[data-testid="group-run-load-error"] button', '[data-testid="group-run-heading"]', '[data-testid="group-run-page"] .empty-state-title'])}>{m('clubEvent.retry')}</button>
		</div>
	{:else if !event}
		<EmptyState icon="event_busy" title={m('clubEvent.notFoundTitle')} text={m('clubEvent.notFoundBody')}>
			{#snippet actions()}
				<a href="/dashboard" class="btn btn-primary">{m('groupRun.backHome')}</a>
			{/snippet}
		</EmptyState>
	{:else}
		{#if gone}
			<div class="error-banner" role="alert" data-testid="event-gone">
				<span class="material-symbols" aria-hidden="true">event_busy</span>
				<div>{m('clubEvent.eventGone')}</div>
				<button class="btn btn-outline" onclick={handsFocus(checkGoneAgain, '[data-testid="group-run-heading"]')} data-testid="event-gone-retry">{m('clubEvent.retry')}</button>
			</div>
		{/if}
		<header class="head">
			<p class="eyebrow">{recurrence}</p>
			<div class="title-row">
				<h1 data-testid="group-run-heading">{event.title}</h1>
				<UnverifiedTag testid="group-run-unverified" />
				{#if pageActions.length > 0}
					<div class="page-menu">
						<ActionMenu items={pageActions} label={m('session.menu')} icon="more_horiz" menuOnly testid="group-run-actions" />
					</div>
				{/if}
			</div>
			<p class="by" data-testid="group-run-posted-by">{m('groupRun.postedByRunner')}</p>
			{#if hostName}
				<p class="host" data-testid="group-run-host">{m('groupRun.hostedBy', { name: hostName })}</p>
			{/if}
		</header>

		<section class="facts" aria-label={m('groupRun.detailsLabel')}>
			<p class="fact">
				<span class="material-symbols" aria-hidden="true">calendar_today</span>
				{#if event.next_instance_start}
					<span data-testid="group-run-next">{when(event.next_instance_start)}</span>
				{:else}
					<span data-testid="group-run-ended">{m('groupRun.ended')}</span>
				{/if}
			</p>
			{#if unread.calledOff}
				<div class="unread-row" role="alert" data-testid="group-run-cancellations-unread">
					<span>{m('clubHome.cancellationsUnread')}</span>
					<button
						type="button"
						class="btn btn-outline"
						onclick={handsFocus(load, ['[data-testid="group-run-cancellations-unread"] button', '[data-testid="group-run-heading"]'])}
						>{m('clubEvent.retry')}</button
					>
				</div>
			{/if}
			{#if event.distance_m != null || event.pace_target_sec}
				<div class="metrics">
					{#if event.distance_m != null}
						<div class="metric">
							<span class="label">{m('clubEvent.distanceLabel')}</span>
							<span class="value">{formatDistance(event.distance_m)}</span>
						</div>
					{/if}
					{#if event.pace_target_sec}
						<div class="metric">
							<span class="label">{m('clubEvent.targetPaceLabel')}</span>
							<span class="value">{fmtPace(event.pace_target_sec)}</span>
						</div>
					{/if}
				</div>
			{/if}
		</section>

		{#if event.park_course}
			<EventParkCourse
				eventId={event.id}
				course={event.park_course}
				ownDistanceM={event.distance_m}
				instanceStart={courseTimesOccurrence(event, new Date())}
			/>
		{/if}

		<section class="meet" aria-labelledby="group-run-meet-heading">
			<h2 id="group-run-meet-heading">{m('groupRun.placeLabel')}</h2>
			{#if event.meet_label}<p class="meet-label" data-testid="group-run-meet-label">{event.meet_label}</p>{/if}
			{#if meetFailed}
				<p class="error" role="alert" data-testid="group-run-meet-error">{m('profile.sectionLoadError')}</p>
				<button
					type="button"
					class="btn btn-outline"
					onclick={handsFocus(() => event && loadMeetPoint(event.id), ['[data-testid="group-run-meet-error"] + button', '[data-testid="group-run-heading"]'])}
					>{m('clubEvent.retry')}</button
				>
			{/if}
			{#if meetPoint}
				<p class="hint" data-testid="group-run-meet-public">{m('groupRun.meetPublicNote')}</p>
				<EventMeetPoint lat={meetPoint.lat} lng={meetPoint.lng} label={event.meet_label} />
			{/if}
		</section>

		<section class="going-row" aria-labelledby="group-run-rsvp-heading">
			<h2 id="group-run-rsvp-heading" class="visually-hidden">{m('groupRun.rsvpHeading')}</h2>
			{#if event.attendee_count !== null}
				<p class="count" data-testid="group-run-going-count">{m('groupRun.goingCount', { n: event.attendee_count })}</p>
			{:else if !unread.answer || !event.next_instance_start}
				<div class="unread-row" role="alert" data-testid="group-run-going-unread">
					<span>{m('clubHome.goingUnread')}</span>
					<button
						type="button"
						class="btn btn-outline"
						onclick={handsFocus(load, ['[data-testid="group-run-going-unread"] button', '[data-testid="group-run-going"]', '[data-testid="group-run-heading"]'])}
						>{m('clubEvent.retry')}</button
					>
				</div>
			{/if}
			{#if event.next_instance_start}
				{#if unread.answer}
					<p class="error" role="alert" data-testid="group-run-rsvp-unknown">
						{m(unread.count ? 'clubHome.goingUnread' : 'groupRun.answerUnread')}
					</p>
					<button
						type="button"
						class="btn btn-outline"
						onclick={handsFocus(load, ['[data-testid="group-run-load-error"] button', '[data-testid="group-run-rsvp-unknown"] + button', '[data-testid="group-run-going"]'])}
						>{m('clubEvent.retry')}</button
					>
				{:else if myId}
					<button
						type="button"
						class={['btn', { 'btn-primary': !going, 'btn-secondary': going }]}
						aria-pressed={going}
						aria-disabled={rsvpBusy || gone}
						onclick={handsFocus(toggleGoing, ['[data-testid="group-run-rsvp-unknown"] + button', '[data-testid="group-run-heading"]'])}
						data-testid="group-run-going"
					>
						<span class="material-symbols" aria-hidden="true">{going ? 'check_circle' : 'directions_run'}</span>
						{m('groupRun.imGoing')}
					</button>
				{:else}
					<a class="btn btn-primary" href="/login?return_to={encodeURIComponent(`/events/${event.id}`)}" data-testid="group-run-sign-in"
						>{m('groupRun.signInToGo')}</a
					>
				{/if}
			{/if}
			{#if rsvpError}<p class="error" role="alert">{rsvpError}</p>{/if}
		</section>
	{/if}
</div>

{#if event}
	<ReportDialog
		open={showReport}
		targetKind="event"
		targetId={event.id}
		targetLabel={event.title}
		onclose={() => (showReport = false)}
	/>
{/if}

<Modal open={showEdit && event != null} title={m('groupRun.edit')} wide onclose={() => (showEdit = false)}>
	{#if event}
		<GroupRunForm
			existing={{
				id: event.id,
				title: event.title,
				starts_at: event.starts_at,
				timezone: event.timezone,
				recurrence_freq: event.recurrence_freq,
				meet_label: event.meet_label,
				meetPoint,
				distance_m: event.distance_m,
				pace_target_sec: event.pace_target_sec,
				park_course_id: event.park_course_id ?? null,
			}}
			onsaved={async () => {
				showEdit = false;
				await load();
				showToast(m('groupRun.saved'), 'success');
			}}
			oncancel={() => (showEdit = false)}
		/>
	{/if}
</Modal>

<ConfirmDialog
	open={showDelete}
	title={m('groupRun.deleteTitle')}
	message={m('groupRun.deleteBody', { title: event?.title ?? '' })}
	confirmLabel={m('clubEvent.delete')}
	onconfirm={confirmDelete}
	oncancel={() => (showDelete = false)}
	danger
/>

<style>
	.page {
		padding: var(--page-padding-y) var(--page-padding-x);
		display: flex;
		flex-direction: column;
		gap: var(--space-lg);
		max-width: 48rem;
	}
	.skel-stack {
		display: flex;
		flex-direction: column;
		gap: var(--space-sm);
	}
	.head {
		display: flex;
		flex-direction: column;
		gap: var(--space-2xs);
	}
	.eyebrow {
		margin: 0;
		font-size: 0.8rem;
		font-weight: 600;
		color: var(--color-text-tertiary);
	}
	.title-row {
		display: flex;
		flex-wrap: wrap;
		align-items: center;
		gap: var(--space-sm);
	}
	.title-row h1 {
		margin: 0;
	}
	.page-menu {
		margin-inline-start: auto;
	}
	.by,
	.host {
		margin: 0;
		color: var(--color-text-secondary);
	}
	.host {
		font-weight: 600;
		color: var(--color-text);
	}
	.facts {
		display: flex;
		flex-direction: column;
		gap: var(--space-sm);
	}
	.fact {
		display: flex;
		align-items: center;
		gap: var(--space-xs);
		margin: 0;
	}
	.metrics {
		display: flex;
		flex-wrap: wrap;
		gap: var(--space-lg);
	}
	.metric {
		display: flex;
		flex-direction: column;
	}
	.metric .label {
		font-size: 0.8rem;
		color: var(--color-text-tertiary);
	}
	.metric .value {
		font-size: 1.1rem;
		font-weight: 600;
	}
	.meet h2 {
		margin: 0 0 var(--space-xs);
		font-size: 1rem;
	}
	.meet-label {
		margin: 0;
		font-weight: 600;
	}
	.hint {
		margin: var(--space-2xs) 0 0;
		font-size: 0.85rem;
		color: var(--color-text-secondary);
	}
	.going-row {
		display: flex;
		flex-wrap: wrap;
		align-items: center;
		gap: var(--space-sm);
	}
	.unread-row {
		display: flex;
		flex-wrap: wrap;
		align-items: center;
		gap: var(--space-sm);
		color: var(--color-danger-text);
	}
	.count {
		margin: 0;
		color: var(--color-text-secondary);
	}
	.error {
		color: var(--color-danger-text);
		margin: 0;
	}
	.error-banner {
		display: flex;
		align-items: center;
		gap: var(--space-sm);
		padding: var(--space-md);
		border-radius: var(--radius-md);
		background: var(--color-danger-light);
		color: var(--color-danger-text);
	}
	.error-banner div {
		display: flex;
		flex-direction: column;
		flex: 1;
	}
	.error-detail {
		font-size: 0.85rem;
	}
</style>
