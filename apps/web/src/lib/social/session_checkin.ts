// The pre-session check-in a session plan may ask (issue #1656): one 0-10
// self-reported score under the plan's own question, logged on the gym
// workout as `metadata.session_checkin` (docs/backend/metadata.md). The score
// is health data, so a runner is only asked with health-data consent on
// record; the picker and the logger both read this module.
//
// Dart twin: apps/mobile_android/lib/session_checkin.dart — keep in lockstep
// (same algorithm, edge cases, outputs, and test count).

export const SESSION_CHECKIN_MIN = 0;
export const SESSION_CHECKIN_MAX = 10;
export const SESSION_CHECKIN_LABEL_MAX = 120;

export interface SessionCheckin {
	label: string;
	score: number;
}

export const SESSION_CHECKIN_SCORES: readonly number[] = Array.from(
	{ length: SESSION_CHECKIN_MAX - SESSION_CHECKIN_MIN + 1 },
	(_, i) => SESSION_CHECKIN_MIN + i
);

export function isSessionCheckinScore(v: unknown): v is number {
	return (
		typeof v === 'number' &&
		Number.isInteger(v) &&
		v >= SESSION_CHECKIN_MIN &&
		v <= SESSION_CHECKIN_MAX
	);
}

/** Read a stored check-in of unknown shape; anything else is no check-in. */
export function parseSessionCheckin(raw: unknown): SessionCheckin | null {
	if (!raw || typeof raw !== 'object' || Array.isArray(raw)) return null;
	const r = raw as Record<string, unknown>;
	if (typeof r.label !== 'string' || r.label.trim() === '') return null;
	if (!isSessionCheckinScore(r.score)) return null;
	return { label: r.label, score: r.score };
}

/** The plan's question, or null when the plan does not ask. */
export function sessionCheckinLabel(plan: { checkin_label?: string | null }): string | null {
	const label = plan.checkin_label?.trim();
	return label ? label : null;
}

/** Whether the runner sees the picker: the plan asks and consent is on record. */
export function shouldAskSessionCheckin(
	plan: { checkin_label?: string | null },
	healthDataConsented: boolean
): boolean {
	return healthDataConsented && sessionCheckinLabel(plan) !== null;
}

/**
 * The runner's last check-in for this plan: the newest row (rows are
 * newest-started first) of this plan whose `metadata.session_checkin` is a
 * valid check-in, read with parseSessionCheckin so a blank label or an
 * out-of-range score is passed over, not shown.
 */
export function lastSessionCheckin(
	rows: readonly { metadata?: unknown }[],
	planId: string
): SessionCheckin | null {
	for (const row of rows) {
		const md = row.metadata;
		if (!md || typeof md !== 'object' || Array.isArray(md)) continue;
		const m = md as Record<string, unknown>;
		if (m.session_plan_id !== planId) continue;
		const checkin = parseSessionCheckin(m.session_checkin);
		if (checkin) return checkin;
	}
	return null;
}
