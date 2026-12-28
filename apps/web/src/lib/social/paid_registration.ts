/// Pure fee / sales-window / refund-policy helpers for paid event
/// registration (club_events.md slice P1). No Supabase, no Stripe, no
/// I/O — everything here is deterministic so it can be unit-tested
/// without a network or a database (paid_registration.test.ts).
///
/// Web-first per decisions.md §24. The Dart twin lands with mobile
/// register (P3); like nutrition_budget.ts / hydration.ts this file is
/// web-only for now (no parity-pair obligation yet).

import type { EventOrder, RefundPolicy } from '#lib/types.ts';

/// The platform's application fee for a destination charge, in cents.
///
/// `platformFeeBps` is basis points (1% = 100 bps). The fee is floored
/// (Stripe wants an integer cent amount and we never round *up* — that
/// would skim more than the configured rate), clamped to be non-negative,
/// and never allowed to exceed the charge itself (`application_fee_amount`
/// > the amount is a Stripe error, and a 100%+ fee would zero the host's
/// payout). A 0-bps platform (the seed-adoption default) yields 0.
export function applicationFeeCents(amountCents: number, platformFeeBps: number): number {
	if (!Number.isFinite(amountCents) || !Number.isFinite(platformFeeBps)) return 0;
	if (amountCents <= 0 || platformFeeBps <= 0) return 0;
	const fee = Math.floor((amountCents * platformFeeBps) / 10000);
	return Math.max(0, Math.min(fee, amountCents));
}

/// When sales close for an instance: `offsetMinutes` before its start.
/// A 0 offset means sales stay open right up to the start time. Returns
/// the absolute close instant as an ISO string, or null if the instance
/// start is unparseable (caller treats null as "no window enforced").
export function salesCloseAt(instanceStartIso: string, offsetMinutes: number): string | null {
	const startMs = Date.parse(instanceStartIso);
	if (Number.isNaN(startMs)) return null;
	const offset = Number.isFinite(offsetMinutes) ? offsetMinutes : 0;
	return new Date(startMs - offset * 60_000).toISOString();
}

export type RegistrationState =
	| 'open'
	| 'sales_closed'
	| 'sold_out'
	| 'already_registered';

/// Resolve whether registration is open for a viewer on a priced event.
///
/// Precedence is deliberate and pinned by tests:
///   1. `already_registered` — if the viewer already holds a paid slot,
///      that wins over everything (we show "You're registered", never
///      "sold out", to someone who already has a seat).
///   2. `sold_out` — capacity reached. Only a null capacity is unlimited: 0
///      is zero seats, as `capacityDecision` in events-checkout and the
///      `enforce_event_capacity` trigger read it, so the page never offers a
///      Register press the checkout is certain to refuse.
///   3. `sales_closed` — past the sales-close instant, or an occurrence whose
///      start cannot be read (checkout's `isSalesWindowOpen` refuses that
///      sale, so the page must not offer it).
///   4. `open`.
///
/// `_shared/client_money_parity.test.ts` runs this against the server's
/// decision over the same grid.
///
/// `goingCount` should already include pending soft-reservations that
/// count toward capacity (the server holds them); the client passes the
/// confirmed-plus-reserved count it has.
export function registrationOpen(
	now: Date,
	instanceStartIso: string,
	offsetMinutes: number,
	capacity: number | null,
	goingCount: number,
	viewerHasPaidOrder: boolean,
): RegistrationState {
	if (viewerHasPaidOrder) return 'already_registered';
	if (capacity != null && goingCount >= capacity) return 'sold_out';
	const closeIso = salesCloseAt(instanceStartIso, offsetMinutes);
	if (closeIso == null || now.getTime() >= Date.parse(closeIso)) return 'sales_closed';
	return 'open';
}

export interface RefundEligibility {
	eligible: boolean;
	/// Whether a full (vs partial) refund is owed. In P1 a refund is
	/// always full-or-nothing per policy (no proration), so `fullRefund`
	/// equals `eligible`; it's a distinct field so a future partial-refund
	/// policy can diverge without changing call sites.
	fullRefund: boolean;
}

/// Resolve a buyer self-cancel refund per the event's policy. Honoured in
/// P2 (P1 refunds are manual via the Stripe dashboard), but the rule is
/// pure and pinned now so the automation can lean on it later.
///   - 'no_refund' — never eligible.
///   - 'full_until_start' — eligible up to the instance start.
///   - 'full_until_24h' — eligible up to 24h before the instance start.
export function resolveRefundEligibility(
	policy: RefundPolicy,
	now: Date,
	instanceStartIso: string,
): RefundEligibility {
	const startMs = Date.parse(instanceStartIso);
	if (Number.isNaN(startMs)) return { eligible: false, fullRefund: false };
	const nowMs = now.getTime();
	let cutoffMs: number;
	switch (policy) {
		case 'no_refund':
			return { eligible: false, fullRefund: false };
		case 'full_until_start':
			cutoffMs = startMs;
			break;
		case 'full_until_24h':
			cutoffMs = startMs - 24 * 60 * 60_000;
			break;
		default:
			return { eligible: false, fullRefund: false };
	}
	const eligible = nowMs < cutoffMs;
	return { eligible, fullRefund: eligible };
}

/// The per-order refund summary the events-cancel function returns for an
/// occurrence cancel (`summarizeOccurrenceRefunds` in its lib.ts).
export interface OccurrenceRefundSummary {
	outcome: 'complete' | 'incomplete';
	initiated: number;
	already_refunded: number;
	/** Money a person returned outside Stripe before the press, so none is on its way. */
	returned_by_hand: number;
	released: number;
	failed: number;
	/** Shorter than `failed` when a buyer has erased their account: counted, not named. */
	failed_order_ids: string[];
	/** The date was put back part-way: the `failed` ones were left alone and are not owed. */
	date_back_on?: true;
}

/// Read that summary off the wire, or null when it is not one. A body that
/// cannot be read is never taken for success: a host told "done" while a
/// registrant's money is still held has no reason to look again.
export function parseOccurrenceRefundSummary(raw: unknown): OccurrenceRefundSummary | null {
	if (typeof raw !== 'object' || raw === null) return null;
	const r = raw as Record<string, unknown>;
	if (r.outcome !== 'complete' && r.outcome !== 'incomplete') return null;
	const counts = ['initiated', 'already_refunded', 'released', 'failed'] as const;
	for (const k of counts) {
		const v = r[k];
		if (typeof v !== 'number' || !Number.isInteger(v) || v < 0) return null;
	}
	// Absent from a function deployed before the field.
	const byHand = r.returned_by_hand ?? 0;
	if (typeof byHand !== 'number' || !Number.isInteger(byHand) || byHand < 0) return null;
	const ids = r.failed_order_ids;
	if (!Array.isArray(ids) || !ids.every((id) => typeof id === 'string')) return null;
	if (ids.length > (r.failed as number)) return null;
	if ((r.outcome === 'complete') !== (r.failed === 0)) return null;
	return {
		outcome: r.outcome,
		initiated: r.initiated as number,
		already_refunded: r.already_refunded as number,
		returned_by_hand: byHand,
		released: r.released as number,
		failed: r.failed as number,
		failed_order_ids: ids as string[],
		...(r.date_back_on === true ? { date_back_on: true as const } : {})
	};
}

export type RefundableOrder = Pick<EventOrder, 'status' | 'refund_owed_at' | 'refund_initiated_at'> &
	Partial<Pick<EventOrder, 'date_dropped_at'>> & { settled?: boolean; second?: boolean };

/// The buyer's order the page speaks for: one that still holds their place, even
/// when a later payment for the same date was sent back, else the newest.
export function buyersOrder<T extends RefundableOrder>(newestFirst: readonly T[]): T | null {
	return newestFirst.find(holdsPlace) ?? newestFirst[0] ?? null;
}

export function holdsPlace(o: RefundableOrder): boolean {
	return (o.status === 'paid' || o.status === 'partially_refunded') && !o.refund_owed_at;
}

/// Whether the viewer has a place on this date that the page must not sell them
/// again. The order decides, not only the answer: an older phone could move a
/// paid place to Maybe or delete it, and a host could take the price off, and
/// the money still stands behind it (decisions § 3504). An open checkout is not
/// a place, so its buyer is still offered Register, which resumes it.
export function viewerHoldsPlace(
	priced: boolean,
	viewerStatus: string | null,
	order: RefundableOrder | null
): boolean {
	return (priced && viewerStatus === 'going') || (order !== null && holdsPlace(order));
}

/// What pressing Cancel does to this order, as `selfCancelAction` in
/// events-cancel/lib.ts decides it: by the policy the order was sold under,
/// whatever the event says now. `unknown` is an order that does not say, which
/// goes to the host. Null for an order there is nothing to cancel on.
export function cancelOutcome(
	order: Pick<EventOrder, 'status' | 'refund_policy'> | null,
	now: Date,
	instanceStartIso: string
): 'release' | 'refund' | 'no_refund' | 'unknown' | null {
	if (order?.status === 'pending') return 'release';
	if (order?.status !== 'paid' && order?.status !== 'partially_refunded') return null;
	if (!order.refund_policy) return 'unknown';
	return resolveRefundEligibility(order.refund_policy, now, instanceStartIso).eligible
		? 'refund'
		: 'no_refund';
}

/// Orders that hold money or may yet take it, and so belong to the paid cancel.
/// The set `events-cancel` looks for when a buyer cancels.
export const LIVE_ORDER_STATUSES = ['pending', 'paid', 'partially_refunded'] as const;

/// A place on a priced date that no payment stands behind: taken while the date
/// was free. It stays free, and leaving it is an answer, not a refund
/// (decisions § 3480).
export function isFreePlace(
	viewerStatus: string | null,
	order: Pick<EventOrder, 'status'> | null
): boolean {
	return (
		viewerStatus === 'going' &&
		!LIVE_ORDER_STATUSES.some((live) => live === order?.status)
	);
}

/// Where the refunds of one occurrence stand, for its organisers. Each order
/// lands in at most one bucket:
///   owed      money to go back with no refund created yet: any charged order or
///             open reservation of a cancelled occurrence, and on a live one the
///             payments that bought no place (`refund_owed_at`).
///   inFlight  the refund was created and is waiting on charge.refunded.
///   returned  `refund_failed`: the bank sent the refund back and a person has
///             to return it another way, so trying again cannot help.
///   dropped   paid for a date an edit has since taken off the schedule, and not
///             refunded: the host may have moved the class, so it waits for them
///             to press Refund now or call the date off (decisions § 3467).
///   settled   any of the four above that a person has dealt with by hand: paid
///             back another way, or kept by the buyer for another date.
///   second    owed because somebody paid twice. The hourly retry sends it back and
///             Refund now does not reach it, so it is never part of `owed`.
///   done      refunded.
export interface OccurrenceRefundState {
	owed: number;
	second: number;
	inFlight: number;
	returned: number;
	dropped: number;
	settled: number;
	done: number;
}

export function occurrenceRefundState(
	orders: readonly RefundableOrder[],
	cancelled: boolean
): OccurrenceRefundState {
	const state: OccurrenceRefundState = { owed: 0, second: 0, inFlight: 0, returned: 0, dropped: 0, settled: 0, done: 0 };
	for (const o of orders) {
		const bucket = refundBucket(o, cancelled);
		if (bucket) state[o.settled && bucket !== 'done' ? 'settled' : bucket] += 1;
	}
	return state;
}

function refundBucket(o: RefundableOrder, cancelled: boolean): keyof OccurrenceRefundState | null {
	if (o.second) return 'second';
	if (o.status === 'refunded') return 'done';
	if (o.status === 'refund_failed') return 'returned';
	if (o.status === 'pending') return cancelled ? 'owed' : null;
	if (o.status !== 'paid' && o.status !== 'partially_refunded') return null;
	if (o.refund_initiated_at) return 'inFlight';
	if (cancelled || o.refund_owed_at) return 'owed';
	return o.date_dropped_at ? 'dropped' : null;
}

/// One date of `event_refund_marks`: what the orders alone cannot say.
export interface RefundMarks {
	instance_start: string;
	settled_order_ids: string[];
	/** Payments for a dropped date whose buyers have erased their account: a count, never a name. */
	erased_dropped: number;
	/** The same, for payments a refund is owed on and Stripe has not taken yet. */
	erased_owed: number;
	/** Second payments still owed back, whose orders say nothing of them. */
	second_owed: number;
	/** Refunds, whole or in part, the bank sent back beside the `refund_failed` orders. */
	other_returned: number;
}

/// The orders with those marks on them. A payment no order speaks of, an erased
/// buyer's or a second one, joins as one with nothing to tell it apart (decisions
/// § 3503, § 3537).
export function markedOrders<T extends RefundableOrder & { id: string; instance_start: string }>(
	orders: readonly T[],
	marks: readonly RefundMarks[]
): Array<RefundableOrder & { instance_start: string }> {
	const settled = new Set(marks.flatMap((m) => m.settled_order_ids));
	const more = (n: number, at: string, status: 'paid' | 'refund_failed', owed: string | null, second = false) =>
		Array.from({ length: n }, () => ({
			instance_start: at,
			status,
			refund_owed_at: owed,
			refund_initiated_at: null,
			date_dropped_at: at,
			second
		}));
	return [
		...orders.map((o) => ({ ...o, settled: settled.has(o.id) })),
		...marks.flatMap((m) => [
			...more(m.erased_dropped, m.instance_start, 'paid', null),
			...more(m.erased_owed, m.instance_start, 'paid', m.instance_start),
			...more(m.second_owed, m.instance_start, 'paid', m.instance_start, true),
			...more(m.other_returned, m.instance_start, 'refund_failed', null)
		])
	];
}

export interface OccurrenceRefunds {
	instanceStart: string;
	cancelled: boolean;
	state: OccurrenceRefundState;
}

/// Whether the host can press Refund now for a date: it is called off and owes
/// money, or an edit took it off the event and someone paid for it. The server
/// refuses a date that is still on (decisions § 3467).
export function canRefundNow(row: OccurrenceRefunds): boolean {
	return row.state.dropped > 0 || (row.cancelled && row.state.owed > 0);
}

/// What Refund now says when the server answered. Null when there was nothing to
/// refund. None of these speak of cancelling: the date was off already. `byHand`
/// is how many to add in a second sentence, once a first one speaks of refunds
/// that are under way (decisions § 3491).
export function refundNowCopy(refunds: OccurrenceRefundSummary): {
	key:
		| 'clubEvent.refundNowStarted'
		| 'clubEvent.refundsReturnedByHand'
		| 'clubEvent.refundNowIncomplete'
		| 'clubEvent.refundNowStopped';
	n: number;
	ok: boolean;
	byHand: number;
} | null {
	if (refunds.outcome === 'incomplete') {
		const key = refunds.date_back_on ? 'clubEvent.refundNowStopped' : 'clubEvent.refundNowIncomplete';
		return { key, n: refunds.failed, ok: false, byHand: 0 };
	}
	const n = refunds.initiated + refunds.already_refunded;
	const byHand = refunds.returned_by_hand;
	if (n > 0) return { key: 'clubEvent.refundNowStarted', n, ok: true, byHand };
	return byHand > 0 ? { key: 'clubEvent.refundsReturnedByHand', n: byHand, ok: true, byHand: 0 } : null;
}

/// How many people the question before Refund now names, or null when it asks
/// nothing. A cancelled date was confirmed when it was cancelled. A dropped one was
/// not, and its host may have agreed another date with the people who paid.
export function refundNowAsks(row: OccurrenceRefunds): number | null {
	return row.cancelled ? null : row.state.dropped + row.state.owed;
}

/// The sentence for a Refund now that threw, by the function's machine code.
export function refundNowRefusalKey(
	code: string
):
	| 'clubEvent.refundNowNotConfigured'
	| 'clubEvent.refundNowNotOrganiser'
	| 'clubEvent.refundNowDateBackOn'
	| 'clubEvent.refundNowEventGone'
	| 'clubEvent.refundNowFailed' {
	if (code === 'date_still_on') return 'clubEvent.refundNowDateBackOn';
	if (code === 'event_not_found') return 'clubEvent.refundNowEventGone';
	if (code === 'stripe_not_configured') return 'clubEvent.refundNowNotConfigured';
	if (code === 'not_event_organiser') return 'clubEvent.refundNowNotOrganiser';
	return 'clubEvent.refundNowFailed';
}

/// One entry per occurrence with anything to say about its refunds, in date
/// order. Matched on the instant rather than the text, because PostgREST renders
/// `+00:00` where the exception list may carry `Z`.
export function occurrenceRefunds(
	orders: ReadonlyArray<RefundableOrder & { instance_start: string }>,
	cancelledInstanceStarts: readonly string[]
): OccurrenceRefunds[] {
	const cancelled = new Set(cancelledInstanceStarts.map((iso) => Date.parse(iso)));
	const byInstant = new Map<number, RefundableOrder[]>();
	for (const o of orders) {
		const at = Date.parse(o.instance_start);
		if (Number.isNaN(at)) continue;
		byInstant.set(at, [...(byInstant.get(at) ?? []), o]);
	}
	return [...byInstant]
		.sort(([a], [b]) => a - b)
		.map(([at, list]) => ({
			instanceStart: new Date(at).toISOString(),
			cancelled: cancelled.has(at),
			state: occurrenceRefundState(list, cancelled.has(at))
		}))
		.filter(({ state }) => Object.values(state).some((n) => n > 0));
}
