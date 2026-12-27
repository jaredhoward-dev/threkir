import { expect, test } from '../fixtures/test';
import type { Browser, BrowserContext } from '@playwright/test';
import { getAdminClient } from '../fixtures/local-supabase';
import { readRow } from '../fixtures/db-read';
import { acceptCookieConsent } from '../fixtures/helpers';
import { createSagaUsers, deleteSagaUsers, type SagaUser } from '../fixtures/saga-users';

/**
 * What the park course jobs did (issue #1647, decisions § 3207). An admin
 * closes a course from its alert with the day the park gives; a change to the
 * alert drops that day and the admin gives the new one; the alert then
 * leaves the feed for long enough (planted, then settled through the
 * service-role RPC the sweep calls); with automatic reopening off the course
 * stays closed and /admin/park-alerts/activity says it would have reopened,
 * beside a closure a job made. A runner is refused.
 */

const TAG = `${Date.now()}-${Math.random().toString(36).slice(2, 6)}`;
const COURSES = [
	{ slug: 'fire-loop', name: `Fire Loop ${TAG}` },
	{ slug: 'lost-loop', name: `Lost Loop ${TAG}` },
] as const;
const ALERT_ID = `BURN-${TAG}`;
const ALERT_TITLE = `Prescribed burn ${TAG}`;
const ALERT_URL = 'https://www.nps.gov/zzzy/planyourvisit/conditions.htm';
const JOB_NOTE = 'Closed automatically: most recent runs on this course missed checkpoint 3.';
const REOPENS_ON = '2099-05-15';
const SWEEP_NOTES = {
	tied: 'Closed: the National Park Service lists the Tied Trail as closed.',
	untied: 'Closed: the National Park Service lists the Untied Trail as closed.',
} as const;

let parkId = '';
const segmentIds: string[] = [];
const courseIds: string[] = [];
let users: SagaUser[] = [];

async function signedInContext(browser: Browser, user: SagaUser): Promise<BrowserContext> {
	const ctx = await browser.newContext({ storageState: user.storageStatePath });
	await acceptCookieConsent(ctx);
	return ctx;
}

test.beforeAll(async () => {
	const admin = getAdminClient();
	users = await createSagaUsers(2, { displayNames: ['Saga Activity Runner', 'Saga Activity Moderator'] });
	await admin.from('app_admins').upsert({ user_id: users[1].id }, { onConflict: 'user_id' });
	const park = await admin
		.from('parks')
		.insert({
			slug: `e2e-activity-park-${TAG}`,
			name: `E2E Activity Park ${TAG}`,
			agency: 'nps',
			nps_park_code: 'zzzy',
			region_code: 'US-VA',
			country_code: 'US',
			timezone: 'America/New_York',
		})
		.select('id')
		.single();
	if (park.error) throw park.error;
	parkId = park.data.id;
	for (const [i, c] of COURSES.entries()) {
		const seg = await admin
			.from('global_segments')
			.insert({
				name: c.name,
				waypoints: [
					{ lat: 38.6, lng: -78.5 + i * 0.01 },
					{ lat: 38.609, lng: -78.5 + i * 0.01 },
				],
				distance_m: 1000,
				surface: 'trail',
				country_code: 'US',
			})
			.select('id')
			.single();
		if (seg.error) throw seg.error;
		segmentIds.push(seg.data.id);
		const course = await admin
			.from('park_courses')
			.insert({ park_id: parkId, global_segment_id: seg.data.id, slug: c.slug, course_shape: 'loop', geometry_source: 'nps' })
			.select('id')
			.single();
		if (course.error) throw course.error;
		courseIds.push(course.data.id);
	}
	const { error } = await admin.rpc('record_park_nps_alerts', {
		p_park_id: parkId,
		p_flags: [
			{
				course_id: courseIds[0],
				alert_id: ALERT_ID,
				category: 'Park Closure',
				title: ALERT_TITLE,
				description: 'Closed for the burn.',
				url: ALERT_URL,
				match: 'named',
			},
		],
		p_seen_alert_ids: [ALERT_ID],
	});
	if (error) throw error;
	const logged = await admin.from('park_course_status_actions').insert({
		park_course_id: courseIds[1],
		course_slug: COURSES[1].slug,
		action: 'close',
		status_before: 'open',
		note: JOB_NOTE,
	});
	if (logged.error) throw logged.error;
});

test.afterAll(async () => {
	const admin = getAdminClient();
	if (parkId) await admin.from('parks').delete().eq('id', parkId);
	if (segmentIds.length) await admin.from('global_segments').delete().in('id', segmentIds);
	if (users.length) {
		await admin.from('app_admins').delete().eq('user_id', users[1].id);
		await deleteSagaUsers(users);
	}
});

test.describe.serial('park course job activity', () => {
	test('a runner is refused', async ({ browser }) => {
		const ctx = await signedInContext(browser, users[0]);
		try {
			const page = await ctx.newPage();
			await page.goto('/admin/park-alerts/activity');
			await expect(page.getByTestId('park-activity-not-authorized')).toBeVisible({ timeout: 15_000 });
			await expect(page.getByTestId('park-activity-switch')).toHaveCount(0);
		} finally {
			await ctx.close();
		}
	});

	test('closing from an alert records the day the park reopens the course', async ({ browser }) => {
		const ctx = await signedInContext(browser, users[1]);
		try {
			const page = await ctx.newPage();
			await page.goto('/admin/park-alerts');
			const row = page.getByTestId('park-alert-row').filter({ hasText: ALERT_TITLE });
			await expect(row).toBeVisible({ timeout: 15_000 });
			await row.getByTestId('park-alert-close').click();
			const dialog = page.getByTestId('park-alert-close-dialog');
			await dialog.getByTestId('park-alert-close-note').fill(`Closed for a burn ${TAG}.`);
			await dialog.getByLabel('Opens again on (optional)').fill(REOPENS_ON);
			await dialog.getByTestId('park-alert-close-confirm').click();
			await expect(page.getByText('Course closed.')).toBeVisible({ timeout: 10_000 });
			const closure = await readRow(
				'the closure tied to its alert',
				getAdminClient().from('park_course_alert_closures').select('reopens_on, ready_at').eq('park_course_id', courseIds[0]).single(),
			);
			expect(closure).toEqual({ reopens_on: REOPENS_ON, ready_at: null });
		} finally {
			await ctx.close();
		}
	});

	test('an alert that changes drops the day, and its review gives the new one', async ({ browser }) => {
		const admin = getAdminClient();
		const settled = await admin.rpc('settle_park_alert_closures', {
			p_park_id: parkId,
			p_seen_alert_ids: [ALERT_ID],
			p_complete: true,
			p_alerts: [{ id: ALERT_ID, title: `${ALERT_TITLE}, extended`, description: 'Closed for longer.', category: 'Park Closure' }],
		});
		if (settled.error) throw settled.error;
		const day = () =>
			readRow(
				'the closure\'s reopening day',
				admin.from('park_course_alert_closures').select('reopens_on').eq('park_course_id', courseIds[0]).single(),
			);
		expect(await day()).toEqual({ reopens_on: null });

		const ctx = await signedInContext(browser, users[1]);
		try {
			const page = await ctx.newPage();
			await page.goto('/admin/park-alerts');
			const row = page.getByTestId('park-alert-row').filter({ hasText: `${ALERT_TITLE}, extended` });
			await expect(row).toContainText('the alert has changed since', { timeout: 15_000 });
			await row.getByLabel('Opens again on (optional)').fill('2099-07-15');
			await row.getByTestId('park-alert-reviewed').click();
			await expect(page.getByText('Alert filed.')).toBeVisible({ timeout: 10_000 });
			await expect(row).toHaveCount(0);
		} finally {
			await ctx.close();
		}
		expect(await day()).toEqual({ reopens_on: '2099-07-15' });
	});

	test('the admin sees the reopening that was held back and the closure a job made', async ({ browser }) => {
		const admin = getAdminClient();
		const gone = await admin
			.from('park_course_nps_alerts')
			.update({ missing_since: new Date(Date.now() - 4 * 86_400_000).toISOString(), missing_reads: 3 })
			.eq('alert_id', ALERT_ID);
		if (gone.error) throw gone.error;
		const settled = await admin.rpc('settle_park_alert_closures', {
			p_park_id: parkId,
			p_seen_alert_ids: [],
			p_complete: true,
			p_alerts: [],
		});
		if (settled.error) throw settled.error;
		expect(settled.data).toEqual([{ reopened: 0, would_reopen: 1 }]);

		const ctx = await signedInContext(browser, users[1]);
		try {
			const page = await ctx.newPage();
			await page.goto('/admin/park-alerts');
			await page.getByTestId('park-alerts-activity-link').click();
			await expect(page).toHaveURL(/\/admin\/park-alerts\/activity$/);
			await expect(page.getByTestId('park-activity-switch')).toHaveText('Automatic reopening is off.', { timeout: 15_000 });

			const held = page.getByTestId('park-activity-held-row').filter({ hasText: COURSES[0].name });
			await expect(held).toContainText(`The alert ended: ${ALERT_TITLE}, extended`);
			await expect(held.getByRole('link', { name: 'Read on nps.gov' })).toHaveAttribute('href', ALERT_URL);

			const change = page.getByTestId('park-activity-change-row').filter({ hasText: COURSES[1].name });
			await expect(change).toHaveAttribute('data-source', 'failing_runs');
			await expect(change).toContainText('Closed');
			await expect(change).toContainText(JOB_NOTE);

			await expect(page.getByTestId('park-activity-count-closed')).not.toHaveText('0');
			await page.getByTestId('park-activity-period-7').click();
			await expect(page.getByTestId('park-activity-period-7')).toHaveAttribute('aria-pressed', 'true');
			await expect(held).toBeVisible({ timeout: 15_000 });
		} finally {
			await ctx.close();
		}
		const course = await readRow(
			'the course with reopening off',
			admin.from('park_courses').select('status').eq('id', courseIds[0]).single(),
		);
		expect(course).toEqual({ status: 'closed' });
	});

	test('a closure the sweep made names its source as one link, never as an address', async ({ browser, mockRoute }) => {
		const planted = await getAdminClient()
			.from('park_course_status_actions')
			.insert(
				Object.values(SWEEP_NOTES).map((text) => ({
					park_course_id: courseIds[1],
					course_slug: COURSES[1].slug,
					action: 'close',
					status_before: 'open',
					note: `${text} Source: National Park Service, ${ALERT_URL}`,
				})),
			);
		if (planted.error) throw planted.error;

		const ctx = await signedInContext(browser, users[1]);
		try {
			const page = await ctx.newPage();
			// Only the sweep, which is off, can tie a closure to its alert, so
			// the alert's title and address are added to one row's answer here.
			await mockRoute(page, '**/rest/v1/rpc/admin_park_alert_activity*', async (route) => {
				const response = await route.fetch();
				const body = (await response.json()) as { changes: { note: string | null }[] };
				const changes = body.changes.map((c) =>
					c.note?.startsWith(SWEEP_NOTES.tied) ? { ...c, source: 'alert', alert_title: ALERT_TITLE, url: ALERT_URL } : c,
				);
				await route.fulfill({ response, json: { ...body, changes } });
			});
			await page.goto('/admin/park-alerts/activity');
			const rows = page.getByTestId('park-activity-change-row').filter({ hasText: COURSES[1].name });

			const tied = rows.filter({ hasText: SWEEP_NOTES.tied });
			await expect(tied).toBeVisible({ timeout: 15_000 });
			await expect(tied).not.toContainText('https://');
			await expect(tied.locator(`a[href="${ALERT_URL}"]`)).toHaveText('Read on nps.gov');

			const untied = rows.filter({ hasText: SWEEP_NOTES.untied });
			await expect(untied).not.toContainText('https://');
			await expect(untied.locator(`a[href="${ALERT_URL}"]`)).toHaveText('Source: National Park Service');
		} finally {
			await ctx.close();
		}
	});
});
