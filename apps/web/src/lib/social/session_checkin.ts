// The pre-session check-in a session plan may ask (issue #1656): one 0-10
// self-reported score under the plan's own question, logged on the gym
// workout as `metadata.session_checkin` (docs/backend/metadata.md). The score
// is health data, so a runner is only asked with health-data consent on
// record; the picker and the logger both read this module.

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
