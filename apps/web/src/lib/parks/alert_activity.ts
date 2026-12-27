// What the park course jobs did, for /admin/park-alerts/activity (issue #1647,
// decisions § 3207): the shape admin_park_alert_activity answers with, read
// strictly, because the RPC returns one jsonb document the generated types say
// nothing about.

export const ACTIVITY_PERIODS = [7, 30, 90, 365] as const;
export type ActivityPeriod = (typeof ACTIVITY_PERIODS)[number];

/** `park_course_alert_closures.ready_reason`, a rail in check_constraint_unions.mjs. */
export type AlertReopenReason = 'alert_ended' | 'end_date';

const OUTCOMES = ['closed', 'dismissed', 'reviewed', 'waiting', 'ambiguous'] as const;
export type AlertOutcome = (typeof OUTCOMES)[number];

const SOURCES = ['alert', 'failing_runs', 'season', 'other'] as const;
/** Which job made a change; `other` is a change with no actor that none of the
 *  known jobs signs, a deleted admin account's among them. */
export type JobSource = (typeof SOURCES)[number];

export interface ActivityCourse {
	id: number;
	at: string;
	course_name: string;
	course_slug: string;
	park_name: string;
	park_slug: string;
	region_code: string;
	alert_title: string | null;
	url: string | null;
}

export interface JobChange extends ActivityCourse {
	action: 'close' | 'reopen';
	source: JobSource;
	note: string | null;
}

export interface HeldReopening extends ActivityCourse {
	reason: AlertReopenReason;
	reopens_on: string | null;
}

/** A flag the sweep found closes its course while `park_course_alert_close`
 *  was off (decisions § 3268, § 3344): stamped, and the course left open. */
export interface WouldClose extends ActivityCourse {
	matched_trail: string | null;
}

export interface ParkAlertActivity {
	reopenEnabled: boolean;
	closeEnabled: boolean;
	wouldClose: WouldClose[];
	outcomes: Record<AlertOutcome, number>;
	changes: JobChange[];
	held: HeldReopening[];
}

function unreadable(what: string): never {
	throw new Error(`park alert activity: unreadable ${what}`);
}

function record(v: unknown, what: string): Record<string, unknown> {
	if (typeof v !== 'object' || v === null || Array.isArray(v)) unreadable(what);
	return v as Record<string, unknown>;
}

function text(v: unknown, what: string): string {
	return typeof v === 'string' ? v : unreadable(what);
}

function maybeText(v: unknown, what: string): string | null {
	return v === null || v === undefined ? null : text(v, what);
}

function count(v: unknown, what: string): number {
	return typeof v === 'number' && Number.isInteger(v) && v >= 0 ? v : unreadable(what);
}

function list(v: unknown, what: string): Record<string, unknown>[] {
	if (!Array.isArray(v)) unreadable(what);
	return v.map((row) => record(row, what));
}

function course(r: Record<string, unknown>): ActivityCourse {
	return {
		id: count(r.id, 'id'),
		at: text(r.at, 'at'),
		course_name: text(r.course_name, 'course_name'),
		course_slug: text(r.course_slug, 'course_slug'),
		park_name: text(r.park_name, 'park_name'),
		park_slug: text(r.park_slug, 'park_slug'),
		region_code: text(r.region_code, 'region_code'),
		alert_title: maybeText(r.alert_title, 'alert_title'),
		url: maybeText(r.url, 'url'),
	};
}

export function parseParkAlertActivity(payload: unknown): ParkAlertActivity {
	const p = record(payload, 'answer');
	if (typeof p.reopen_enabled !== 'boolean') unreadable('reopen_enabled');
	if (typeof p.close_enabled !== 'boolean') unreadable('close_enabled');
	const outcomes = record(p.outcomes, 'outcomes');
	return {
		reopenEnabled: p.reopen_enabled as boolean,
		closeEnabled: p.close_enabled as boolean,
		wouldClose: list(p.would_close, 'would_close').map((r) => ({
			...course(r),
			matched_trail: maybeText(r.matched_trail, 'matched_trail'),
		})),
		outcomes: Object.fromEntries(OUTCOMES.map((o) => [o, count(outcomes[o], o)])) as Record<AlertOutcome, number>,
		changes: list(p.changes, 'changes').map((r) => ({
			...course(r),
			action: r.action === 'close' || r.action === 'reopen' ? r.action : unreadable('action'),
			source: SOURCES.find((s) => s === r.source) ?? 'other',
			note: maybeText(r.note, 'note'),
		})),
		held: list(p.held, 'held').map((r) => ({
			...course(r),
			reason: r.reason === 'alert_ended' || r.reason === 'end_date' ? r.reason : unreadable('reason'),
			reopens_on: maybeText(r.reopens_on, 'reopens_on'),
		})),
	};
}

/** The counts in reading order: what still needs a person first. */
export function outcomeRows(outcomes: Record<AlertOutcome, number>): Array<{ outcome: AlertOutcome; count: number }> {
	return (['waiting', 'ambiguous', 'closed', 'reviewed', 'dismissed'] as const).map((outcome) => ({
		outcome,
		count: outcomes[outcome],
	}));
}

export function isQuiet(a: ParkAlertActivity): boolean {
	return a.changes.length === 0 && a.held.length === 0 && a.wouldClose.length === 0 && OUTCOMES.every((o) => a.outcomes[o] === 0);
}
