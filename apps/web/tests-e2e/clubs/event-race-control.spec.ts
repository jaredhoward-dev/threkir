import { expect, test } from '../fixtures/test';

import { getAdminClient } from '../fixtures/local-supabase';
import { deleteEvent, insertEvent, insertRaceSession } from '../fixtures/simulate';
import { USER_A, USER_B } from '../fixtures/users';

/**
 * /clubs/[slug]/events/[id] — race control admin surface, exercised
 * across two browser contexts.
 *
 * The event page subscribes to postgres_changes on `race_sessions`
 * (filtered by event_id). When a club admin clicks "Arm race" / "GO"
 * / "End race", the DB write fans out to every subscribed member's
 * page — admins see updated controls, non-admins see the "Race
 * armed" / "Race running" banner. Without realtime fan-out members
 * would only learn the race started when they manually refreshed,
 * which defeats the wrist-app handoff (a member's watch is supposed
 * to flip into recording-armed state the moment the organiser fires
 * Arm — that handoff is driven by the same realtime channel).
 *
 * This spec drives the full Arm → GO → End sequence in the admin
 * context (USER_A — Richmond Run Club owner) and asserts that the
 * member context (USER_B — active member) sees each state transition
 * land WITHOUT a page reload. A regression in any link of the chain
 * (the page's realtime channel filter, the race_sessions publication,
 * RLS on race_sessions for non-admin readers, or the page's
 * `ChangeReads`) would surface as a stale member banner.
 *
 * Per-context auth pattern: instead of `test.use({ storageState })`,
 * which would lock the whole describe to a single auth, each test
 * spins up two contexts via `browser.newContext({ storageState })`
 * so admin + member can co-exist on the same URL within one test.
 */

const SYDNEY_RUN_CLUB_ID = 'c1111111-0000-0000-0000-000000000001';

test.describe('/clubs/[slug]/events/[id] — race control (admin + member multi-context)', () => {
	test('Arm → GO → End: state transitions land in both contexts via realtime', async ({
		browser
	}) => {
		const title = `e2e race-control ${Date.now()}`;
		const eventId = await insertEvent({
			club_id: SYDNEY_RUN_CLUB_ID,
			author_id: USER_A.id,
			title,
			starts_at: new Date(Date.now() + 60 * 60 * 1000).toISOString() // +1h
		});

		const ctxOpts = { locale: 'en-GB', timezoneId: 'UTC' } as const;
		const adminCtx = await browser.newContext({
			...ctxOpts,
			storageState: USER_A.storageStatePath
		});
		const memberCtx = await browser.newContext({
			...ctxOpts,
			storageState: USER_B.storageStatePath
		});

		try {
			const adminPage = await adminCtx.newPage();
			const memberPage = await memberCtx.newPage();

			await Promise.all([
				adminPage.goto(`/clubs/richmond-run-club/events/${eventId}`),
				memberPage.goto(`/clubs/richmond-run-club/events/${eventId}`)
			]);

			// Wait for both to finish their initial load AND for the
			// realtime channel to reach SUBSCRIBED — the page sets
			// data-realtime-ready="true" from the .subscribe() callback.
			// Without this, the admin's Arm click can land before the
			// member's WS handshake completes, the postgres_changes
			// event is dropped, and the banner never appears.
			await Promise.all([
				expect(adminPage.getByRole('heading', { name: title })).toBeVisible({
					timeout: 10_000
				}),
				expect(memberPage.getByRole('heading', { name: title })).toBeVisible({
					timeout: 10_000
				}),
				// 20 s: CI's WS handshake + Realtime subscription is
				// markedly slower than local hardware (locally <2 s, in
				// CI we've seen >10 s under load). The 250 ms post-
				// SUBSCRIBED cushion in the page is additive on top.
				expect(adminPage.locator('.realtime-ready')).toBeVisible({
					timeout: 20_000
				}),
				expect(memberPage.locator('.realtime-ready')).toBeVisible({
					timeout: 20_000
				})
			]);

			// ── Pre-arm state ────────────────────────────────────────
			// Admin sees the Race control panel + "Arm race" button.
			// Member sees neither the panel NOR the armed/running
			// banner. The .race-banner only appears mid-race, and the
			// .race-panel is admin-only (gated on isRaceDirector).
			await expect(adminPage.locator('.race-panel')).toBeVisible();
			await expect(
				adminPage.getByRole('button', { name: 'Arm race' })
			).toBeVisible();
			await expect(memberPage.locator('.race-panel')).toHaveCount(0);
			await expect(memberPage.locator('.race-banner')).toHaveCount(0);

			// ── Arm ──────────────────────────────────────────────────
			await adminPage.getByRole('button', { name: 'Arm race' }).click();

			// Admin context flips locally: GO button now visible.
			await expect(
				adminPage.getByRole('button', { name: 'GO', exact: true })
			).toBeVisible({ timeout: 10_000 });
			// Focus lands on the panel's heading, not on GO, so a held Enter
			// cannot start the race (decisions § 3429).
			await expect(adminPage.locator('#race-control-title')).toBeFocused();

			// Member context picks it up via realtime — armed banner
			// appears WITHOUT a reload. The banner copy is the
			// load-bearing pin: a regression in the banner gating
			// (e.g. raceSession.status === 'armed' check inverted)
			// would surface here.
			await expect(memberPage.locator('.race-banner')).toBeVisible({
				timeout: 15_000
			});
			await expect(memberPage.locator('.race-banner')).toContainText(/Race armed/i);

			// ── GO (start race) ──────────────────────────────────────
			await adminPage.getByRole('button', { name: 'GO', exact: true }).click();

			// Admin flips to "End race".
			await expect(
				adminPage.getByRole('button', { name: 'End race' })
			).toBeVisible({ timeout: 10_000 });

			// Member's banner flips from "armed" to "running" via the
			// same realtime channel (an UPDATE event on race_sessions,
			// not a fresh INSERT — the regression vector here is the
			// page's race handler mistakenly only handling INSERTs).
			await expect(memberPage.locator('.race-banner')).toContainText(
				/Race running/i,
				{ timeout: 15_000 }
			);

			// ── End race ─────────────────────────────────────────────
			// "End race" + "Cancel" both open a ConfirmDialog (role
			// "dialog") with its own confirm button. The page-level
			// "End race" button and the dialog's confirm button share
			// the label, so scope the second click to the dialog.
			await adminPage.getByRole('button', { name: 'End race' }).click();
			await adminPage
				.getByRole('dialog')
				.getByRole('button', { name: 'End race' })
				.click();

			// A finished race is never armed again, so there is no Arm.
			await expect(adminPage.locator('.race-panel')).toContainText(
				'This race is finished.',
				{ timeout: 10_000 }
			);
			await expect(adminPage.getByRole('button', { name: 'Arm race' })).toHaveCount(0);

			// Member's banner clears — race-banner element disappears
			// because raceSession.status flips to 'finished', which is
			// neither 'armed' nor 'running'.
			await expect(memberPage.locator('.race-banner')).toHaveCount(0, {
				timeout: 15_000
			});
		} finally {
			await adminCtx.close();
			await memberCtx.close();
			// deleteEvent cascades to race_sessions + race_pings via FK
			// (migration 20260425_001 — `on delete cascade`).
			await deleteEvent(eventId);
		}
	});

	test('Cancel from armed: armed banner clears for member without End-race detour', async ({
		browser
	}) => {
		// The Cancel button on the armed panel is a different path —
		// it writes status='cancelled' directly, bypassing the
		// 'running' state. Pin separately because the member-side
		// banner-clear logic must accept BOTH 'cancelled' and
		// 'finished' as armed-banner-removal signals.
		const title = `e2e race-cancel ${Date.now()}`;
		const eventId = await insertEvent({
			club_id: SYDNEY_RUN_CLUB_ID,
			author_id: USER_A.id,
			title,
			starts_at: new Date(Date.now() + 60 * 60 * 1000).toISOString()
		});

		const ctxOpts = { locale: 'en-GB', timezoneId: 'UTC' } as const;
		const adminCtx = await browser.newContext({
			...ctxOpts,
			storageState: USER_A.storageStatePath
		});
		const memberCtx = await browser.newContext({
			...ctxOpts,
			storageState: USER_B.storageStatePath
		});

		try {
			const adminPage = await adminCtx.newPage();
			const memberPage = await memberCtx.newPage();

			await Promise.all([
				adminPage.goto(`/clubs/richmond-run-club/events/${eventId}`),
				memberPage.goto(`/clubs/richmond-run-club/events/${eventId}`)
			]);
			// Same data-realtime-ready guard as the Arm → GO → End test
			// above. The member's WS handshake must reach SUBSCRIBED
			// before the admin's Arm click or the postgres_changes event
			// is dropped.
			await Promise.all([
				expect(adminPage.getByRole('heading', { name: title })).toBeVisible({
					timeout: 10_000
				}),
				expect(memberPage.getByRole('heading', { name: title })).toBeVisible({
					timeout: 10_000
				}),
				// 20 s: CI's WS handshake + Realtime subscription is
				// markedly slower than local hardware (locally <2 s, in
				// CI we've seen >10 s under load). The 250 ms post-
				// SUBSCRIBED cushion in the page is additive on top.
				expect(adminPage.locator('.realtime-ready')).toBeVisible({
					timeout: 20_000
				}),
				expect(memberPage.locator('.realtime-ready')).toBeVisible({
					timeout: 20_000
				})
			]);

			// Arm the race.
			await adminPage.getByRole('button', { name: 'Arm race' }).click();
			await expect(
				adminPage.getByRole('button', { name: 'GO', exact: true })
			).toBeVisible({ timeout: 10_000 });
			await expect(memberPage.locator('.race-banner')).toContainText(
				/Race armed/i,
				{ timeout: 15_000 }
			);

			// Cancel from the armed state. The page's "Cancel" link
			// fires handleEnd('cancelled'), which opens a ConfirmDialog
			// whose confirm button is labelled "Cancel race"
			// (unambiguous on the page).
			await adminPage.getByRole('button', { name: 'Cancel', exact: true }).click();
			await adminPage
				.getByRole('dialog')
				.getByRole('button', { name: 'Cancel race' })
				.click();

			// Admin returns to the pre-arm card (with the lingering
			// "Previous race cancelled." muted note above the Arm
			// button — pin the button reappearance, not the copy, since
			// copy is a separate UX concern.
			//
			// 20 s timeout matches the same file's `realtime-ready`
			// wait at line 219 — the cancel-race flow is the same
			// shape (action → server RPC → realtime postgres_changes
			// → page rerender), and the 10 s budget was tripping in
			// CI under load (runs 26577774645 + 26581301842 +
			// 26583136874 all timed out here).
			await expect(
				adminPage.getByRole('button', { name: 'Arm race' })
			).toBeVisible({ timeout: 20_000 });

			// Member's banner clears.
			await expect(memberPage.locator('.race-banner')).toHaveCount(0, {
				timeout: 15_000
			});

			// It never started, so it can be armed again (decisions § 3482).
			await adminPage.getByRole('button', { name: 'Arm race' }).click();
			await expect(
				adminPage.getByRole('button', { name: 'GO', exact: true })
			).toBeVisible({ timeout: 10_000 });
			await expect(memberPage.locator('.race-banner')).toContainText(
				/Race armed/i,
				{ timeout: 15_000 }
			);
		} finally {
			await adminCtx.close();
			await memberCtx.close();
			await deleteEvent(eventId);
		}
	});
});

test.describe('/clubs/[slug]/events/[id] — a finished race without realtime', () => {
	test.use({ storageState: USER_B.storageStatePath });

	test('a result filed after the finish appears, and a failed read of the results is said', async ({
		page,
		mockRoute
	}) => {
		const startsAt = new Date(Date.now() + 60 * 60 * 1000).toISOString();
		const eventId = await insertEvent({
			club_id: SYDNEY_RUN_CLUB_ID,
			author_id: USER_A.id,
			title: `e2e late result ${Date.now()}`,
			starts_at: startsAt
		});
		let fail = false;
		try {
			await insertRaceSession({
				event_id: eventId,
				instance_start: startsAt,
				status: 'finished',
				started_at: new Date(Date.now() - 60 * 60 * 1000).toISOString(),
				finished_at: new Date(Date.now() - 60 * 1000).toISOString(),
				started_by: USER_A.id
			});
			await page.clock.install();
			await page.routeWebSocket(/\/realtime\//, (ws) => ws.close());
			await mockRoute(page, '**/rest/v1/event_results_redacted*', (route) =>
				fail ? route.fulfill({ status: 500, contentType: 'application/json', body: '{}' }) : route.fallback()
			);
			await page.goto(`/clubs/richmond-run-club/events/${eventId}`);
			await expect(page.locator('#event-results-title')).toBeVisible({ timeout: 15_000 });
			await expect(page.locator('.results .result')).toHaveCount(0);

			const { error } = await getAdminClient().from('event_results').insert({
				id: crypto.randomUUID(),
				event_id: eventId,
				instance_start: startsAt,
				user_id: USER_A.id,
				duration_s: 1_500,
				distance_m: 5_000,
				finisher_status: 'finished'
			});
			expect(error).toBeNull();
			await page.clock.fastForward(155_000);
			await expect(page.locator('.results .result')).toHaveCount(1, { timeout: 10_000 });

			fail = true;
			await page.clock.fastForward(155_000);
			const stale = page.getByTestId('event-results-stale');
			await expect(stale).toBeVisible({ timeout: 10_000 });
			await expect(page.locator('.results .result')).toHaveCount(1);

			fail = false;
			await stale.getByRole('button', { name: 'Retry' }).click();
			await expect(stale).toHaveCount(0, { timeout: 10_000 });
			// The message goes at the press; focus moves only once Retry's own read
			// has landed. Still out at the jump, that read clears the failure the
			// poll's last ask reports, or is fresh enough that the poll does not ask.
			await expect(page.locator('#event-results-title')).toBeFocused({ timeout: 10_000 });

			fail = true;
			await page.clock.fastForward(2 * 3_600_000 + 60_000);
			await expect(stale).toContainText("Couldn't load the results.", { timeout: 10_000 });
			await expect(stale).not.toContainText('stopped checking');
			// The last ask is made up to three times more, ten minutes apart at most.
			await expect(async () => {
				await page.clock.fastForward(760_000);
				await expect(stale).toContainText("Couldn't load the results. This page has stopped checking", {
					timeout: 1_000
				});
			}).toPass({ timeout: 30_000 });
		} finally {
			await deleteEvent(eventId);
		}
	});

	test('a cancelled race armed again is seen with no realtime', async ({ page }) => {
		const startsAt = new Date(Date.now() + 30 * 60 * 1000).toISOString();
		const eventId = await insertEvent({
			club_id: SYDNEY_RUN_CLUB_ID,
			author_id: USER_A.id,
			title: `e2e re-armed race ${Date.now()}`,
			starts_at: startsAt
		});
		try {
			await insertRaceSession({
				event_id: eventId,
				instance_start: startsAt,
				status: 'cancelled',
				finished_at: null
			});
			await page.clock.install();
			await page.routeWebSocket(/\/realtime\//, (ws) => ws.close());
			await page.goto(`/clubs/richmond-run-club/events/${eventId}`);
			await expect(page.locator('[data-debug-race-status="cancelled"]')).toBeVisible({ timeout: 15_000 });

			const { error } = await getAdminClient()
				.from('race_sessions')
				.update({ status: 'armed' })
				.eq('event_id', eventId)
				.eq('instance_start', startsAt);
			expect(error).toBeNull();
			await page.clock.fastForward(40_000);
			await expect(page.locator('.race-banner')).toContainText(/Race armed/i, { timeout: 10_000 });
		} finally {
			await deleteEvent(eventId);
		}
	});
});
