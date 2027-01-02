<script lang="ts">
	import { charLimit, refuseTooLong } from '#lib/util/char_limit.svelte.ts';
	import { appendPage, POSTGREST_MAX_ROWS, type KeysetCursor } from '#lib/core/keyset_page.ts';
	import { siteOrigin } from '#lib/core/site_url.ts';
	import HelpLink from '#lib/components/help/HelpLink.svelte';
	import SkeletonBlock from '#lib/components/SkeletonBlock.svelte';
	import EmptyState from '#lib/components/EmptyState.svelte';
	import { lengthLimit } from '#lib/core/column_limits.ts';
	import { onMount, onDestroy, untrack } from 'svelte';
	import { componentLifetime } from '#lib/core/component_lifetime.ts';
	import { readGroup } from '#lib/core/read_group.ts';
	import Avatar from '#lib/components/Avatar.svelte';
	import EventMeetPoint from '#lib/components/EventMeetPoint.svelte';
	import { initial, hashHue } from '#lib/format/avatar.ts';
	import { runnerHandle } from '#lib/social/runner_handle.ts';
	import {
		RACE_REARM_POLL_CAP_MS,
		RACE_REARM_POLL_MS,
		RACE_ROW_TELL_AFTER,
		RACE_RESULTS_POLL_CAP_MS,
		RACE_RESULTS_LAST_TRIES,
		RACE_RESULTS_POLL_FOR_MS,
		RACE_RESULTS_POLL_MS,
		pollInTurn,
		raceRearmMs,
		raceRowPace,
		startRacePoll
	} from '#lib/runs/race_poll.ts';
	import {
		ChangeReads,
		landRead,
		PAGE_READ_GAP_MS,
		PEOPLE_READ_GAP_MS,
		RACE_READ_GAP_MS,
		ReadOrder,
		readsInTurn,
		type ReadTurn,
		ToldAbout
	} from '#lib/runs/change_reads.ts';
	import { isOwnPlace, postMayBeOnPage } from '#lib/social/event_page_change.ts';
	import { OwnAnswer } from '#lib/social/own_answer.ts';
	import { currentSession } from '#lib/core/session.ts';
	import { formatDuration as baseDuration, activeFormatLocale } from '#lib/format/time.ts';
	import { page } from '$app/state';
	import { afterNavigate, goto } from '$app/navigation';
	import { buildEventShareCanonical } from '#lib/share/share_event_meta.ts';
	import { supabase } from '#lib/core/supabase.ts';
	import { refusalCode } from '#lib/core/supabase_error.ts';
	import type { RealtimeChannel } from '@supabase/supabase-js';
	import {
		fetchEventById,
		fetchClubBySlug,
		fetchEventAttendees,
		fetchEventRsvpSummary,
		ROSTER_PAGE_SIZE,
		type EventRsvpSummary,
		fetchClubPosts,
		fetchRouteById,
		rsvpEvent,
		canReadEvent,
		clearRsvp,
		leaveFreePlace,
		markAttendance,
		deleteEvent,
		createClubPost,
		fetchEventResults,
		submitEventResult,
		removeEventResult,
		fetchRecentRunsForPicker,
		fetchRaceSession,
		ensureRaceSession,
		armRace,
		fetchCourseLinesForOccurrence,
		fetchEventCourseLines,
		type CourseLinesRow,
		startRace,
		endRace,
		approveEventResult,
		approveEventResultById,
		editEventResultAsHost,
		fetchRaceDnfPreview,
		fetchEventCourses,
		fetchMyEventCourse,
		bulkImportEventResults,
		requestEventResultClaim,
		fetchMyEventResultClaims,
		fetchPendingEventResultClaims,
		decideEventResultClaim,
		type EventResultClaimWithUser,
		fetchEventExceptions,
		isOccurrenceCalledOff,
		cancelEventInstance,
		cancelEventSeries,
		refundEventDate,
		PAID_EVENT_DELETE_REFUSAL,
		fetchOccurrenceRefunds,
		fetchMyReturnedPayment,
		reinstateEventInstance,
		fetchEventPhotos,
		addRunPhoto,
		deleteRunPhoto,
		canStewardEventPhotos,
		setEventPhotoHidden,
		fetchRunsForEventPhoto,
		fetchEventMeetPoint,
		fetchEventPricing,
		startEventCheckout,
		fetchMyOrder,
		fetchMyWaitlistPlace,
		cancelEventOrder,
		type EventResultWithUser,
		type RecentRunOption,
		type RaceSessionRow,
		type EventException,
		type EventPhoto,
		fetchSessionPlan,
		fetchSessionPlans,
		setEventSessionPlan,
		fetchGymRoutineDetail,
		fetchClubGymRoutineTemplatesWithError,
		setEventGymRoutine,
		type GymRoutineDetail,
		type GymRoutineSummary,
		type SessionPlan,
		type SessionPlanWithItems
	} from '#lib/core/data.ts';
	import { auth } from '#lib/stores/auth.svelte.ts';
	import ConfirmDialog from '#lib/components/ConfirmDialog.svelte';
	import ActionMenu from '#lib/components/ActionMenu.svelte';
	import type { ActionMenuItem } from '#lib/util/action_menu.ts';
	import ReportDialog from '#lib/components/ReportDialog.svelte';
	import Modal from '#lib/components/Modal.svelte';
	import CourseLinesMap from '#lib/components/CourseLinesMap.svelte';
	import RaceStartModePanel from '#lib/components/RaceStartModePanel.svelte';
	import type { SessionStartMode } from '#lib/races/course_gates.ts';
	import {
		courseGate,
		preflightBlocks,
		racePreflight,
		type GatePoint,
		type PreflightIssue
	} from '#lib/races/course_gates.ts';
	import type { DrawnGate } from '#lib/races/course_gate_layers.ts';
	import EventEditor from '#lib/components/EventEditor.svelte';
	import LongList from '#lib/components/LongList.svelte';
	import GymEditor from '#lib/components/GymEditor.svelte';
	import ClassRoutineSteps from '#lib/components/ClassRoutineSteps.svelte';
	import CheckpointManager from '#lib/components/CheckpointManager.svelte';
	import FundraiserSection from '#lib/components/FundraiserSection.svelte';
	import EventParkCourse from '#lib/components/EventParkCourse.svelte';
	import { expandInstances, describeRecurrence } from '#lib/social/recurrence.ts';
	import { isAthleticCategory } from '#lib/social/event_category.ts';
	import { startEventCheck } from '#lib/social/event_check.ts';
	import type { FinisherStatus } from '#lib/types.ts';
	import { sameInstant } from '#lib/social/event_instance.ts';
	import { courseTimesPickedOccurrence } from '#lib/social/event_park_course.ts';
	import { isSeriesCancelled, upcomingCancelledOccurrences } from '#lib/social/event_occurrence.ts';
	import {
		workoutDraftFromTemplate,
		workoutDraftFromSession,
		workoutDraftFromRoutine
	} from '#lib/social/event_gym_template.ts';
	import type { PlannedRoutine } from '#lib/gym/gym_routine.ts';
	import { expandSessionSteps, type SessionPlanInput } from '#lib/social/session_steps.ts';
	import { formatDistance, getUnit, fmtPace } from '#lib/format/units.svelte.ts';
	import { formatPrice } from '#lib/format/format_price.ts';
	import { fromMinorUnits } from '#lib/format/minor_units.ts';
	import {
		registrationOpen,
		canRefundNow,
		refundNowAsks,
		refundNowCopy,
		refundNowRefusalKey,
		cancelOutcome,
		viewerHoldsPlace,
		holdsPlace,
		isFreePlace,
		type OccurrenceRefunds,
		type OccurrenceRefundSummary,
		type RegistrationState
	} from '#lib/social/paid_registration.ts';
	import { waitlistOfferState } from '#lib/social/event_waitlist_offer.ts';
	import { raceDirectorPrimary, registerButtonDrawn } from '#lib/social/event_primary.ts';
	import { isPaidPlaceRefusal, sendRsvp } from '#lib/social/rsvp_send.ts';
	import { unreadEventReads } from '#lib/social/event_unread.ts';
	import { buildEventIcs, buildEventSeriesIcs, icsFilename } from '#lib/social/event_ics.ts';
	import { PUBLIC_SITE_URL } from '$app/env/public';
	import { buildFinisherCertificateSvg, CERT_WIDTH, CERT_HEIGHT } from '#lib/runs/finisher_certificate.ts';
	import { rasterizeSvgToPng, downloadBlob, fileNamePart } from '#lib/format/svg_raster.ts';
	import {
		parseChipTimingCsv,
		parseDurationToSeconds,
		resultsToCsv,
		type ParsedResultRow
	} from '#lib/runs/event_results_csv.ts';
	import {
		finishMethodBadge,
		groupResultsByCourse,
		hostTimeEditPatch,
		needsCoursePick,
		type EventCourse
	} from '#lib/social/event_courses.ts';
	import { showToast } from '#lib/stores/toast.svelte.ts';
	import { deferDestructive, undoStore } from '#lib/stores/undo.svelte.ts';
	import { hasEventPhotoWindowOpened } from '#lib/social/event_photo_window.ts';
	import { handsFocus, handsFocusToNext } from '#lib/util/focus_handoff.ts';
	import { currentLocale, m } from '#lib/i18n/store.svelte.ts';
	import { sessionStepLabel } from '#lib/social/session_step_label.ts';
	import { groupSessionStepsByRound } from '#lib/social/session_step_rounds.ts';

	// An attendee with no display name is shown as their runnerHandle rather
	// than an indistinguishable "Member" (decisions § 2365).
	function shownName(name: string | null | undefined, userId: string): string {
		return (
			name ??
			runnerHandle(userId, {
				handle: (slug) => m('live.runnerHandle', { slug }),
				anonymous: m('live.runnerAnonymous'),
			})
		);
	}
	import { errorCopy } from '#lib/i18n/error_copy.ts';
	import { withoutFinalStop } from '#lib/i18n/sentence_join.ts';
	import { rsvpStatusLabel } from '#lib/i18n/enum_labels.svelte.ts';
	import { activityTypeLabel } from '#lib/runs/activity_type.svelte.ts';
	import type {
		EventWithMeta,
		ClubWithMeta,
		EventAttendee,
		ClubPostWithAuthor,
		Route,
		RsvpStatus,
		EventAttendance,
		EventPricing,
		EventOrder
	} from '#lib/types.ts';
	import { leavePage } from '#lib/util/step_back.ts';

	const CANCEL_REASON_MAX = 300;

	let slug = $derived(page.params.slug as string);
	let eventId = $derived(page.params.id as string);
	// Fold this in-app (CSR) event page onto the public, crawlable
	// /share/event/[id] twin so search engines consolidate ranking signal
	// there rather than splitting it across two URLs.
	let canonicalUrl = $derived(
		buildEventShareCanonical(siteOrigin(PUBLIC_SITE_URL), eventId)
	);

	let club = $state<ClubWithMeta | null>(null);
	let event = $state<EventWithMeta | null>(null);
	// Meetup coordinates, members-only via the get_event_meet_point RPC
	// (the raw columns are revoked from clients). Persona social-group #10.
	let meetPoint = $state<{ lat: number; lng: number } | null>(null);
	let attendees = $state<(EventAttendee & { display_name: string | null; avatar_url: string | null })[]>([]);
	let attendeesHasMore = $state(false);
	// The keyset cursor for the attendee list's next page (see fetchEventAttendees).
	let attendeesNext = $state<KeysetCursor | null>(null);
	let attendeesLoadingMore = $state(false);
	// Exact counts, independent of the paginated `attendees` roster (which is
	// only its first page). Drives the RSVP pills + capacity/waitlist math.
	let rsvpSummary = $state<EventRsvpSummary>({
		going: 0,
		maybe: 0,
		declined: 0,
		waitlisted: 0,
		viewerStatus: null
	});
	let eventPosts = $state<ClubPostWithAuthor[]>([]);
	let route = $state<Route | null>(null);
	let loading = $state(true);
	let loadError = $state<string | null>(null);
	// A failed instance read leaves every panel below holding the previous
	// instance's rows. Registration in particular must not fall back to
	// "not registered" — that is a paid slot being offered for sale twice.
	let instanceError = $state<string | null>(null);
	// A failed roster, updates, results or claims read is told beside the page,
	// and does not hold back registration the way `instanceError` does.
	let detailsError = $state<string | null>(null);
	let resultsFailed = $state(false);
	// The poll behind the results failed, or has run its time: the list on
	// screen may be missing some.
	let resultsStale = $state(false);
	let resultsPollEnded = $state(false);
	let resultsReadAt = 0;
	let detailsFor: string | null = null;
	// A read that worked no longer found the event this page is showing
	// (decisions § 3480). What is on screen stays; what would write is held.
	let eventGone = $state(false);
	const reads = new ReadOrder();
	// A read behind realtime failed: what is on screen may be old. Raised and
	// cleared in turn (`unread`), so a reload clears only a failure of a read
	// that began before it.
	let changeUnread = $state.raw<{ copy: string } | null>(null);
	let busy = $state(false);
	let error = $state<string | null>(null);
	let draftPost = $state('');
	let results = $state<EventResultWithUser[]>([]);
	// Race courses (decisions § 1842). `courseChoice` is the viewer's pick in
	// the RSVP course select — seeded from their stored RSVP and written with
	// the next RSVP (or straight away when they already have one).
	let courses = $state<EventCourse[]>([]);
	let coursesKnown = $state(false);
	// Each course's start and finish lines for the occurrence on screen
	// (#1305): the race's frozen copy once it is armed, else the courses as
	// they stand. Auxiliary: a failed read leaves the page as it was.
	let courseLines = $state<CourseLinesRow[]>([]);
	let linesCourseId = $state('');
	let linesCourse = $derived(
		courses.find((c) => c.id === linesCourseId) ??
			courses.find((c) => c.id === courseChoice) ??
			courses[0] ??
			null
	);
	let linesGates = $derived.by<DrawnGate[]>(() => {
		const row = linesCourse ? courseLines.find((r) => r.course_id === linesCourse.id) : undefined;
		if (!row) return [];
		const out: DrawnGate[] = [];
		const s = courseGate(row, 'start');
		const f = courseGate(row, 'finish');
		if (s) out.push({ which: 'start', gate: s, courseId: row.course_id });
		if (f) out.push({ which: 'finish', gate: f, courseId: row.course_id });
		return out;
	});
	// The Arm preflight's findings, shown before the race is armed.
	let preflightIssues = $state<PreflightIssue[] | null>(null);
	let courseChoice = $state('');
	/// The date `courseChoice` was read or picked for. Another date's choice is
	/// not this one's, and an unread one is not "none picked".
	let courseChoiceFor = $state<string | null>(null);
	let courseChoiceFailed = $state(false);
	let courseError = $state<string | null>(null);
	let resultBoards = $derived(
		groupResultsByCourse(results, courses).map((b) => ({
			key: b.course?.id ?? 'none',
			course: b.course,
			items: b.results
		}))
	);
	// End-race preview: how many racers End will mark DNF (null = unknown).
	let dnfPreview = $state<number | null>(null);
	// Organiser time edit.
	let editingResult = $state<EventResultWithUser | null>(null);
	let editTime = $state('');
	let editStatus = $state<FinisherStatus>('finished');
	let editError = $state<string | null>(null);
	let editBusy = $state(false);
	// The result last acted on: its row stays drawn past the cut, so the press
	// that re-ranked it has a row to put focus on.
	let handledResult = $state<string | null>(null);
	let eventPhotos = $state<EventPhoto[]>([]);
	let eventPhotosError = $state<string | null>(null);
	let photoUploading = $state(false);
	let photoSteward = $state(false);
	let photoRunOptions = $state<RecentRunOption[]>([]);
	let photoRunOptionsError = $state<string | null>(null);
	let photoRunOptionsLoading = $state(false);
	let photoBusyId = $state<string | null>(null);
	let showResultPicker = $state(false);
	let runOptions = $state<RecentRunOption[]>([]);
	let runOptionsError = $state<string | null>(null);
	let submitting = $state(false);
	// In-flight key for the per-row organiser/claim actions (approve / unverify /
	// claim decision / "this is me"), so a double-tap can't fire the write twice.
	let resultActionBusy = $state<string | null>(null);
	let raceSession = $state<RaceSessionRow | null>(null);
	// The date `raceSession` was read for.
	let raceFor = $state<string | null>(null);
	// How this occurrence's race starts (#1306): the session's copy once it
	// exists, the event's setting before.
	let raceMode = $derived<SessionStartMode>(
		raceSession?.start_mode ?? (event?.race_start_mode as SessionStartMode | undefined) ?? 'host_go'
	);
	let linesFrozen = $derived(!!raceSession?.courses_frozen_at);
	let raceBusy = $state(false);
	let nowTick = $state(Date.now());
	let autoApproveOnArm = $state(true);
	let showEndRaceConfirm = $state<'finished' | 'cancelled' | null>(null);
	let showDeleteEventConfirm = $state(false);
	let showEditEvent = $state(false);
	let showRemoveResultConfirm = $state(false);
	let exceptions = $state<EventException[]>([]);
	// False when they could not be read. The page still shows, but nothing on
	// it acts on the occurrence as being on (decisions § 3176).
	let cancellationsKnown = $state(true);
	// The viewer's answer is read per date by the summary, whose failure the
	// instance banner tells; only the count and the called-off dates are told here.
	let unread = $derived(
		event
			? unreadEventReads(event, { signedIn: false, cancellationsKnown })
			: { count: false, answer: false, calledOff: false }
	);
	let showCancelInstance = $state(false);
	let cancelReason = $state('');
	let showCancelSeries = $state(false);
	let seriesCancelReason = $state('');
	// For the event's organisers; empty for anyone else, or unreadable.
	let occurrenceRefunds = $state<OccurrenceRefunds[]>([]);
	let retryingRefundsFor = $state<string | null>(null);
	let refundToConfirm = $state<{ instanceStart: string; n: number } | null>(null);

	// Paid registration (club_events.md slice P1). `pricing` is the
	// effective price for the active instance (per-instance override wins
	// over the series default; null = free event, original RSVP flow).
	let pricing = $state<EventPricing | null>(null);
	// Until the price has been read, a paid event must not offer the free RSVP.
	let pricingFor = $state<string | null>(null);
	let registering = $state(false);
	let readingTerms = $state(false);
	let registeringLabel = $derived(m(readingTerms ? 'clubEvent.loadingEventStatus' : 'clubEvent.registering'));
	// Post-checkout reconciliation: the webhook may lag the redirect, so
	// when ?paid=1 returns we poll for the buyer's paid order rather than
	// trusting the URL. 'idle' before the poll, 'processing' while polling,
	// 'confirmed' once the order/attendee row materialises, 'slow' if the
	// poll budget elapses (degrade to "refresh shortly", never a false fail).
	let paymentState = $state<'idle' | 'processing' | 'confirmed' | 'slow'>('idle');
	// The signed-in buyer's own order for the active instance (P2 self-cancel).
	// Loaded alongside the instance so the "Cancel registration" affordance can
	// reflect a refund that's already been initiated (refund_initiated_at set
	// but the charge.refunded webhook not yet landed).
	let myOrder = $state<EventOrder | null>(null);
	let myOrderFor: string | null = null;
	const RETURNED_COPY: Record<string, 'clubEvent.returnedFull' | 'clubEvent.returnedAlreadyPaid'> = {
		full: 'clubEvent.returnedFull',
		already_paid: 'clubEvent.returnedAlreadyPaid'
	};
	let returnedPayment = $state<Awaited<ReturnType<typeof fetchMyReturnedPayment>>>(null);
	let cancellingRegistration = $state(false);
	let showCancelRegistration = $state(false);
	let showGiveUpPlace = $state(false);
	let givingUpPlace = $state(false);
	// The viewer's own place on a paid occurrence's waitlist, and whether a
	// seat is being held for them (migration 20270726000002). `placeUnknown`
	// is a failed read: the page then says it cannot tell, rather than
	// offering a place in a queue the viewer may already be in.
	let myPlace = $state<{ status: RsvpStatus; offer_expires_at: string | null } | null>(null);
	let placeUnknown = $state(false);
	let waitlistBusy = $state(false);
	let showLeaveWaitlist = $state(false);

	/** The instance the user is currently RSVPing to. For one-off events this
	 * stays equal to `event.starts_at`; for recurring events, the user can
	 * pick any of the next N instances. */
	let activeInstance = $state<string | null>(null);
	// Until this date's race has been read there is no race control: Arm over a
	// running race takes its clock away.
	let raceKnown = $derived(raceFor !== null && raceFor === activeInstance);
	let pricingKnown = $derived(pricingFor !== null && pricingFor === activeInstance);

	let cameFromClub = $state(false);
	afterNavigate(({ from }) => {
		if (!cameFromClub && from?.url.pathname === `/clubs/${slug}`) {
			cameFromClub = true;
		}
	});
	function handleBack(e: MouseEvent): void {
		if (cameFromClub) {
			e.preventDefault();
			leavePage();
		}
	}

	// All upcoming occurrences within a year. The previous (max 6, 120-day)
	// cap left weeks 7+ of a weekly series unreachable (parkrun persona #40);
	// expandInstances still honours recurrence_until / recurrence_count, so a
	// bounded series stops naturally. The picker shows a preview and expands
	// to the full list on demand (see INSTANCE_PREVIEW_COUNT below).
	let nextInstances = $derived(
		event
			? expandInstances(event, new Date(), new Date(Date.now() + 365 * 24 * 3600 * 1000))
			: []
	);
	// Cancelled occurrences (persona #39) are filtered out of the live picker.
	let cancelledSet = $derived(
		new Set(exceptions.map((e) => new Date(e.instance_start).toISOString()))
	);
	let liveInstances = $derived(
		nextInstances.filter((d) => !cancelledSet.has(d.toISOString()))
	);
	let activeException = $derived(
		activeInstance
			? exceptions.find((e) => sameInstant(e.instance_start, activeInstance)) ?? null
			: null
	);
	// The picker offers only occurrences still ahead, so until the reader picks
	// another one a run that started in the last day keeps its course times.
	let courseTimesInstance = $derived(
		event ? courseTimesPickedOccurrence(event, activeInstance, new Date(nowTick)) : null
	);
	// Cancelled occurrences still ahead. The picker hides them, so without this
	// list an organiser could only ever reinstate the one they happened to be
	// looking at — calling off anything beyond the next occurrence was
	// irreversible.
	// A one-off event's only occurrence is the page itself, which carries the
	// cancelled banner and its own Reinstate. An occurrence past the end of a
	// series the host cancelled no longer exists, so reinstating it would bring
	// nothing back.
	let cancelledUpcoming = $derived(
		event && event.recurrence_freq
			? upcomingCancelledOccurrences(exceptions.map((e) => e.instance_start))
					.filter(
						(iso) =>
							!event?.recurrence_until || Date.parse(iso) <= Date.parse(event.recurrence_until)
					)
					.map((iso) => ({
						iso,
						reason: exceptions.find((e) => sameInstant(e.instance_start, iso))?.reason ?? null
					}))
			: []
	);
	let seriesCancelled = $derived(
		event ? isSeriesCancelled(event, exceptions.map((e) => e.instance_start)) : false
	);
	let showAllInstances = $state(false);
	const INSTANCE_PREVIEW_COUNT = 8;
	let visibleInstances = $derived(
		showAllInstances ? liveInstances : liveInstances.slice(0, INSTANCE_PREVIEW_COUNT)
	);

	let recurrenceLabel = $derived(
		event ? describeRecurrence(event.recurrence_freq, event.recurrence_byday, m, currentLocale()) : ''
	);

	let isAdmin = $derived(club?.viewer_role === 'owner' || club?.viewer_role === 'admin');
	let isEventOrganiser = $derived(
		isAdmin || club?.viewer_role === 'event_organiser'
	);
	let isRaceDirector = $derived(
		isAdmin || club?.viewer_role === 'race_director'
	);
	let isMember = $derived(club?.viewer_role != null);
	// run / cycle carry route, distance, pace, race mode and a results
	// leaderboard; class / social are attendance-only. Default athletic until
	// the event loads so a momentary null never flashes a class layout for a run.
	let isAthletic = $derived(event ? isAthleticCategory(event.category) : true);

	// The class -> gym seam (inform-tier): a signed-in attendee can one-tap-log
	// a templated class as their own gym workout. Gated on category === 'class'
	// AND a non-null gym_template AND a signed-in viewer — a run/cycle/social
	// event never offers it.
	let canLogAsWorkout = $derived(
		!!event &&
			event.category === 'class' &&
			(event.gym_template != null || event.gym_routine_id != null) &&
			auth.user != null
	);
	let showLogWorkout = $state(false);

	// Host-only attendance marking (instructor_business.md M6): the organiser
	// of a `class` event records who actually showed up. Orthogonal to RSVP —
	// non-hosts only ever see the resulting state read-only.
	let canMarkAttendance = $derived(
		isEventOrganiser && event?.category === 'class'
	);
	let markingAttendance = $state<string | null>(null);

	// Session planner (session_planner.md P1): a class event may carry a
	// session_plan_id. Show the attached sequence read-only here; an organiser
	// can attach/detach an existing plan. The DB trigger is the real gate.
	let sessionPlan = $state<SessionPlanWithItems | null>(null);
	let myPlans = $state<SessionPlan[]>([]);
	let showAttach = $state(false);
	let attachChoice = $state<string>('');
	let isClass = $derived(!!event && event.category === 'class');
	let sessionExpansion = $derived.by(() => {
		if (!sessionPlan) return null;
		const input: SessionPlanInput = {
			blocks: sessionPlan.blocks,
			items: sessionPlan.items.map((it) => ({
				id: it.id,
				block_id: it.block_id,
				position: it.position,
				movement_name: it.movement_name,
				kind: it.kind,
				duration_s: it.duration_s,
				reps: it.reps,
				per_side: it.per_side,
				tempo: it.tempo,
				cue: it.cue,
				repeats: it.repeats,
				rest_s: it.rest_s,
				side_order: it.side_order
			}))
		};
		return expandSessionSteps(input);
	});
	let sessionSteps = $derived(sessionExpansion?.steps ?? []);
	let sessionRoundGroups = $derived(groupSessionStepsByRound(sessionSteps));

	// A class may instead carry one of its club's gym routine templates
	// (decisions § 1869). It is read, never cloned: the seed below fills the
	// attendee's own new workout, and the routine stays the club's.
	let gymRoutine = $state<GymRoutineDetail | null>(null);
	let clubRoutines = $state<GymRoutineSummary[]>([]);
	let showRoutineAttach = $state(false);
	let routineChoice = $state<string>('');
	let plannedRoutine = $derived.by((): PlannedRoutine | null => {
		if (!gymRoutine) return null;
		return {
			title: gymRoutine.routine.title,
			exercises: gymRoutine.exercises.map((e) => ({
				exerciseName: e.exercise_name,
				position: e.position,
				supersetGroup: e.superset_group,
				supersetOrder: e.superset_order,
				sets: e.sets.map((st) => ({
					setIndex: st.set_index,
					setType: st.set_type,
					targetRepsMin: st.target_reps_min,
					targetRepsMax: st.target_reps_max,
					targetWeightKg: st.target_weight_kg,
					targetRpe: st.target_rpe
				}))
			}))
		};
	});

	// Log-as-workout prefill: with an attached gym routine or session plan the
	// attendee logs the class CONTENT (one row per planned set,
	// workoutDraftFromRoutine; one per expanded step, workoutDraftFromSession);
	// otherwise just the flat gym_template title.
	let logWorkoutPrefill = $derived.by(() => {
		if (!event) return null;
		const base = workoutDraftFromTemplate(event.gym_template, event.title);
		if (plannedRoutine) {
			const draft = workoutDraftFromRoutine(plannedRoutine, event.discipline ?? null);
			return { title: draft.title ?? base.title, sets: draft.sets };
		}
		if (!sessionPlan || !sessionExpansion) return { title: base.title };
		const draft = workoutDraftFromSession(
			sessionExpansion,
			sessionPlan.title,
			event.discipline ?? null
		);
		return { title: draft.title ?? base.title, sets: draft.sets };
	});

	// L4 auxiliary read: the attached session plan is an addition to the event
	// page, so a failed read degrades to "no plan" rather than taking the
	// race-day surface down with it.
	async function loadSessionPlan() {
		const planId = event?.session_plan_id ?? null;
		if (!planId) {
			sessionPlan = null;
			return;
		}
		try {
			sessionPlan = await fetchSessionPlan(planId);
		} catch (e) {
			console.warn('session plan read failed', e);
			sessionPlan = null;
		}
	}

	// L4 auxiliary read, as loadSessionPlan: a routine the viewer cannot read
	// (a non-member of the club, or a template since unpublished) reads as no
	// routine, and Log-as-workout falls back to the gym_template title.
	async function loadGymRoutine() {
		const routineId = event?.gym_routine_id ?? null;
		if (!routineId) {
			gymRoutine = null;
			return;
		}
		try {
			gymRoutine = await fetchGymRoutineDetail(routineId);
		} catch (e) {
			console.warn('gym routine read failed', e);
			gymRoutine = null;
		}
	}

	async function openRoutineAttach() {
		if (!event || eventGone) return;
		const read = await fetchClubGymRoutineTemplatesWithError(event.club_id);
		if (read.error) {
			// Over an unread list the picker shows None, and saving that would
			// detach the class's routine.
			showToast(m('clubHome.templatesLoadFailed'), 'error');
			return;
		}
		clubRoutines = read.routines;
		routineChoice = event.gym_routine_id ?? '';
		showRoutineAttach = true;
	}

	async function saveRoutineAttach() {
		if (!event) return;
		try {
			await setEventGymRoutine(event.id, routineChoice || null);
			event = {
				...event,
				gym_routine_id: routineChoice || null,
				session_plan_id: routineChoice ? null : event.session_plan_id
			};
			await Promise.all([loadGymRoutine(), loadSessionPlan()]);
			showRoutineAttach = false;
			showToast(m('clubEvent.gymRoutineSaved'), 'success');
		} catch (e) {
			showToast(errorCopy(e, m, 'clubEvent.gymRoutineSaveFailed', 'clubEvent.gymRoutineSaveFailed'), 'error');
		}
	}

	async function openAttach() {
		if (eventGone) return;
		try {
			myPlans = await fetchSessionPlans();
		} catch (e) {
			// Without this the modal simply never opened, with no message.
			showToast(errorCopy(e, m, 'session.loadFailed', 'session.loadFailed'), 'error');
			return;
		}
		attachChoice = event?.session_plan_id ?? '';
		showAttach = true;
	}

	async function saveAttach() {
		if (!event) return;
		try {
			await setEventSessionPlan(event.id, attachChoice || null);
			event = {
				...event,
				session_plan_id: attachChoice || null,
				gym_routine_id: attachChoice ? null : event.gym_routine_id
			};
			await Promise.all([loadSessionPlan(), loadGymRoutine()]);
			showAttach = false;
			showToast(m('session.attached'), 'success');
		} catch (e) {
			showToast(errorCopy(e, m, 'session.event.planFailed', 'session.event.planFailed'), 'error');
		}
	}

	let isPast = $derived(
		!!event &&
			(event.recurrence_freq
				? liveInstances.length === 0
				: new Date(event.starts_at).getTime() < Date.now())
	);

	let rsvpCounts = $derived({
		going: rsvpSummary.going,
		maybe: rsvpSummary.maybe,
		declined: rsvpSummary.declined,
		waitlisted: rsvpSummary.waitlisted
	});
	let attendeeTotal = $derived(
		rsvpSummary.going + rsvpSummary.maybe + rsvpSummary.declined + rsvpSummary.waitlisted
	);

	// The date `rsvpSummary` was read for. Until it is the date on screen, the
	// viewer's answer is unknown, which is not "no answer".
	let summaryFor = $state<string | null>(null);
	let summaryKnown = $derived(summaryFor !== null && summaryFor === activeInstance);
	// `attendee_count` is the next date's, as of the last full load; the summary
	// is the date on screen, and realtime keeps it current.
	let goingCount = $derived(
		event?.attendee_count != null && summaryKnown ? rsvpSummary.going : (event?.attendee_count ?? null)
	);
	let viewerRsvpForActive = $derived.by(() => {
		if (!event || !activeInstance) return null;
		return summaryKnown ? rsvpSummary.viewerStatus : null;
	});

	let viewerHasPaidSlot = $derived(
		viewerHoldsPlace(pricing != null, viewerRsvpForActive, myOrder)
	);

	let viewerHasFreePlace = $derived(
		viewerHasPaidSlot && isFreePlace(viewerRsvpForActive, myOrder)
	);

	let offerState = $derived(waitlistOfferState(myPlace, nowTick));

	// Whether the occurrence still sells at all, capacity aside — joining a
	// waitlist for a class nobody can pay for any more promises nothing.
	let salesOpen = $derived(
		pricing != null &&
			activeInstance != null &&
			registrationOpen(new Date(nowTick), activeInstance, pricing.sales_close_offset_minutes, null, 0, false) ===
				'open'
	);

	let priceFormatted = $derived(
		pricing
			? formatPrice(fromMinorUnits(pricing.price_cents, pricing.currency), {
					currency: pricing.currency.toUpperCase()
				})
			: ''
	);

	// Registration state for a priced event (free events keep the RSVP tri).
	let regState = $derived.by((): RegistrationState | 'unknown' | null => {
		if (!pricing || !event || !activeInstance) return null;
		// With the RSVP read failed, `viewerHasPaidSlot` is false because we
		// could not find out, not because the viewer has no slot — offering
		// the sale again here would take a second payment for the same place.
		if (instanceError !== null) return 'unknown';
		if (!summaryKnown) return 'unknown';
		// Same for the viewer's own waitlist row: without it the page cannot
		// tell a held seat from an open sale.
		if (placeUnknown) return 'unknown';
		return registrationOpen(
			new Date(nowTick),
			activeInstance,
			pricing.sales_close_offset_minutes,
			event.capacity ?? null,
			rsvpCounts.going + rsvpCounts.waitlisted,
			viewerHasPaidSlot
		);
	});

	// One filled button on the page (conventions § Every screen): the race
	// director's next control around the start, else the paid Register, else
	// a class's Log as workout.
	let racePrimary = $derived(
		raceDirectorPrimary({
			isRaceDirector: isRaceDirector && raceKnown,
			athletic: !!event && isAthletic,
			startMode: raceMode,
			status: raceSession?.status ?? null,
			instanceStart: activeInstance,
			calledOff: activeException !== null,
			nowMs: nowTick
		})
	);
	let registerFills = $derived(
		!isPast &&
			!!pricing &&
			pricingKnown &&
			activeException === null &&
			registerButtonDrawn({ signedIn: auth.user != null, state: regState, offer: offerState.kind })
	);

	// A refund the buyer already initiated but Stripe's charge.refunded webhook
	// hasn't confirmed yet (the order is still `paid` with refund_initiated_at
	// stamped). Drives the "Refund in progress" badge so the buyer isn't shown
	// a live Cancel button during the async gap.
	let refundPending = $derived(
		myOrder != null && myOrder.status === 'paid' && myOrder.refund_initiated_at != null
	);

	// The refund was started, Stripe created it, and the bank sent it back:
	// `refunded -> refund_failed` (decisions § 789). The seat is already gone
	// and is deliberately not restored, so `regState` is no longer
	// `already_registered` and the whole registered block — where every other
	// order state is rendered — never draws. This one has to stand outside it,
	// and outside the `!isPast` gate too: money we still owe does not stop
	// being owed once the event has happened.
	let refundFailed = $derived(pricingKnown && myOrder != null && myOrder.status === 'refund_failed');

	// Used only to pick the confirm copy; events-cancel decides.
	let cancelWould = $derived(
		activeInstance ? cancelOutcome(myOrder, new Date(nowTick), activeInstance) : null
	);

	// What this buyer paid, which the event's price today need not be.
	let paidFormatted = $derived(
		myOrder
			? formatPrice(fromMinorUnits(myOrder.amount_cents, myOrder.currency), {
					currency: myOrder.currency.toUpperCase()
				})
			: priceFormatted
	);

	// The terms the page speaks of: a buyer's own once they have paid.
	let shownRefundPolicy = $derived(
		myOrder != null && holdsPlace(myOrder)
			? (myOrder.refund_policy ?? null)
			: (pricing?.refund_policy ?? null)
	);

	// Set while a posted group run's nested address forwards to the run's own
	// page, so the skeleton holds rather than a club layout flashing up.
	let leavingForRun = false;

	/// `inPlace` keeps the page up while it reads, so an answer keeps the
	/// focus that is on its button (decisions § 3424).
	async function load({ inPlace = false } = {}) {
		loading = !inPlace;
		loadError = null;
		const turn = reads.begin();
		try {
			const [clubRead, ev, exc] = await Promise.all([
				fetchClubBySlug(slug),
				fetchEventById(eventId),
				fetchEventExceptions(eventId)
			]);
			if (lifetime.aborted) return;
			if (clubRead.error) return await loadFailed(clubRead.error, inPlace);
			if (clubRead.club?.kind === 'host') {
				// A posted group run (decisions § 2982) has its own page, with
				// none of a club event's controls.
				leavingForRun = true;
				await goto(`/events/${eventId}`, { replace: true });
				return;
			}
			const there = !!ev && !!clubRead.club;
			// A sign-in that could not be refreshed reads as nobody, who may not
			// see the event: that throws here and is told as a failed read.
			if (!there) await currentSession();
			if (lifetime.aborted) return;
			if (event && club && (!landEvent(turn, there) || !there)) return;
			club = clubRead.club;
			event = ev;
			// A failed re-read keeps the cancellations already on screen.
			if (exc === null) {
				exceptions = exceptions.filter((x) => x.event_id === eventId);
				cancellationsKnown = false;
			} else if (reads.lands('called off', turn)) {
				exceptions = exc;
				cancellationsKnown = true;
			}
			if (!event) return;
			// Preserve the user's instance selection across loads — otherwise
			// rsvp() (which calls load()) silently warps the user back to the
			// next instance after every click on a later one.
			// `next_instance_start` is null once every remaining occurrence has
			// been called off; `starts_at` then keeps the page anchored to a real
			// instant so the organiser can still reach the cancelled-occurrence
			// list below rather than landing on nothing.
			activeInstance ??= event.next_instance_start ?? event.starts_at;
			// Courses are a layer over the event, not the event: a failed read
			// leaves the page working as a single-course event rather than
			// failing the whole load.
			// A class or social event may still hold the courses it had as a race.
			try {
				courses = isAthletic ? await fetchEventCourses(event.id) : [];
				coursesKnown = isAthletic;
			} catch (ce) {
				console.warn('fetchEventCourses failed', ce);
				if (!coursesKnown) courses = [];
			}
			await Promise.all([loadSessionPlan(), loadGymRoutine()]);
			await reloadInstance();
		} catch (e) {
			// A rejection anywhere in here used to escape and leave `loading`
			// true, so the race-day page skeletoned forever with no way out.
			await loadFailed(e, inPlace);
		} finally {
			if (!leavingForRun) loading = false;
		}
	}

	async function loadFailed(e: unknown, inPlace: boolean) {
		const copy = errorCopy(e, m, 'clubs/[slug]/events/[id]: loadError');
		// An answer already saved must not cost the page it was given on.
		if (inPlace && event && activeInstance) {
			await reloadInstance();
			detailsError ??= copy;
		} else {
			loadError = copy;
		}
	}

	function markGone() {
		eventGone = true;
		racePolling = false;
		// A date dropped just before the event went leaves none picked.
		activeInstance ??= detailsFor;
	}

	function markFound() {
		if (!eventGone) return;
		eventGone = false;
		racePolling = true;
	}

	/// Whether the event is there by the newest answer: one from a read begun
	/// before another that has landed changes nothing.
	function landEvent(turn: number, there: boolean): boolean {
		if (!reads.lands('event', turn)) return !eventGone;
		if (there) markFound();
		else markGone();
		return there;
	}

	let eventAskedAt = 0;

	/// Throws when the check itself fails: that is not an answer. A hidden
	/// event's races, results and roster read as empty, so an empty answer may
	/// replace what is on screen only once this says true.
	async function stillThere(id: string): Promise<boolean> {
		eventAskedAt = Date.now();
		const turn = reads.begin();
		const there = await canReadEvent(id);
		return lifetime.aborted ? there : landEvent(turn, there);
	}

	async function throwIfGone(id: string) {
		if (!(await stillThere(id))) throw new Error('event no longer readable');
	}

	/// Asked on the way back to the tab and after a refused write.
	async function checkStillThere() {
		if (!event || loading) return;
		const wasGone = eventGone;
		try {
			if ((await stillThere(event.id)) && wasGone) await load({ inPlace: true });
		} catch (e) {
			console.warn('event check failed', e);
		}
	}

	async function checkGoneAgain() {
		await load({ inPlace: true });
		if (eventGone && detailsError === null) showToast(m('clubEvent.eventGone'), 'error');
	}

	/// Holds every control that would write while the event is gone. Capture, so
	/// it runs before the control's own handler.
	function holdWrites(e: MouseEvent) {
		if (!eventGone || !(e.target instanceof Element)) return;
		if (!e.target.closest('[aria-disabled="true"]')) return;
		e.preventDefault();
		e.stopPropagation();
	}

	// Never rethrows: most callers already wrap their own action in a
	// try/catch whose message names that action ("Couldn't submit claim"),
	// and a refresh failure reported under one of those would be wrong.
	async function reloadInstance(o: { tellResults?: boolean } = {}) {
		if (!event || !club || !activeInstance) return;
		const instance = activeInstance;
		const began = reads.begin();
		const readingDone = ownAnswer.reading();
		try {
			await readInstance(event, club.id, instance, o);
		} catch (e) {
			if (activeInstance === instance) {
				instanceError = errorCopy(e, m, 'clubs/[slug]/events/[id]: instanceError');
				// The read ended before its results could land.
				if (o.tellResults) tellResultsUnread(instance, reads.at(began));
			}
		} finally {
			readingDone();
		}
	}

	/// The results could not be read, said on the list: only by a read that
	/// no later one has answered.
	function tellResultsUnread(instance: string, turn: ReadTurn) {
		if (turn.fails(`results ${instance}`)) resultsStale = true;
	}

	function postsOnPage(feed: ClubPostWithAuthor[], id: string, instance: string): ClubPostWithAuthor[] {
		return feed.filter(
			(p) => p.event_id === id && (!p.event_instance_start || sameInstant(p.event_instance_start, instance))
		);
	}

	async function readInstance(ev: EventWithMeta, clubId: string, instance: string, o: { tellResults?: boolean } = {}) {
		// The reader can pick another date, or leave, during any read below, and
		// this date's answer must not be drawn under that one.
		const moved = () => lifetime.aborted || activeInstance !== instance;
		// A scheduled or self-timed session is created lazily; the page's first
		// read creates it when it is due (ensure_race_session).
		if (ev.race_start_mode && ev.race_start_mode !== 'host_go') {
			await ensureRaceSession(ev.id, instance);
			if (moved()) return;
		}
		// `money` decides whether a place may be offered for sale; a failure in
		// `details` is only told beside the page.
		const money = readGroup();
		const details = readGroup();
		const turn = reads.begin();
		const lands = (what: string) => reads.lands(`${what} ${instance}`, turn);
		const tellDetails = () => {
			detailsError =
				details.failure === null
					? null
					: errorCopy(details.failure, m, 'clubs/[slug]/events/[id]: detailsError');
		};
		const [roster, routeRead, feed, resultRows, session, photos, summary, steward, price, point, course] = await Promise.all([
			details.read(fetchEventAttendees(ev.id, instance, { limit: ROSTER_PAGE_SIZE })),
			details.read(ev.route_id ? fetchRouteById(ev.route_id) : Promise.resolve(null)),
			details.read(fetchClubPosts(clubId, 50)),
			details.read(fetchEventResults(ev.id, instance)),
			details.read(fetchRaceSession(ev.id, instance)),
			fetchEventPhotos(ev.id, instance),
			money.read(fetchEventRsvpSummary(ev.id, instance)),
			canStewardEventPhotos(ev.id),
			money.read(fetchEventPricing(ev.id, instance)),
			// Members only: null for anyone else, or with no point set.
			details.read(fetchEventMeetPoint(ev.id)),
			details.read(fetchMyEventCourse(ev.id, instance))
		]);
		if (moved()) return;
		// Rows already on screen stay through a failed re-read of the same date,
		// never under another one.
		const ownRowsOnly = () => {
			if (detailsFor === instance) return;
			attendees = [];
			attendeesNext = null;
			attendeesHasMore = false;
			eventPosts = [];
			results = [];
			resultsFailed = false;
			myClaims = new Map();
			pendingClaims = [];
			detailsFor = instance;
		};
		if (detailsFor !== null) {
			let there: boolean;
			try {
				there = await stillThere(ev.id);
			} catch (e) {
				if (!moved()) ownRowsOnly();
				throw e;
			}
			if (moved()) return;
			if (!there) {
				activeInstance = detailsFor;
				return;
			}
		}
		ownRowsOnly();
		if (roster && lands('attendees')) {
			attendees = roster.value.rows;
			attendeesNext = roster.value.next;
			attendeesHasMore = roster.value.next !== null;
		}
		if (routeRead) route = routeRead.value;
		if (feed && lands('posts')) eventPosts = postsOnPage(feed.value, ev.id, instance);
		landRead(reads.at(turn), `results ${instance}`, resultRows, {
			read: (rows) => {
				results = rows;
				resultsReadAt = Date.now();
				resultsFailed = false;
			},
			clear: () => (resultsStale = false),
			failed: () => (resultsFailed = true),
			tell: o.tellResults ? () => (resultsStale = true) : undefined
		});
		tellDetails();
		if (session && lands('race')) {
			raceSession = session.value;
			raceFor = instance;
			if (reads.clears(`race ${instance}`, turn)) raceStale = false;
		} else if (raceFor !== instance) {
			raceSession = null;
		}
		if (point) meetPoint = point.value;
		eventPhotos = photos.photos;
		eventPhotosError = photos.error ? errorCopy(photos.error, m, 'clubEvent.photosLoadFailed') : null;
		photoSteward = steward;
		if (course) {
			courseChoice = course.value ?? '';
			courseChoiceFor = instance;
		} else if (courseChoiceFor !== instance) {
			courseChoice = '';
		}
		courseChoiceFailed = course === null && courseChoiceFor !== instance;
		// The buyer's own order for this instance, so the registered-state
		// surface can offer Cancel + reflect an in-flight refund (P2).
		const buyer = !!price?.value && myUserId !== null;
		const [order, place, returned] = await Promise.all([
			// A price taken off leaves the people who paid it with an order.
			buyer
				? money.read(fetchMyOrder(ev.id, instance))
				: myUserId !== null
					? details.read(fetchMyOrder(ev.id, instance))
					: null,
			buyer
				? fetchMyWaitlistPlace(ev.id, instance).catch((e: unknown) => {
						console.error('waitlist place read failed:', e);
						return 'failed' as const;
					})
				: null,
			buyer ? details.read(fetchMyReturnedPayment(ev.id, instance)) : { value: null }
		]);
		if (moved()) return;
		// Set together, so no sale is drawn from one answer without the others.
		if (summary && lands('summary')) {
			rsvpSummary = summary.value;
			summaryFor = instance;
		}
		if (price && lands('money')) {
			if (returned) returnedPayment = returned.value;
			else if (pricingFor !== instance) returnedPayment = null;
			// An order that did not read leaves the one this buyer had for this date.
			if (order || myUserId === null || myOrderFor !== myUserId || pricingFor !== instance) {
				myOrder = order?.value ?? null;
				myOrderFor = myUserId;
			}
			pricing = price.value;
			pricingFor = instance;
			placeUnknown = place === 'failed';
			myPlace = place === 'failed' ? null : place;
		}
		instanceError =
			money.failure === null
				? null
				: errorCopy(money.failure, m, 'clubs/[slug]/events/[id]: instanceError');
		// Bib-result claims (persona #43): the viewer's own claim state for
		// the pending-row affordance, and the organiser's adjudication queue.
		// The refunds are read regardless of `pricing`: a price removed after
		// people paid is still money owed.
		const [mine, pending, refunds] = await Promise.all([
			myUserId ? details.read(fetchMyEventResultClaims(ev.id, instance)) : { value: new Map() },
			isEventOrganiser
				? details.read(fetchPendingEventResultClaims(ev.id, instance))
				: { value: [] },
			isEventOrganiser
				? details.read(
						fetchOccurrenceRefunds(
							ev.id,
							exceptions.map((e) => e.instance_start)
						)
					)
				: { value: [] }
		]);
		if (moved()) return;
		if (lands('claims')) {
			if (mine) myClaims = mine.value;
			if (pending) pendingClaims = pending.value;
		}
		if (refunds && lands('refunds')) occurrenceRefunds = refunds.value;
		tellDetails();
		if (reads.lands('unread', turn) && reads.clears('unread', turn)) changeUnread = null;
		if (details.failure === null && money.failure === null && place !== 'failed' && !photos.error) {
			ownAnswer.drewWhole(instance, turn);
		}
	}

	let attendeesShown = 0;
	const firstAddedAttendee = () => document.querySelectorAll<HTMLElement>('.attendees .attendee')[attendeesShown];

	async function loadMoreAttendees() {
		if (!event || !activeInstance || attendeesLoadingMore || !attendeesHasMore || !attendeesNext) return;
		attendeesLoadingMore = true;
		attendeesShown = attendees.length;
		try {
			const instance = activeInstance;
			const more = await fetchEventAttendees(event.id, instance, {
				limit: ROSTER_PAGE_SIZE,
				after: attendeesNext
			});
			if (activeInstance !== instance) return;
			attendees = appendPage(attendees, more.rows, (a) => a.user_id);
			attendeesNext = more.next;
			attendeesHasMore = more.next !== null;
		} catch (e) {
			showToast(m('profile.loadMoreError', { error: errorCopy(e, m, 'profile.loadMoreError') }), 'error');
		} finally {
			attendeesLoadingMore = false;
		}
	}

	let myClaims = $state<Map<string, 'pending' | 'approved' | 'rejected'>>(new Map());
	let pendingClaims = $state<EventResultClaimWithUser[]>([]);

	async function claimResult(resultId: string) {
		if (resultActionBusy || eventGone) return;
		resultActionBusy = `claim:${resultId}`;
		handledResult = resultId;
		try {
			await requestEventResultClaim(resultId);
			broadcastClaimsChanged();
			showToast(m('clubEvent.claimSubmitted'), 'success');
			await reloadInstance();
		} catch (err) {
			void checkStillThere();
			showToast(errorCopy(err, m, 'clubEvent.claimSubmitFailed', 'clubEvent.claimSubmitFailed'), 'error');
		} finally {
			resultActionBusy = null;
		}
	}

	async function decideClaim(claimId: string, approve: boolean) {
		if (resultActionBusy || eventGone) return;
		resultActionBusy = `decide:${claimId}`;
		try {
			await decideEventResultClaim(claimId, approve);
			broadcastClaimsChanged();
			showToast(approve ? m('clubEvent.claimApproved') : m('clubEvent.claimRejected'), 'success');
			await reloadInstance();
		} catch (err) {
			void checkStillThere();
			showToast(errorCopy(err, m, 'clubEvent.claimUpdateFailed', 'clubEvent.claimUpdateFailed'), 'error');
		} finally {
			resultActionBusy = null;
		}
	}

	// #49: when the viewer has a finisher result here, their own result row
	// carries run_id (the redaction view nulls it for everyone else), so the
	// photo attaches to that run with zero extra clicks. Group runs and other
	// non-race events have no result rows, so any signed-in attendee instead
	// picks which of their own runs the photo belongs to (persona round-5
	// runner-social-group). The picker offers only runs that started inside
	// the occurrence's photo window, because the database refuses any other
	// (#1150). A steward (organiser or host) posts with no run at all, from
	// two hours before the occurrence onwards.
	let myEventRunId = $derived(
		results.find((r) => r.user_id === myUserId && r.run_id)?.run_id ?? null
	);
	let canAddPhoto = $derived(auth.user != null);
	let stewardCanPost = $derived(
		photoSteward && hasEventPhotoWindowOpened(activeInstance, Date.now())
	);
	let showPhotoRunPicker = $state(false);
	let pendingPhotoRunId = $state<string | null>(null);
	let pendingHostPhoto = $state(false);
	let photoFileInput: HTMLInputElement | null = $state(null);

	async function openPhotoFlow() {
		if (!canAddPhoto || photoUploading || !activeInstance || eventGone) return;
		if (myEventRunId) {
			pendingPhotoRunId = myEventRunId;
			photoFileInput?.click();
			return;
		}
		showPhotoRunPicker = true;
		photoRunOptionsLoading = true;
		photoRunOptionsError = null;
		try {
			photoRunOptions = await fetchRunsForEventPhoto(activeInstance);
		} catch (err) {
			photoRunOptions = [];
			photoRunOptionsError = errorCopy(err, m, 'clubs/[slug]/events/[id]: photoRunOptionsError');
		} finally {
			photoRunOptionsLoading = false;
		}
	}

	function openHostPhotoFlow() {
		if (!stewardCanPost || photoUploading || eventGone) return;
		pendingHostPhoto = true;
		pendingPhotoRunId = null;
		photoFileInput?.click();
	}

	function pickRunForPhoto(runId: string) {
		pendingPhotoRunId = runId;
		pendingHostPhoto = false;
		showPhotoRunPicker = false;
		photoFileInput?.click();
	}

	async function reloadEventPhotos() {
		if (!event || !activeInstance) return;
		const res = await fetchEventPhotos(event.id, activeInstance);
		if (!res.error && res.photos.length === 0 && eventPhotos.length > 0) {
			if (!(await stillThere(event.id))) return;
		}
		eventPhotos = res.photos;
		eventPhotosError = res.error ? errorCopy(res.error, m, 'clubEvent.photosLoadFailed') : null;
	}

	async function handleAddEventPhoto(e: Event) {
		const input = e.target as HTMLInputElement;
		const file = input.files?.[0];
		input.value = '';
		const runId = pendingPhotoRunId;
		const asHost = pendingHostPhoto;
		pendingPhotoRunId = null;
		pendingHostPhoto = false;
		if (!file || !event || !activeInstance || (!runId && !asHost) || photoUploading) return;
		photoUploading = true;
		try {
			await addRunPhoto({
				run_id: asHost ? null : runId,
				file,
				event_id: event.id,
				event_instance_start: activeInstance
			});
			await reloadEventPhotos();
		} catch (err) {
			void checkStillThere();
			showToast(
				errorCopy(err, m, 'clubEvent.photoUploadFailed', 'clubEvent.photoUploadFailed'),
				'error'
			);
		} finally {
			photoUploading = false;
		}
	}

	// Hiding is undoable (a steward can restore it), so it takes the undo bar
	// rather than a confirm (conventions § Destructive actions). For the
	// steward the photo stays in the list, badged, with Restore.
	// The photo whose hide is still inside the undo window. Restore on it must
	// cancel that pending commit rather than race it: a restore saved first
	// would be overwritten by the hide landing when the window closed.
	let pendingHidePhotoId = $state<string | null>(null);

	function hideEventPhoto(photo: EventPhoto) {
		if (eventGone) return;
		const before = eventPhotos;
		pendingHidePhotoId = photo.id;
		eventPhotos = eventPhotos.map((p) =>
			p.id === photo.id ? { ...p, hidden_at: new Date().toISOString() } : p
		);
		deferDestructive({
			message: m('clubEvent.photoHidden'),
			commit: () => {
				if (pendingHidePhotoId === photo.id) pendingHidePhotoId = null;
				return setEventPhotoHidden(photo.id, true);
			},
			restore: () => {
				if (pendingHidePhotoId === photo.id) pendingHidePhotoId = null;
				eventPhotos = before;
			},
			onCommitError: (err) =>
				showToast(
					m('clubEvent.photoModerateFailed', {
						error: errorCopy(err, m, 'clubEvent.photoModerateFailed')
					}),
					'error'
				)
		});
	}

	async function restoreEventPhoto(photo: EventPhoto) {
		if (eventGone) return;
		if (pendingHidePhotoId === photo.id) {
			undoStore.undo();
			return;
		}
		if (photoBusyId) return;
		photoBusyId = photo.id;
		try {
			await setEventPhotoHidden(photo.id, false);
			eventPhotos = eventPhotos.map((p) => (p.id === photo.id ? { ...p, hidden_at: null } : p));
		} catch (err) {
			showToast(
				m('clubEvent.photoModerateFailed', {
					error: errorCopy(err, m, 'clubEvent.photoModerateFailed')
				}),
				'error'
			);
		} finally {
			photoBusyId = null;
		}
	}

	// The owner's delete is held for the undo window, so Undo cancels a timer
	// rather than re-uploading anything.
	function deleteMyEventPhoto(photo: EventPhoto) {
		if (eventGone) return;
		const before = eventPhotos;
		eventPhotos = eventPhotos.filter((p) => p.id !== photo.id);
		deferDestructive({
			message: m('clubEvent.photoDeleted'),
			commit: () => deleteRunPhoto(photo.id),
			restore: () => {
				eventPhotos = before;
			},
			onCommitError: (err) =>
				showToast(
					m('clubEvent.photoDeleteFailed', {
						error: errorCopy(err, m, 'clubEvent.photoDeleteFailed')
					}),
					'error'
				)
		});
	}

	/**
	 * Fan a race-state change out to every other subscriber on this
	 * channel as a broadcast. Supabase's postgres_changes filter has a
	 * server-side setup latency that trails the SUBSCRIBED ack — an
	 * INSERT/UPDATE that lands inside that window is dropped on the
	 * subscriber side. Broadcasts don't share that fragility (broadcast
	 * delivery is gated on the JOIN ack alone), so we emit one alongside
	 * every race_sessions write. Members listen for both: the broadcast
	 * is the fast path, the postgres_changes subscription remains as a
	 * fallback / late-joiner signal. The pollRaceSession() heartbeat
	 * below is the third line of defence if both drop.
	 */
	function broadcastRaceStateChanged() {
		channel?.send({
			type: 'broadcast',
			event: 'race-state-changed',
			payload: {}
		});
	}

	/// `event_result_claims` is on no realtime publication, so the page that
	/// wrote one says so. It carries nothing: each page reads what it may see.
	function broadcastClaimsChanged() {
		channel?.send({ type: 'broadcast', event: 'result-claims-changed', payload: {} });
	}

	async function loadCourseLines() {
		if (!event || courses.length === 0) {
			courseLines = [];
			return;
		}
		try {
			courseLines = await fetchCourseLinesForOccurrence(event.id, activeInstance, linesFrozen);
		} catch (e) {
			console.warn('fetchCourseLinesForOccurrence failed', e);
		}
	}

	// Re-read when the courses, the occurrence or the frozen copy change: an
	// Arm (here, or seen over realtime) swaps the live lines for the frozen ones.
	$effect(() => {
		void courses;
		void activeInstance;
		void raceSession?.courses_frozen_at;
		untrack(() => void loadCourseLines());
	});

	/// #1305's Arm preflight, for Host GO (the only start mode until #1306).
	/// A failed read skips it rather than blocking the race: the preflight
	/// advises, and the race director is standing at the line.
	async function preflightFor(eventId: string): Promise<PreflightIssue[]> {
		try {
			const rows = await fetchEventCourseLines(eventId);
			const routeCache = new Map<string, GatePoint[] | null>();
			const routeOf = async (routeId: string | null): Promise<GatePoint[] | null> => {
				if (!routeId) return null;
				if (!routeCache.has(routeId)) {
					const r = await fetchRouteById(routeId).catch(() => null);
					routeCache.set(
						routeId,
						r ? r.waypoints.filter((p) => Number.isFinite(p.lat) && Number.isFinite(p.lng)) : null
					);
				}
				return routeCache.get(routeId) ?? null;
			};
			const input = await Promise.all(
				courses.map(async (c) => {
					const row = rows.find((r) => r.course_id === c.id);
					const startGate = row ? courseGate(row, 'start') : null;
					const finishGate = row ? courseGate(row, 'finish') : null;
					const placed = startGate?.source === 'organiser' || finishGate?.source === 'organiser';
					return {
						id: c.id,
						startGate,
						finishGate,
						hasFinishPoint: row?.finish_lat != null && row?.finish_lng != null,
						selfCross: row?.finish_line_self_cross ?? false,
						route: placed ? await routeOf(c.route_id) : null
					};
				})
			);
			return racePreflight(input, raceMode);
		} catch (e) {
			console.warn('race preflight skipped', e);
			return [];
		}
	}

	/// A race action's answer belongs to the date it was pressed on. The reader
	/// may be on another by the time it comes.
	async function setRace(
		eventId: string,
		instance: string,
		act: (eventId: string, instance: string) => Promise<RaceSessionRow>
	) {
		const session = await act(eventId, instance);
		if (activeInstance !== instance) return;
		raceSession = session;
		raceStale = false;
	}

	/// Arm, after #1305's preflight: findings open the preflight dialog, whose
	/// "Arm anyway" comes back here with `checked`.
	async function handleArm(checked = false) {
		if (!event || !activeInstance || raceBusy || eventGone) return;
		raceBusy = true;
		try {
			// Unread courses are not "none": the preflight below would pass a
			// race whose finish line is missing.
			if (!coursesKnown) {
				courses = await fetchEventCourses(event.id);
				coursesKnown = true;
			}
			if (!checked && courses.length > 0) {
				const issues = await preflightFor(event.id);
				if (issues.length > 0) {
					preflightIssues = issues;
					return;
				}
			}
			await setRace(event.id, activeInstance, (eventId, instance) => armRace(eventId, instance, autoApproveOnArm));
			broadcastRaceStateChanged();
		} catch (e: unknown) {
			error = errorCopy(e, m, 'clubEvent.armFailed', 'clubEvent.armFailed');
		} finally {
			raceBusy = false;
			if (checked) preflightIssues = null;
		}
	}

	function preflightCopy(i: PreflightIssue): string {
		const name = courses.find((c) => c.id === i.courseId)?.name ?? '';
		switch (i.code) {
			case 'no_finish':
				return m('courseLines.preflightNoFinish', { name });
			case 'no_start':
				return m('courseLines.preflightNoStart', { name });
			case 'self_cross':
				return m('courseLines.preflightSelfCross', { name });
			case 'gate_far_from_route':
				return i.which === 'start'
					? m('courseLines.preflightStartFar', { name })
					: m('courseLines.preflightFinishFar', { name });
		}
	}

	async function handleStart() {
		if (!event || !activeInstance || raceBusy || eventGone) return;
		raceBusy = true;
		try {
			await setRace(event.id, activeInstance, (eventId, instance) => startRace(eventId, instance));
			broadcastRaceStateChanged();
		} catch (e: unknown) {
			error = errorCopy(e, m, 'clubEvent.startFailed', 'clubEvent.startFailed');
		} finally {
			raceBusy = false;
		}
	}

	async function handleEnd(status: 'finished' | 'cancelled') {
		if (!event || !activeInstance || raceBusy || eventGone) return;
		const instance = activeInstance;
		const preview = status === 'finished' ? await fetchRaceDnfPreview(event.id, instance) : null;
		if (activeInstance !== instance) return;
		dnfPreview = preview;
		showEndRaceConfirm = status;
	}

	async function confirmEndRace() {
		if (!event || !activeInstance || !showEndRaceConfirm) return;
		const status = showEndRaceConfirm;
		showEndRaceConfirm = null;
		raceBusy = true;
		try {
			await setRace(event.id, activeInstance, (eventId, instance) => endRace(eventId, instance, status));
			broadcastRaceStateChanged();
			// Ending files the host DNFs server-side; show them.
			if (status === 'finished') await reloadInstance();
		} catch (e: unknown) {
			error = errorCopy(e, m, 'clubEvent.endFailed', 'clubEvent.endFailed');
		} finally {
			raceBusy = false;
		}
	}

	/// A decided result swaps its button for the opposite one, or for none.
	const resultRow = (id: string) => [
		`[data-result="${id}"] .approve`,
		`[data-result="${id}"] .reject`,
		`[data-result="${id}"]`,
		'#event-results-title'
	];

	async function handleApprove(resultId: string, userId: string, approve: boolean) {
		if (!event || !activeInstance || resultActionBusy || eventGone) return;
		resultActionBusy = `approve:${userId}`;
		handledResult = resultId;
		try {
			await approveEventResult(event.id, activeInstance, userId, approve);
			await reloadInstance();
		} catch (e: unknown) {
			void checkStillThere();
			const failed = approve ? 'clubEvent.approvalFailed' : 'clubEvent.rejectFailed';
			error = errorCopy(e, m, failed, failed);
		} finally {
			resultActionBusy = null;
		}
	}

	// Bib-only imported finishers have user_id = NULL and are unreachable by the
	// user-id-keyed approve RPC, so approve them by row id instead (persona
	// round-5 event-organizer).
	async function handleApproveById(resultId: string, approve: boolean) {
		if (resultActionBusy || eventGone) return;
		resultActionBusy = `approveById:${resultId}`;
		handledResult = resultId;
		try {
			await approveEventResultById(resultId, approve);
			await reloadInstance();
		} catch (e: unknown) {
			void checkStillThere();
			const failed = approve ? 'clubEvent.approvalFailed' : 'clubEvent.rejectFailed';
			error = errorCopy(e, m, failed, failed);
		} finally {
			resultActionBusy = null;
		}
	}

	// Tick for the live elapsed display during a race.
	let tickTimer: ReturnType<typeof setInterval> | null = null;
	$effect(() => {
		if (raceSession?.status === 'running') {
			tickTimer = setInterval(() => (nowTick = Date.now()), 500);
			return () => {
				if (tickTimer) clearInterval(tickTimer);
				tickTimer = null;
			};
		}
	});

	let raceElapsedS = $derived(
		raceSession?.status === 'running' && raceSession.started_at
			? Math.max(0, Math.floor((nowTick - new Date(raceSession.started_at).getTime()) / 1000))
			: 0
	);

	async function openResultPicker() {
		if (submitting || eventGone) return;
		if (runOptions.length === 0) {
			try {
				runOptions = await fetchRecentRunsForPicker(20);
				runOptionsError = null;
			} catch (e) {
				runOptionsError = errorCopy(e, m, 'clubs/[slug]/events/[id]: runOptionsError');
			}
		}
		showResultPicker = true;
	}

	async function pickRunAsResult(run: RecentRunOption) {
		if (!event || !activeInstance || submitting || eventGone) return;
		const instance = activeInstance;
		submitting = true;
		try {
			const session = raceKnown ? raceSession : await fetchRaceSession(event.id, instance);
			await submitEventResult({
				eventId: event.id,
				instanceStart: instance,
				durationS: run.duration_s,
				distanceM: run.distance_m,
				runId: run.id,
				finisherStatus: 'finished',
				// On a raced occurrence this is the racer's own submission and
				// the run's clock is the chip time; the gun time only exists
				// where a device recorded the finish against the GO.
				...(session ? { finishMethod: 'manual' as const, chipTimeS: run.duration_s } : {})
			});
			showResultPicker = false;
			await reloadInstance();
		} catch (e: unknown) {
			void checkStillThere();
			error = errorCopy(e, m, 'clubEvent.submitFailed', 'clubEvent.submitFailed');
		} finally {
			submitting = false;
		}
	}

	async function recordNonFinish(status: Exclude<FinisherStatus, 'finished'>) {
		if (!event || !activeInstance || submitting || eventGone) return;
		submitting = true;
		try {
			await submitEventResult({
				eventId: event.id,
				instanceStart: activeInstance,
				durationS: 0,
				distanceM: 0,
				// A non-finish carries no finish method: there is no finish time
				// whose provenance the badge would describe.
				finisherStatus: status
			});
			showResultPicker = false;
			await reloadInstance();
		} catch (e) {
			void checkStillThere();
			// Match the surrounding pattern: surface failures via the
			// page-level `error` banner rather than letting them
			// propagate uncaught. Pre-fix, a network drop on DNF / DNS
			// left the picker open with no feedback and the user
			// guessing whether their non-finish was recorded.
			error = errorCopy(e, m, 'clubEvent.resultSubmitFailed', 'clubEvent.resultSubmitFailed');
		} finally {
			submitting = false;
		}
	}

	function openEditResult(r: EventResultWithUser) {
		if (editBusy || eventGone) return;
		editingResult = r;
		editTime = r.duration_s > 0 ? baseDuration(r.duration_s) : '';
		editStatus = r.finisher_status;
		editError = null;
	}

	async function saveEditResult() {
		if (!editingResult || editBusy || eventGone) return;
		handledResult = editingResult.id;
		const parsed = parseDurationToSeconds(editTime);
		if (editStatus === 'finished' && (parsed == null || parsed <= 0)) {
			editError = m('clubEvent.editResultTimeInvalid');
			return;
		}
		editBusy = true;
		editError = null;
		try {
			const seconds = parsed ?? editingResult.duration_s;
			await editEventResultAsHost(editingResult.id, {
				...hostTimeEditPatch(seconds, editingResult.gun_time_s),
				finisher_status: editStatus
			});
			editingResult = null;
			await reloadInstance();
		} catch (e: unknown) {
			void checkStillThere();
			editError = errorCopy(e, m, 'clubEvent.editResultFailed', 'clubEvent.editResultFailed');
		} finally {
			editBusy = false;
		}
	}

	function closeEditResult() {
		handledResult = editingResult?.id ?? handledResult;
		editingResult = null;
	}

	const resultName = (r: EventResultWithUser) => r.display_name ?? m('clubEvent.runnerFallback');
	const keepsRow = (r: EventResultWithUser) =>
		(r.user_id !== null && r.user_id === myUserId) ||
		r.id === editingResult?.id ||
		r.id === handledResult ||
		myClaims.get(r.id) === 'pending';

	function timeSplit(r: EventResultWithUser): string | null {
		const gun = r.gun_time_s != null ? baseDuration(r.gun_time_s) : null;
		const chip = r.chip_time_s != null ? baseDuration(r.chip_time_s) : null;
		if (gun && chip) return m('clubEvent.timeSplitGunChip', { gun, chip });
		if (chip && r.chip_time_s !== r.duration_s) return m('clubEvent.timeSplitChip', { chip });
		if (gun) return m('clubEvent.timeSplitGun', { gun });
		return null;
	}

	async function removeMyResult() {
		if (!event || !activeInstance || submitting) return;
		submitting = true;
		try {
			await removeEventResult(event.id, activeInstance);
			showRemoveResultConfirm = false;
			await reloadInstance();
		} catch (e) {
			void checkStillThere();
			error = errorCopy(e, m, 'clubEvent.resultRemoveFailed', 'clubEvent.resultRemoveFailed');
		} finally {
			submitting = false;
		}
	}

	function formatDuration(s: number): string {
		return s <= 0 ? '—' : baseDuration(s);
	}

	/// #44: build + download a finisher certificate PNG for a result row.
	/// Client-rendered SVG → PNG (no server PDF service). Available on any
	/// finished + approved result — finisher data is already public on the
	/// leaderboard, and a certificate is celebratory, not sensitive.
	// --- Organiser bulk results import (persona #43) ---
	let importOpen = $state(false);
	let importBusy = $state(false);
	let importErrors = $state<string[]>([]);
	let importPreview = $state<ParsedResultRow[]>([]);
	let importFileName = $state<string | null>(null);
	let importInput: HTMLInputElement | null = $state(null);

	function openImport() {
		if (eventGone) return;
		importOpen = true;
		importErrors = [];
		importPreview = [];
		importFileName = null;
	}

	function closeImport() {
		importOpen = false;
		importErrors = [];
		importPreview = [];
		importFileName = null;
		if (importInput) importInput.value = '';
	}

	async function onImportFile(e: Event) {
		const file = (e.currentTarget as HTMLInputElement).files?.[0];
		if (!file) return;
		importFileName = file.name;
		try {
			const text = await file.text();
			const { rows, errors } = parseChipTimingCsv(text, event?.distance_m ?? 0);
			importPreview = rows;
			importErrors = errors;
		} catch {
			importPreview = [];
			importErrors = [m('clubEvent.importReadError')];
		}
	}

	async function confirmImport() {
		if (!event || !activeInstance || importBusy || importPreview.length === 0 || eventGone) return;
		importBusy = true;
		try {
			await bulkImportEventResults({
				eventId: event.id,
				instanceStart: activeInstance,
				rows: importPreview
			});
			showToast(
				m('clubEvent.importedToast', {
					n: importPreview.length
				}),
				'success'
			);
			closeImport();
			await reloadInstance();
		} catch (err) {
			void checkStillThere();
			console.error('bulk result import failed', err);
			showToast(m('clubEvent.importFailed'), 'error');
		} finally {
			importBusy = false;
		}
	}

	let certBusy = $state<string | null>(null);
	async function downloadCertificate(r: EventResultWithUser) {
		if (!event || certBusy) return;
		certBusy = rowKey(r);
		try {
			const svg = buildFinisherCertificateSvg({
				eventTitle: event.title,
				finisherName: r.display_name ?? m('clubEvent.runnerFallback'),
				durationS: r.duration_s,
				distanceM: r.distance_m,
				rank: r.rank,
				dateIso: activeInstance ?? event.starts_at,
				unit: getUnit(),
				clubName: club?.name ?? null,
			});
			const blob = await rasterizeSvgToPng(svg, CERT_WIDTH, CERT_HEIGHT);
			const safe = fileNamePart(event.title);
			downloadBlob(blob, `threkir-certificate-${safe}.png`);
		} catch (e) {
			console.error('certificate generation failed', e);
			showToast(m('clubEvent.certificateFailed'), 'error');
		} finally {
			certBusy = null;
		}
	}

	function exportResultsCsv() {
		if (!event || results.length === 0) return;
		const csv = resultsToCsv(
			results.map((r) => ({
				bib: r.bib,
				finisherName: r.finisher_name ?? r.display_name,
				durationS: r.duration_s,
				distanceM: r.distance_m,
				finisherStatus: r.finisher_status,
				rank: r.rank,
			}))
		);
		const blob = new Blob([csv], { type: 'text/csv;charset=utf-8' });
		const safe = fileNamePart(event.title);
		downloadBlob(blob, `threkir-results-${safe}.csv`);
	}

	function addToCalendar() {
		if (!event) return;
		const startIso = activeInstance ?? event.starts_at;
		const ics = buildEventIcs({
			uid: `event-${event.id}-${startIso}@threkir.com`,
			title: event.title,
			startIso,
			durationMin: event.duration_min,
			description: event.description,
			location: event.meet_label,
			url: canonicalUrl
		});
		if (!ics) return;
		downloadBlob(new Blob([ics], { type: 'text/calendar;charset=utf-8' }), icsFilename(event.title));
	}

	// Null for a one-off event, and for the rare recurring shape an RRULE cannot
	// state without diverging from the occurrences this page lists — the series
	// button is only offered when the file would agree with the app.
	let seriesIcs = $derived(
		event && event.recurrence_freq
			? buildEventSeriesIcs(event, {
					cancelledIso: exceptions.map((e) => e.instance_start),
					url: canonicalUrl
				})
			: null
	);

	function addSeriesToCalendar() {
		if (!event || !seriesIcs) return;
		downloadBlob(
			new Blob([seriesIcs], { type: 'text/calendar;charset=utf-8' }),
			icsFilename(event.title, { series: true })
		);
	}

	function formatRunDate(iso: string): string {
		return new Date(iso).toLocaleDateString(activeFormatLocale(), {
			month: 'short',
			day: 'numeric',
			year: 'numeric'
		});
	}

	let myUserId = $derived(auth.user?.id ?? null);
	let canReportEvent = $derived(myUserId != null && event != null && event.author_id !== myUserId);
	let showReportDialog = $state(false);

	// Everything about the event itself, and every way out of it, is a row of
	// one menu in the hero (issue #1631 rule 5, decisions § 3609).
	const pageActions = $derived.by<ActionMenuItem[]>(() => {
		if (!event) return [];
		const items: ActionMenuItem[] = [];
		const live = event;
		if (!isPast && !activeException && cancellationsKnown && !eventGone) {
			items.push({
				id: 'calendar',
				label: live.recurrence_freq ? m('clubEvent.addOccurrenceToCalendar') : m('clubEvent.addToCalendar'),
				icon: 'calendar_add_on',
				description: m('clubEvent.menu.calendar'),
				onSelect: addToCalendar,
				testid: 'add-to-calendar',
			});
			if (seriesIcs) {
				items.push({
					id: 'calendar-series',
					label: m('clubEvent.addSeriesToCalendar'),
					icon: 'event_repeat',
					description: m('clubEvent.menu.calendarSeries'),
					onSelect: addSeriesToCalendar,
					testid: 'add-series-to-calendar',
				});
			}
		}
		const open = !isPast && pricingKnown && activeException === null;
		const signedInBox = open && pricing != null && auth.user != null;
		const registered = signedInBox && regState === 'already_registered';
		const paidPlace = registered ? !viewerHasFreePlace : open && pricing == null && viewerHasPaidSlot;
		if (registered && viewerHasFreePlace) {
			items.push({
				id: 'give-up-place',
				label: m('clubEvent.cantMakeIt'),
				icon: 'cancel',
				destructive: true,
				disabled: givingUpPlace || eventGone,
				onSelect: askGiveUpPlace,
				testid: 'give-up-place',
			});
		} else if (paidPlace && !refundPending) {
			items.push({
				id: 'cancel-registration',
				label: m('clubEvent.cancelRegistration'),
				icon: 'cancel',
				destructive: true,
				disabled: cancellingRegistration || eventGone,
				onSelect: askCancelRegistration,
				testid: 'cancel-registration',
			});
		}
		if (signedInBox && regState === 'sold_out' && offerState.kind === 'waiting') {
			items.push({
				id: 'leave-waitlist',
				label: m('clubEvent.leaveWaitlist'),
				icon: 'logout',
				destructive: true,
				disabled: waitlistBusy || eventGone,
				onSelect: askLeaveWaitlist,
				testid: 'leave-waitlist',
			});
		}
		if (isEventOrganiser) {
			items.push({
				id: 'edit',
				label: m('clubEvent.editEvent'),
				icon: 'edit',
				description: eventGone ? m('clubEvent.eventGone') : m('clubEvent.menu.edit'),
				disabled: eventGone,
				onSelect: () => (showEditEvent = true),
				testid: 'edit-event',
			});
			if (activeInstance && !activeException && (live.recurrence_freq ? liveInstances.length > 0 : !isPast)) {
				items.push({
					id: 'cancel-occurrence',
					label: live.recurrence_freq ? m('clubEvent.cancelOccurrence') : m('clubEvent.cancelEvent'),
					icon: 'event_busy',
					destructive: true,
					description: eventGone ? m('clubEvent.eventGone') : undefined,
					disabled: eventGone,
					onSelect: () => (showCancelInstance = true),
					testid: 'cancel-occurrence',
				});
			}
			if (live.recurrence_freq && liveInstances.length > 0) {
				items.push({
					id: 'cancel-series',
					label: m('clubEvent.cancelSeries'),
					icon: 'event_repeat',
					destructive: true,
					description: eventGone ? m('clubEvent.eventGone') : undefined,
					disabled: eventGone,
					onSelect: () => (showCancelSeries = true),
					testid: 'cancel-series',
				});
			}
		}
		if (canReportEvent) {
			items.push({
				id: 'report',
				label: m('reportDialog.titleEvent'),
				icon: 'flag',
				destructive: true,
				onSelect: () => (showReportDialog = true),
				testid: 'report-event',
			});
		}
		if (isAdmin) {
			items.push({
				id: 'delete',
				label: m('clubEvent.deleteEvent'),
				icon: 'delete',
				destructive: true,
				description: eventGone ? m('clubEvent.eventGone') : undefined,
				disabled: eventGone,
				onSelect: handleDeleteEvent,
				testid: 'delete-event',
			});
		}
		return items;
	});

	// Stable per-row key for the leaderboard. Account rows have a unique
	// user_id per instance; bib-only imported rows (persona #43) have a
	// unique bib. The identity CHECK guarantees one of them is set.
	function rowKey(r: EventResultWithUser): string {
		return r.user_id ?? r.bib ?? '';
	}
	let hasMyResult = $derived(
		myUserId !== null && results.some((r) => r.user_id === myUserId)
	);

	async function pickInstance(iso: string) {
		activeInstance = iso;
		await reloadInstance();
	}

	let channel: RealtimeChannel | null = null;
	// Mirrors the channel's SUBSCRIBED state so the page can advertise
	// "realtime is live" via a data attribute. The race-control e2e
	// suite races against this — the admin clicks Arm before the
	// member's WS handshake completes, the INSERT event is missed,
	// and the banner never appears. Waiting on data-realtime-ready
	// closes that window deterministically.
	let realtimeReady = $state(false);
	const lifetime = componentLifetime();

	onMount(async () => {
		// Wait for auth.user before loading. The event page derives
		// `isAdmin` from `club.viewer_role` which is fetched against
		// the caller's identity; if `auth.user` hasn't resolved when
		// load() fires, viewer_role can come back null even for the
		// real owner, which collapses every admin affordance.
		// Same shape we patch on every authed page.
		await auth.ready();
		const returnedTo = page.url.searchParams.get('instance');
		if (returnedTo && !Number.isNaN(Date.parse(returnedTo))) activeInstance = returnedTo;
		await load();
		// Destroyed while loading: onDestroy has already run, so a channel or
		// poll started now would outlive the page.
		if (lifetime.aborted) return;
		// Returned from Stripe Checkout: reconcile the order (?paid=1).
		if (page.url.searchParams.get('paid') === '1') {
			void pollForPaidOrder();
		}
		// Guard each side-effect: if subscribeRealtime throws (the
		// `.on('postgres_changes', ...) after subscribe()` bug that
		// bites when Supabase's RealtimeClient returns a cached
		// already-subscribed channel from a prior page lifecycle),
		// the race poll must still start — otherwise dropped realtime
		// events strand the spectator on stale state.
		try {
			subscribeRealtime();
		} catch (e) {
			console.warn('subscribeRealtime failed; falling back to poll', e);
		}
		racePolling = true;
		document.addEventListener(
			'visibilitychange',
			() => {
				if (document.visibilityState === 'visible') void checkStillThere();
			},
			{ signal: lifetime }
		);
	});

	onDestroy(() => {
		if (pingRetryTimer) {
			clearTimeout(pingRetryTimer);
			pingRetryTimer = null;
		}
		for (const r of [pageReads, peopleReads, postReads, raceReads, resultReads, claimReads, ownAnswer]) r.dispose();
		if (channel) {
			supabase.removeChannel(channel);
			channel = null;
		}
		realtimeReady = false;
	});

	/**
	 * Re-reads just the race row behind realtime, which is best-effort: a
	 * dropped broadcast would leave a spectator on an old state. It stops once
	 * the race is over and starts again for another date or a re-armed race; a
	 * cancelled one is still read, slowly, while it could be armed again.
	 * Two seconds around the start, because five let
	 * `event-race-control.spec.ts` miss the armed banner on a cold channel;
	 * thirty at other times, and never for a class or social (decisions § 3482).
	 */
	let racePolling = $state(false);
	// The poll has failed for a while: the race drawn may be old.
	let raceStale = $state(false);
	// A cancelled race can be armed again until two hours after its start.
	let raceCancelled = $derived(raceKnown && raceSession?.status === 'cancelled');
	let raceStartsAt = $derived(raceSession?.scheduled_start_at ?? raceSession?.window_opens_at ?? null);
	let racePollFor = $derived(
		racePolling &&
			event &&
			isAthletic &&
			!(raceKnown && raceSession?.status === 'finished') &&
			!(raceCancelled && activeException)
			? event.id
			: null
	);
	let racePaces = $state(0);
	const raceToldAbout = new ToldAbout();
	$effect(() => {
		void racePaces;
		const id = racePollFor;
		const instance = activeInstance;
		const rearmMs = raceCancelled && instance ? raceRearmMs(raceStartsAt ?? instance, Date.now()) : undefined;
		// Taken back by another date or by a read, never by the poll restarting.
		if (raceToldAbout.is(`${instance}`)) raceStale = false;
		if (!id || !instance || rearmMs === 0) return;
		const pace =
			rearmMs === undefined
				? raceRowPace(
						{ status: raceStatusNow, hostGo: raceMode === 'host_go', start: raceStartsAt ?? instance },
						Date.now()
					)
				: { baseMs: RACE_REARM_POLL_MS, capMs: RACE_REARM_POLL_CAP_MS, forMs: rearmMs };
		return startRacePoll({
			baseMs: pace.baseMs,
			capMs: pace.capMs,
			lastMs: pace.forMs,
			onEnd: () => racePaces++,
			...pollInTurn(reads, {
				ask: async () => {
					const held = raceSession;
					const fresh = await fetchRaceSession(id, instance);
					if (held && !fresh) await throwIfGone(id);
					return { held, fresh };
				},
				apply: ({ held, fresh }, turn) => {
					// A read that began after this ask has drawn the race already.
					if (!turn.lands(`race ${instance}`)) return;
					if (turn.clears(`race ${instance}`)) raceStale = false;
					// An action or a reload wrote the race while this was out, and
					// this turn has now outranked that read: ask once more.
					if (raceSession !== held) {
						raceReads.changed();
						return;
					}
					raceSession = fresh;
					raceFor = instance;
				},
				onFail: (failures, e, turn) => {
					// The race last read stays; the next beat asks again.
					console.warn('race session poll failed', e);
					if (failures >= RACE_ROW_TELL_AFTER && turn.fails(`race ${instance}`)) raceStale = true;
				}
			})
		});
	});

	let eventCheckFor = $derived(racePolling && event ? event.id : null);
	$effect(() => {
		const id = eventCheckFor;
		if (id) return startEventCheck({ askedAt: () => eventAskedAt, ask: () => stillThere(id) });
	});

	/**
	 * Re-reads the results behind realtime while the race runs and, for two
	 * hours, after it finishes, with the race row, which the poll above has
	 * left by then (decisions § 3459).
	 */
	let resultsChecks = $state(0);
	const resultsToldAbout = new ToldAbout();
	let raceStatusNow = $derived(raceSession?.effective_status ?? raceSession?.status ?? null);
	let resultsPollFor = $derived(
		racePolling && event && raceKnown && (raceStatusNow === 'running' || raceStatusNow === 'finished')
			? event.id
			: null
	);
	let raceFinished = $derived(raceStatusNow === 'finished');
	$effect(() => {
		const id = resultsPollFor;
		const instance = activeInstance;
		const finished = raceFinished;
		// The message is taken back by another date or a Retry, never by the
		// poll restarting: a race that finishes restarts it with no read.
		if (resultsToldAbout.is(`${instance} ${resultsChecks}`)) resultsStale = false;
		resultsPollEnded = false;
		if (!id || !instance) return;
		return startRacePoll({
			baseMs: RACE_RESULTS_POLL_MS,
			capMs: RACE_RESULTS_POLL_CAP_MS,
			lastMs: finished ? RACE_RESULTS_POLL_FOR_MS : undefined,
			lastTries: RACE_RESULTS_LAST_TRIES,
			freshAt: () => resultsReadAt,
			...pollInTurn(reads, {
				ask: async () => {
					const heldRows = results;
					const heldRace = raceSession;
					let raceRead = finished;
					const [rows, race] = await Promise.all([
						fetchEventResults(id, instance),
						finished
							? fetchRaceSession(id, instance).catch((e: unknown) => {
									console.warn('finished race re-read failed', e);
									raceRead = false;
									return heldRace;
								})
							: heldRace
					]);
					if ((heldRows.length > 0 && rows.length === 0) || (heldRace && !race)) await throwIfGone(id);
					return { heldRows, heldRace, rows, race, raceRead };
				},
				apply: ({ heldRows, heldRace, rows, race, raceRead }, turn) => {
					// A read that began after this ask has drawn them already. One
					// that failed has drawn nothing, so these rows still go up.
					if (turn.lands(`results ${instance}`)) {
						if (turn.clears(`results ${instance}`)) resultsStale = false;
						// An action or a reload wrote them while this was out.
						if (results === heldRows) {
							results = rows;
							resultsReadAt = Date.now();
							resultsFailed = false;
						} else resultReads.changed();
					}
					if (raceRead && raceSession === heldRace && turn.lands(`race ${instance}`)) {
						raceSession = race;
						if (turn.clears(`race ${instance}`)) raceStale = false;
					}
				},
				onFail: (_, e, turn) => {
					console.warn('event results poll failed', e);
					tellResultsUnread(instance, turn);
				}
			}),
			onEnd: () => (resultsPollEnded = true)
		});
	});

	async function checkResultsAgain() {
		resultsChecks++;
		await reloadInstance({ tellResults: true });
	}

	/// The reads behind realtime, each of what changed only (decisions § 3505).
	const pageReads = new ChangeReads({
		...readsInTurn(reads, { read: () => reloadInstance(), onFail: tellUnread }),
		gapMs: PAGE_READ_GAP_MS
	});
	const peopleReads = new ChangeReads({
		...readsInTurn(reads, { read: readChangedPeople, onFail: tellUnread }),
		gapMs: PEOPLE_READ_GAP_MS
	});
	const postReads = new ChangeReads({
		...readsInTurn(reads, { read: readChangedPosts, onFail: tellUnread }),
		gapMs: PEOPLE_READ_GAP_MS
	});
	const raceReads = new ChangeReads({
		...readsInTurn(reads, {
			read: readChangedRace,
			onFail: (e, turn) => {
				// The poll asks again, and says so itself when it keeps failing.
				if (racePollFor) console.warn('race read failed', e);
				else tellUnread(e, turn);
			}
		}),
		gapMs: RACE_READ_GAP_MS
	});
	// A field files hundreds of these; spread out so its viewers do not ask in
	// step.
	const resultReads = new ChangeReads({
		...readsInTurn(reads, {
			read: readChangedResults,
			onFail: (e, turn) => {
				console.warn('event results read failed', e);
				if (activeInstance) tellResultsUnread(activeInstance, turn);
			}
		}),
		settleMs: 500 + Math.random() * 500
	});

	const claimReads = new ChangeReads({
		...readsInTurn(reads, { read: readChangedClaims, onFail: tellUnread }),
		gapMs: PEOPLE_READ_GAP_MS
	});

	/// The page is read after each answer given on it, and the answer comes back
	/// as a change too.
	const ownAnswer = new OwnAnswer({ read: () => pageReads.changed(), owed: () => eventGone || pageOwed() });

	function placeGivenUp(eventId: string, instance: string) {
		if (myUserId === null) return;
		const row = { event_id: eventId, user_id: myUserId, instance_start: instance };
		ownAnswer.took({ deleted: true, row }, reads.begin());
	}

	function tellUnread(e: unknown, turn: ReadTurn) {
		// The page says that much already.
		if (eventGone) return;
		if (turn.fails('unread')) changeUnread = { copy: errorCopy(e, m, 'clubs/[slug]/events/[id]: changeUnread') };
	}

	/// A date not yet read, or one with a read that failed, needs the whole of
	/// it and not the part that changed.
	function pageOwed(): boolean {
		return (
			detailsFor !== activeInstance ||
			!summaryKnown ||
			instanceError !== null ||
			detailsError !== null ||
			changeUnread !== null
		);
	}

	/// What a changed read starts from, or null when it is not the read to make.
	async function changedOn(turn: number): Promise<{ id: string; instance: string; turn: number } | null> {
		if (!event || !activeInstance) return null;
		if (eventGone) {
			await checkStillThere();
			return null;
		}
		if (pageOwed()) {
			pageReads.changed();
			return null;
		}
		return { id: event.id, instance: activeInstance, turn };
	}

	const left = (instance: string) => lifetime.aborted || activeInstance !== instance;

	/// Who is going, and the called-off dates, which realtime does not carry.
	/// A date picked meanwhile is read whole, so its answer is not this one's.
	async function readChangedPeople(began: number) {
		const on = await changedOn(began);
		if (!on) return;
		const { id, instance, turn } = on;
		// As many as are on screen, so a list paged further does not fold up.
		const limit = Math.min(Math.max(ROSTER_PAGE_SIZE, attendees.length), POSTGREST_MAX_ROWS);
		const [roster, summary, calledOff] = await Promise.all([
			fetchEventAttendees(id, instance, { limit }),
			fetchEventRsvpSummary(id, instance),
			fetchEventExceptions(id)
		]);
		if (left(instance)) return;
		const nobody = summary.going + summary.maybe + summary.declined + summary.waitlisted === 0;
		if (
			(attendees.length > 0 && roster.rows.length === 0) ||
			(attendeeTotal > 0 && nobody) ||
			(exceptions.length > 0 && calledOff?.length === 0)
		) {
			await throwIfGone(id);
			if (left(instance)) return;
		}
		// The viewer's own place is drawn only together with its payment.
		if (summary.viewerStatus !== rsvpSummary.viewerStatus) {
			pageReads.changed();
			return;
		}
		if (
			attendeesLoadingMore ||
			!reads.lands(`attendees ${instance}`, turn) ||
			!reads.lands(`summary ${instance}`, turn)
		) {
			peopleReads.changed();
			return;
		}
		attendees = roster.rows;
		attendeesNext = roster.next;
		attendeesHasMore = roster.next !== null;
		rsvpSummary = summary;
		if (calledOff && reads.lands('called off', turn)) {
			exceptions = calledOff;
			cancellationsKnown = true;
		}
		if (!isEventOrganiser) return;
		const refunds = await fetchOccurrenceRefunds(id, exceptions.map((e) => e.instance_start));
		if (!left(instance) && reads.lands(`refunds ${instance}`, turn)) occurrenceRefunds = refunds;
	}

	async function readChangedPosts(began: number) {
		const on = await changedOn(began);
		if (!on || !club) return;
		const { id, instance, turn } = on;
		const posts = postsOnPage(await fetchClubPosts(club.id, 50), id, instance);
		if (left(instance)) return;
		if (eventPosts.length > 0 && posts.length === 0) {
			await throwIfGone(id);
			if (left(instance)) return;
		}
		if (reads.lands(`posts ${instance}`, turn)) eventPosts = posts;
		else postReads.changed();
	}

	/// The race of the date on screen, and its results once it has begun.
	async function readChangedRace(began: number) {
		const on = await changedOn(began);
		if (!on) return;
		const { id, instance, turn } = on;
		const held = raceSession;
		const fresh = await fetchRaceSession(id, instance);
		if (left(instance)) return;
		if (held && !fresh) {
			await throwIfGone(id);
			if (left(instance)) return;
		}
		// An action, the poll or a reload wrote the race while this was out.
		if (raceSession !== held || !reads.lands(`race ${instance}`, turn)) {
			raceReads.changed();
			return;
		}
		raceSession = fresh;
		raceFor = instance;
		if (reads.clears(`race ${instance}`, turn)) raceStale = false;
		const status = fresh?.effective_status ?? fresh?.status;
		if (status === 'running' || status === 'finished') resultReads.changed();
	}

	/// A finisher's row, which a settled claim changes too.
	async function readChangedResults(began: number) {
		const on = await changedOn(began);
		if (!on) return;
		const { id, instance, turn } = on;
		const held = results;
		const claimant = myClaims.size > 0;
		const organiser = isEventOrganiser;
		const [rows, mine, pending] = await Promise.all([
			fetchEventResults(id, instance),
			claimant ? fetchMyEventResultClaims(id, instance) : null,
			organiser ? fetchPendingEventResultClaims(id, instance) : null
		]);
		if (left(instance)) return;
		if (rows.length === 0 && (held.length > 0 || claimant || pendingClaims.length > 0)) {
			await throwIfGone(id);
			if (left(instance)) return;
		}
		// An action, the poll or a reload wrote them while this was out.
		if (results !== held || !reads.lands(`results ${instance}`, turn)) {
			resultReads.changed();
			return;
		}
		results = rows;
		resultsReadAt = Date.now();
		resultsFailed = false;
		if (reads.clears(`results ${instance}`, turn)) resultsStale = false;
		if (!reads.lands(`claims ${instance}`, turn)) return;
		if (mine) myClaims = mine;
		if (pending) pendingClaims = pending;
	}

	/// A claim made or decided: the organiser's queue, and the claimant's own.
	async function readChangedClaims(began: number) {
		const claimant = myClaims.size > 0;
		const organiser = isEventOrganiser;
		if (!claimant && !organiser) return;
		const on = await changedOn(began);
		if (!on) return;
		const { id, instance, turn } = on;
		const [mine, pending] = await Promise.all([
			claimant ? fetchMyEventResultClaims(id, instance) : null,
			organiser ? fetchPendingEventResultClaims(id, instance) : null
		]);
		if (left(instance)) return;
		if (mine?.size === 0 || (pendingClaims.length > 0 && pending?.length === 0)) {
			await throwIfGone(id);
			if (left(instance)) return;
		}
		if (!reads.lands(`claims ${instance}`, turn)) return;
		if (mine) myClaims = mine;
		if (pending) pendingClaims = pending;
	}

	let pingRetryTimer: ReturnType<typeof setTimeout> | null = null;
	function sendReadyPing() {
		channel?.send({ type: 'broadcast', event: 'ready-ping', payload: {} });
	}
	function schedulePingRetry() {
		if (pingRetryTimer) clearTimeout(pingRetryTimer);
		pingRetryTimer = setTimeout(() => {
			pingRetryTimer = null;
			if (realtimeReady || !channel) return;
			sendReadyPing();
			schedulePingRetry();
		}, 1500);
	}

	let subscribedBefore = false;
	function subscribeRealtime() {
		if (!event || !club) return;
		channel = supabase
			.channel(`event-${event.id}`, {
				// Opt-in to receive our own broadcasts — the readiness
				// roundtrip below relies on the echo.
				config: { broadcast: { self: true } }
			})
			// Self-broadcast roundtrip — see the .subscribe() callback
			// below. Listen FIRST so the echo can't beat the listener.
			.on('broadcast', { event: 'ready-ping' }, () => {
				if (pingRetryTimer) {
					clearTimeout(pingRetryTimer);
					pingRetryTimer = null;
				}
				realtimeReady = true;
				console.log(`[realtime] event-${event?.id} ready=true`);
			})
			// Fast path for race-state transitions. Admin's handleArm /
			// handleStart / confirmEndRace each emit one of these right
			// after the race_sessions write. Same handler as
			// postgres_changes, so duplicate delivery is one read.
			.on('broadcast', { event: 'race-state-changed' }, () => raceReads.changed())
			.on('broadcast', { event: 'result-claims-changed' }, () => claimReads.changed())
			.on(
				'postgres_changes',
				{
					event: '*',
					schema: 'public',
					table: 'event_attendees',
					filter: `event_id=eq.${event.id}`
				},
				(change) => (isOwnPlace(change, myUserId) ? ownAnswer.changed(change) : peopleReads.changed())
			)
			.on(
				'postgres_changes',
				{
					event: '*',
					schema: 'public',
					table: 'club_posts',
					filter: `club_id=eq.${club.id}`
				},
				(change) => {
					if (event && postMayBeOnPage(change, event.id, eventPosts.map((p) => p.id))) postReads.changed();
				}
			)
			.on(
				'postgres_changes',
				{
					event: '*',
					schema: 'public',
					table: 'race_sessions',
					filter: `event_id=eq.${event.id}`
				},
				() => raceReads.changed()
			)
			.on(
				'postgres_changes',
				{
					event: '*',
					schema: 'public',
					table: 'event_results',
					filter: `event_id=eq.${event.id}`
				},
				() => resultReads.changed()
			)
			.subscribe((status) => {
				console.log(`[realtime] event-${event?.id} status=${status}`);
				if (status !== 'SUBSCRIBED') {
					realtimeReady = false;
					return;
				}
				// Nothing missed while the socket was down is sent again. Spread
				// out: a restarted server brings every viewer back at once.
				if (subscribedBefore) setTimeout(() => pageReads.changed(), Math.random() * PEOPLE_READ_GAP_MS);
				subscribedBefore = true;
				// Don't flip readiness on SUBSCRIBED alone — the server's
				// postgres_changes filter wiring trails the join ack by
				// a tick (race-banner regression observed in multi-
				// context CI). Send a self-broadcast on the same channel
				// and let the echo flip the flag — the echo's roundtrip
				// proves the channel is fully wired bidirectionally. Uses
				// the realtime WS, not setTimeout, so chromium's timer
				// throttling on backgrounded tabs doesn't affect it.
				// Retry every 1.5 s until the echo arrives — under CI
				// load the first ping is occasionally dropped, which
				// used to strand readiness past the test timeout.
				sendReadyPing();
				schedulePingRetry();
				// Belt-and-suspenders fallback: even if every ping echo
				// is dropped (CI WS hiccup or cold-start filter wiring
				// still settling), flip readiness 5 s after SUBSCRIBED
				// so consumers eventually proceed. By that point the
				// channel has had ample time to wire its postgres_changes
				// subscriptions server-side. Mirrors the same fallback
				// added to `/clubs/[slug]/+page.svelte`.
				setTimeout(() => {
					if (channel) realtimeReady = true;
				}, 5000);
			});
	}

	/// Every answer this page writes goes through here. False when the
	/// occurrence was called off, the organiser moved the event off it, or a
	/// payment stands behind the place: nothing was saved, and the reader is
	/// told. A date that is gone is dropped from the page, so the caller's
	/// reload lands on the next one.
	async function sendAnswer(
		eventId: string,
		instance: string,
		status: RsvpStatus,
		courseId: string | undefined
	): Promise<boolean> {
		const sent = await sendRsvp({
			status,
			calledOff: activeException ? true : cancellationsKnown ? false : null,
			check: () => isOccurrenceCalledOff(eventId, instance),
			send: () => rsvpEvent(eventId, status, instance, courseId).then((row) => ownAnswer.took({ deleted: false, row }, reads.begin()))
		});
		if (sent === 'sent') return true;
		if (sent === 'date_gone') {
			showToast(m('clubEvent.occurrenceMoved'), 'error');
			activeInstance = null;
			return false;
		}
		if (sent === 'paid_place') {
			showToast(m('clubEvent.paidPlaceKept'), 'error');
			return false;
		}
		showToast(
			m(event?.recurrence_freq ? 'clubEvent.occurrenceCancelled' : 'clubEvent.eventCancelled'),
			'error'
		);
		return false;
	}

	/// The page after a full read: its Retry when that failed, else its title.
	const LOADED = ['[data-testid="club-event-load-retry"]', '#main-content h1'];
	// The heading, not the control that follows: a held Enter on Arm would
	// otherwise press Go.
	const RACE_PANEL = ['#race-control-title', '[data-testid="race-mode-panel"] h3', ...LOADED];
	const REGISTRATION = ['[data-testid="register-box"] .register-status', '[data-testid="register-cta"]', '.rsvp-tri', ...LOADED];
	const MY_RESULT = ['.results .result.me', '#event-results-title'];

	/// Take the viewer's row off the date. A place with a payment behind it stays,
	/// and the reader is told (decisions § 3488).
	async function clearAnswer(eventId: string, instance: string): Promise<void> {
		try {
			await clearRsvp(eventId, instance);
			placeGivenUp(eventId, instance);
		} catch (e: unknown) {
			if (!isPaidPlaceRefusal(e)) throw e;
			showToast(m('clubEvent.paidPlaceKept'), 'error');
		}
	}

	async function rsvp(status: RsvpStatus) {
		if (!event || !activeInstance || busy || eventGone) return;
		busy = true;
		const answered = ownAnswer.answering();
		try {
			// The "going" button stands for both going and waitlisted (a
			// waitlisted RSVP is a pending "going"), so clicking it while
			// waitlisted leaves the queue.
			const shouldClear =
				viewerRsvpForActive === status ||
				(status === 'going' && viewerRsvpForActive === 'waitlisted');
			if (shouldClear) {
				await clearAnswer(event.id, activeInstance);
			} else {
				if (status === 'going' && needsCoursePick(courses) && !courseChoice) {
					courseError = m('clubEvent.pickCourseFirst');
					return;
				}
				courseError = null;
				await sendAnswer(event.id, activeInstance, status, rsvpCourseId());
			}
			await load({ inPlace: true });
		} catch (e: unknown) {
			void checkStillThere();
			error = errorCopy(e, m, 'clubEvent.rsvpFailed', 'clubEvent.rsvpFailed');
		} finally {
			busy = false;
			answered();
		}
	}

	// The course an RSVP write carries: the viewer's pick, or the only course
	// when there is no choice; undefined leaves the stored course alone.
	function rsvpCourseId(): string | undefined {
		if (courseChoice) return courseChoice;
		if (courses.length === 1) return courses[0].id;
		return undefined;
	}

	// Changing course with an RSVP already on file rewrites it straight away;
	// without one the pick is held for the next RSVP click.
	async function chooseCourse(id: string) {
		courseChoice = id;
		courseChoiceFor = activeInstance;
		courseChoiceFailed = false;
		courseError = null;
		if (!event || !activeInstance || !viewerRsvpForActive || viewerRsvpForActive === 'declined') return;
		busy = true;
		try {
			if (await sendAnswer(event.id, activeInstance, viewerRsvpForActive, id)) {
				showToast(m('clubEvent.courseChanged'), 'success');
			} else {
				await load({ inPlace: true });
			}
		} catch (e: unknown) {
			void checkStillThere();
			error = errorCopy(e, m, 'clubEvent.rsvpFailed', 'clubEvent.rsvpFailed');
		} finally {
			busy = false;
		}
	}

	function courseLabel(c: EventCourse): string {
		return c.distance_m != null ? `${c.name} · ${formatDistance(c.distance_m)}` : c.name;
	}

	async function setAttendance(userId: string, current: EventAttendance | null, value: EventAttendance) {
		if (!event || !activeInstance || markingAttendance || eventGone) return;
		// Toggle off when the host taps the already-set state.
		const next: EventAttendance | null = current === value ? null : value;
		markingAttendance = userId;
		try {
			// Scope the mark to the occurrence currently in view — the attendee has
			// a distinct row per instance_start on a recurring event.
			await markAttendance(event.id, userId, activeInstance, next);
			reads.lands(`attendees ${activeInstance}`, reads.begin());
			attendees = attendees.map((a) => (a.user_id === userId ? { ...a, attendance: next } : a));
		} catch (e: unknown) {
			void checkStillThere();
			showToast(errorCopy(e, m, 'clubEvent.attendanceFailed', 'clubEvent.attendanceFailed'), 'error');
		} finally {
			markingAttendance = null;
		}
	}

	/// Where Stripe sends the buyer back: this page, on the date they paid for.
	function checkoutReturnUrl(instance: string, paid: boolean): string {
		const url = new URL(`/clubs/${slug}/events/${eventId}`, window.location.origin);
		if (paid) url.searchParams.set('paid', '1');
		url.searchParams.set('instance', instance);
		return url.href;
	}

	/// A reload would otherwise announce the same payment again, or wait for one
	/// that has since been refunded.
	function forgetPaymentReturn() {
		const url = new URL(window.location.href);
		url.searchParams.delete('paid');
		history.replaceState(history.state, '', url);
	}

	async function register() {
		if (!event || !activeInstance || !pricing || registering || eventGone) return;
		if (!auth.user) {
			goto(`/login?next=${encodeURIComponent(page.url.pathname)}`);
			return;
		}
		registering = true;
		const instance = activeInstance;
		try {
			const { url } = await startEventCheckout(event.id, activeInstance, pricing, {
				success: checkoutReturnUrl(instance, true),
				cancel: checkoutReturnUrl(instance, false)
			});
			window.location.href = url;
		} catch (e: unknown) {
			void checkStillThere();
			// The refusals only the server can know, arriving after the click:
			// the two the page also renders for itself when it can see them
			// coming, a session the schedule no longer holds (decisions § 1921),
			// plus the host-capability ones, which no retry fixes.
			const code = refusalCode(e);
			const key =
				code === 'event_full'
					? 'clubEvent.registerSoldOut'
					: code === 'sales_closed' || code === 'instance_cancelled'
						? 'clubEvent.registerSalesClosed'
						: code === 'instance_not_found'
							? 'clubEvent.registerSessionNotFound'
							: code === 'already_registered'
								? 'clubEvent.registered'
								: code === 'payment_processing'
									? 'clubEvent.paymentProcessingSlow'
									: code === 'checkout_changed' || code === 'event_not_priced'
										? 'clubEvent.registerTermsChanged'
										: code === 'host_cannot_take_payment' ||
											  code === 'event_has_no_host' ||
											  code === 'stripe_not_configured'
											? 'clubEvent.registerHostUnavailable'
											: null;
			// Told once the new terms are drawn, with the button held until then.
			if (code === 'checkout_changed' || code === 'event_not_priced') {
				readingTerms = true;
				await load({ inPlace: true });
				if (lifetime.aborted) return;
			}
			if (readingTerms && pricingFor === instance && pricing === null) {
				showToast(m('clubEvent.registerNowFree'), 'info');
			} else {
				showToast(
					key ? m(key) : errorCopy(e, m, 'clubEvent.registerFailed', 'clubEvent.registerFailed'),
					'error'
				);
			}
			registering = false;
			readingTerms = false;
		}
	}

	/// Join a paid occurrence's waitlist. A waitlist row on a priced event
	/// needs no order (20270726000002): it is a request to be offered a seat,
	/// and the offer is what Register then claims.
	async function joinWaitlist() {
		if (!event || !activeInstance || waitlistBusy || eventGone) return;
		waitlistBusy = true;
		const answered = ownAnswer.answering();
		try {
			if (needsCoursePick(courses) && !courseChoice) {
				courseError = m('clubEvent.pickCourseFirst');
				return;
			}
			courseError = null;
			if (await sendAnswer(event.id, activeInstance, 'waitlisted', rsvpCourseId())) {
				showToast(m('clubEvent.waitlistJoined'), 'success');
			}
			await load({ inPlace: true });
		} catch (e: unknown) {
			void checkStillThere();
			showToast(errorCopy(e, m, 'clubEvent.rsvpFailed', 'clubEvent.rsvpFailed'), 'error');
		} finally {
			waitlistBusy = false;
			answered();
		}
	}

	async function confirmLeaveWaitlist() {
		if (!event || !activeInstance || waitlistBusy) return;
		waitlistBusy = true;
		const answered = ownAnswer.answering();
		try {
			await clearAnswer(event.id, activeInstance);
			showLeaveWaitlist = false;
			await load({ inPlace: true });
		} catch (e: unknown) {
			void checkStillThere();
			showToast(errorCopy(e, m, 'clubEvent.rsvpFailed', 'clubEvent.rsvpFailed'), 'error');
		} finally {
			waitlistBusy = false;
			answered();
		}
	}

	/// Leave a free place on a date that has a price now. A payment found behind
	/// it after all changes nothing here and goes to the paid cancel.
	async function confirmGiveUpPlace() {
		if (!event || !activeInstance || givingUpPlace) return;
		givingUpPlace = true;
		const answered = ownAnswer.answering();
		try {
			const { id } = event;
			const instance = activeInstance;
			const outcome = await leaveFreePlace(id, instance);
			if (outcome === 'left') placeGivenUp(id, instance);
			showGiveUpPlace = false;
			if (outcome === 'left') showToast(m('clubEvent.placeGivenUp'), 'success');
			await load({ inPlace: true });
			if (outcome === 'paid' && !refundPending) {
				if (viewerHasPaidSlot && !viewerHasFreePlace) showCancelRegistration = true;
				else showToast(m('clubEvent.cancelRegistrationFailed'), 'error');
			}
		} catch (e: unknown) {
			showToast(errorCopy(e, m, 'clubEvent.rsvpFailed', 'clubEvent.rsvpFailed'), 'error');
			void checkStillThere();
		} finally {
			givingUpPlace = false;
			answered();
		}
	}

	/// Reconcile a ?paid=1 redirect. The stripe-events webhook flips the
	/// order to paid + writes the attendee row asynchronously, so poll the
	/// buyer's own order for up to ~5s (the <5s pattern from /settings/upgrade
	/// + paywall.md) before degrading to "processing, refresh shortly". Never
	/// a false-failure toast — the money may already be taken.
	///
	/// Every reload here is in place: the skeleton would take the register box's
	/// live regions with it, and they would come back already holding the text.
	async function pollForPaidOrder() {
		if (!event || !activeInstance) return;
		const { id } = event;
		const instance = activeInstance;
		paymentState = 'processing';
		for (let i = 0; i < 10; i++) {
			const order = await fetchMyOrder(id, instance).catch(() => null);
			if (lifetime.aborted) return;
			// The money arrived and bought no place: the reload says why.
			if (order?.refund_owed_at) {
				paymentState = 'idle';
				forgetPaymentReturn();
				await load({ inPlace: true });
				return;
			}
			if (order?.status === 'paid' && order.seated_at) {
				paymentState = 'confirmed';
				forgetPaymentReturn();
				showToast(m('clubEvent.paymentConfirmed'), 'success');
				await load({ inPlace: true });
				return;
			}
			await new Promise((r) => setTimeout(r, 500));
		}
		paymentState = 'slow';
		// Refresh once more so a late webhook is reflected without a manual reload.
		await load({ inPlace: true });
	}

	/// Buyer self-cancel of their own registration (P2). The events-cancel EF
	/// initiates the refund (paid) or releases the reservation (pending); the
	/// stripe-events webhook flips the status + frees the seat asynchronously,
	/// so we stamp the optimistic refund-pending state by reloading and let the
	/// webhook reconcile the terminal status.
	async function confirmCancelRegistration() {
		if (!event || !activeInstance || cancellingRegistration) return;
		cancellingRegistration = true;
		try {
			const { action } = await cancelEventOrder(event.id, activeInstance);
			showCancelRegistration = false;
			showToast(
				action === 'refund_initiated'
					? m('clubEvent.refundInitiated')
					: m('clubEvent.reservationReleased'),
				'success'
			);
			await load({ inPlace: true });
		} catch (e: unknown) {
			void checkStillThere();
			const code = refusalCode(e);
			const key =
				code === 'policy_no_refund'
					? 'clubEvent.cancelPolicyNoRefund'
					: code === 'refund_policy_unknown'
						? 'clubEvent.cancelPolicyUnknown'
						: code === 'no_cancelable_order'
							? 'clubEvent.cancelNoOrder'
							: code === 'stripe_refund_failed'
								? 'clubEvent.cancelRefundFailed'
								: null;
			showToast(
				key
					? m(key)
					: errorCopy(e, m, 'clubEvent.cancelRegistrationFailed', 'clubEvent.cancelRegistrationFailed'),
				'error'
			);
			if (code === 'no_cancelable_order') {
				showCancelRegistration = false;
				await load({ inPlace: true });
			}
		} finally {
			cancellingRegistration = false;
		}
	}

	function askGiveUpPlace() {
		if (givingUpPlace || eventGone) return;
		showGiveUpPlace = true;
	}

	function askCancelRegistration() {
		if (cancellingRegistration || eventGone) return;
		showCancelRegistration = true;
	}

	function askLeaveWaitlist() {
		if (waitlistBusy || eventGone) return;
		showLeaveWaitlist = true;
	}

	function askRemoveResult() {
		if (eventGone) return;
		showRemoveResultConfirm = true;
	}

	function handleDeleteEvent() {
		if (!event || eventGone) return;
		showDeleteEventConfirm = true;
	}

	async function confirmDeleteEvent() {
		if (!event) return;
		showDeleteEventConfirm = false;
		try {
			await deleteEvent(event.id);
		} catch (e) {
			if (e instanceof Error && e.message === PAID_EVENT_DELETE_REFUSAL) {
				showToast(m('clubEvent.deleteEventHasPayments'), 'error');
				return;
			}
			showToast(
				m('clubHome.deleteEventFailed', { error: errorCopy(e, m, 'clubHome.deleteEventFailed') }),
				'error'
			);
			return;
		}
		goto(`/clubs/${slug}`);
	}

	async function confirmCancelInstance() {
		if (refuseTooLong([cancelReason, CANCEL_REASON_MAX])) return;
		if (!event || !activeInstance || busy) return;
		busy = true;
		try {
			const { refunds } = await cancelEventInstance(event.id, activeInstance, cancelReason || null);
			cancelReason = '';
			if (refunds) reportOccurrenceRefunds(refunds);
			await load();
			showCancelInstance = false;
		} catch (e: unknown) {
			void checkStillThere();
			error = occurrenceCancelError(e);
		} finally {
			busy = false;
		}
	}

	function pressRefundNow(row: OccurrenceRefunds) {
		if (retryingRefundsFor || eventGone) return;
		const n = refundNowAsks(row);
		if (n === null) return retryOccurrenceRefunds(row.instanceStart);
		refundToConfirm = { instanceStart: row.instanceStart, n };
	}

	async function confirmRefundNow() {
		if (!refundToConfirm) return;
		const { instanceStart } = refundToConfirm;
		refundToConfirm = null;
		await retryOccurrenceRefunds(instanceStart);
	}

	const refundDateLabel = (instanceStart: string) =>
		new Date(instanceStart).toLocaleDateString(activeFormatLocale(), {
			weekday: 'short',
			month: 'short',
			day: 'numeric'
		});

	/// Refund what a date that is already off still owes. The server refuses one
	/// that is on: another organiser may have put it back since the page read.
	async function retryOccurrenceRefunds(instanceStart: string) {
		if (!event || retryingRefundsFor) return;
		retryingRefundsFor = instanceStart;
		try {
			const refunds = await refundEventDate(event.id, instanceStart);
			const copy = refundNowCopy(refunds);
			if (copy) {
				const said = m(copy.key, { n: copy.n });
				showToast(withReturnedByHand(said, copy.byHand), copy.ok ? 'success' : 'error');
			}
		} catch (e: unknown) {
			const code = refusalCode(e);
			const key = refundNowRefusalKey(code);
			showToast(errorCopy(e, m, key, key), code === 'date_still_on' ? 'info' : 'error');
		}
		try {
			await load({ inPlace: true });
		} finally {
			retryingRefundsFor = null;
		}
	}

	/// Someone paid back by hand is not being refunded now, so they get their own
	/// sentence after the one about those who are (decisions § 3491).
	function withReturnedByHand(first: string, n: number): string {
		if (n === 0) return first;
		return m('common.sentencePair', {
			first: withoutFinalStop(first),
			second: m('clubEvent.refundsReturnedByHand', { n })
		});
	}

	/// A failed refund is an error toast, never folded into the success one.
	/// `scope` picks the sentence: an occurrence of a series, a one-off event,
	/// or the whole series.
	function reportOccurrenceRefunds(
		refunds: OccurrenceRefundSummary,
		scope: 'occurrence' | 'event' | 'series' = event?.recurrence_freq ? 'occurrence' : 'event'
	) {
		if (refunds.outcome === 'incomplete') {
			const key =
				scope === 'series'
					? 'clubEvent.seriesRefundsIncomplete'
					: scope === 'event'
						? 'clubEvent.eventRefundsIncomplete'
						: 'clubEvent.occurrenceRefundsIncomplete';
			showToast(m(key, { n: refunds.failed }), 'error');
			return;
		}
		const refunded = refunds.initiated + refunds.already_refunded;
		if (refunded > 0) {
			const key =
				scope === 'series'
					? 'clubEvent.seriesRefundsStarted'
					: scope === 'event'
						? 'clubEvent.eventRefundsStarted'
						: 'clubEvent.occurrenceRefundsStarted';
			showToast(withReturnedByHand(m(key, { n: refunded }), refunds.returned_by_hand), 'success');
		} else if (scope === 'series') {
			showToast(withReturnedByHand(m('clubEvent.seriesCancelledToast'), refunds.returned_by_hand), 'success');
		} else if (refunds.returned_by_hand > 0) {
			showToast(m('clubEvent.refundsReturnedByHand', { n: refunds.returned_by_hand }), 'success');
		}
	}

	function occurrenceCancelError(
		e: unknown,
		scope: 'occurrence' | 'event' | 'series' = event?.recurrence_freq ? 'occurrence' : 'event'
	): string {
		const code = refusalCode(e);
		if (code === 'stripe_not_configured') {
			return m(
				scope === 'series'
					? 'clubEvent.seriesCancelNotConfigured'
					: scope === 'event'
						? 'clubEvent.eventCancelNotConfigured'
						: 'clubEvent.occurrenceCancelNotConfigured'
			);
		}
		if (code === 'not_event_organiser') return m('clubEvent.occurrenceCancelNotOrganiser');
		const key =
			scope === 'series'
				? 'clubEvent.cancelSeriesFailed'
				: scope === 'event'
					? 'clubEvent.cancelEventFailed'
					: 'clubEvent.cancelOccurrenceFailed';
		return errorCopy(e, m, key, key);
	}

	async function confirmCancelSeries() {
		if (refuseTooLong([seriesCancelReason, CANCEL_REASON_MAX])) return;
		if (!event || busy) return;
		busy = true;
		try {
			const { refunds } = await cancelEventSeries(event.id, seriesCancelReason || null);
			seriesCancelReason = '';
			reportOccurrenceRefunds(refunds, 'series');
			activeInstance = null;
			await load();
			showCancelSeries = false;
		} catch (e: unknown) {
			void checkStillThere();
			error = occurrenceCancelError(e, 'series');
		} finally {
			busy = false;
		}
	}

	async function reinstateInstance(instanceIso: string | null = activeInstance) {
		if (!event || !instanceIso || busy || eventGone) return;
		busy = true;
		try {
			await reinstateEventInstance(event.id, instanceIso);
			await load({ inPlace: true });
		} catch (e: unknown) {
			void checkStillThere();
			error = errorCopy(e, m, 'clubEvent.reinstateOccurrenceFailed', 'clubEvent.reinstateOccurrenceFailed');
		} finally {
			busy = false;
		}
	}

	async function submitPost(e: Event) {
		e.preventDefault();
		if (!club || !event || !activeInstance || !draftPost.trim() || busy || eventGone) return;
		busy = true;
		try {
			await createClubPost({
				club_id: club.id,
				event_id: event.id,
				event_instance_start: event.recurrence_freq ? activeInstance : null,
				body: draftPost
			});
			draftPost = '';
			await reloadInstance();
		} catch (e: unknown) {
			void checkStillThere();
			error = errorCopy(e, m, 'clubEvent.postUpdateFailed', 'clubEvent.postUpdateFailed');
		} finally {
			busy = false;
		}
	}

	function fmtDate(iso: string): string {
		const d = new Date(iso);
		return d.toLocaleString(activeFormatLocale(), {
			weekday: 'long',
			month: 'long',
			day: 'numeric',
			hour: 'numeric',
			minute: '2-digit'
		});
	}


	function fmtRelative(iso: string): string {
		const diff = Date.now() - new Date(iso).getTime();
		const min = Math.floor(diff / 60_000);
		if (min < 1) return m('clubEvent.justNow');
		if (min < 60) return m('clubEvent.minutesAgo', { n: min });
		const hr = Math.floor(min / 60);
		if (hr < 24) return m('clubEvent.hoursAgo', { n: hr });
		return m('clubEvent.daysAgo', { n: Math.floor(hr / 24) });
	}


</script>

<svelte:head>
	<title>{event?.title ?? m('clubEvent.metaFallback')} — Threkir</title>
	<link rel="canonical" href={canonicalUrl} />
</svelte:head>

{#if loading}
	<div class="page" aria-busy="true" aria-label={m('clubEvent.loadingEvent')}>
		<span class="back-skel" aria-hidden="true">
			<span class="material-symbols">arrow_back</span>
			{m('clubEvent.backToClub')}
		</span>
		<div class="hero skel-hero" aria-hidden="true">
			<div class="skel-hero-text">
				<SkeletonBlock height="0.75rem" width="20%" />
				<SkeletonBlock height="0.75rem" width="60%" />
				<SkeletonBlock height="0.75rem" width="40%" />
				<SkeletonBlock height="0.75rem" width="80%" />
			</div>
			<div class="skel-hero-actions">
				<SkeletonBlock height="2.4rem" radius="var(--radius-md)" />
				<SkeletonBlock height="2.4rem" radius="var(--radius-md)" />
				<SkeletonBlock height="2.4rem" radius="var(--radius-md)" />
			</div>
		</div>
		<div class="skel-card" aria-hidden="true">
			<SkeletonBlock height="0.75rem" width="30%" />
			<SkeletonBlock height="0.75rem" width="80%" />
		</div>
	</div>
	<p class="visually-hidden" role="status">{m('clubEvent.loadingEventStatus')}</p>
{:else if loadError !== null}
	<div class="page">
		<a class="back" href="/clubs/{slug}">
			<span class="material-symbols" aria-hidden="true">arrow_back</span>
			{m('clubEvent.backToClubs')}
		</a>
		<div class="error-banner" role="alert" data-testid="club-event-load-error">
			<span class="material-symbols" aria-hidden="true">error</span>
			<div>
				<strong>{m('clubEvent.loadError')}</strong>
				{#if loadError}<span class="error-detail">{loadError}</span>{/if}
			</div>
			<button class="btn btn-outline" onclick={handsFocus(() => load(), LOADED)} data-testid="club-event-load-retry"
				>{m('clubEvent.retry')}</button
			>
		</div>
	</div>
{:else if !event || !club}
	<div class="page">
		<a class="back" href="/clubs/{slug}">
			<span class="material-symbols" aria-hidden="true">arrow_back</span>
			{m('clubEvent.backToClubs')}
		</a>
		<EmptyState icon="event_busy" title={m('clubEvent.notFoundTitle')} text={m('clubEvent.notFoundBody')}>
			{#snippet actions()}
				<a href="/clubs/{slug}" class="btn btn-primary">{m('clubEvent.backToClub')}</a>
			{/snippet}
		</EmptyState>
	</div>
{:else}
	<div
		class={['page', { 'realtime-ready': realtimeReady, 'event-gone': eventGone }]}
		onclickcapture={holdWrites}
		data-debug-race-status={raceSession?.status ?? 'null'}
		data-debug-race-keys={raceSession ? Object.keys(raceSession).sort().join(',') : 'none'}
		data-debug-is-race-director={String(isRaceDirector)}
	>
		<a class="back" href="/clubs/{slug}" onclick={handleBack}>
			<span class="material-symbols" aria-hidden="true">arrow_back</span>
			{m('clubEvent.backToNamed', { name: club.name })}
		</a>

		<header class={['hero', { past: isPast }]}>
			<div class="hero-body">
				<div class="hero-top">
					<span class="hero-eyebrow">
						{#if event.recurrence_freq}
							{recurrenceLabel}
						{:else if isPast}
							{m('clubEvent.pastEvent')}
						{:else}
							{m('clubEvent.upcomingEvent')}
						{/if}
					</span>
					{#if pageActions.length > 0}
						<ActionMenu
							items={pageActions}
							label={m('clubEvent.pageActions')}
							icon="more_horiz"
							buttonClass="btn btn-outline btn-sm"
							menuOnly
							testid="event-actions"
						/>
					{/if}
				</div>
				<h1>{event.title}</h1>
				<HelpLink route="/clubs/[slug]/events/[id]" />
				{#if event.is_public === false}
					<p class="members-only-badge" data-testid="members-only-badge">
						<span class="material-symbols" aria-hidden="true">lock</span>
						<span>{m('clubEvent.membersOnly')}</span>
					</p>
				{/if}
				{#if !isAthletic && event.discipline}
					<p class="discipline-chip">
						<span class="discipline-eyebrow">{m('clubEvent.disciplineLabel')}</span>
						<span class="discipline-value">{event.discipline}</span>
					</p>
				{/if}
				<p class="hero-tagline">
					<span class="material-symbols" aria-hidden="true">calendar_today</span>
					<span>{fmtDate(activeInstance ?? event.starts_at)}</span>
					{#if event.duration_min}
						<span class="dot-sep" aria-hidden="true">·</span>
						<span>{event.duration_min} min</span>
					{/if}
					{#if event.meet_label}
						<span class="dot-sep" aria-hidden="true">·</span>
						<span class="meet-inline">
							<span class="material-symbols" aria-hidden="true">place</span>
							{event.meet_label}
						</span>
					{/if}
				</p>
				{#if event.description}
					<p class="desc">{event.description}</p>
				{/if}

				<div class="metrics">
					{#if isAthletic && event.distance_m != null}
						<div class="metric">
							<span class="label">{m('clubEvent.distanceLabel')}</span>
							<span class="value">{formatDistance(event.distance_m)}</span>
						</div>
					{/if}
					{#if isAthletic && event.pace_target_sec}
						<div class="metric">
							<span class="label">{m('clubEvent.targetPaceLabel')}</span>
							<span class="value">{fmtPace(event.pace_target_sec)}</span>
						</div>
					{/if}
					<div class="metric">
						<span class="label">{rsvpStatusLabel('going')}</span>
						<span class="value" data-testid="club-event-going-count">
							{goingCount ?? '—'}{event.capacity ? ` / ${event.capacity}` : ''}
						</span>
						{#if rsvpCounts.waitlisted > 0}
							<span class="waitlist-note">{m('clubEvent.waitlistNote', { n: rsvpCounts.waitlisted })}</span>
						{/if}
					</div>
				</div>

				{#if isAthletic && route}
					<a class="route-chip" href="/routes/{route.id}">
						<span class="material-symbols" aria-hidden="true">route</span>
						{route.name}
						<span class="muted">— {formatDistance(route.distance_m)}</span>
					</a>
				{/if}

				{#if isAthletic && courseLines.some((r) => courseGate(r, 'start') || courseGate(r, 'finish'))}
					<section class="course-lines" data-testid="event-course-lines" aria-labelledby="course-lines-title">
						<div class="course-lines-head">
							<h3 id="course-lines-title">{m('courseLines.displayTitle')}</h3>
							{#if courses.length > 1}
								<label class="course-lines-pick">
									<span class="visually-hidden">{m('courseLines.pickCourse')}</span>
									<select
										value={linesCourse?.id ?? ''}
										onchange={(e) => (linesCourseId = e.currentTarget.value)}
										data-testid="event-course-lines-course"
									>
										{#each courses as c (c.id)}
											<option value={c.id}>{c.name}</option>
										{/each}
									</select>
								</label>
							{/if}
						</div>
						{#if linesGates.length > 0}
							<CourseLinesMap
								gates={linesGates}
								label={m('courseLines.mapLabel', { name: linesCourse?.name ?? '' })}
								testid="event-course-lines-map"
							/>
						{:else}
							<p class="muted">{m('courseLines.noLinesForCourse')}</p>
						{/if}
						<p class="muted small">
							{linesFrozen ? m('courseLines.frozenNote') : m('courseLines.legend')}
						</p>
					</section>
				{/if}

				{#if meetPoint}
					<EventMeetPoint lat={meetPoint.lat} lng={meetPoint.lng} label={event.meet_label} />
				{/if}
			</div>
			<div class="hero-side">
				{#if eventGone}
					<div class="error-banner instance-error" role="alert" data-testid="event-gone">
						<span class="material-symbols" aria-hidden="true">event_busy</span>
						<div>{m('clubEvent.eventGone')}</div>
						<button
							class="btn btn-outline"
							onclick={handsFocus(checkGoneAgain, '#main-content h1')}
							data-testid="event-gone-retry">{m('clubEvent.retry')}</button
						>
					</div>
				{/if}
				{#if unread.count}
					<div class="error-banner instance-error" role="alert" data-testid="club-event-going-unread">
						<span class="material-symbols" aria-hidden="true">error</span>
						<div>{m('clubHome.goingUnread')}</div>
						<button
							class="btn btn-outline"
							onclick={handsFocus(() => load({ inPlace: true }), ['[data-testid="club-event-going-unread"] button', '#main-content h1'])}
							>{m('clubEvent.retry')}</button
						>
					</div>
				{/if}
				{#if unread.calledOff && !isPast}
					<div class="error-banner instance-error" role="alert" data-testid="club-event-cancellations-unread">
						<span class="material-symbols" aria-hidden="true">error</span>
						<div>{m('clubHome.cancellationsUnread')}</div>
						<button
							class="btn btn-outline"
							onclick={handsFocus(() => load({ inPlace: true }), ['[data-testid="club-event-cancellations-unread"] button', '#main-content h1'])}
							>{m('clubEvent.retry')}</button
						>
					</div>
				{/if}
				{#if instanceError !== null || detailsError !== null || changeUnread !== null}
					<div class="error-banner instance-error" role="alert" data-testid="club-event-instance-error">
						<span class="material-symbols" aria-hidden="true">error</span>
						<div>
							<strong>{m('clubEvent.instanceLoadError')}</strong>
							{#if instanceError || detailsError || changeUnread}<span class="error-detail">{instanceError || detailsError || changeUnread?.copy}</span>{/if}
						</div>
						<button
							class="btn btn-outline"
							onclick={handsFocus(reloadInstance)}
							data-testid="club-event-instance-retry">{m('clubEvent.retry')}</button
						>
					</div>
				{/if}
				{#if refundFailed}
					<div class="refund-failed-banner" role="alert" data-testid="refund-failed-banner">
						<span class="material-symbols" aria-hidden="true">credit_card_off</span>
						<div>
							<strong>{m('clubEvent.refundFailedTitle')}</strong>
							<p>{m('clubEvent.refundFailedBody')}</p>
							<p>{m('clubEvent.refundFailedNext')}</p>
							<a class="btn btn-outline" href="mailto:billing@threkir.com">
								{m('clubEvent.refundFailedContact')}
							</a>
						</div>
					</div>
				{/if}
				{#snippet refundPolicyLine()}
					{#if shownRefundPolicy !== null}
						<p class="register-refund-policy" data-testid="register-refund-policy">
							{shownRefundPolicy === 'full_until_start'
								? m('clubEvent.refundPolicyFullUntilStart')
								: shownRefundPolicy === 'full_until_24h'
									? m('clubEvent.refundPolicyFullUntil24h')
									: m('clubEvent.refundPolicyNoRefund')}
						</p>
					{/if}
				{/snippet}
				{#snippet registeredLine()}
					<div class="register-status registered">
						<span class="material-symbols" aria-hidden="true">check_circle</span>
						{m('clubEvent.registered')}
					</div>
				{/snippet}
				{#snippet refundPendingLine()}
					<p class="register-status processing">
						<span class="material-symbols" aria-hidden="true">hourglass_top</span>
						{m('clubEvent.refundPending')}
					</p>
				{/snippet}
				<div class="live-region" role="status">
					{#if returnedPayment && pricingKnown && !refundFailed}
						<div class="cancelled-banner" data-testid="returned-payment">
							<span class="material-symbols" aria-hidden="true">payments</span>
							<div>{m(RETURNED_COPY[returnedPayment.reason] ?? 'clubEvent.returnedCalledOff', {
								price: formatPrice(fromMinorUnits(returnedPayment.amount_cents, returnedPayment.currency), {
									currency: returnedPayment.currency.toUpperCase()
								})
							})}</div>
						</div>
					{/if}
				</div>
				<div class="live-region" role="status">
					{#if seriesCancelled && !activeException}
						<div class="cancelled-banner" data-testid="series-cancelled">
							<span class="material-symbols" aria-hidden="true">event_busy</span>
							<div>
								<strong>{m('clubEvent.seriesWasCancelled')}</strong>
							</div>
						</div>
					{/if}
				</div>
				<div class="live-region" role="status">
					{#if activeException}
						<div class="cancelled-banner">
							<span class="material-symbols" aria-hidden="true">event_busy</span>
							<div>
								<strong>
									{event.recurrence_freq
										? m('clubEvent.occurrenceCancelled')
										: m('clubEvent.eventCancelled')}
								</strong>
								{#if activeException.reason}
									<span class="cancel-reason">{activeException.reason}</span>
								{/if}
							</div>
						</div>
					{/if}
				</div>
				{#if activeException}
					{#if isEventOrganiser}
						<button
							type="button"
							class="btn-ghost"
							onclick={handsFocus(() => reinstateInstance(), LOADED)}
							aria-disabled={busy || eventGone}
						>
							<span class="material-symbols" aria-hidden="true">event_available</span>
							{event.recurrence_freq
								? m('clubEvent.reinstateOccurrence')
								: m('clubEvent.reinstateEvent')}
						</button>
					{/if}
				{:else if !isPast && pricing && pricingKnown}
					<div class="register-box" data-testid="register-box">
						<div class="register-price">
							<span class="register-price-label">{m('clubEvent.priceLabel')}</span>
							<span class="register-price-amount">{priceFormatted}</span>
						</div>
						{@render refundPolicyLine()}
						<div class="live-region" role="status">
							{#if paymentState === 'processing'}
								<p class="register-status processing">
									<span class="material-symbols" aria-hidden="true">hourglass_top</span>
									{m('clubEvent.paymentProcessing')}
								</p>
							{:else if paymentState === 'slow'}
								<p class="register-status processing">
									<span class="material-symbols" aria-hidden="true">schedule</span>
									{m('clubEvent.paymentProcessingSlow')}
								</p>
							{/if}
						</div>
						<div class="live-region" role="status">
							{#if !auth.user || regState === 'unknown'}
								<!-- Told below. -->
							{:else if regState === 'already_registered' && viewerHasFreePlace}
								<div class="register-status registered" data-testid="free-place">
									<span class="material-symbols" aria-hidden="true">check_circle</span>
									{rsvpStatusLabel('going')}
								</div>
							{:else if regState === 'already_registered'}
								{@render registeredLine()}
							{:else if offerState.kind === 'offered'}
								<div class="register-status offered" data-testid="waitlist-offer">
									<span class="material-symbols" aria-hidden="true">hourglass_top</span>
									{m('clubEvent.waitlistOfferHeld', { time: fmtDate(offerState.deadline) })}
								</div>
							{:else if regState === 'sold_out'}
								<div class="register-status closed">
									<span class="material-symbols" aria-hidden="true">block</span>
									{m('clubEvent.registerSoldOut')}
								</div>
							{:else if regState === 'sales_closed'}
								<div class="register-status closed">
									<span class="material-symbols" aria-hidden="true">lock_clock</span>
									{m('clubEvent.registerSalesClosed')}
								</div>
							{/if}
						</div>
						<div class="live-region" role="status">
							{#if auth.user && regState === 'already_registered' && !viewerHasFreePlace && refundPending}
								{@render refundPendingLine()}
							{:else if auth.user && regState === 'sold_out' && offerState.kind === 'waiting'}
								<p class="register-status processing" data-testid="waitlist-waiting">
									<span class="material-symbols" aria-hidden="true">schedule</span>
									{m('clubEvent.waitlistJoined')}
								</p>
							{/if}
						</div>
						{#if !auth.user}
							<a class="btn {racePrimary ? 'btn-outline' : 'btn-primary'} register-cta" href={`/login?next=${encodeURIComponent(page.url.pathname)}`}>
								{m('clubEvent.registerSignInFirst')}
							</a>
						{:else if regState === 'unknown'}
							<div class="register-status closed" role="alert" data-testid="register-unknown">
								<span class="material-symbols" aria-hidden="true">error</span>
								{m('clubEvent.registrationUnknown')}
							</div>
							<button
								type="button"
								class="btn btn-outline register-cta"
								onclick={handsFocus(reloadInstance, ['[data-testid="register-cta"]', '#main-content h1'])}
								data-testid="register-unknown-retry"
							>
								{m('clubEvent.retry')}
							</button>
						{:else if regState === 'already_registered'}
							<!-- Said in the live region above. -->
						{:else if offerState.kind === 'offered'}
							<button
								type="button"
								class="btn {racePrimary ? 'btn-outline' : 'btn-primary'} register-cta"
								onclick={handsFocus(register, REGISTRATION)}
								aria-disabled={registering || eventGone}
								data-testid="claim-cta"
							>
								{registering
									? registeringLabel
									: m('clubEvent.claimForPrice', { price: priceFormatted })}
							</button>
						{:else if regState === 'sold_out'}
							{#if offerState.kind === 'waiting'}
								<!-- Said in the live region above. -->
							{:else if offerState.kind === 'none' && salesOpen}
								<button
									type="button"
									class="btn btn-outline register-cta"
									onclick={handsFocus(joinWaitlist, REGISTRATION)}
									aria-disabled={waitlistBusy || eventGone}
									data-testid="join-waitlist"
								>
									{m('clubEvent.joinWaitlist')}
								</button>
							{/if}
						{:else if regState === 'sales_closed'}
							<!-- Said in the live region above. -->
						{:else}
							<button
								type="button"
								class="btn {racePrimary ? 'btn-outline' : 'btn-primary'} register-cta"
								onclick={handsFocus(register, REGISTRATION)}
								aria-disabled={registering || eventGone}
								data-testid="register-cta"
							>
								{registering
									? registeringLabel
									: m('clubEvent.registerForPrice', { price: priceFormatted })}
							</button>
						{/if}
					</div>
				{:else if !isPast && pricingKnown && viewerHasPaidSlot}
					<div class="register-box" data-testid="register-box">
						{@render refundPolicyLine()}
						<!-- What this box is for, not a change in it, so no live region. -->
						{@render registeredLine()}
						<div class="live-region" role="status">
							{#if refundPending}{@render refundPendingLine()}{/if}
						</div>
					</div>
				{:else if !isPast && auth.user && pricingKnown}
					{#if courses.length > 1}
						<label class="course-pick">
							<span>{m('clubEvent.yourCourse')}</span>
							<select
								value={courseChoice}
								onchange={(e) => {
									if (busy || eventGone) e.currentTarget.value = courseChoice;
									else void chooseCourse(e.currentTarget.value);
								}}
								aria-busy={busy}
								data-testid="rsvp-course-select"
								aria-describedby={courseError ? 'rsvp-course-error' : undefined}
							>
								<option value="" disabled>{courseChoiceFailed ? m('clubEvent.courseChoiceLoadFailed') : m('clubEvent.pickCourse')}</option>
								{#each courses as c (c.id)}
									<option value={c.id}>{courseLabel(c)}</option>
								{/each}
							</select>
						</label>
						{#if courseError}
							<p class="course-error" id="rsvp-course-error" role="alert">{courseError}</p>
						{/if}
					{/if}
					<div
						class="rsvp-tri"
						role="group"
						aria-label={m('clubEvent.yourRsvp')}
					>
						<button
							type="button"
							class={[
								'rsvp-opt rsvp-going',
								{
									active: viewerRsvpForActive === 'going' || viewerRsvpForActive === 'waitlisted',
								},
							]}
							aria-pressed={viewerRsvpForActive === 'going' || viewerRsvpForActive === 'waitlisted'}
							aria-label={viewerRsvpForActive === 'going'
								? rsvpStatusLabel('going')
								: viewerRsvpForActive === 'waitlisted'
									? rsvpStatusLabel('waitlisted')
									: m('clubEvent.imIn')}
							onclick={handsFocus(() => rsvp('going'), LOADED)}
							aria-disabled={busy || eventGone}
						>
							<span class="material-symbols" aria-hidden="true">
								{viewerRsvpForActive === 'going'
									? 'check_circle'
									: viewerRsvpForActive === 'waitlisted'
										? 'hourglass_top'
										: 'directions_run'}
							</span>
							<span class="rsvp-label">
								{viewerRsvpForActive === 'going'
									? rsvpStatusLabel('going')
									: viewerRsvpForActive === 'waitlisted'
										? rsvpStatusLabel('waitlisted')
										: m('clubEvent.imIn')}
							</span>
							<span class="rsvp-count" aria-hidden="true">{rsvpCounts.going}</span>
						</button>
						<button
							type="button"
							class={[
								'rsvp-opt rsvp-maybe',
								{ active: viewerRsvpForActive === 'maybe' },
							]}
							aria-pressed={viewerRsvpForActive === 'maybe'}
							aria-label={rsvpStatusLabel('maybe')}
							onclick={handsFocus(() => rsvp('maybe'), LOADED)}
							aria-disabled={busy || eventGone}
						>
							<span class="material-symbols" aria-hidden="true">help_outline</span>
							<span class="rsvp-label">{rsvpStatusLabel('maybe')}</span>
							<span class="rsvp-count" aria-hidden="true">{rsvpCounts.maybe}</span>
						</button>
						<button
							type="button"
							class={[
								'rsvp-opt rsvp-declined',
								{ active: viewerRsvpForActive === 'declined' },
							]}
							aria-pressed={viewerRsvpForActive === 'declined'}
							aria-label={m('clubEvent.cantMakeIt')}
							onclick={handsFocus(() => rsvp('declined'), LOADED)}
							aria-disabled={busy || eventGone}
						>
							<span class="material-symbols" aria-hidden="true">close</span>
							<span class="rsvp-label">{m('clubEvent.cantMakeIt')}</span>
							<span class="rsvp-count" aria-hidden="true">{rsvpCounts.declined}</span>
						</button>
					</div>
				{/if}
			</div>
		</header>

		{#if error}
			<p class="error">{error}</p>
		{/if}

		{#if event.recurrence_freq && liveInstances.length > 1}
			<section class="instance-picker">
				<span class="label">{m('clubEvent.pickOccurrence')}</span>
				<div class="instance-chips">
					{#each visibleInstances as iso}
						<button
							class={[
								'instance-chip',
								{ active: activeInstance === iso.toISOString() },
							]}
							onclick={() => pickInstance(iso.toISOString())}
						>
							{iso.toLocaleDateString(activeFormatLocale(), {
								weekday: 'short',
								month: 'short',
								day: 'numeric'
							})}
						</button>
					{/each}
				</div>
				{#if liveInstances.length > INSTANCE_PREVIEW_COUNT}
					<button
						type="button"
						class="instance-toggle"
						onclick={() => (showAllInstances = !showAllInstances)}
						aria-expanded={showAllInstances}
					>
						{showAllInstances
							? m('clubEvent.showFewer')
							: m('clubEvent.showAllUpcoming', { n: liveInstances.length })}
					</button>
				{/if}
			</section>
		{/if}

		{#if isEventOrganiser && occurrenceRefunds.length > 0}
			<section class="cancelled-list" data-testid="occurrence-refunds">
				<span class="label">{m('clubEvent.occurrenceRefundsTitle')}</span>
				<ul>
					{#each occurrenceRefunds as row (row.instanceStart)}
						<li
							class={[
								'occurrence-refunds',
								{ owed: row.state.owed + row.state.dropped > 0 },
							]}
							data-refunds={row.instanceStart}
							role={row.state.owed + row.state.dropped > 0 ? 'alert' : 'status'}
						>
							<span class="cancelled-date">
								{refundDateLabel(row.instanceStart)}
							</span>
							{#if row.state.owed > 0}
								<p>{m('clubEvent.occurrenceRefundsOwed', { n: row.state.owed })}</p>
							{/if}
							{#if row.state.second > 0}
								<p>{m('clubEvent.occurrenceRefundsSecond', { n: row.state.second })}</p>
							{/if}
							{#if row.state.inFlight > 0}
								<p>{m('clubEvent.occurrenceRefundsInFlight', { n: row.state.inFlight })}</p>
							{/if}
							{#if row.state.returned > 0}
								<p>{m('clubEvent.occurrenceRefundsReturned', { n: row.state.returned })}</p>
							{/if}
							{#if row.state.dropped > 0}
								<p>{m('clubEvent.occurrenceRefundsDropped', { n: row.state.dropped })}</p>
							{/if}
							{#if row.state.settled > 0}
								<p>{m('clubEvent.occurrenceRefundsSettled', { n: row.state.settled })}</p>
							{/if}
							{#if row.state.done > 0}
								<p>{m('clubEvent.occurrenceRefundsDone', { n: row.state.done })}</p>
							{/if}
							{#if row.state.second > 0 || (row.state.owed > 0 && !row.cancelled)}
								<p>{m('clubEvent.occurrenceRefundsAuto')}</p>
							{/if}
							{#if canRefundNow(row)}
								<button
									type="button"
									class="btn btn-outline btn-sm"
									onclick={handsFocus(() => pressRefundNow(row), [`[data-refunds="${row.instanceStart}"]`, ...LOADED])}
									aria-disabled={retryingRefundsFor !== null || eventGone}
									data-testid="occurrence-refunds-retry"
								>
									{retryingRefundsFor === row.instanceStart
										? m('clubEvent.occurrenceRefundsRetrying')
										: m('clubEvent.occurrenceRefundsRetry')}
								</button>
							{/if}
						</li>
					{/each}
				</ul>
			</section>
		{/if}

		{#if isEventOrganiser && cancelledUpcoming.length > 0}
			<section class="cancelled-list" data-testid="cancelled-occurrences">
				<span class="label">{m('clubEvent.cancelledOccurrences')}</span>
				<ul>
					{#each cancelledUpcoming as row (row.iso)}
						<li>
							<span class="cancelled-date">
								{new Date(row.iso).toLocaleDateString(activeFormatLocale(), {
									weekday: 'short',
									month: 'short',
									day: 'numeric'
								})}
							</span>
							{#if row.reason}
								<span class="cancel-reason">{row.reason}</span>
							{/if}
							<button
								type="button"
								class="btn-ghost"
								onclick={handsFocusToNext(() => reinstateInstance(row.iso), '[data-testid="cancelled-occurrences"] button', LOADED)}
								aria-disabled={busy || eventGone}
							>
								<span class="material-symbols" aria-hidden="true">event_available</span>
								{m('clubEvent.reinstateOccurrence')}
							</button>
						</li>
					{/each}
				</ul>
			</section>
		{/if}

		{#if isMember}
			<section class="card">
				<h3>{m('clubEvent.postUpdateTitle')}</h3>
				<p class="sub">{m('clubEvent.postUpdateSub')}</p>
				<form class="post-form" onsubmit={submitPost}>
					<textarea
						bind:value={draftPost}
						placeholder={m('clubEvent.postUpdatePlaceholder')}
						rows="3"
						{@attach charLimit(lengthLimit('club_posts.body'), () => draftPost)}
					></textarea>
					<button class="btn btn-secondary" type="submit" aria-disabled={busy || !draftPost.trim() || eventGone} data-testid="event-post-submit">
						{m('clubEvent.postUpdateButton')}
					</button>
				</form>
			</section>
		{/if}

		{#if eventPosts.length > 0}
			<section class="card">
				<h3>{m('clubEvent.updatesTitle')}</h3>
				<div class="feed">
					{#each eventPosts as p (p.id)}
						<article class="post">
							<div class="post-author">
								<Avatar url={p.author_avatar_url} name={shownName(p.author_display_name, p.author_id)} size="2rem" font="0.85rem" bg="seed" seedHue={hashHue(p.author_id)} />
								<div>
									<strong>{shownName(p.author_display_name, p.author_id)}</strong>
									<span class="when">{fmtRelative(p.created_at ?? new Date().toISOString())}</span>
								</div>
							</div>
							<p class="post-body">{p.body}</p>
						</article>
					{/each}
				</div>
			</section>
		{/if}

		{#if isAthletic}
		{#if raceStale && raceKnown && (raceSession || isRaceDirector || raceMode !== 'host_go')}
			<div class="error-banner" role="alert" data-testid="race-stale">
				<span class="material-symbols" aria-hidden="true">error</span>
				<div>{m('clubEvent.instanceLoadError')}</div>
			</div>
		{/if}
		{#if !raceKnown}
			<!-- Not read for this date; the banner at the top says so. -->
		{:else if raceMode !== 'host_go' && activeInstance}
			<RaceStartModePanel
				eventId={event.id}
				instanceStart={activeInstance}
				mode={raceMode}
				timezone={event.timezone ?? null}
				session={raceSession}
				isDirector={isRaceDirector}
				going={viewerRsvpForActive === 'going'}
				calledOff={activeException !== null || !cancellationsKnown}
				courseCount={courses.length}
				courseChosen={!!courseChoice}
				busy={raceBusy || busy || eventGone}
				onsession={(row) => {
					raceSession = row;
					raceStale = false;
					broadcastRaceStateChanged();
				}}
				onarm={() => handleArm()}
				oncancel={() => handleEnd('cancelled')}
				onend={() => handleEnd('finished')}
				onjoin={() => rsvp('going')}
			/>
		{:else if isRaceDirector}
			<section class="card race-panel">
				<div class="results-head">
					<h3 id="race-control-title">{m('clubEvent.raceControlTitle')}</h3>
					<a class="btn-link" href={`/live/event/${event.id}/${encodeURIComponent(activeInstance ?? '')}`} target="_blank" rel="noopener">
						{m('clubEvent.spectatorView')}
						<span class="material-symbols external-mark" aria-hidden="true">arrow_outward</span>
					</a>
				</div>
				{#if !raceSession || raceSession.status === 'finished' || raceSession.status === 'cancelled'}
					<p class="muted">
						{raceSession?.status === 'finished'
							? m('clubEvent.raceFinishedHint')
							: raceSession?.status === 'cancelled'
							? m('clubEvent.racePreviousCancelled')
							: m('clubEvent.raceArmHint')}
					</p>
					{#if raceSession?.status !== 'finished'}
					<label class="auto-approve">
						<input type="checkbox" bind:checked={autoApproveOnArm} />
						<span>{m('clubEvent.autoApproveResults')}</span>
					</label>
					<button type="button" class="btn {racePrimary === 'arm' ? 'btn-primary' : 'btn-secondary'} btn-sm" onclick={handsFocus(() => handleArm(), RACE_PANEL)} aria-disabled={raceBusy || eventGone} data-testid="race-arm">
						{m('clubEvent.armRace')}
					</button>
					{/if}
				{:else if raceSession.status === 'armed'}
					<p class="race-state armed">
						<span class="dot armed-dot"></span>
						<strong>{m('clubEvent.armedLabel')}</strong> {m('clubEvent.armedHint')}
					</p>
					<div class="race-actions">
						<button type="button" class="btn {racePrimary === 'go' ? 'btn-primary' : 'btn-outline'} btn-sm race-go" onclick={handsFocus(handleStart, RACE_PANEL)} aria-disabled={raceBusy || eventGone} data-testid="race-go">
							{m('clubEvent.go')}
						</button>
						<button type="button" class="btn-link" onclick={() => handleEnd('cancelled')} aria-disabled={raceBusy || eventGone}>
							{m('clubEvent.cancel')}
						</button>
					</div>
				{:else if raceSession.status === 'running'}
					<p class="race-state running">
						<span class="dot running-dot"></span>
						<strong>{m('clubEvent.runningLabel')}</strong> {m('clubEvent.runningElapsed', { time: formatDuration(raceElapsedS) })}
					</p>
					<div class="race-actions">
						<button type="button" class="btn btn-danger" onclick={() => handleEnd('finished')} aria-disabled={raceBusy || eventGone}>
							{m('clubEvent.endRace')}
						</button>
					</div>
				{/if}
			</section>
		{:else if raceSession && (raceSession.status === 'armed' || raceSession.status === 'running')}
			<section class="card race-banner">
				{#if raceSession.status === 'armed'}
					<p><span class="dot armed-dot"></span><strong>{m('clubEvent.raceArmedLabel')}</strong> {m('clubEvent.raceArmedHint')}</p>
				{:else}
					<p><span class="dot running-dot"></span><strong>{m('clubEvent.raceRunningLabel')}</strong> {m('clubEvent.raceRunningHint', { time: formatDuration(raceElapsedS) })}</p>
				{/if}
			</section>
		{/if}

		{#if isRaceDirector}
			<CheckpointManager eventId={event.id} held={eventGone} />
			<section class="card checkpoint-board-link">
				<div class="results-head">
					<div>
						<h3>{m('checkpoint.boardTitle')}</h3>
						<p class="sub">{m('checkpoint.boardSub')}</p>
					</div>
					<a
						class="btn btn-outline btn-sm"
						href={`/clubs/${slug}/events/${event.id}/board?instance=${encodeURIComponent(activeInstance ?? event.starts_at)}`}
						aria-disabled={eventGone || undefined}
						data-testid="open-board"
					>
						{m('checkpoint.boardOpen')}
					</a>
				</div>
			</section>
		{/if}

		<section class="card">
			<div class="results-head">
				<h3 id="event-results-title">{m('clubEvent.resultsTitle', { n: results.length })}</h3>
				<div class="results-actions">
					{#if isEventOrganiser}
						<button type="button" class="btn-link" onclick={openImport} aria-disabled={eventGone} id="event-import-results">{m('clubEvent.importResultsCsv')}</button>
						{#if results.length > 0}
							<button type="button" class="btn-link" onclick={exportResultsCsv}>{m('clubEvent.downloadResultsCsv')}</button>
						{/if}
					{/if}
					{#if myUserId}
						{#if hasMyResult}
							<button type="button" class="btn-link" onclick={handsFocus(askRemoveResult, MY_RESULT)} aria-disabled={eventGone}>{m('clubEvent.removeMine')}</button>
						{:else}
							<button type="button" class="btn btn-outline btn-sm" onclick={openResultPicker} aria-disabled={submitting || eventGone} data-testid="event-submit-my-time">
								{submitting ? m('clubEvent.submitting') : m('clubEvent.submitMyTime')}
							</button>
						{/if}
					{/if}
				</div>
			</div>
			{#if resultsStale || resultsPollEnded}
				<div class="results-stale" role={resultsStale ? 'alert' : 'status'} data-testid="event-results-stale">
					<span
						>{!resultsPollEnded
							? m('clubEvent.resultsLoadFailed')
							: resultsStale
								? m('common.sentencePair', {
										first: withoutFinalStop(m('clubEvent.resultsLoadFailed')),
										second: m('clubEvent.resultsCheckEnded')
									})
								: m('clubEvent.resultsCheckEnded')}</span
					>
					<button type="button" class="btn-link" onclick={handsFocus(checkResultsAgain, ['[data-testid="event-results-stale"] button', '#event-results-title'])}>{m('clubEvent.retry')}</button>
				</div>
			{/if}
			{#if results.length === 0}
				{#if !resultsStale}
					<p class="muted">{resultsFailed ? m('clubEvent.resultsLoadFailed') : m('clubEvent.noResultsYet')}</p>
				{/if}
			{:else}
				<LongList
					groups={resultBoards}
					label={m('clubEvent.resultsTitle', { n: results.length })}
					searchLabel={m('socialPeople.searchAriaLabel')}
					keyOf={rowKey}
					textOf={resultName}
					isPinned={keepsRow}
					testid="event-results"
				>
				{#snippet group(board, rows, tools)}
				{#if resultBoards.length > 1}
					<h4 class="course-board-title" data-testid="course-board-title">
						{board.course ? courseLabel(board.course) : m('clubEvent.noCourseBoard')}
					</h4>
				{/if}
				{#if board.items.length === 0}
					<p class="muted">{m('clubEvent.noCourseResultsYet')}</p>
				{:else}
				<ol class="results" data-testid="course-board">
					{#each rows as { item: r, index, held } (rowKey(r))}
						<li
							class={[
								'result',
								{
									me: r.user_id !== null && r.user_id === myUserId,
									pending: !r.organiser_approved,
									held,
								},
							]}
							data-result={r.id}
							{@attach tools.track(rowKey(r))}
							aria-posinset={index + 1}
							aria-setsize={board.items.length}
						>
							<span class="rank">{r.organiser_approved ? (r.rank ?? '—') : '…'}</span>
							<Avatar url={r.avatar_url} name={r.display_name} size="2rem" font="0.85rem" bg="seed" seedHue={hashHue(rowKey(r))} />
							<div class="res-info">
								<strong>{resultName(r)}</strong>
								{#if r.user_id !== null && r.user_id === myUserId}<span class="you">{m('clubEvent.youTag')}</span>{/if}
								{#if !r.organiser_approved}<span class="pending-tag">{m('clubEvent.pendingTag')}</span>{/if}
								{#if r.finisher_status !== 'finished'}
									<span class="dnf-tag">{r.finisher_status.toUpperCase()}</span>
								{/if}
								{#if finishMethodBadge(r.finish_method) === 'manual'}
									<span class="method-tag" data-testid="finish-method-badge">{m('clubEvent.finishManual')}</span>
								{:else if finishMethodBadge(r.finish_method) === 'host'}
									<span class="method-tag host" data-testid="finish-method-badge">{m('clubEvent.finishHostEdited')}</span>
								{/if}
							</div>
							{#if r.finisher_status === 'finished'}
								<span class="time">
									{formatDuration(r.duration_s)}
									{#if timeSplit(r)}<small class="time-split muted">{timeSplit(r)}</small>{/if}
								</span>
								<span class="dist muted">{formatDistance(r.distance_m)}</span>
							{/if}
							<div class="res-actions">
								{#if r.finisher_status === 'finished' && r.organiser_approved}
									<button
										type="button"
										class="btn-link cert"
										title={m('clubEvent.downloadCertificate')}
										aria-disabled={certBusy !== null}
										onclick={() => downloadCertificate(r)}
									>
										{certBusy === rowKey(r) ? '…' : m('clubEvent.certificate')}
									</button>
								{/if}
								{#if isRaceDirector && r.user_id !== null && !r.organiser_approved}
									<button type="button" class="btn-link approve" aria-disabled={resultActionBusy !== null || eventGone} onclick={handsFocus(() => handleApprove(r.id, r.user_id!, true), resultRow(r.id))}>{m('clubEvent.approve')}</button>
								{:else if isRaceDirector && r.user_id !== null && r.organiser_approved && r.user_id !== myUserId}
									<button type="button" class="btn-link reject" aria-disabled={resultActionBusy !== null || eventGone} onclick={handsFocus(() => handleApprove(r.id, r.user_id!, false), resultRow(r.id))}>{m('clubEvent.unverify')}</button>
								{:else if isRaceDirector && r.user_id === null && !r.organiser_approved}
									<button type="button" class="btn-link approve" aria-disabled={resultActionBusy !== null || eventGone} onclick={handsFocus(() => handleApproveById(r.id, true), resultRow(r.id))}>{m('clubEvent.approve')}</button>
								{:else if isRaceDirector && r.user_id === null && r.organiser_approved}
									<button type="button" class="btn-link reject" aria-disabled={resultActionBusy !== null || eventGone} onclick={handsFocus(() => handleApproveById(r.id, false), resultRow(r.id))}>{m('clubEvent.unverify')}</button>
								{/if}
								{#if isRaceDirector || (isEventOrganiser && r.user_id === null)}
									<button
										type="button"
										class="btn-link edit-result"
										aria-disabled={editBusy || eventGone}
										onclick={() => openEditResult(r)}
										data-testid="edit-result"
									>{m('clubEvent.editResult')}</button>
								{/if}
								{#if myUserId && r.user_id === null && !hasMyResult}
									{#if myClaims.get(r.id) === 'pending'}
										<span class="claim-pending">{m('clubEvent.claimPending')}</span>
									{:else}
										<button type="button" class="btn-link claim" aria-disabled={resultActionBusy !== null || eventGone} onclick={handsFocus(() => claimResult(r.id), resultRow(r.id))}>{m('clubEvent.thisIsMe')}</button>
									{/if}
								{/if}
							</div>
						</li>
					{/each}
				</ol>
				{/if}
				{/snippet}
				</LongList>
			{/if}

			{#if editingResult}
				<div class="picker edit-result-panel" data-testid="edit-result-panel">
					<h4>{m('clubEvent.editResultTitle', { name: editingResult.display_name ?? m('clubEvent.runnerFallback') })}</h4>
					<p class="muted">{m('clubEvent.editResultHelp')}</p>
					<div class="edit-result-fields">
						<label>
							<span>{m('clubEvent.editResultTime')}</span>
							<input
								type="text"
								inputmode="numeric"
								bind:value={editTime}
								placeholder="1:02:03"
								data-testid="edit-result-time"
							/>
						</label>
						<label>
							<span>{m('clubEvent.editResultStatus')}</span>
							<select bind:value={editStatus} data-testid="edit-result-status">
								<option value="finished">{m('clubEvent.statusFinished')}</option>
								<option value="dnf">{m('clubEvent.statusDnf')}</option>
								<option value="dns">{m('clubEvent.statusDns')}</option>
							</select>
						</label>
					</div>
					{#if editError}<p class="course-error" role="alert">{editError}</p>{/if}
					<div class="picker-actions">
						<button type="button" class="btn btn-secondary btn-sm" onclick={handsFocus(saveEditResult, [`[data-result="${editingResult.id}"] .edit-result`, '#event-results-title'])} aria-disabled={editBusy || eventGone} data-testid="edit-result-save">
							{editBusy ? m('clubEvent.submitting') : m('clubEvent.editResultSave')}
						</button>
						<button type="button" class="btn-link" onclick={handsFocus(closeEditResult, `[data-result="${editingResult.id}"] .edit-result`)} disabled={editBusy}>{m('clubEvent.cancel')}</button>
					</div>
				</div>
			{/if}

			{#if isEventOrganiser && pendingClaims.length > 0}
				<div class="claims-queue">
					<h4>{m('clubEvent.resultClaimsTitle', { n: pendingClaims.length })}</h4>
					<p class="muted claims-help">{m('clubEvent.resultClaimsHelp')}</p>
					<ul>
						{#each pendingClaims as c (c.id)}
							<li>
								<span class="claim-desc">
									<strong>{c.claimant_name ?? m('clubEvent.runnerFallback')}</strong> {m('clubEvent.claimsBib', { bib: c.bib ?? '—' })}
									{#if c.finisher_name}<span class="muted">({c.finisher_name})</span>{/if}
								</span>
								<button type="button" class="btn-link approve" aria-disabled={resultActionBusy !== null || eventGone} onclick={handsFocusToNext(() => decideClaim(c.id, true), '.claims-queue .approve', '#event-results-title')}>{m('clubEvent.approve')}</button>
								<button type="button" class="btn-link reject" aria-disabled={resultActionBusy !== null || eventGone} onclick={handsFocusToNext(() => decideClaim(c.id, false), '.claims-queue .reject', '#event-results-title')}>{m('clubEvent.reject')}</button>
							</li>
						{/each}
					</ul>
				</div>
			{/if}

			{#if showResultPicker}
				<div class="picker">
					<h4>{m('clubEvent.attachRun')}</h4>
					{#if runOptionsError !== null}
						<p class="error" role="alert" data-testid="event-run-options-error">
							{m('clubEvent.photoRunsLoadFailed', { error: runOptionsError })}
						</p>
						<button type="button" class="btn-link" onclick={handsFocus(openResultPicker, ['[data-testid="event-run-options-error"] + button', '.picker .run-option', '[data-testid="event-submit-my-time"]'])}>{m('clubEvent.retry')}</button>
					{:else if runOptions.length === 0}
						<p class="muted">{m('clubEvent.noRecentRuns')}</p>
					{:else}
						<ul class="run-options">
							{#each runOptions as run (run.id)}
								<li>
									<button
										type="button"
										class="run-option"
										onclick={handsFocus(() => pickRunAsResult(run), MY_RESULT)}
										aria-disabled={submitting || eventGone}
									>
										<span class="run-date">{formatRunDate(run.started_at)}</span>
										<span class="run-dist">{formatDistance(run.distance_m)}</span>
										<span class="run-time">{formatDuration(run.duration_s)}</span>
										<span class="run-kind muted">{activityTypeLabel(run.activity_type)}</span>
									</button>
								</li>
							{/each}
						</ul>
					{/if}
					<div class="picker-actions">
						<button type="button" class="btn-link" onclick={handsFocus(() => recordNonFinish('dnf'), MY_RESULT)} aria-disabled={submitting || eventGone}>{m('clubEvent.recordDnf')}</button>
						<button type="button" class="btn-link" onclick={handsFocus(() => recordNonFinish('dns'), MY_RESULT)} aria-disabled={submitting || eventGone}>{m('clubEvent.recordDns')}</button>
						<button type="button" class="btn-link" onclick={handsFocus(() => (showResultPicker = false), '[data-testid="event-submit-my-time"]')}>{m('clubEvent.cancel')}</button>
					</div>
				</div>
			{/if}

			{#if importOpen}
				<div class="picker import-panel">
					<h4>{m('clubEvent.importTitle')}</h4>
					<p class="muted import-help">
						{m('clubEvent.importHelpPrefix')} <code>bib</code>, <code>name</code> {m('clubEvent.importHelpAnd')} <code>time</code> {m('clubEvent.importHelpColumns')}
						(<code>status</code> {m('clubEvent.importHelpStatus')} <code>dnf</code> / <code>dns</code>).
						{m('clubEvent.importHelpSuffix')}
					</p>
					<button
						type="button"
						class="btn-link import-file"
						onclick={() => importInput?.click()}
					>
						{importFileName ? m('clubEvent.importFileName', { name: importFileName }) : m('clubEvent.chooseCsvFile')}
					</button>
					<input
						bind:this={importInput}
						type="file"
						accept=".csv,text/csv"
						onchange={onImportFile}
						style="display: none"
					/>
					{#if importErrors.length > 0}
						<ul class="import-errors">
							{#each importErrors.slice(0, 8) as err}
								<li>{err}</li>
							{/each}
							{#if importErrors.length > 8}
								<li>{m('clubEvent.andMore', { n: importErrors.length - 8 })}</li>
							{/if}
						</ul>
					{/if}
					{#if importPreview.length > 0}
						<p class="import-summary">{m('clubEvent.importReady', { n: importPreview.length })}</p>
					{/if}
					<div class="picker-actions">
						<button
							type="button"
							class="btn btn-secondary btn-sm"
							onclick={handsFocus(confirmImport, '#event-import-results')}
							data-testid="import-results-confirm"
							aria-disabled={importBusy || importPreview.length === 0 || eventGone}
						>
							{importBusy
								? m('clubEvent.importing')
								: m('clubEvent.importButton', { n: importPreview.length })}
						</button>
						<button type="button" class="btn-link" onclick={handsFocus(closeImport, '#event-import-results')} disabled={importBusy}>{m('clubEvent.cancel')}</button>
					</div>
				</div>
			{/if}
		</section>
		{:else}
		<section class="card">
			<p class="muted">{m('clubEvent.attendanceOnly')}</p>
			{#if canLogAsWorkout}
				<div class="log-workout">
					<button
						type="button"
						class="btn {registerFills ? 'btn-outline' : 'btn-primary'}"
						data-testid="log-as-workout"
						onclick={() => (showLogWorkout = true)}
					>
						<span class="material-symbols" aria-hidden="true">fitness_center</span>
						{m('clubEvent.logAsWorkout')}
					</button>
					<p class="muted log-workout-hint">{m('clubEvent.logAsWorkoutHint')}</p>
				</div>
			{/if}
		</section>
		{/if}

		{#if isClass && (gymRoutine || isEventOrganiser)}
			<section class="card" data-testid="class-routine">
				<div class="results-head">
					<h3>{m('clubEvent.gymRoutineTitle')}</h3>
					{#if isEventOrganiser}
						<button type="button" class="btn-link" onclick={openRoutineAttach} aria-disabled={eventGone}>
							{m('clubEvent.gymRoutineAttach')}
						</button>
					{/if}
				</div>
				{#if gymRoutine}
					<p class="session-plan-name">{gymRoutine.routine.title}</p>
					<ClassRoutineSteps exercises={gymRoutine.exercises} />
				{:else}
					<p class="muted">{m('clubEvent.gymRoutineNone')}</p>
				{/if}
			</section>
		{/if}

		{#if isClass && (sessionPlan || isEventOrganiser)}
			<section class="card" data-testid="session-sequence">
				<div class="results-head">
					<h3>{m('session.sequence')}</h3>
					{#if isEventOrganiser}
						<button type="button" class="btn-link" onclick={openAttach} aria-disabled={eventGone}>
							{m('session.attachToEvent')}
						</button>
					{/if}
				</div>
				{#if sessionPlan}
					<a class="session-plan-name" href={`/sessions/${sessionPlan.id}`}>
						{sessionPlan.title}
					</a>
					{#each sessionRoundGroups as group (group.key)}
						{#if group.showHeading}
							<h4 class="session-round" data-testid="session-round-heading">
								{m('session.run.round', { round: group.round, total: group.roundCount })}
							</h4>
						{/if}
						<ol class="session-steps">
							{#each group.steps as step (step.key)}
								<li>
									<span>{sessionStepLabel(m, step)}</span>
									{#if step.cue}<span class="muted session-cue">{step.cue}</span>{/if}
								</li>
							{/each}
						</ol>
					{/each}
				{:else}
					<p class="muted">{m('session.attachNone')}</p>
				{/if}
			</section>
		{/if}

		<section class="card" data-testid="event-photos">
			<div class="results-head">
				<h3 id="event-photos-title">{m('clubEvent.photosTitle', { n: eventPhotos.filter((p) => !p.hidden_at).length })}</h3>
				<div class="photo-actions">
					{#if stewardCanPost}
						<button
							type="button"
							class="btn-link photo-add"
							onclick={openHostPhotoFlow}
							aria-disabled={photoUploading || eventGone}
							data-testid="event-photo-add-host"
						>
							{photoUploading ? m('clubEvent.uploading') : m('clubEvent.addOccurrencePhoto')}
						</button>
					{/if}
					{#if canAddPhoto}
						<button
							type="button"
							class="btn-link photo-add"
							onclick={openPhotoFlow}
							aria-disabled={photoUploading || eventGone}
							data-testid="event-photo-add-run"
						>
							{photoUploading
								? m('clubEvent.uploading')
								: stewardCanPost
									? m('clubEvent.addPhotoFromRun')
									: m('clubEvent.addPhoto')}
						</button>
					{/if}
				</div>
			</div>
			<input
				bind:this={photoFileInput}
				type="file"
				accept="image/jpeg,image/png,image/webp"
				onchange={handleAddEventPhoto}
				disabled={photoUploading}
				hidden
				data-testid="event-photo-file"
			/>
			{#if showPhotoRunPicker}
				<div class="picker">
					<h4>{m('clubEvent.whichRunPhoto')}</h4>
					{#if photoRunOptionsLoading}
						<p class="muted">{m('clubEvent.photoRunsLoading')}</p>
					{:else if photoRunOptionsError !== null}
						<p class="error" role="alert">
							{m('clubEvent.photoRunsLoadFailed', { error: photoRunOptionsError })}
						</p>
					{:else if photoRunOptions.length === 0}
						<p class="muted">{m('clubEvent.noRunsInPhotoWindow')}</p>
					{:else}
						<ul class="run-options">
							{#each photoRunOptions as run (run.id)}
								<li>
									<button
										type="button"
										class="run-option"
										onclick={handsFocus(() => pickRunForPhoto(run.id), '[data-testid="event-photo-add-run"]')}
									>
										<span class="run-date">{formatRunDate(run.started_at)}</span>
										<span class="run-dist">{formatDistance(run.distance_m)}</span>
										<span class="run-time">{formatDuration(run.duration_s)}</span>
										<span class="run-kind muted">{activityTypeLabel(run.activity_type)}</span>
									</button>
								</li>
							{/each}
						</ul>
					{/if}
					<div class="picker-actions">
						<button type="button" class="btn-link" onclick={handsFocus(() => (showPhotoRunPicker = false), '[data-testid="event-photo-add-run"]')}>{m('clubEvent.cancel')}</button>
					</div>
				</div>
			{/if}
			{#if eventPhotosError}
				<p class="error" role="alert" data-testid="event-photos-error">
					{m('clubEvent.photosLoadFailed', { error: eventPhotosError })}
					<button type="button" class="btn-link" onclick={handsFocus(reloadEventPhotos, '#event-photos-title')}>{m('clubEvent.retry')}</button>
				</p>
			{:else if eventPhotos.length === 0}
				<p class="muted">
					{m('clubEvent.noPhotosYet')}{canAddPhoto ? ` ${m('clubEvent.noPhotosAddHint')}` : ''}
				</p>
			{:else}
				<div class="photo-gallery">
					{#each eventPhotos as p (p.id)}
						<figure class={['photo-tile', { 'hidden-photo': !!p.hidden_at }]} data-photo={p.id} data-testid="event-photo-tile">
							<img src={p.thumbUrl ?? p.url} alt={p.caption ?? m('clubEvent.eventPhotoAlt')} loading="lazy" />
							<figcaption>
								{#if p.hidden_at}<span class="hidden-badge">{m('clubEvent.photoHiddenBadge')}</span>{/if}
								{#if p.caption}<span class="cap">{p.caption}</span>{/if}
								<span class="by">{p.uploader_name ?? m('clubEvent.runnerFallback')}</span>
								{#if photoSteward || p.owner_id === myUserId}
									<span class="photo-tile-actions">
										{#if photoSteward && p.hidden_at}
											<button
												type="button"
												class="btn-link"
												onclick={handsFocus(() => restoreEventPhoto(p), `[data-photo="${p.id}"] button`)}
												aria-disabled={photoBusyId === p.id || eventGone}
											>{m('clubEvent.photoRestore')}</button>
										{:else if photoSteward}
											<button
												type="button"
												class="btn-link"
												onclick={handsFocus(() => hideEventPhoto(p), `[data-photo="${p.id}"] button`)}
												aria-disabled={eventGone}
												aria-label={m('clubEvent.photoHideLabel', { name: p.uploader_name ?? m('clubEvent.runnerFallback') })}
											>{m('clubEvent.photoHide')}</button>
										{/if}
										{#if p.owner_id === myUserId}
											<button
												type="button"
												class="btn-link danger"
												onclick={handsFocusToNext(() => deleteMyEventPhoto(p), '.photo-tile .danger', '#event-photos-title')}
												aria-disabled={eventGone}
											>{m('clubEvent.photoDelete')}</button>
										{/if}
									</span>
								{/if}
							</figcaption>
						</figure>
					{/each}
				</div>
			{/if}
		</section>

		{#if event.park_course}
			<EventParkCourse
				eventId={event.id}
				course={event.park_course}
				ownDistanceM={event.distance_m}
				instanceStart={courseTimesInstance}
			/>
		{/if}

		<FundraiserSection eventId={event.id} isOwner={isEventOrganiser} held={eventGone} />

		<section class="card">
			<h3>{m('clubEvent.attendeesTitle', { n: attendeeTotal })}</h3>
			{#if attendeeTotal === 0 && instanceError === null}
				<div class="attendees-empty">
					<span class="material-symbols" aria-hidden="true">group_add</span>
					<div>
						<strong>{m('clubEvent.noRsvpsYet')}</strong>
						<span class="muted">
							{#if !isPast && isMember}
								{m('clubEvent.beFirstRsvp')}
							{:else if !isPast}
								{m('clubEvent.joinToRsvp')}
							{:else}
								{m('clubEvent.noRsvpsLogged')}
							{/if}
						</span>
					</div>
				</div>
			{:else}
				<div class="attendees">
					{#each attendees as a (a.user_id)}
						<div class={[
							'attendee',
							{ maybe: a.status === 'maybe', declined: a.status === 'declined' },
						]}>
							<Avatar url={a.avatar_url} name={shownName(a.display_name, a.user_id)} size="2rem" font="0.85rem" bg="seed" seedHue={hashHue(a.user_id)} />
							<div class="att-info">
								<strong>{shownName(a.display_name, a.user_id)}</strong>
								<span class="status">{rsvpStatusLabel(a.status)}</span>
							</div>
							{#if canMarkAttendance}
								<div class="attendance-controls" role="group" aria-label={m('clubEvent.attendanceLabel')}>
									<button
										type="button"
										class={[
											'att-btn attended',
											{ active: a.attendance === 'attended' },
										]}
										aria-pressed={a.attendance === 'attended'}
										aria-disabled={markingAttendance !== null || eventGone}
										title={m('clubEvent.markAttended')}
										onclick={() => setAttendance(a.user_id, a.attendance, 'attended')}
									>
										<span class="material-symbols" aria-hidden="true">check</span>
										<span class="att-btn-label">{m('clubEvent.markAttended')}</span>
									</button>
									<button
										type="button"
										class={[
											'att-btn no-show',
											{ active: a.attendance === 'no_show' },
										]}
										aria-pressed={a.attendance === 'no_show'}
										aria-disabled={markingAttendance !== null || eventGone}
										title={m('clubEvent.markNoShow')}
										onclick={() => setAttendance(a.user_id, a.attendance, 'no_show')}
									>
										<span class="material-symbols" aria-hidden="true">close</span>
										<span class="att-btn-label">{m('clubEvent.markNoShow')}</span>
									</button>
								</div>
							{:else if a.attendance}
								<span class="attendance-badge {a.attendance}">
									{a.attendance === 'attended' ? m('clubEvent.attendanceAttended') : m('clubEvent.attendanceNoShow')}
								</span>
							{/if}
						</div>
					{/each}
				</div>
				{#if attendeesHasMore}
					<div class="load-more">
						<button class="btn btn-outline" onclick={handsFocus(loadMoreAttendees, firstAddedAttendee)} aria-disabled={attendeesLoadingMore}>
							{attendeesLoadingMore ? m('profile.loadingShort') : m('profile.loadMore')}
						</button>
					</div>
				{/if}
			{/if}
		</section>
	</div>

<Modal
	open={preflightIssues !== null}
	title={m('courseLines.preflightTitle')}
	onclose={() => (preflightIssues = null)}
	returnFocus={RACE_PANEL}
	data-testid="race-preflight-dialog"
>
	{#if preflightIssues}
		{const blocked = $derived(preflightBlocks(preflightIssues))}
		<p>{blocked ? m('courseLines.preflightBlocked') : m('courseLines.preflightIntro')}</p>
		<ul class="preflight-list">
			{#each preflightIssues as issue, i (i)}
				<li class="preflight-{issue.severity}" data-testid="race-preflight-{issue.severity}">
					<span class="material-symbols" aria-hidden="true">{issue.severity === 'error' ? 'error' : 'warning'}</span>
					<span>
						<span class="visually-hidden">
							{issue.severity === 'error' ? m('courseLines.severityError') : m('courseLines.severityWarning')}
						</span>
						{preflightCopy(issue)}
					</span>
				</li>
			{/each}
		</ul>
		<div class="preflight-actions">
			<button type="button" class="btn btn-secondary" onclick={() => (preflightIssues = null)}>
				{m('common.cancel')}
			</button>
			{#if !blocked}
				<button type="button" class="btn btn-primary" onclick={() => handleArm(true)} aria-disabled={raceBusy} data-testid="race-preflight-arm">
					{m('courseLines.armAnyway')}
				</button>
			{/if}
		</div>
	{/if}
</Modal>

<ConfirmDialog
	open={showEndRaceConfirm !== null}
	title={showEndRaceConfirm === 'cancelled' ? m('clubEvent.cancelRaceTitle') : m('clubEvent.endRaceTitle')}
	message={showEndRaceConfirm === 'cancelled'
		? m('clubEvent.cancelRaceMessage')
		: dnfPreview != null && dnfPreview > 0
			? m('clubEvent.endRaceMessageDnf', { n: dnfPreview })
			: m('clubEvent.endRaceMessage')}
	confirmLabel={showEndRaceConfirm === 'cancelled' ? m('clubEvent.cancelRaceTitle') : m('clubEvent.endRaceTitle')}
	onconfirm={confirmEndRace}
	oncancel={() => showEndRaceConfirm = null}
	returnFocus={RACE_PANEL}
	danger
/>

<ConfirmDialog
	open={showRemoveResultConfirm}
	title={m('clubEvent.removeMyResultTitle')}
	message={m('clubEvent.removeMyResultMessage')}
	confirmLabel={m('clubEvent.removeResultConfirm')}
	onconfirm={removeMyResult}
	oncancel={() => (showRemoveResultConfirm = false)}
	returnFocus={['[data-testid="event-submit-my-time"]', '#event-results-title']}
	danger
/>

<ConfirmDialog
	open={refundToConfirm !== null}
	title={refundToConfirm
		? m('clubEvent.refundNowConfirmTitle', { n: refundToConfirm.n, date: refundDateLabel(refundToConfirm.instanceStart) })
		: ''}
	message={m('clubEvent.refundNowConfirmBody')}
	confirmLabel={m('clubEvent.occurrenceRefundsRetry')}
	onconfirm={confirmRefundNow}
	oncancel={() => (refundToConfirm = null)}
	returnFocus={['[data-testid="occurrence-refunds"]', ...LOADED]}
	danger
	data-testid="refund-now-dialog"
/>

<ConfirmDialog
	open={showLeaveWaitlist}
	title={m('clubEvent.leaveWaitlistTitle')}
	message={m('clubEvent.leaveWaitlistMessage')}
	confirmLabel={m('clubEvent.leaveWaitlist')}
	onconfirm={confirmLeaveWaitlist}
	oncancel={() => (showLeaveWaitlist = false)}
	returnFocus={REGISTRATION}
	danger
	data-testid="leave-waitlist-dialog"
/>

<ConfirmDialog
	open={showGiveUpPlace}
	title={m('clubEvent.giveUpPlaceTitle')}
	message={m('clubEvent.giveUpPlaceMessage')}
	confirmLabel={m('clubEvent.giveUpPlaceConfirm')}
	cancelLabel={m('clubEvent.keepRegistration')}
	onconfirm={confirmGiveUpPlace}
	oncancel={() => (showGiveUpPlace = false)}
	returnFocus={REGISTRATION}
	danger
	data-testid="give-up-place-dialog"
/>

<ConfirmDialog
	open={showCancelRegistration}
	title={m('clubEvent.cancelRegistrationTitle')}
	message={myOrder?.status === 'pending'
		? m('clubEvent.cancelRegistrationPending')
		: cancelWould === 'unknown'
			? m('clubEvent.cancelPolicyUnknown')
			: cancelWould === 'refund'
				? myOrder?.status === 'paid'
					? m('clubEvent.cancelRegistrationRefundable', { price: paidFormatted })
					: m('clubEvent.cancelRegistrationRestRefundable')
				: m('clubEvent.cancelRegistrationNoRefund', { price: paidFormatted })}
	confirmLabel={m('clubEvent.cancelRegistrationConfirm')}
	cancelLabel={m('clubEvent.keepRegistration')}
	onconfirm={confirmCancelRegistration}
	oncancel={() => (showCancelRegistration = false)}
	returnFocus={REGISTRATION}
	danger
	data-testid="cancel-registration-dialog"
/>

{#if event}
	<ReportDialog
		open={showReportDialog}
		targetKind="event"
		targetId={event.id}
		targetLabel={event.title}
		onclose={() => (showReportDialog = false)}
	/>
{/if}

<Modal
	open={showEditEvent && event != null && club != null}
	title={m('clubEvent.editEventTitle')}
	wide
	onclose={() => (showEditEvent = false)}
>
	{#if event && club}
		<EventEditor
			clubId={club.id}
			clubName={club.name}
			clubIsPublic={club.is_public}
			existing={event}
			onsaved={async () => {
				showEditEvent = false;
				await load({ inPlace: true });
				showToast(m('clubEvent.eventUpdated'), 'success');
			}}
			oncancel={() => (showEditEvent = false)}
		/>
	{/if}
</Modal>

<ConfirmDialog
	open={showDeleteEventConfirm}
	title={m('clubEvent.deleteEvent')}
	message={`${m('clubEvent.deleteEventMessage', { title: event?.title ?? '' })}${event?.recurrence_freq ? ` ${m('clubEvent.deleteEventAllOccurrences')}` : ''}`}
	confirmLabel={m('clubEvent.delete')}
	onconfirm={confirmDeleteEvent}
	oncancel={() => showDeleteEventConfirm = false}
	danger
/>

<Modal
	open={showCancelInstance}
	title={event?.recurrence_freq ? m('clubEvent.cancelOccurrence') : m('clubEvent.cancelEvent')}
	onclose={() => (showCancelInstance = false)}
	returnFocus={LOADED}
>
	<div class="cancel-instance-form">
		<p>
			{event?.recurrence_freq ? m('clubEvent.cancelInstanceBody') : m('clubEvent.cancelEventBody')}
		</p>
		{#if pricing}
			<p data-testid="cancel-instance-refund-note">
				{event?.recurrence_freq
					? m('clubEvent.cancelInstancePaidBody')
					: m('clubEvent.cancelEventPaidBody')}
			</p>
		{/if}
		<label>
			<span>{m('clubEvent.reasonOptional')}</span>
			<textarea
				bind:value={cancelReason}
				rows="2"
				{@attach charLimit(CANCEL_REASON_MAX, () => cancelReason)}
				placeholder={m('clubEvent.cancelReasonPlaceholder')}
			></textarea>
		</label>
		<div class="cancel-instance-actions">
			<button
				type="button"
				class="btn btn-secondary"
				onclick={() => (showCancelInstance = false)}
				disabled={busy}
			>
				{m('clubEvent.keepIt')}
			</button>
			<button
				type="button"
				class="btn btn-danger"
				onclick={confirmCancelInstance}
				aria-disabled={busy}
			>
				{busy
					? m('clubEvent.cancelling')
					: event?.recurrence_freq
						? m('clubEvent.cancelOccurrence')
						: m('clubEvent.cancelEvent')}
			</button>
		</div>
	</div>
</Modal>

<Modal
	open={showCancelSeries}
	title={m('clubEvent.cancelSeries')}
	onclose={() => (showCancelSeries = false)}
	returnFocus={LOADED}
>
	<div class="cancel-instance-form">
		<p>{m('clubEvent.cancelSeriesBody')}</p>
		{#if pricing}
			<p data-testid="cancel-series-refund-note">{m('clubEvent.cancelSeriesPaidBody')}</p>
		{/if}
		<label>
			<span>{m('clubEvent.reasonOptional')}</span>
			<textarea
				bind:value={seriesCancelReason}
				rows="2"
				{@attach charLimit(CANCEL_REASON_MAX, () => seriesCancelReason)}
				placeholder={m('clubEvent.cancelReasonPlaceholder')}
			></textarea>
		</label>
		<div class="cancel-instance-actions">
			<button
				type="button"
				class="btn btn-secondary"
				onclick={() => (showCancelSeries = false)}
				disabled={busy}
			>
				{m('clubEvent.keepIt')}
			</button>
			<button
				type="button"
				class="btn btn-danger"
				onclick={confirmCancelSeries}
				aria-disabled={busy}
			>
				{busy ? m('clubEvent.cancelling') : m('clubEvent.cancelSeries')}
			</button>
		</div>
	</div>
</Modal>

{#if event && canLogAsWorkout}
	<Modal
		open={showLogWorkout}
		title={m('clubEvent.logAsWorkout')}
		onclose={() => (showLogWorkout = false)}
	>
		<GymEditor
			prefill={logWorkoutPrefill}
			oncreated={() => {
				showLogWorkout = false;
				showToast(m('clubEvent.logAsWorkoutSaved'), 'success');
			}}
			oncancel={() => (showLogWorkout = false)}
		/>
	</Modal>
{/if}

{#if event && isClass && isEventOrganiser}
	<Modal open={showAttach} title={m('session.attachToEvent')} onclose={() => (showAttach = false)}>
		<div class="attach-body">
			<label class="attach-field">
				<span>{m('session.sequence')}</span>
				<select bind:value={attachChoice} data-testid="attach-plan-select">
					<option value="">{m('session.attachNone')}</option>
					{#each myPlans as plan (plan.id)}
						<option value={plan.id}>{plan.title}</option>
					{/each}
				</select>
			</label>
			{#if event.gym_routine_id && attachChoice}
				<p class="muted">{m('clubEvent.planReplacesRoutine')}</p>
			{/if}
			<div class="attach-actions">
				<button type="button" class="btn btn-secondary" onclick={() => (showAttach = false)}>
					{m('session.cancel')}
				</button>
				<button
					type="button"
					class="btn btn-primary"
					data-testid="attach-plan-save"
					onclick={saveAttach}
				>
					{m('session.attachSave')}
				</button>
			</div>
		</div>
	</Modal>
	<Modal
		open={showRoutineAttach}
		title={m('clubEvent.gymRoutineAttach')}
		onclose={() => (showRoutineAttach = false)}
	>
		<div class="attach-body">
			<label class="attach-field">
				<span>{m('clubEvent.gymRoutineTitle')}</span>
				<select bind:value={routineChoice} data-testid="attach-routine-select">
					<option value="">{m('eventEditor.gymRoutineNone')}</option>
					{#each clubRoutines as r (r.id)}
						<option value={r.id}>{r.title}</option>
					{/each}
				</select>
			</label>
			{#if clubRoutines.length === 0}
				<p class="muted">{m('clubEvent.gymRoutineEmpty')}</p>
			{/if}
			{#if event.session_plan_id && routineChoice}
				<p class="muted">{m('clubEvent.gymRoutineReplacesPlan')}</p>
			{/if}
			<div class="attach-actions">
				<button type="button" class="btn btn-secondary" onclick={() => (showRoutineAttach = false)}>
					{m('session.cancel')}
				</button>
				<button
					type="button"
					class="btn btn-primary"
					data-testid="attach-routine-save"
					onclick={saveRoutineAttach}
				>
					{m('session.attachSave')}
				</button>
			</div>
		</div>
	</Modal>
{/if}
{/if}

<style>
	.external-mark {
		font-size: inherit;
		vertical-align: -0.125em;
	}
	.event-gone :global([aria-disabled='true']) {
		opacity: 0.55;
		cursor: not-allowed;
	}
	.session-plan-name {
		display: inline-block;
		font-weight: 600;
		margin-bottom: var(--space-xs);
	}
	.session-steps {
		display: flex;
		flex-direction: column;
		gap: var(--space-2xs);
		padding-inline-start: var(--space-lg);
		margin: 0;
	}
	.session-steps li {
		display: flex;
		flex-direction: column;
	}
	.session-cue {
		font-size: 0.85rem;
	}
	.session-round {
		font-size: 0.9rem;
		margin: var(--space-sm) 0 var(--space-2xs);
		color: var(--color-text-secondary);
	}
	.attach-body {
		display: flex;
		flex-direction: column;
		gap: var(--space-md);
	}
	.attach-field {
		display: flex;
		flex-direction: column;
		gap: var(--space-2xs);
	}
	.attach-actions {
		display: flex;
		justify-content: flex-end;
		gap: var(--space-sm);
	}
	.page {
		padding: var(--page-padding-y) var(--page-padding-x);
	}

	.back {
		display: inline-flex;
		align-items: center;
		gap: 0.3rem;
		color: var(--color-text-secondary);
		font-size: 0.9rem;
		margin-bottom: var(--space-md);
		text-decoration: none;
	}
	.back:hover { color: var(--color-primary-text); }
	.back .material-symbols { font-size: 1.05rem; }

	.hero {
		display: grid;
		/* The side rail's max is BOUNDED, not `auto`. An `auto` max track is
		   sized to its content's max-content width — the longest line with no
		   wrapping — and the title column beside it is `minmax(0, 1fr)`, whose
		   min really is 0. So one long unbroken sentence in `.hero-side`
		   starves the title to nothing: the reversed-refund banner's 868px
		   max-content paragraph left the `<h1>` 38px wide on macOS and exactly
		   0 on CI's wider font metrics, in the DOM and unrenderable. The
		   skeleton beside it (`.skel-hero`) had always bounded its rail; the
		   real hero only escaped because everything that had ever lived in the
		   side column was short. decisions § 825. */
		grid-template-columns: minmax(0, 1fr) minmax(16rem, 22rem);
		gap: var(--space-lg);
		padding: var(--space-lg) var(--space-xl);
		background: linear-gradient(
			135deg,
			color-mix(in srgb, var(--color-primary) 12%, var(--color-surface)) 0%,
			var(--color-surface) 70%
		);
		border: 1px solid color-mix(in srgb, var(--color-primary) 28%, var(--color-border));
		border-radius: var(--radius-xl);
		box-shadow: var(--shadow-sm);
		margin-bottom: var(--space-lg);
	}
	.hero.past {
		background: var(--color-surface);
		border-color: var(--color-border);
		box-shadow: none;
	}
	.hero-body {
		min-width: 0;
		display: flex;
		flex-direction: column;
		gap: var(--space-2xs);
	}
	.hero-top {
		display: flex;
		flex-wrap: wrap;
		align-items: center;
		justify-content: space-between;
		gap: var(--space-sm);
	}
	.hero-top :global(.action-menu) {
		margin-inline-start: auto;
	}
	.hero-eyebrow {
		font-size: var(--font-size-section-label);
		letter-spacing: 0.1em;
		color: var(--color-primary-text);
		font-weight: 700;
		text-transform: uppercase;
	}
	.hero.past .hero-eyebrow {
		color: var(--color-text-tertiary);
	}

	.hero h1 {
		font-size: 1.65rem;
		font-weight: 700;
		margin: 0;
		line-height: 1.15;
	}
	.discipline-chip {
		display: inline-flex;
		align-items: baseline;
		gap: 0.5rem;
		margin: var(--space-xs) 0 0 0;
	}
	.members-only-badge {
		display: inline-flex;
		align-items: center;
		gap: 0.3rem;
		margin: var(--space-xs) 0 0 0;
		padding: 0.2rem 0.6rem;
		border-radius: 999px;
		background: color-mix(in srgb, var(--color-text) 8%, transparent);
		color: var(--color-text-secondary);
		font-size: 0.82rem;
		font-weight: 700;
	}
	.members-only-badge .material-symbols {
		font-size: 1rem;
	}
	.discipline-eyebrow {
		text-transform: uppercase;
		letter-spacing: 0.06em;
		font-size: 0.72rem;
		font-weight: 700;
		color: var(--color-text-tertiary);
	}
	.discipline-value {
		font-size: 1.15rem;
		font-weight: 600;
		color: var(--color-text);
		/* discipline is user-controlled free text; a long single token would
		   otherwise overflow the hero instead of wrapping. */
		min-width: 0;
		overflow-wrap: anywhere;
	}
	.hero-tagline {
		display: inline-flex;
		flex-wrap: wrap;
		align-items: center;
		gap: 0.35rem;
		margin: var(--space-xs) 0 0 0;
		color: var(--color-text-secondary);
		font-size: 0.95rem;
	}
	.hero-tagline .material-symbols { font-size: 1.05rem; color: var(--color-text-tertiary); }
	.hero-tagline .dot-sep { color: var(--color-text-tertiary); }
	.meet-inline {
		display: inline-flex;
		align-items: center;
		gap: 0.3rem;
	}

	.instance-picker {
		background: var(--color-surface);
		border: 1px solid var(--color-border);
		border-radius: var(--radius-lg);
		padding: 0.7rem 0.9rem;
		margin-bottom: var(--space-md);
	}

	.instance-picker .label {
		display: block;
		font-size: 0.75rem;
		text-transform: uppercase;
		letter-spacing: 0.07em;
		color: var(--color-text-tertiary);
		margin-bottom: 0.5rem;
	}

	.instance-chips {
		display: flex;
		gap: 0.4rem;
		flex-wrap: wrap;
	}

	.instance-chip {
		background: transparent;
		border: 1px solid var(--color-border);
		color: var(--color-text);
		padding: 0.35rem 0.75rem;
		border-radius: var(--radius-md);
		font-weight: 600;
		font-size: 0.85rem;
		cursor: pointer;
	}

	.instance-chip.active {
		background: var(--color-primary);
		color: var(--color-bg);
		border-color: var(--color-primary);
	}

	.instance-toggle {
		margin-top: 0.6rem;
		background: none;
		border: none;
		padding: 0;
		color: var(--color-primary-text);
		font-weight: 600;
		font-size: 0.85rem;
		cursor: pointer;
	}

	.desc {
		margin-top: var(--space-sm);
		line-height: 1.55;
		white-space: pre-wrap;
	}

	.metrics {
		display: flex;
		flex-wrap: wrap;
		gap: 2rem;
		margin-top: var(--space-sm);
	}
	.metric {
		display: flex;
		flex-direction: column;
		gap: 0.1rem;
	}
	.metric .label {
		font-size: 0.72rem;
		text-transform: uppercase;
		letter-spacing: 0.06em;
		color: var(--color-text-tertiary);
		font-weight: 600;
	}
	.metric .value {
		font-size: 1.15rem;
		font-weight: 700;
		font-variant-numeric: tabular-nums;
	}
	.metric .waitlist-note {
		font-size: 0.75rem;
		font-weight: 600;
		color: var(--color-text-secondary);
	}
	.refund-failed-banner {
		display: flex;
		align-items: flex-start;
		gap: 0.6rem;
		padding: 0.7rem 0.9rem;
		border: 1px solid var(--color-warning);
		border-radius: var(--radius-md);
		background: var(--color-warning-light);
		margin-bottom: 0.6rem;
	}
	.refund-failed-banner .material-symbols {
		color: var(--color-warning-text);
	}
	.refund-failed-banner p {
		margin: 0.3rem 0 0;
		font-size: 0.85rem;
		color: var(--color-text-secondary);
	}
	.refund-failed-banner .btn {
		margin-top: 0.6rem;
	}
	.cancelled-banner {
		display: flex;
		align-items: flex-start;
		gap: 0.6rem;
		padding: 0.7rem 0.9rem;
		border: 1px solid var(--color-border);
		border-radius: var(--radius-md);
		background: var(--color-bg-secondary);
		margin-bottom: 0.6rem;
	}
	.cancelled-list li.occurrence-refunds {
		flex-direction: column;
		align-items: flex-start;
		gap: 0.3rem;
		padding: 0.6rem 0.75rem;
		border: 1px solid var(--color-border);
		border-radius: var(--radius-md);
		background: var(--color-bg-secondary);
	}
	.cancelled-list li.occurrence-refunds.owed {
		border-color: var(--color-warning);
		background: var(--color-warning-light);
	}
	.occurrence-refunds p {
		margin: 0;
	}
	.cancelled-banner .cancel-reason {
		display: block;
		color: var(--color-text-secondary);
		font-size: 0.85rem;
		margin-top: 0.15rem;
	}
	.cancelled-list {
		background: var(--color-surface);
		border: 1px solid var(--color-border);
		border-radius: var(--radius-lg);
		padding: 0.7rem 0.9rem;
		margin-bottom: var(--space-md);
	}
	.cancelled-list .label {
		display: block;
		font-size: 0.75rem;
		text-transform: uppercase;
		letter-spacing: 0.07em;
		color: var(--color-text-tertiary);
		margin-bottom: 0.5rem;
	}
	.cancelled-list ul {
		list-style: none;
		margin: 0;
		padding: 0;
		display: grid;
		gap: 0.4rem;
	}
	.cancelled-list li {
		display: flex;
		align-items: center;
		flex-wrap: wrap;
		gap: 0.5rem;
	}
	.cancelled-list .cancelled-date {
		font-weight: 600;
		text-decoration: line-through;
	}
	.cancelled-list .cancel-reason {
		color: var(--color-text-secondary);
		font-size: 0.85rem;
	}
	.cancel-instance-form { display: grid; gap: 0.8rem; }
	.cancel-instance-form label { display: grid; gap: 0.3rem; }
	.cancel-instance-form textarea {
		width: 100%;
		padding: 0.5rem 0.65rem;
		border: 1px solid var(--color-border);
		border-radius: var(--radius-md);
		background: var(--color-bg);
		color: var(--color-text);
		font-family: inherit;
	}
	.cancel-instance-actions {
		display: flex;
		justify-content: flex-end;
		gap: 0.6rem;
	}

	.course-lines {
		display: flex;
		flex-direction: column;
		gap: var(--space-sm);
		margin-top: var(--space-md);
	}
	.course-lines-head {
		display: flex;
		align-items: center;
		justify-content: space-between;
		flex-wrap: wrap;
		gap: var(--space-sm);
	}
	.course-lines-head h3 {
		margin: 0;
		font-size: 1rem;
	}
	.course-lines .small {
		font-size: 0.85rem;
		margin: 0;
	}
	.preflight-list {
		list-style: none;
		padding: 0;
		margin: var(--space-sm) 0;
		display: flex;
		flex-direction: column;
		gap: var(--space-xs);
	}
	.preflight-list li {
		display: flex;
		gap: var(--space-xs);
		align-items: flex-start;
	}
	.preflight-warning .material-symbols {
		color: var(--color-warning-text);
	}
	.preflight-error .material-symbols {
		color: var(--color-danger-text);
	}
	.preflight-actions {
		display: flex;
		justify-content: flex-end;
		gap: var(--space-sm);
	}
	.route-chip {
		display: inline-flex;
		align-items: center;
		gap: 0.4rem;
		background: var(--color-primary-light);
		color: var(--color-primary-text);
		padding: 0.4rem 0.85rem;
		border-radius: var(--radius-md);
		margin-top: var(--space-sm);
		font-weight: 600;
		font-size: 0.9rem;
		width: fit-content;
		text-decoration: none;
	}








	.hero-side {
		display: flex;
		flex-direction: column;
		gap: var(--space-sm);
		align-self: start;
	}

	.register-box {
		display: flex;
		flex-direction: column;
		gap: 0.6rem;
		padding: var(--space-md);
		background: var(--color-surface);
		border: 1px solid var(--color-border);
		border-radius: var(--radius-lg);
	}
	.register-price {
		display: flex;
		align-items: baseline;
		justify-content: space-between;
		gap: 0.5rem;
	}
	.register-price-label {
		font-size: 0.8rem;
		color: var(--color-text-secondary);
		text-transform: uppercase;
		letter-spacing: 0.04em;
	}
	.register-price-amount {
		font-size: 1.4rem;
		font-weight: 800;
		color: var(--color-primary-text);
		font-variant-numeric: tabular-nums;
	}
	.register-refund-policy {
		margin: 0.35rem 0 0;
		font-size: 0.8rem;
		color: var(--color-text-secondary);
	}
	.register-cta {
		width: 100%;
		justify-content: center;
	}
	.register-status {
		display: flex;
		align-items: center;
		gap: 0.45rem;
		font-size: 0.9rem;
		font-weight: 600;
		margin: 0;
	}
	.register-status .material-symbols {
		font-family: 'Material Symbols Outlined';
		font-size: 1.15rem;
	}
	.register-status.registered {
		color: color-mix(in srgb, var(--color-success) 50%, var(--color-text));
	}
	.register-status.closed {
		color: var(--color-text-tertiary);
	}
	.register-status.processing {
		color: var(--color-text-secondary);
	}
	.register-status.offered {
		color: var(--color-text);
	}
	.rsvp-tri {
		display: grid;
		grid-template-columns: minmax(0, 1fr);
		gap: 0.4rem;
		padding: 0.5rem;
		background: var(--color-surface);
		border: 1px solid var(--color-border);
		border-radius: var(--radius-lg);
		min-width: 14rem;
	}
	.rsvp-opt {
		display: grid;
		grid-template-columns: 1.4rem 1fr auto;
		align-items: center;
		gap: 0.55rem;
		padding: 0.55rem 0.7rem;
		background: transparent;
		border: 1px solid transparent;
		border-radius: var(--radius-md);
		color: var(--color-text);
		font: inherit;
		font-weight: 600;
		font-size: 0.92rem;
		text-align: start;
		cursor: pointer;
		transition: background var(--transition-fast), border-color var(--transition-fast), color var(--transition-fast);
	}
	.rsvp-opt:hover:not([aria-disabled='true']) {
		background: var(--color-bg-secondary);
	}
	.course-pick select[aria-busy='true'],
	.rsvp-opt[aria-disabled='true'] {
		opacity: 0.6;
		cursor: not-allowed;
	}
	.rsvp-opt .material-symbols {
		font-size: 1.25rem;
		color: var(--color-text-tertiary);
	}
	.rsvp-opt .rsvp-count {
		font-variant-numeric: tabular-nums;
		font-size: 0.78rem;
		font-weight: 700;
		color: var(--color-text-tertiary);
		background: var(--color-bg-tertiary);
		border-radius: 9999px;
		padding: 0.1rem 0.5rem;
		min-width: 1.6rem;
		text-align: center;
	}
	.rsvp-opt.active {
		font-weight: 700;
	}
	.rsvp-going.active {
		background: color-mix(in srgb, var(--color-success) 14%, transparent);
		border-color: var(--color-success);
		color: var(--color-success-text);
	}
	.rsvp-going.active .material-symbols,
	.rsvp-going.active .rsvp-count {
		color: var(--color-success-text);
		background: color-mix(in srgb, var(--color-success) 18%, var(--color-surface));
	}
	.rsvp-maybe.active {
		background: color-mix(in srgb, var(--color-warning) 16%, transparent);
		border-color: var(--color-warning);
		color: color-mix(in srgb, var(--color-warning) 45%, var(--color-text));
	}
	.rsvp-maybe.active .material-symbols,
	.rsvp-maybe.active .rsvp-count {
		color: color-mix(in srgb, var(--color-warning) 45%, var(--color-text));
		background: color-mix(in srgb, var(--color-warning) 22%, var(--color-surface));
	}
	.rsvp-declined.active {
		background: var(--color-danger-light);
		border-color: var(--color-danger);
		color: var(--color-danger-text);
	}
	.rsvp-declined.active .material-symbols,
	.rsvp-declined.active .rsvp-count {
		color: var(--color-danger-text);
		background: color-mix(in srgb, var(--color-danger) 18%, var(--color-surface));
	}

	.btn-ghost {
		background: transparent;
		border: 1px solid var(--color-border);
		color: var(--color-text-secondary);
		padding: 0.4rem 0.75rem;
		border-radius: var(--radius-md);
		font: inherit;
		font-size: 0.85rem;
		font-weight: 600;
		cursor: pointer;
		display: inline-flex;
		align-items: center;
		gap: 0.3rem;
	}
	.btn-ghost:hover {
		background: var(--color-bg-tertiary);
		color: var(--color-text);
	}
	.btn-ghost .material-symbols { font-size: 1.05rem; }

	.card {
		background: var(--color-surface);
		border: 1px solid var(--color-border);
		border-radius: var(--radius-lg);
		padding: var(--space-md);
		margin-bottom: var(--space-md);
	}

	.card h3 {
		margin: 0 0 0.4rem 0;
	}

	.card .sub {
		color: var(--color-text-secondary);
		font-size: 0.88rem;
		margin: 0 0 var(--space-sm) 0;
	}

	.post-form {
		display: flex;
		flex-direction: column;
		gap: 0.5rem;
	}

	.post-form textarea {
		background: var(--color-bg-secondary);
		border: 1px solid var(--color-border);
		border-radius: var(--radius-md);
		padding: 0.6rem 0.75rem;
		font: inherit;
		color: inherit;
		resize: vertical;
	}

	.post-form .btn {
		align-self: flex-end;
	}

	.feed {
		display: flex;
		flex-direction: column;
		gap: 0.8rem;
	}

	.post {
		border-top: 1px solid var(--color-border);
		padding-top: 0.8rem;
	}

	.post:first-child {
		border-top: none;
		padding-top: 0;
	}

	.post-author {
		display: flex;
		gap: 0.6rem;
		align-items: center;
		margin-bottom: 0.4rem;
	}

	.post-author div {
		display: flex;
		flex-direction: column;
	}

	.post-author .when {
		color: var(--color-text-tertiary);
		font-size: 0.8rem;
	}

	.post-body {
		white-space: pre-wrap;
		line-height: 1.55;
	}

	.attendees {
		display: grid;
		grid-template-columns: repeat(auto-fill, minmax(min(13rem, 100%), 1fr));
		gap: 0.5rem;
	}

	.load-more {
		text-align: center;
		padding: var(--space-lg) 0 0;
	}

	.attendee {
		display: flex;
		align-items: center;
		gap: 0.5rem;
		padding: 0.5rem 0.7rem;
		background: var(--color-bg-secondary);
		border: 1px solid var(--color-border);
		border-radius: var(--radius-md);
	}

	.attendee.maybe {
		opacity: 0.75;
	}

	.attendee.declined {
		opacity: 0.5;
	}

	.att-info {
		display: flex;
		flex-direction: column;
		line-height: 1.2;
		flex: 1;
		min-width: 0;
	}

	.att-info .status {
		font-size: 0.75rem;
		text-transform: capitalize;
		color: var(--color-text-tertiary);
	}

	.attendance-controls {
		display: flex;
		gap: 0.25rem;
		flex-shrink: 0;
	}

	.att-btn {
		display: inline-flex;
		align-items: center;
		justify-content: center;
		padding: 0.2rem;
		width: 1.9rem;
		height: 1.9rem;
		border: 1px solid var(--color-border);
		border-radius: var(--radius-sm);
		background: var(--color-bg);
		color: var(--color-text-tertiary);
		cursor: pointer;
	}

	.att-btn .material-symbols {
		font-size: 1.1rem;
	}

	.att-btn-label {
		position: absolute;
		width: 1px;
		height: 1px;
		padding: 0;
		margin: -1px;
		overflow: hidden;
		clip: rect(0, 0, 0, 0);
		white-space: nowrap;
		border: 0;
	}

	.att-btn[aria-disabled='true'] {
		opacity: 0.5;
		cursor: default;
	}

	.att-btn.attended.active {
		background: var(--color-success-light, var(--color-bg-secondary));
		border-color: var(--color-success);
		color: var(--color-success-text);
	}

	.att-btn.no-show.active {
		background: var(--color-danger-light);
		border-color: var(--color-danger);
		color: var(--color-danger-text);
	}

	.attendance-badge {
		font-size: var(--font-size-section-label);
		font-weight: 600;
		padding: 0.1rem 0.45rem;
		border-radius: var(--radius-sm);
		flex-shrink: 0;
	}

	.attendance-badge.attended {
		background: var(--color-success-light, var(--color-bg-secondary));
		color: var(--color-success-text);
	}

	.attendance-badge.no_show {
		background: var(--color-danger-light);
		color: var(--color-danger-text);
	}

	.error {
		color: var(--color-danger-text);
		background: var(--color-danger-light);
		padding: 0.5rem 0.8rem;
		border-radius: var(--radius-md);
	}

	.centered {
		text-align: center;
		padding: var(--space-2xl);
	}

	.muted {
		color: var(--color-text-tertiary);
	}

	.log-workout {
		margin-top: var(--space-md);
		display: flex;
		flex-direction: column;
		gap: var(--space-xs);
		align-items: flex-start;
	}
	.log-workout .btn .material-symbols {
		font-size: 1.1rem;
		margin-inline-end: 0.25rem;
		vertical-align: text-bottom;
	}
	.log-workout-hint {
		font-size: 0.85rem;
		margin: 0;
	}

	.error-banner {
		display: flex;
		align-items: center;
		gap: var(--space-md);
		padding: var(--space-md) var(--space-lg);
		background: rgba(239, 68, 68, 0.08);
		border: 1px solid rgba(239, 68, 68, 0.3);
		border-radius: var(--radius-md);
		color: var(--color-text);
	}
	.error-banner > div {
		flex: 1;
		display: flex;
		flex-direction: column;
		gap: 0.15rem;
	}
	.error-detail {
		font-size: 0.78rem;
		color: var(--color-text-tertiary);
	}
	.error-banner .material-symbols {
		color: var(--color-danger-text);
		font-size: 1.4rem;
	}
	.instance-error {
		margin-block-end: var(--space-md);
	}

	.attendees-empty {
		display: flex;
		align-items: center;
		gap: var(--space-md);
		padding: var(--space-md);
		background: var(--color-bg-secondary);
		border-radius: var(--radius-md);
		color: var(--color-text-secondary);
	}
	.attendees-empty .material-symbols {
		font-size: 1.5rem;
		color: var(--color-text-tertiary);
		flex-shrink: 0;
	}
	.attendees-empty div {
		display: flex;
		flex-direction: column;
		gap: 0.1rem;
	}
	.attendees-empty strong {
		color: var(--color-text);
		font-size: 0.95rem;
	}
	.attendees-empty span {
		font-size: 0.85rem;
	}

	.back-skel {
		display: inline-flex;
		align-items: center;
		gap: 0.3rem;
		color: var(--color-text-tertiary);
		font-size: 0.9rem;
		margin-bottom: var(--space-md);
		opacity: 0.5;
	}
	.skel-hero {
		grid-template-columns: 1fr minmax(14rem, 18rem);
	}
	.skel-hero-text {
		display: flex;
		flex-direction: column;
		gap: 0.6rem;
		justify-content: center;
		min-width: 0;
	}
	.skel-hero-actions {
		display: flex;
		flex-direction: column;
		gap: 0.4rem;
	}
	.skel-card {
		background: var(--color-surface);
		border: 1px solid var(--color-border);
		border-radius: var(--radius-lg);
		padding: var(--space-md);
		display: flex;
		flex-direction: column;
		gap: 0.6rem;
		margin-bottom: var(--space-md);
	}

	@media (max-width: 60rem) {
		.hero {
			grid-template-columns: minmax(0, 1fr);
		}
		.hero-side {
			align-self: stretch;
		}
		.rsvp-tri { min-width: 0; }
		.skel-hero {
			grid-template-columns: minmax(0, 1fr);
		}
	}

	.results-head {
		display: flex;
		flex-wrap: wrap;
		align-items: center;
		justify-content: space-between;
		gap: var(--space-sm) var(--space-md);
		margin-bottom: var(--space-sm);
	}
	.btn-link {
		background: none;
		border: none;
		color: var(--color-primary-text);
		cursor: pointer;
		font-size: 0.85rem;
		padding: 0.2rem 0.4rem;
	}
	.btn-link:hover { text-decoration: underline; }
	.results {
		list-style: none;
		padding: 0;
		margin: 0;
		display: flex;
		flex-direction: column;
		gap: 0.35rem;
	}
	.result {
		display: flex;
		flex-wrap: wrap;
		align-items: center;
		gap: 0.25rem 0.6rem;
		padding: 0.35rem 0.5rem;
		border-radius: var(--radius-md);
	}
	.result.me {
		background: var(--color-primary-light);
	}
	.result .rank {
		flex: 0 0 2rem;
		font-weight: 700;
		color: var(--color-primary-text);
		text-align: center;
		font-variant-numeric: tabular-nums;
	}
	.res-actions {
		flex: 1 0 100%;
		display: flex;
		flex-wrap: wrap;
		justify-content: flex-end;
		gap: 0.25rem 0.6rem;
	}
	.res-actions:not(:has(*)) {
		display: none;
	}
	/* Under 8rem the name takes a line of its own. */
	.res-info {
		flex: 1 1 8rem;
		display: flex;
		flex-wrap: wrap;
		align-items: center;
		gap: 0 0.4rem;
		min-width: 0;
	}
	.res-info strong {
		min-width: 0;
		overflow-wrap: anywhere;
	}
	.result .time { margin-inline-start: auto; }
	.you {
		color: var(--color-text-tertiary);
		font-size: 0.8rem;
	}
	.dnf-tag {
		background: var(--color-danger-light);
		color: var(--color-danger-text);
		font-size: var(--font-size-section-label);
		font-weight: 700;
		padding: 0.1rem 0.35rem;
		border-radius: var(--radius-sm);
		letter-spacing: 0.04em;
	}
	.time {
		font-weight: 600;
		font-variant-numeric: tabular-nums;
	}
	.time-split {
		display: block;
		font-weight: 400;
		font-size: 0.78rem;
	}
	.method-tag {
		background: var(--color-bg-tertiary);
		color: var(--color-text-secondary);
		font-size: var(--font-size-section-label);
		font-weight: 700;
		padding: 0.1rem 0.35rem;
		border-radius: var(--radius-sm);
	}
	.method-tag.host {
		background: var(--color-warning-light);
		color: var(--color-warning-text);
	}
	.course-board-title {
		margin: 1rem 0 0.4rem;
		font-size: 0.95rem;
	}
	.course-pick {
		display: flex;
		flex-direction: column;
		gap: 0.3rem;
		margin-bottom: 0.6rem;
		font-size: 0.88rem;
		font-weight: 600;
	}
	.course-pick select {
		min-height: 2.75rem;
	}
	.course-error {
		color: var(--color-danger-text);
		font-size: 0.85rem;
		margin: 0 0 0.6rem;
	}
	.edit-result-fields {
		display: flex;
		flex-wrap: wrap;
		gap: var(--space-sm);
		margin: 0.5rem 0;
	}
	.edit-result-fields label {
		display: flex;
		flex-direction: column;
		gap: 0.25rem;
		font-size: 0.85rem;
	}
	.edit-result-fields input,
	.edit-result-fields select {
		min-height: 2.75rem;
	}
	.dist {
		font-size: 0.8rem;
	}
	.picker {
		margin-top: var(--space-lg);
		padding-top: var(--space-md);
		border-top: 1px solid var(--color-border);
	}
	.run-options {
		list-style: none;
		padding: 0;
		margin: 0;
		display: flex;
		flex-direction: column;
		gap: 0.25rem;
	}
	.run-option {
		display: grid;
		grid-template-columns: 1fr auto auto auto;
		gap: 0.6rem;
		align-items: center;
		width: 100%;
		padding: 0.5rem 0.6rem;
		background: var(--color-bg);
		border: 1px solid var(--color-border);
		border-radius: var(--radius-md);
		cursor: pointer;
		font-size: 0.85rem;
		text-align: start;
	}
	.run-option:hover { border-color: var(--color-primary); }
	.picker-actions {
		display: flex;
		flex-wrap: wrap;
		gap: 0.4rem;
		margin-top: var(--space-md);
	}
	.results-stale {
		display: flex;
		flex-wrap: wrap;
		align-items: center;
		justify-content: space-between;
		gap: var(--space-xs) var(--space-md);
		margin-bottom: var(--space-sm);
		color: var(--color-text-secondary);
	}
	.results-actions {
		display: flex;
		flex-wrap: wrap;
		align-items: center;
		gap: var(--space-sm) var(--space-md);
	}
	.import-help {
		font-size: 0.85rem;
		margin: 0 0 var(--space-sm);
	}
	.import-file {
		display: inline-block;
	}
	.import-errors {
		margin: var(--space-sm) 0 0;
		padding-inline-start: 1.1rem;
		color: var(--color-danger-text);
		font-size: 0.85rem;
	}
	.import-summary {
		margin: var(--space-sm) 0 0;
		font-size: 0.9rem;
		font-weight: 600;
	}
	.claim-pending {
		font-size: 0.8rem;
		color: var(--color-text-secondary);
		font-style: italic;
	}
	.claims-queue {
		margin-top: var(--space-lg);
		padding-top: var(--space-md);
		border-top: 1px solid var(--color-border);
	}
	.claims-help {
		font-size: 0.85rem;
		margin: 0 0 var(--space-sm);
	}
	.claims-queue ul {
		list-style: none;
		margin: 0;
		padding: 0;
		display: flex;
		flex-direction: column;
		gap: var(--space-sm);
	}
	.claims-queue li {
		display: flex;
		align-items: center;
		gap: var(--space-sm);
	}
	.claim-desc {
		flex: 1;
		font-size: 0.9rem;
	}
	.race-panel {
		border: 1.5px solid var(--color-primary);
	}
	.race-banner {
		background: var(--color-primary-light);
		border-color: var(--color-primary);
	}
	.race-state {
		display: flex;
		align-items: center;
		gap: 0.4rem;
		margin: 0.3rem 0;
	}
	.race-state.armed { color: var(--color-primary-text); }
	.race-state.running { color: var(--color-success-text); }
	.dot {
		width: 0.6rem;
		height: 0.6rem;
		border-radius: 50%;
		display: inline-block;
	}
	.armed-dot { background: var(--color-primary); }
	.running-dot {
		background: var(--color-success);
		animation: pulse 1s infinite;
	}
	@keyframes pulse {
		0%, 100% { opacity: 1; }
		50% { opacity: 0.4; }
	}
	.race-actions {
		display: flex;
		align-items: center;
		gap: var(--space-md);
		margin-top: var(--space-sm);
	}
	.race-go {
		font-size: 1.4rem;
		padding: 0.6rem 2rem;
		letter-spacing: 0.1em;
	}
	.auto-approve {
		display: flex;
		align-items: center;
		gap: 0.4rem;
		font-size: 0.85rem;
		margin: 0.4rem 0 0.6rem;
	}
	.result.held { border: 1px dashed var(--color-border); }
	.result.pending .rank { color: var(--color-text-tertiary); }
	.pending-tag {
		background: var(--color-warning-light);
		color: var(--color-warning-text);
		font-size: var(--font-size-section-label);
		font-weight: 700;
		padding: 0.1rem 0.35rem;
		border-radius: var(--radius-sm);
		letter-spacing: 0.04em;
	}
	.btn-link.approve { color: var(--color-success-text); }
	.btn-link.reject { color: var(--color-danger-text); }

	.photo-actions {
		display: flex;
		flex-wrap: wrap;
		gap: 0.75rem;
	}
	.photo-tile.hidden-photo img {
		opacity: 0.45;
	}
	.photo-tile .hidden-badge {
		font-weight: 600;
		color: var(--color-text-secondary);
	}
	.photo-tile-actions .danger {
		color: var(--color-danger-text);
	}
	.photo-tile-actions {
		display: flex;
		flex-wrap: wrap;
		gap: 0.5rem;
	}
	.photo-add {
		cursor: pointer;
	}
	.photo-gallery {
		display: grid;
		grid-template-columns: repeat(auto-fill, minmax(min(8rem, 100%), 1fr));
		gap: var(--space-sm);
		margin-top: var(--space-sm);
	}
	.photo-tile {
		margin: 0;
		border-radius: var(--radius-md);
		overflow: hidden;
		background: var(--color-bg-secondary);
		border: 1px solid var(--color-border);
	}
	.photo-tile img {
		width: 100%;
		aspect-ratio: 1 / 1;
		object-fit: cover;
		display: block;
	}
	.photo-tile figcaption {
		display: flex;
		flex-direction: column;
		gap: 0.1rem;
		padding: 0.3rem 0.45rem;
		font-size: 0.72rem;
	}
	.photo-tile .cap {
		color: var(--color-text);
		overflow: hidden;
		text-overflow: ellipsis;
		white-space: nowrap;
	}
	.photo-tile .by {
		color: var(--color-text-tertiary);
	}
</style>
