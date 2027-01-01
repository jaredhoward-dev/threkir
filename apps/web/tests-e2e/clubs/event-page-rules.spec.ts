import { expect, test } from '../fixtures/test';
import type { Page } from '@playwright/test';

import { expectFilled } from '../fixtures/map-page-rules';
import { deleteEvent, insertEvent, insertRaceSession } from '../fixtures/simulate';
import { USER_A, USER_B } from '../fixtures/users';
import { openEventActions } from '../fixtures/event-actions';

/**
 * /clubs/[slug]/events/[id] against the map page layout rules (issue #1631):
 * the actions about the event are rows of one menu in its hero (rule 5), and
 * the page fills at most one button (rule 6). The page's own map is the
 * course lines editor's, whose stack is measured in event-course-lines.spec.ts;
 * the page has no sheet and nothing fixed to the viewport's foot.
 *
 * Richmond Run Club (seed slug `richmond-run-club`) is owned by USER_A, who
 * hosts the event here; USER_B is signed in and is not the host.
 */

const RICHMOND_CLUB_ID = 'c1111111-0000-0000-0000-000000000001';
const WIDTH = 390;

async function expectMenuOnScreen(page: Page) {
	const trigger = page.getByTestId('event-actions-trigger');
	const hero = page.locator('header.hero');
	const [t, h] = [await trigger.boundingBox(), await hero.boundingBox()];
	expect(t && h).toBeTruthy();
	if (!t || !h) return;
	expect(t.x).toBeGreaterThanOrEqual(h.x);
	expect(t.x + t.width).toBeLessThanOrEqual(h.x + h.width);
	expect(t.y).toBeGreaterThanOrEqual(h.y);

	await openEventActions(page);
	const panel = await page.getByRole('menu', { name: 'Event actions' }).boundingBox();
	expect(panel).toBeTruthy();
	if (!panel) return;
	expect(panel.x).toBeGreaterThanOrEqual(0);
	expect(panel.x + panel.width).toBeLessThanOrEqual(WIDTH);
}

test.describe('/clubs/[slug]/events/[id] — page actions and the one filled button', () => {
	test.use({ viewport: { width: WIDTH, height: 844 } });

	let eventId: string | null = null;

	test.afterEach(async () => {
		if (!eventId) return;
		await deleteEvent(eventId).catch(() => {});
		eventId = null;
	});

	test("the host's actions are rows of one menu, and nothing about the event is a button on the page", async ({
		browser,
	}) => {
		const title = `e2e-event-rules host ${Date.now()}`;
		eventId = await insertEvent({ club_id: RICHMOND_CLUB_ID, author_id: USER_A.id, title });

		const ctx = await browser.newContext({
			storageState: USER_A.storageStatePath,
			viewport: { width: WIDTH, height: 844 },
		});
		const page = await ctx.newPage();
		try {
			await page.goto(`/clubs/richmond-run-club/events/${eventId}`);
			await expect(page.getByRole('heading', { level: 1, name: title })).toBeVisible({ timeout: 15_000 });

			await expect(page.getByTestId('event-actions-trigger')).toHaveAccessibleName(/Event actions/);
			for (const id of ['add-to-calendar', 'edit-event', 'cancel-occurrence', 'delete-event']) {
				await expect(page.getByTestId(id)).toHaveCount(0);
			}
			for (const name of ['Add to calendar', 'Edit event', 'Cancel event', 'Delete event']) {
				await expect(page.getByRole('button', { name, exact: true })).toHaveCount(0);
			}
			await expectFilled(page, [], 'a free event a week out');

			await expectMenuOnScreen(page);
			const menu = page.getByRole('menu', { name: 'Event actions' });
			await expect(menu.getByRole('menuitem')).toHaveText([
				/Add to calendar/,
				/Edit event/,
				/Cancel event/,
				/Delete event/,
			]);
			await expect(menu.getByTestId('report-event')).toHaveCount(0);

			await menu.getByTestId('edit-event').click();
			await expect(page.locator('.modal', { hasText: 'Edit event' })).toBeVisible();
			await expect(page.getByRole('menu')).toHaveCount(0);
		} finally {
			await ctx.close();
		}
	});

	test('a member who is not the host has Add to calendar and Report in the same menu', async ({ browser }) => {
		const title = `e2e-event-rules member ${Date.now()}`;
		eventId = await insertEvent({ club_id: RICHMOND_CLUB_ID, author_id: USER_A.id, title });

		const ctx = await browser.newContext({
			storageState: USER_B.storageStatePath,
			viewport: { width: WIDTH, height: 844 },
		});
		const page = await ctx.newPage();
		try {
			await page.goto(`/clubs/richmond-run-club/events/${eventId}`);
			await expect(page.getByRole('heading', { level: 1, name: title })).toBeVisible({ timeout: 15_000 });

			await expect(page.getByTestId('add-to-calendar')).toHaveCount(0);
			await expect(page.getByTestId('report-event')).toHaveCount(0);
			await expectFilled(page, [], 'a free event a week out');

			await expectMenuOnScreen(page);
			const menu = page.getByRole('menu', { name: 'Event actions' });
			await expect(menu.getByRole('menuitem')).toHaveText([/Add to calendar/, /Report this event/]);
			await expect(menu.getByTestId('edit-event')).toHaveCount(0);
			await expect(menu.getByTestId('delete-event')).toHaveCount(0);

			await menu.getByTestId('report-event').click();
			await expect(page.locator('.modal', { hasText: /Report this event/ })).toBeVisible({ timeout: 5_000 });
		} finally {
			await ctx.close();
		}
	});

	test("around the start the race director's next control is the one filled button: Arm race, then Fire GO", async ({
		browser,
	}) => {
		const title = `e2e-event-rules race ${Date.now()}`;
		const startsAt = new Date(Date.now() + 30 * 60_000).toISOString();
		eventId = await insertEvent({
			club_id: RICHMOND_CLUB_ID,
			author_id: USER_A.id,
			title,
			starts_at: startsAt,
		});

		const ctx = await browser.newContext({
			storageState: USER_A.storageStatePath,
			viewport: { width: WIDTH, height: 844 },
		});
		const page = await ctx.newPage();
		try {
			await page.goto(`/clubs/richmond-run-club/events/${eventId}`);
			await expect(page.getByTestId('race-arm')).toHaveClass(/btn-primary/, { timeout: 15_000 });
			await expectFilled(page, [/Arm/], 'half an hour before the start');

			await insertRaceSession({ event_id: eventId, instance_start: startsAt, status: 'armed', started_by: USER_A.id });
			await page.reload();
			await expect(page.getByTestId('race-go')).toHaveClass(/btn-primary/, { timeout: 15_000 });
			await expectFilled(page, [/GO/], 'an armed race');
		} finally {
			await ctx.close();
		}
	});

	test("a class with a template fills its Log as workout alone for a member", async ({ browser }) => {
		const title = `e2e-event-rules class ${Date.now()}`;
		eventId = await insertEvent({
			club_id: RICHMOND_CLUB_ID,
			author_id: USER_A.id,
			title,
			category: 'class',
			discipline: 'Yoga',
			gym_template: { discipline: 'Yoga', duration_min: 45 },
		});

		const ctx = await browser.newContext({
			storageState: USER_B.storageStatePath,
			viewport: { width: WIDTH, height: 844 },
		});
		const page = await ctx.newPage();
		try {
			await page.goto(`/clubs/richmond-run-club/events/${eventId}`);
			await expect(page.getByTestId('log-as-workout')).toBeVisible({ timeout: 15_000 });
			await expectFilled(page, [/workout/i], 'a class');
		} finally {
			await ctx.close();
		}
	});
});
