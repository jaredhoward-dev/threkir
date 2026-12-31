import { expect, test } from '../fixtures/test';

import { readRows } from '../fixtures/db-read';
import { getAdminClient } from '../fixtures/local-supabase';
import { deleteEvent, insertEvent } from '../fixtures/simulate';
import { USER_A, USER_B, USER_C_PRO } from '../fixtures/users';

/**
 * A host cancelling a paid occurrence refunds every registrant (M8,
 * club_events.md § Refunds, decisions § 1818) — the organiser UI.
 *
 * The live Stripe round-trip (events-cancel `scope: 'occurrence'` creates each
 * refund, charge.refunded flips the orders) needs operator sk_test_ keys. With
 * none configured the function answers 503 `stripe_not_configured`, and what
 * this spec pins is everything reachable without one:
 *   (a) the cancel dialog on a priced class says everyone will be refunded;
 *   (b) a paid occurrence is NOT called off when it cannot be refunded — the
 *       direct insert is refused by `guard_paid_occurrence_cancel`, the page
 *       hands it to the function, the function fails closed, and the organiser
 *       is told so with the occurrence and the order untouched;
 *   (c) a cancelled occurrence that still owes money says so on a fresh load,
 *       naming what is owed, in flight and sent back, and offers Refund now,
 *       which fails closed to an error toast rather than a false success;
 *   (d) one whose orders are all refunded says so and offers nothing to press;
 *   (e) a date still on that owes a refund shows it with no Refund now, which
 *       would call the date off, and the buyer reads why (decisions § 3422);
 *   (f) a date an edit took off the schedule shows who paid for it, and Refund
 *       now on it does not call it off (decisions § 3431, § 3467);
 *   (g) Refund now on a date another organiser put back is refused and changes
 *       nothing (decisions § 3467).
 */

const RICHMOND_CLUB_ID = 'c1111111-0000-0000-0000-000000000001';
const RICHMOND_SLUG = 'richmond-run-club';
const WEEK_MS = 7 * 24 * 3600 * 1000;

/// Whole seconds: `expandInstances` stamps each occurrence with a zero
/// millisecond, so a sub-second start drops its own first occurrence.
function weeksOut(n: number): string {
	return new Date(Math.floor((Date.now() + n * WEEK_MS) / 1000) * 1000).toISOString();
}

async function priceEvent(eventId: string): Promise<() => Promise<void>> {
	const admin = getAdminClient();
	await admin.from('instructor_payout_accounts').upsert({
		user_id: USER_A.id,
		stripe_connect_account_id: `acct_e2e_${USER_A.id.slice(0, 8)}`,
		charges_enabled: true,
		payouts_enabled: true,
		details_submitted: true,
		country: 'US',
		default_currency: 'usd'
	});
	const { error } = await admin.from('event_pricing').insert({
		event_id: eventId,
		instance_start: null,
		price_cents: 2200,
		currency: 'usd',
		modality: 'in_person',
		refund_policy: 'no_refund',
		sales_close_offset_minutes: 0
	});
	if (error) throw new Error(`priceEvent failed: ${error.message}`);
	return async () => {
		await admin.from('event_pricing').delete().eq('event_id', eventId);
		await admin.from('instructor_payout_accounts').delete().eq('user_id', USER_A.id);
	};
}

async function insertOrder(
	eventId: string,
	instanceStart: string,
	buyerId: string,
	status: 'paid' | 'refund_failed' | 'refunded',
	refundInitiated: boolean,
	unseated: 'full' | null = null
): Promise<void> {
	const now = new Date().toISOString();
	const { error } = await getAdminClient()
		.from('event_orders')
		.insert({
			event_id: eventId,
			instance_start: instanceStart,
			buyer_user_id: buyerId,
			host_user_id: USER_A.id,
			stripe_payment_intent_id: `pi_e2e_hc_${buyerId.slice(0, 6)}_${Date.now()}`,
			amount_cents: 2200,
			currency: 'usd',
			platform_fee_cents: 55,
			status,
			paid_at: now,
			refunded_at: status === 'paid' ? null : now,
			refund_initiated_at: refundInitiated ? now : null,
			refund_owed_at: unseated ? now : null,
			unseated_reason: unseated
		});
	if (error) throw new Error(`order insert failed: ${error.message}`);
}

/// The cancel the events-cancel function records, written the way it writes
/// it: as the service role, which is the only role the guard lets cancel an
/// occurrence that still holds money.
async function cancelAsService(eventId: string, instanceStart: string): Promise<void> {
	const { error } = await getAdminClient().from('event_exceptions').insert({
		event_id: eventId,
		instance_start: instanceStart,
		cancelled_by: USER_A.id,
		reason: 'Studio flooded'
	});
	if (error) throw new Error(`exception insert failed: ${error.message}`);
}

test.describe('host cancels a paid occurrence (M8)', () => {
	test.use({ storageState: USER_A.storageStatePath });

	const created: string[] = [];
	const cleanups: (() => Promise<void>)[] = [];

	test.afterEach(async () => {
		const admin = getAdminClient();
		for (const fn of cleanups.splice(0)) {
			try {
				await fn();
			} catch (_) {
				/* best-effort */
			}
		}
		for (const id of created.splice(0)) {
			try {
				await admin.from('event_orders').delete().eq('event_id', id);
				await deleteEvent(id);
			} catch (_) {
				/* best-effort */
			}
		}
	});

	async function pricedClass(title: string, startsAt: string): Promise<string> {
		const id = await insertEvent({
			club_id: RICHMOND_CLUB_ID,
			author_id: USER_A.id,
			title,
			category: 'class',
			discipline: 'Reformer pilates',
			capacity: 10,
			starts_at: startsAt,
			recurrence_freq: 'weekly'
		});
		created.push(id);
		cleanups.push(await priceEvent(id));
		return id;
	}

	test('a paid occurrence is not called off while it cannot be refunded', async ({ page }) => {
		const admin = getAdminClient();
		const title = `e2e-hostcancel ${Date.now()}`;
		const startsAt = weeksOut(1);
		const id = await pricedClass(title, startsAt);
		await insertOrder(id, startsAt, USER_B.id, 'paid', false);

		await page.goto(`/clubs/${RICHMOND_SLUG}/events/${id}`);
		await expect(page.getByRole('heading', { name: title })).toBeVisible({ timeout: 10_000 });

		await expect(page.getByRole('button', { name: 'Cancel this occurrence' })).toHaveCount(0);
		await page.getByTestId('event-actions-trigger').click();
		await page.getByTestId('cancel-occurrence').click();
		const dialog = page.getByRole('dialog');
		// The policy on this class is no_refund; the host cancelling overrides it.
		await expect(dialog.getByTestId('cancel-instance-refund-note')).toContainText(
			/refunded in full/i
		);
		await dialog.getByRole('button', { name: 'Cancel this occurrence' }).click();

		await expect(page.getByText(/payments aren't available right now/i)).toBeVisible({
			timeout: 10_000
		});

		// Nothing changed: no exception row, and the order still holds the money.
		// Positive control for the empty read below: the same query shape sees
		// the order, so an empty exception list is a refusal, not a blind read.
		const orders = await readRows(
			'event_orders by event_id',
			admin.from('event_orders').select('status, refund_initiated_at').eq('event_id', id)
		);
		expect(orders).toEqual([{ status: 'paid', refund_initiated_at: null }]);
		const exceptions = await readRows(
			'event_exceptions by event_id',
			admin.from('event_exceptions').select('instance_start').eq('event_id', id)
		);
		expect(exceptions).toHaveLength(0);
	});

	test('a cancelled occurrence that still owes money says so, and Refund now fails closed', async ({
		page
	}) => {
		const title = `e2e-hostcancel-owed ${Date.now()}`;
		const startsAt = weeksOut(1);
		const id = await pricedClass(title, startsAt);
		await insertOrder(id, startsAt, USER_B.id, 'paid', false);
		await insertOrder(id, startsAt, USER_C_PRO.id, 'paid', true);
		await insertOrder(id, startsAt, USER_A.id, 'refund_failed', true);
		await cancelAsService(id, startsAt);

		// A fresh load lands on the next LIVE occurrence; the debt on the
		// cancelled one is still in front of the organiser.
		await page.goto(`/clubs/${RICHMOND_SLUG}/events/${id}`);
		await expect(page.getByRole('heading', { name: title })).toBeVisible({ timeout: 10_000 });

		const panel = page.getByTestId('occurrence-refunds');
		await expect(panel).toBeVisible();
		await expect(panel).toContainText("1 registrant hasn't been refunded yet.");
		await expect(panel).toContainText('1 refund is in progress.');
		await expect(panel).toContainText('1 refund was sent back by the bank');

		await panel.getByTestId('occurrence-refunds-retry').click();
		// The date is off already, so the answer is about the refund alone.
		await expect(
			page.getByText("Payments aren't available right now, so no refund was started. Try again later.")
		).toBeVisible({ timeout: 10_000 });
		// Still owed: the failure did not clear the panel.
		await expect(panel).toContainText("1 registrant hasn't been refunded yet.");
	});

	test('Refund now is refused for a date put back since the page was read, and leaves it on', async ({ page }) => {
		const title = `e2e-hostcancel-putback ${Date.now()}`;
		const startsAt = weeksOut(1);
		const other = new Date(Date.parse(startsAt) + WEEK_MS).toISOString();
		const id = await pricedClass(title, startsAt);
		await insertOrder(id, startsAt, USER_B.id, 'paid', false);
		await cancelAsService(id, startsAt);
		await insertOrder(id, other, USER_C_PRO.id, 'paid', false);
		await cancelAsService(id, other);
		const answers: { scope: unknown; status: number }[] = [];
		page.on('response', (r) => {
			if (r.request().method() === 'POST' && r.url().includes('/functions/v1/events-cancel')) {
				answers.push({ scope: r.request().postDataJSON()?.scope, status: r.status() });
			}
		});

		await page.goto(`/clubs/${RICHMOND_SLUG}/events/${id}`);
		const retry = page.getByTestId('occurrence-refunds-retry');
		await expect(retry).toHaveCount(2, { timeout: 10_000 });
		const { error } = await getAdminClient()
			.from('event_exceptions')
			.delete()
			.eq('event_id', id)
			.eq('instance_start', startsAt);
		if (error) throw new Error(`putting the date back failed: ${error.message}`);

		await page.locator(`[data-refunds="${startsAt}"]`).getByTestId('occurrence-refunds-retry').click();
		await expect(page.getByText('This date is back on, so nothing was refunded.')).toBeVisible({
			timeout: 10_000
		});
		await expect(retry).toHaveCount(1, { timeout: 10_000 });
		expect(answers).toEqual([{ scope: 'refund', status: 409 }]);
		const paid = await readRows(
			'the payment for the date that is on',
			getAdminClient()
				.from('event_orders')
				.select('status, refund_owed_at, refund_initiated_at')
				.eq('event_id', id)
				.eq('instance_start', startsAt)
		);
		expect(paid).toEqual([{ status: 'paid', refund_owed_at: null, refund_initiated_at: null }]);
		const off = await readRows(
			'the dates still called off',
			getAdminClient().from('event_exceptions').select('instance_start').eq('event_id', id)
		);
		expect(off.map((row) => Date.parse(row.instance_start))).toEqual([Date.parse(other)]);
		// The date that is still off can be refunded next.
		await expect(retry).toHaveAttribute('aria-disabled', 'false');
		await retry.click();
		await expect.poll(() => answers.at(-1)).toEqual({ scope: 'refund', status: 503 });
	});

	test('a cancelled occurrence with every order refunded says the refunds are done and offers nothing to press', async ({ page }) => {
		const title = `e2e-hostcancel-settled ${Date.now()}`;
		const startsAt = weeksOut(1);
		const id = await pricedClass(title, startsAt);
		await insertOrder(id, startsAt, USER_B.id, 'refunded', true);
		await cancelAsService(id, startsAt);

		await page.goto(`/clubs/${RICHMOND_SLUG}/events/${id}`);
		await expect(page.getByRole('heading', { name: title })).toBeVisible({ timeout: 10_000 });
		// Positive control first: the page knows about the cancelled occurrence.
		await expect(page.getByTestId('cancelled-occurrences')).toBeVisible();
		const panel = page.getByTestId('occurrence-refunds');
		await expect(panel).toContainText('1 refund is done.');
		await expect(panel.getByTestId('occurrence-refunds-retry')).toHaveCount(0);
	});

	test('a payment settled by hand is said to be settled and has nothing to press', async ({ page }) => {
		const title = `e2e-hostcancel-hand ${Date.now()}`;
		const startsAt = weeksOut(1);
		const id = await pricedClass(title, startsAt);
		await insertOrder(id, startsAt, USER_B.id, 'paid', false);
		await cancelAsService(id, startsAt);

		await page.goto(`/clubs/${RICHMOND_SLUG}/events/${id}`);
		const panel = page.getByTestId('occurrence-refunds');
		await expect(panel.getByTestId('occurrence-refunds-retry')).toHaveCount(1);

		const admin = getAdminClient();
		const { data: order, error } = await admin.from('event_orders').select('id').eq('event_id', id).single();
		if (error) throw new Error(`order read failed: ${error.message}`);
		const { error: settleError } = await admin
			.from('payment_problem_settlements')
			.insert({ problem_id: order.id, reason: 'refund_returned', note: 'bank transfer' });
		if (settleError) throw new Error(`settling failed: ${settleError.message}`);

		await page.reload();
		await expect(panel).toContainText('1 payment was settled by hand');
		await expect(panel.getByTestId('occurrence-refunds-retry')).toHaveCount(0);
	});

	test('Refund now says apart who had been paid back by hand', async ({ page, mockRoute }) => {
		const title = `e2e-hostcancel-byhand ${Date.now()}`;
		const startsAt = weeksOut(1);
		const id = await pricedClass(title, startsAt);
		await insertOrder(id, startsAt, USER_B.id, 'paid', false);
		await cancelAsService(id, startsAt);
		let initiated = 1;
		await mockRoute(page, '**/functions/v1/events-cancel', (route) =>
			route.request().method() === 'POST'
				? route.fulfill({
						status: 200,
						contentType: 'application/json',
						headers: { 'access-control-allow-origin': '*' },
						body: JSON.stringify({
							ok: true,
							action: 'date_refunded',
							refunds: {
								outcome: 'complete',
								initiated,
								already_refunded: 0,
								returned_by_hand: 2,
								released: 0,
								failed: 0,
								failed_order_ids: []
							}
						})
					})
				: route.fallback()
		);

		await page.goto(`/clubs/${RICHMOND_SLUG}/events/${id}`);
		const retry = page.getByTestId('occurrence-refunds-retry');
		await retry.click();
		await expect(
			page.getByText('1 registrant is being refunded in full. 2 registrants were already paid back another way.')
		).toBeVisible({ timeout: 10_000 });

		initiated = 0;
		await retry.click();
		await expect(page.getByText('2 registrants were already paid back another way.', { exact: true })).toBeVisible({
			timeout: 10_000
		});
	});

	test('a date still on shows the refund it owes, with no button that would call the date off', async ({ page }) => {
		const title = `e2e-livedate-owed ${Date.now()}`;
		const startsAt = weeksOut(1);
		const id = await pricedClass(title, startsAt);
		await insertOrder(id, startsAt, USER_B.id, 'paid', false, 'full');
		// Positive control: a seat that is simply paid for is not a refund.
		await insertOrder(id, startsAt, USER_C_PRO.id, 'paid', false);

		await page.goto(`/clubs/${RICHMOND_SLUG}/events/${id}`);
		const panel = page.getByTestId('occurrence-refunds');
		await expect(panel).toContainText("1 registrant hasn't been refunded yet.");
		await expect(panel).toContainText('We try again every hour.');
		await expect(panel.getByTestId('occurrence-refunds-retry')).toHaveCount(0);
	});

	test('a second payment is counted on a cancelled date, with nothing to press for it', async ({ page }) => {
		const title = `e2e-hostcancel-twice ${Date.now()}`;
		const startsAt = weeksOut(1);
		const id = await pricedClass(title, startsAt);
		await insertOrder(id, startsAt, USER_B.id, 'refunded', true);
		await cancelAsService(id, startsAt);
		const admin = getAdminClient();
		const { data: order, error } = await admin.from('event_orders').select('id').eq('event_id', id).single();
		if (error) throw new Error(`order read failed: ${error.message}`);
		const paymentIntent = `pi_e2e_second_${Date.now()}`;
		cleanups.push(async () => {
			await admin.from('unmatched_payments').update({ state: 'refunded' }).eq('stripe_payment_intent_id', paymentIntent);
		});
		const { error: secondError } = await admin.from('unmatched_payments').insert({
			stripe_payment_intent_id: paymentIntent,
			reason: 'second_payment',
			state: 'refund_due',
			record_id: order.id,
			amount_cents: 2200,
			currency: 'usd'
		});
		if (secondError) throw new Error(`second payment insert failed: ${secondError.message}`);

		await page.goto(`/clubs/${RICHMOND_SLUG}/events/${id}`);
		const panel = page.getByTestId('occurrence-refunds');
		await expect(panel).toContainText("1 extra payment for a place already paid for hasn't been refunded yet.");
		await expect(panel).toContainText('We try again every hour.');
		await expect(panel).toContainText('1 refund is done.');
		await expect(panel.getByTestId('occurrence-refunds-retry')).toHaveCount(0);
	});

	test('a date the series no longer has shows who paid for it, and Refund now asks first and does not call it off', async ({ page }) => {
		const title = `e2e-dropped ${Date.now()}`;
		const [first, second] = [weeksOut(1), weeksOut(2)];
		const id = await pricedClass(title, first);
		await insertOrder(id, second, USER_B.id, 'paid', false);
		// Positive control: the date that stays has a payment too.
		await insertOrder(id, first, USER_C_PRO.id, 'paid', false);
		const { error } = await getAdminClient().from('events').update({ recurrence_until: first }).eq('id', id);
		if (error) throw new Error(`ending the series failed: ${error.message}`);

		await page.goto(`/clubs/${RICHMOND_SLUG}/events/${id}`);
		const panel = page.getByTestId('occurrence-refunds');
		await expect(panel).toContainText('1 registrant paid for this date, which is no longer on the schedule');
		await expect(panel.getByTestId('occurrence-refunds-retry')).toHaveCount(1);

		const sent: unknown[] = [];
		page.on('request', (r) => {
			if (r.method() === 'POST' && r.url().includes('/functions/v1/events-cancel')) {
				sent.push(r.postDataJSON()?.scope);
			}
		});
		const retry = page.locator(`[data-refunds="${second}"]`).getByTestId('occurrence-refunds-retry');
		const dialog = page.getByRole('dialog');
		await retry.click();
		await expect(dialog).toContainText(/Refund 1 person who paid for .+\?/);
		await expect(dialog).toContainText("This can't be undone.");
		await dialog.getByRole('button', { name: 'Cancel' }).click();
		await expect(dialog).toHaveCount(0);

		await retry.click();
		await dialog.getByRole('button', { name: 'Refund now' }).click();
		// Refused for want of Stripe and not as a date that is still on.
		await expect(page.getByText(/so no refund was started/i)).toBeVisible({ timeout: 10_000 });
		// One request over both rounds: backing out sent none.
		expect(sent).toEqual(['refund']);
		await expect(panel).toContainText('1 registrant paid for this date');
		const off = await readRows(
			'event_exceptions by event_id',
			getAdminClient().from('event_exceptions').select('instance_start').eq('event_id', id)
		);
		expect(off).toHaveLength(0);
	});

	test('a buyer whose payment came back is told why and how much', async ({ page }) => {
		const title = `e2e-returned ${Date.now()}`;
		const startsAt = weeksOut(1);
		const id = await pricedClass(title, startsAt);
		await insertOrder(id, startsAt, USER_A.id, 'refunded', true, 'full');

		await page.goto(`/clubs/${RICHMOND_SLUG}/events/${id}`);
		await expect(page.getByTestId('returned-payment')).toContainText(
			/was full when you paid, so your (US)?\$22\.00 goes back to you/
		);
	});
});
