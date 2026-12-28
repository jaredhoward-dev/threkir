import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';
import {
	applicationFeeCents,
	salesCloseAt,
	registrationOpen,
	resolveRefundEligibility,
	occurrenceRefundState,
	occurrenceRefunds,
	markedOrders,
	canRefundNow,
	refundNowAsks,
	refundNowCopy,
	refundNowRefusalKey,
	buyersOrder,
	cancelOutcome,
	isFreePlace,
	viewerHoldsPlace,
	LIVE_ORDER_STATUSES,
	parseOccurrenceRefundSummary,
	type OccurrenceRefundState,
	type RefundableOrder
} from './paid_registration';
import { SUPPORTED_LOCALES } from '../i18n/locale';
import type { OrderStatus } from '../types';

test('parseOccurrenceRefundSummary: reads the function body and refuses anything else', () => {
	const ok = {
		outcome: 'incomplete',
		initiated: 3,
		already_refunded: 1,
		returned_by_hand: 2,
		released: 0,
		failed: 1,
		failed_order_ids: ['o9']
	};
	assert.deepEqual(parseOccurrenceRefundSummary(ok), ok);
	const done = { ...ok, outcome: 'complete', failed: 0, failed_order_ids: [] };
	assert.deepEqual(parseOccurrenceRefundSummary(done), done);
	const { returned_by_hand: _, ...older } = ok;
	assert.deepEqual(parseOccurrenceRefundSummary(older), { ...ok, returned_by_hand: 0 }, 'a function from before the field');
	// A buyer who erased their account is counted and never named (decisions § 3477).
	const unnamed = { ...ok, failed: 2 };
	assert.deepEqual(parseOccurrenceRefundSummary(unnamed), unnamed);
	const nobodyNamed = { ...ok, failed_order_ids: [] };
	assert.deepEqual(parseOccurrenceRefundSummary(nobodyNamed), nobodyNamed);
	for (const bad of [
		null,
		undefined,
		'complete',
		{ ...ok, outcome: 'ok' },
		{ ...ok, initiated: -1 },
		{ ...ok, released: 1.5 },
		{ ...ok, failed: '1' },
		{ ...ok, failed_order_ids: 'o9' },
		{ ...ok, failed_order_ids: [9] },
		{ ...ok, returned_by_hand: -1 },
		{ ...ok, returned_by_hand: '1' },
		// The shapes that would read a failure as a success.
		{ ...ok, outcome: 'complete' },
		{ ...done, failed_order_ids: ['o9'] },
		{ ...ok, failed_order_ids: ['o9', 'o10'] }
	]) {
		assert.equal(parseOccurrenceRefundSummary(bad), null, JSON.stringify(bad));
	}
});

test('applicationFeeCents: 0 bps yields no fee', () => {
	assert.equal(applicationFeeCents(2200, 0), 0);
});

test('applicationFeeCents: typical take rate floors', () => {
	// 2200 * 1000bps (10%) = 220.0 -> 220
	assert.equal(applicationFeeCents(2200, 1000), 220);
	// 2199 * 1000bps = 219.9 -> floor 219 (never round up = never skim more)
	assert.equal(applicationFeeCents(2199, 1000), 219);
	// 333 * 500bps (5%) = 16.65 -> 16
	assert.equal(applicationFeeCents(333, 500), 16);
});

test('applicationFeeCents: never exceeds the charge, never negative', () => {
	// 100% fee clamps to the amount (would otherwise zero the payout AND
	// trip a Stripe error).
	assert.equal(applicationFeeCents(2200, 10000), 2200);
	// >100% still clamps to the amount.
	assert.equal(applicationFeeCents(2200, 20000), 2200);
	// guards
	assert.equal(applicationFeeCents(-100, 1000), 0);
	assert.equal(applicationFeeCents(2200, -50), 0);
	assert.equal(applicationFeeCents(NaN, 1000), 0);
});

test('salesCloseAt: offset subtracts minutes from start; 0 == start', () => {
	const start = '2026-07-01T18:00:00.000Z';
	assert.equal(salesCloseAt(start, 0), start);
	assert.equal(salesCloseAt(start, 60), '2026-07-01T17:00:00.000Z');
	assert.equal(salesCloseAt('not-a-date', 60), null);
});

const START = '2026-07-01T18:00:00.000Z';

test('registrationOpen: open before close, with capacity headroom', () => {
	const now = new Date('2026-07-01T12:00:00.000Z');
	assert.equal(registrationOpen(now, START, 0, 10, 3, false), 'open');
});

test('registrationOpen: sales window boundary minute', () => {
	// offset 30m -> closes 17:30. One ms before is open; exactly at close
	// is sales_closed.
	const justBefore = new Date('2026-07-01T17:29:59.999Z');
	const atClose = new Date('2026-07-01T17:30:00.000Z');
	assert.equal(registrationOpen(justBefore, START, 30, 10, 0, false), 'open');
	assert.equal(registrationOpen(atClose, START, 30, 10, 0, false), 'sales_closed');
});

test('registrationOpen: sold-out when going >= capacity', () => {
	const now = new Date('2026-07-01T12:00:00.000Z');
	assert.equal(registrationOpen(now, START, 0, 10, 10, false), 'sold_out');
	assert.equal(registrationOpen(now, START, 0, 10, 11, false), 'sold_out');
	// null capacity = unlimited; 0 is zero seats, as checkout and the
	// capacity trigger read it (client_money_parity.test.ts).
	assert.equal(registrationOpen(now, START, 0, null, 999, false), 'open');
	assert.equal(registrationOpen(now, START, 0, 0, 0, false), 'sold_out');
});

test('registrationOpen: already-registered outranks sold-out AND sales-closed', () => {
	const afterClose = new Date('2026-07-02T00:00:00.000Z');
	// Sold out AND past close, but the viewer holds a paid slot.
	assert.equal(
		registrationOpen(afterClose, START, 0, 10, 10, true),
		'already_registered',
	);
});

test('resolveRefundEligibility: no_refund is never eligible', () => {
	const now = new Date('2026-06-01T00:00:00.000Z');
	assert.deepEqual(resolveRefundEligibility('no_refund', now, START), {
		eligible: false,
		fullRefund: false,
	});
});

test('resolveRefundEligibility: full_until_start', () => {
	const before = new Date('2026-07-01T17:59:00.000Z');
	const atStart = new Date('2026-07-01T18:00:00.000Z');
	const after = new Date('2026-07-01T19:00:00.000Z');
	assert.deepEqual(resolveRefundEligibility('full_until_start', before, START), {
		eligible: true,
		fullRefund: true,
	});
	assert.equal(resolveRefundEligibility('full_until_start', atStart, START).eligible, false);
	assert.equal(resolveRefundEligibility('full_until_start', after, START).eligible, false);
});

test('resolveRefundEligibility: full_until_24h cutoff', () => {
	// cutoff = start - 24h = 2026-06-30T18:00.
	const wayBefore = new Date('2026-06-29T00:00:00.000Z');
	const within24h = new Date('2026-06-30T20:00:00.000Z');
	const afterStart = new Date('2026-07-01T19:00:00.000Z');
	assert.equal(resolveRefundEligibility('full_until_24h', wayBefore, START).eligible, true);
	assert.equal(resolveRefundEligibility('full_until_24h', within24h, START).eligible, false);
	assert.equal(resolveRefundEligibility('full_until_24h', afterStart, START).eligible, false);
});

const AT = '2026-07-01T10:00:00Z';
const order = (status: OrderStatus, owed = false, sent = false) => ({
	status,
	refund_owed_at: owed ? AT : null,
	refund_initiated_at: sent ? AT : null
});
const dropped = <T extends ReturnType<typeof order>>(o: T) => ({ ...o, date_dropped_at: AT });

test('occurrenceRefundState: every status lands in one bucket or none', () => {
	type Bucket = keyof OccurrenceRefundState | null;
	const cases: Array<[RefundableOrder, Bucket, Bucket]> = [
		// order, on a cancelled date, on one that is on
		[order('pending'), 'owed', null],
		[order('paid'), 'owed', null],
		[order('partially_refunded'), 'owed', null],
		[order('paid', true), 'owed', 'owed'],
		[order('paid', true, true), 'inFlight', 'inFlight'],
		[order('partially_refunded', true, true), 'inFlight', 'inFlight'],
		[order('refund_failed', true, true), 'returned', 'returned'],
		[order('refunded', true, true), 'done', 'done'],
		[order('refunded'), 'done', 'done'],
		[dropped(order('paid')), 'owed', 'dropped'],
		[dropped(order('partially_refunded')), 'owed', 'dropped'],
		[dropped(order('paid', true)), 'owed', 'owed'],
		[dropped(order('paid', true, true)), 'inFlight', 'inFlight'],
		[dropped(order('refunded')), 'done', 'done'],
		[order('canceled'), null, null],
		[order('failed'), null, null]
	];
	for (const [o, cancelled, on] of cases) {
		for (const [isCancelled, bucket] of [[true, cancelled], [false, on]] as const) {
			const expected: OccurrenceRefundState = { owed: 0, second: 0, inFlight: 0, returned: 0, dropped: 0, settled: 0, done: 0 };
			if (bucket) expected[bucket] = 1;
			assert.deepEqual(occurrenceRefundState([o], isCancelled), expected, JSON.stringify([o, isCancelled]));
		}
	}
	assert.deepEqual(occurrenceRefundState([order('paid'), order('paid', true), order('refunded')], true), {
		owed: 2,
		second: 0,
		inFlight: 0,
		returned: 0,
		dropped: 0,
		settled: 0,
		done: 1
	});
});

test('occurrenceRefunds: one entry per date with a refund, in date order, matched on the instant', () => {
	const on = (instance_start: string, o: ReturnType<typeof order>) => ({ instance_start, ...o });
	assert.deepEqual(
		occurrenceRefunds(
			[
				on('2026-07-15T18:00:00+00:00', order('paid', true)),
				on('2026-07-15T18:00:00+00:00', order('paid')),
				on('2026-07-08T18:00:00+00:00', order('paid')),
				on('2026-07-22T18:00:00+00:00', order('paid')),
				on('not a date', order('refunded'))
			],
			['2026-07-08T18:00:00.000Z', '2026-07-29T18:00:00.000Z']
		),
		[
			{
				instanceStart: '2026-07-08T18:00:00.000Z',
				cancelled: true,
				state: { owed: 1, second: 0, inFlight: 0, returned: 0, dropped: 0, settled: 0, done: 0 }
			},
			{
				instanceStart: '2026-07-15T18:00:00.000Z',
				cancelled: false,
				state: { owed: 1, second: 0, inFlight: 0, returned: 0, dropped: 0, settled: 0, done: 0 }
			}
		]
	);
	const [gone] = occurrenceRefunds([on('2026-07-22T18:00:00+00:00', dropped(order('paid')))], []);
	assert.deepEqual([gone?.cancelled, gone?.state.dropped], [false, 1], 'a dropped date is shown though it was never cancelled');
	assert.deepEqual(occurrenceRefunds([], []), []);
});

test('a payment a person settled is said to be settled, never counted as owed or offered a refund (§ 3503)', () => {
	const settled = (o: RefundableOrder) => ({ ...o, settled: true });
	const none: OccurrenceRefundState = { owed: 0, second: 0, inFlight: 0, returned: 0, dropped: 0, settled: 0, done: 0 };
	for (const [o, cancelled] of [
		[order('paid'), true],
		[order('paid', true), false],
		[order('paid', true, true), true],
		[order('refund_failed', true, true), false],
		[dropped(order('partially_refunded')), false]
	] as const) {
		const state = occurrenceRefundState([settled(o)], cancelled);
		assert.deepEqual(state, { ...none, settled: 1 }, JSON.stringify([o, cancelled]));
		assert.equal(canRefundNow({ instanceStart: AT, cancelled, state }), false);
	}
	assert.deepEqual(occurrenceRefundState([settled(order('refunded'))], true), { ...none, done: 1 });
	assert.deepEqual(occurrenceRefundState([settled(order('paid'))], false), none, 'a place on a date that is on has no refund to speak of');
});

test('markedOrders: the settled ones are marked, and an erased buyer counts without an order (§ 3503)', () => {
	const at = '2026-07-22T18:00:00+00:00';
	const orders = ['a', 'b'].map((id) => ({ id, instance_start: at, ...dropped(order('paid')) }));
	const noneOwed = { erased_owed: 0, second_owed: 0, other_returned: 0 };
	const marked = (settled_order_ids: string[], erased_dropped: number) =>
		occurrenceRefunds(markedOrders(orders, [{ instance_start: at, settled_order_ids, erased_dropped, ...noneOwed }]), []);
	const [mixed] = marked(['a'], 2);
	assert.deepEqual([mixed!.state.settled, mixed!.state.dropped, refundNowAsks(mixed!)], [1, 3, 3]);
	assert.equal(canRefundNow(marked(['a', 'b'], 0)[0]!), false);
	const [erased] = occurrenceRefunds(markedOrders([], [{ instance_start: at, settled_order_ids: [], erased_dropped: 1, ...noneOwed }]), []);
	assert.equal(canRefundNow(erased!), true, 'a date only erased buyers paid for');
	assert.equal(markedOrders(orders, [])[0]!.settled, false);
});

test('markedOrders: a refund owed to an erased buyer is counted until the money is back, and one the bank sent back is never offered again (§ 3529)', () => {
	const at = '2026-07-22T18:00:00+00:00';
	const row = (erased_owed: number, other_returned: number, cancelled: boolean) =>
		occurrenceRefunds(
			markedOrders([], [{ instance_start: at, settled_order_ids: [], erased_dropped: 0, erased_owed, second_owed: 0, other_returned }]),
			cancelled ? [at] : []
		)[0]!;
	const none: OccurrenceRefundState = { owed: 0, second: 0, inFlight: 0, returned: 0, dropped: 0, settled: 0, done: 0 };
	for (const cancelled of [true, false]) {
		assert.deepEqual(row(2, 1, cancelled).state, { ...none, owed: 2, returned: 1 });
		assert.equal(canRefundNow(row(0, 1, cancelled)), false);
	}
	assert.equal(canRefundNow(row(1, 0, true)), true, 'a called-off date tries again, after asking Stripe');
	assert.equal(canRefundNow(row(1, 0, false)), false, 'on a dropped one the hourly retry has it');
});

test('markedOrders: a second payment is counted apart, and Refund now is neither offered for it nor counts it (§ 3537)', () => {
	const at = '2026-07-22T18:00:00+00:00';
	const marks = [{ instance_start: at, settled_order_ids: [], erased_dropped: 0, erased_owed: 0, second_owed: 2, other_returned: 1 }];
	const none: OccurrenceRefundState = { owed: 0, second: 0, inFlight: 0, returned: 0, dropped: 0, settled: 0, done: 0 };
	for (const cancelled of [[at], []]) {
		const [alone] = occurrenceRefunds(markedOrders([], marks), cancelled);
		assert.deepEqual(alone!.state, { ...none, second: 2, returned: 1 });
		assert.equal(canRefundNow(alone!), false, 'the press would find nothing to refund');
	}
	const paid = { id: 'a', instance_start: at, ...order('partially_refunded') };
	assert.deepEqual(occurrenceRefunds(markedOrders([paid], marks), [])[0]!.state, { ...none, second: 2, returned: 1 }, 'the place itself owes nothing');
	const [gone] = occurrenceRefunds(markedOrders([dropped(paid)], marks), []);
	assert.deepEqual([canRefundNow(gone!), refundNowAsks(gone!)], [true, 1], 'the question names only who the press refunds');
});

test('canRefundNow: a called-off date that owes, or a dropped one somebody paid for, never a date that is on', () => {
	const row = (cancelled: boolean, ...orders: RefundableOrder[]) => ({
		instanceStart: AT,
		cancelled,
		state: occurrenceRefundState(orders, cancelled)
	});
	assert.equal(canRefundNow(row(true, order('paid'))), true);
	assert.equal(canRefundNow(row(false, dropped(order('paid')))), true);
	assert.equal(canRefundNow(row(false, order('paid', true))), false, 'owed on a date that is on: the hourly retry has it');
	for (const settled of [order('refunded'), order('refund_failed'), order('paid', true, true)]) {
		assert.equal(canRefundNow(row(true, settled)), false);
		assert.equal(canRefundNow(row(false, dropped(settled))), false);
	}
});

test('refundNowAsks: a dropped date asks and names everyone the press refunds, a cancelled one goes at once', () => {
	const row = (cancelled: boolean, ...orders: RefundableOrder[]) => ({
		instanceStart: AT,
		cancelled,
		state: occurrenceRefundState(orders, cancelled)
	});
	assert.equal(refundNowAsks(row(true, order('paid'), dropped(order('paid')))), null);
	assert.equal(refundNowAsks(row(false, dropped(order('paid')), dropped(order('paid', true)), dropped(order('refunded')))), 2);
});

test('Refund now speaks of refunds and never of cancelling, in every language', () => {
	const done = { outcome: 'complete' as const, initiated: 2, already_refunded: 1, returned_by_hand: 0, released: 0, failed: 0, failed_order_ids: [] };
	assert.deepEqual(refundNowCopy(done), { key: 'clubEvent.refundNowStarted', n: 3, ok: true, byHand: 0 });
	assert.deepEqual(refundNowCopy({ ...done, outcome: 'incomplete', failed: 1, failed_order_ids: ['a'] }), {
		key: 'clubEvent.refundNowIncomplete',
		n: 1,
		ok: false,
		byHand: 0
	});
	assert.deepEqual(refundNowCopy({ ...done, outcome: 'incomplete', failed: 1, failed_order_ids: ['a'], date_back_on: true }), {
		key: 'clubEvent.refundNowStopped',
		n: 1,
		ok: false,
		byHand: 0
	});
	assert.equal(refundNowCopy({ ...done, initiated: 0, already_refunded: 0, released: 1 }), null);

	assert.deepEqual(
		refundNowCopy({ ...done, returned_by_hand: 2 }),
		{ key: 'clubEvent.refundNowStarted', n: 3, ok: true, byHand: 2 },
		'money returned by hand is not among the refunds under way'
	);
	assert.deepEqual(refundNowCopy({ ...done, initiated: 0, already_refunded: 0, returned_by_hand: 1 }), {
		key: 'clubEvent.refundsReturnedByHand',
		n: 1,
		ok: true,
		byHand: 0
	});

	const refusals = ['date_still_on', 'event_not_found', 'stripe_not_configured', 'not_event_organiser', 'refund_failed', ''].map(refundNowRefusalKey);
	assert.deepEqual(refusals, [
		'clubEvent.refundNowDateBackOn',
		'clubEvent.refundNowEventGone',
		'clubEvent.refundNowNotConfigured',
		'clubEvent.refundNowNotOrganiser',
		'clubEvent.refundNowFailed',
		'clubEvent.refundNowFailed'
	]);
	const cancelling = /cancel|abgesagt|absagen|annul|キャンセル/i;
	for (const locale of SUPPORTED_LOCALES) {
		const source = readFileSync(new URL(`../i18n/locales/${locale}.ts`, import.meta.url), 'utf8');
		const lines = source.split('\n').filter((l) => l.includes('"clubEvent.refundNow'));
		assert.equal(lines.length, 10, locale);
		for (const line of lines) assert.doesNotMatch(line, cancelling, locale);
	}
});

test('buyersOrder: the order that holds the place wins over a newer one sent back', () => {
	const back = order('refunded', true, true);
	const live = order('paid');
	assert.equal(buyersOrder([back, live]), live);
	assert.equal(buyersOrder([order('paid', true), live]), live, 'nor does one still being sent back hold it');
	const newest = order('pending');
	assert.equal(buyersOrder([newest, back]), newest);
	assert.equal(buyersOrder([]), null);
});

test('a place is free only while no order holds or may take money for it (§ 3480)', () => {
	assert.equal(isFreePlace('going', null), true);
	for (const status of ['canceled', 'failed', 'refunded', 'refund_failed'] as const) {
		assert.equal(isFreePlace('going', { status }), true, status);
	}
	for (const status of ['pending', 'paid', 'partially_refunded'] as const) {
		assert.equal(isFreePlace('going', { status }), false, status);
	}
	for (const viewer of ['waitlisted', 'maybe', 'declined', null]) {
		assert.equal(isFreePlace(viewer, null), false, String(viewer));
	}
});

test('a paid order holds the place whatever the answer says and whether or not a price is left (§ 3504)', () => {
	for (const viewer of ['maybe', 'declined', 'waitlisted', 'going', null]) {
		for (const priced of [true, false]) {
			assert.equal(viewerHoldsPlace(priced, viewer, order('paid')), true, `${viewer} ${priced}`);
			assert.equal(viewerHoldsPlace(priced, viewer, order('partially_refunded')), true, `${viewer} ${priced}`);
		}
	}
});

test('without money behind it only a going answer on a priced date is a place', () => {
	const none = [null, order('pending'), order('canceled'), order('refunded'), order('refund_failed'), order('paid', true)];
	for (const o of none) {
		const said = o?.status ?? 'no order';
		assert.equal(viewerHoldsPlace(true, 'going', o), true, said);
		assert.equal(viewerHoldsPlace(false, 'going', o), false, said);
		for (const viewer of ['maybe', 'waitlisted', 'declined', null]) {
			assert.equal(viewerHoldsPlace(true, viewer, o), false, `${viewer}, ${said}`);
		}
	}
});

test('a cancel is told by the policy on the order, and an order without one is unknown', () => {
	const start = '2026-07-01T18:00:00Z';
	const twoHoursBefore = new Date('2026-07-01T16:00:00Z');
	const say = (status: OrderStatus, refund_policy: 'full_until_start' | 'full_until_24h' | 'no_refund' | null) =>
		cancelOutcome({ status, refund_policy }, twoHoursBefore, start);
	assert.equal(say('paid', 'full_until_start'), 'refund');
	assert.equal(say('paid', 'full_until_24h'), 'no_refund');
	assert.equal(say('paid', 'no_refund'), 'no_refund');
	assert.equal(say('paid', null), 'unknown');
	assert.equal(say('partially_refunded', null), 'unknown');
	assert.equal(say('pending', null), 'release');
	assert.equal(say('refunded', 'full_until_start'), null);
	assert.equal(cancelOutcome(null, twoHoursBefore, start), null);
});

test('the live order statuses are the ones events-cancel looks for', () => {
	const fn = readFileSync(resolve('../backend/supabase/functions/events-cancel/index.ts'), 'utf-8');
	const list = LIVE_ORDER_STATUSES.map((s) => `'${s}'`).join(', ');
	assert.ok(fn.includes(`.in('status', [${list}])`));
});
