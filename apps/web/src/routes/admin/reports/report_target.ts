import type { MessageKey } from '#lib/i18n/messages.ts';
import type { ReportTargetKind } from '#lib/types.ts';
import type { AdminHideTargetKind } from '#lib/core/data.ts';
import { disputeTargetHref } from '#lib/social/organiser_dispute.ts';
import { adminEffortHref } from '#lib/parks/admin_effort_link.ts';

interface ReportTargetSpec {
	labelKey: MessageKey;
	/** The page that shows the reported item, from the queue's `page_id` —
	 *  the item itself, or the run / club / route that carries it. Null when
	 *  no page can show it to a moderator. */
	path: ((pageId: string) => string) | null;
}

// A Record over the union, so a kind added to `reports.target_kind` fails
// to compile here until it has a label and a decision about its link.
export const REPORT_TARGETS: Record<ReportTargetKind, ReportTargetSpec> = {
	user: { labelKey: 'admin.reports.kind.user', path: (id) => `/u/${id}` },
	// /clubs/[slug] forwards a club uuid to its canonical slug URL.
	club: { labelKey: 'admin.reports.kind.club', path: (id) => `/clubs/${id}` },
	route: { labelKey: 'admin.reports.kind.route', path: (id) => `/routes/${id}` },
	run: { labelKey: 'admin.reports.kind.run', path: (id) => `/runs/${id}` },
	comment: { labelKey: 'admin.reports.kind.comment', path: (id) => `/runs/${id}` },
	club_post: { labelKey: 'admin.reports.kind.clubPost', path: (id) => `/clubs/${id}` },
	route_review: { labelKey: 'admin.reports.kind.routeReview', path: (id) => `/routes/${id}` },
	// The thread belongs to its two participants; the evidence is the
	// report-time snapshot on each report.
	direct_message: { labelKey: 'admin.reports.kind.directMessage', path: null },
	// Reported only as an organiser name dispute (decisions § 2441).
	training_plan: { labelKey: 'admin.reports.kind.trainingPlan', path: (id) => disputeTargetHref('training_plan', id) },
	gym_routine: { labelKey: 'admin.reports.kind.gymRoutine', path: (id) => disputeTargetHref('gym_routine', id) },
	challenge: { labelKey: 'admin.reports.kind.challenge', path: (id) => disputeTargetHref('challenge', id) },
	race_listing: { labelKey: 'admin.reports.kind.raceListing', path: (id) => disputeTargetHref('race_listing', id) },
	// A course page is keyed by region, park and course slugs, not an id, so
	// the detail's course panel loads the course and links it (decisions § 2449).
	park_course: { labelKey: 'admin.reports.kind.parkCourse', path: null },
	// The group belongs to its members; the evidence is the title and inviter
	// snapshotted on each report.
	group_invite: { labelKey: 'admin.reports.kind.groupInvite', path: null },
	// /events/[id] forwards to the event page under its club's slug, and is a
	// posted group run's own page.
	event: { labelKey: 'admin.reports.kind.event', path: (id) => `/events/${id}` },
	// A flagged board time opens its exclude / restore panel on this page
	// (decisions § 2634).
	segment_effort: { labelKey: 'admin.reports.kind.segmentEffort', path: adminEffortHref },
};

export function reportTargetLabelKey(kind: ReportTargetKind): MessageKey | null {
	return REPORT_TARGETS[kind]?.labelKey ?? null;
}

export function reportTargetHref(kind: ReportTargetKind, pageId: string | null): string | null {
	const path = REPORT_TARGETS[kind]?.path;
	if (!path || !pageId) return null;
	return path(pageId);
}

/**
 * Whether the queue's generic "Dismiss" / "Mark reviewed" closes a report of
 * this reason. An organiser dispute has its own actions, and a runner's
 * appeal is answered on the time's panel, which decides the time and tells
 * the runner (`resolve_target_reports` skips both, decisions § 2669).
 */
export function resolvableByQueue(reason: string): boolean {
	return reason !== 'organiser_dispute' && reason !== 'appeal';
}

/// The kinds an admin can hide by hand (`admin_hide_target`, decisions
/// § 2982): an `event` is a posted group run, hidden through its host club;
/// a club event is refused there and hidden through its club instead.
const HIDEABLE: ReadonlySet<string> = new Set<AdminHideTargetKind>(['event', 'club', 'route', 'user']);

export function adminHideKind(kind: ReportTargetKind): AdminHideTargetKind | null {
	return HIDEABLE.has(kind) ? (kind as AdminHideTargetKind) : null;
}

/// The sentence for a refusal `admin_hide_target` raises on purpose, or null
/// for any other failure.
export function adminHideRefusalKey(e: unknown): MessageKey | null {
	const message = e && typeof e === 'object' ? (e as { message?: unknown }).message : null;
	return typeof message === 'string' && message.includes('a club event is hidden through its club')
		? 'admin.reports.hideClubEvent'
		: null;
}
