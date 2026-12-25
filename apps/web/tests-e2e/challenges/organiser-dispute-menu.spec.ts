import { expect, test } from '../fixtures/test';
import type { Browser, BrowserContext } from '@playwright/test';

import { getAdminClient } from '../fixtures/local-supabase';
import { readRows } from '../fixtures/db-read';
import { createSagaUsers, deleteSagaUsers, type SagaUser } from '../fixtures/saga-users';
import { acceptCookieConsent } from '../fixtures/helpers';

/**
 * "Report as your organisation" is a row of the page's menu (issue #1631
 * rule 5), not a button on the page. The dispute itself is walked end to end
 * by clubs/organiser-dispute.spec.ts; this spec holds where the action lives
 * on a page that had no menu before, a public challenge: the owner of a
 * verified club opens More actions, picks the row and files the report, and
 * the challenge's creator is offered no menu at all.
 */

async function consentingContext(browser: Browser, storageStatePath: string): Promise<BrowserContext> {
	const ctx = await browser.newContext({ storageState: storageStatePath });
	await acceptCookieConsent(ctx);
	return ctx;
}

test.describe('organiser dispute from the challenge page menu', () => {
	test('a verified organiser reports a public challenge from More actions', async ({ browser }) => {
		const users = await createSagaUsers(2, { displayNames: ['Menu Organiser', 'Menu Creator'] });
		const [organiser, creator] = users as [SagaUser, SagaUser];
		const admin = getAdminClient();
		const contexts: BrowserContext[] = [];
		const clubId = crypto.randomUUID();
		const challengeId = crypto.randomUUID();
		const clubName = `E2E Dispute Menu ${clubId.slice(0, 8)}`;
		const title = `E2E disputed challenge ${challengeId.slice(0, 8)}`;

		try {
			const { error: clubError } = await admin.from('clubs').insert({
				id: clubId,
				owner_id: organiser.id,
				name: clubName,
				slug: `e2e-dispute-menu-${clubId.slice(0, 8)}`,
				is_public: true,
				is_verified: true,
			});
			if (clubError) throw new Error(`club insert failed: ${clubError.message}`);
			const { error: memberError } = await admin
				.from('club_members')
				.upsert(
					{ club_id: clubId, user_id: organiser.id, role: 'owner', status: 'active' },
					{ onConflict: 'club_id,user_id' },
				);
			if (memberError) throw new Error(`club member insert failed: ${memberError.message}`);
			const { error: challengeError } = await admin.from('challenges').insert({
				id: challengeId,
				creator_id: creator.id,
				club_id: null,
				title,
				metric: 'distance',
				scope: 'individual',
				goal_value: 100000,
				is_public: true,
				starts_at: new Date(Date.now() - 86400000).toISOString(),
				ends_at: new Date(Date.now() + 30 * 86400000).toISOString(),
			});
			if (challengeError) throw new Error(`challenge insert failed: ${challengeError.message}`);

			const organiserCtx = await consentingContext(browser, organiser.storageStatePath);
			contexts.push(organiserCtx);
			const page = await organiserCtx.newPage();

			await page.goto(`/challenges/${challengeId}`);
			await expect(page.getByRole('heading', { level: 1, name: title })).toBeVisible({ timeout: 15_000 });
			const trigger = page.getByTestId('challenge-actions-trigger');
			await expect(trigger).toBeVisible({ timeout: 15_000 });
			await expect(trigger).toHaveAccessibleName(/More actions/);
			await expect(page.getByTestId('organiser-dispute-open')).toHaveCount(0);

			await trigger.click();
			const menu = page.getByRole('menu', { name: 'More actions' });
			await expect(menu.getByRole('menuitem')).toHaveCount(1);
			const row = menu.getByTestId('organiser-dispute-open');
			await expect(row).toHaveAccessibleName('Report as your organisation');
			await row.click();

			await expect(page.getByTestId('organiser-dispute-as')).toContainText(clubName);
			await page.getByTestId('organiser-dispute-notes').fill('Uses our event name.');
			await page.getByTestId('organiser-dispute-submit').click();
			await expect(page.getByText('Report sent. A reviewer will look at it.')).toBeVisible({ timeout: 10_000 });

			const rows = await readRows(
				'dispute report on the challenge',
				admin
					.from('reports')
					.select('reason, organiser_club_id, status')
					.eq('target_kind', 'challenge')
					.eq('target_id', challengeId),
			);
			expect(rows).toEqual([{ reason: 'organiser_dispute', organiser_club_id: clubId, status: 'pending' }]);

			const creatorCtx = await consentingContext(browser, creator.storageStatePath);
			contexts.push(creatorCtx);
			const creatorPage = await creatorCtx.newPage();
			await creatorPage.goto(`/challenges/${challengeId}`);
			await expect(creatorPage.getByRole('heading', { level: 1, name: title })).toBeVisible({ timeout: 15_000 });
			await expect(creatorPage.getByTestId('challenge-actions')).toHaveCount(0);
			await expect(creatorPage.getByTestId('organiser-dispute-open')).toHaveCount(0);
		} finally {
			for (const ctx of contexts) await ctx.close().catch(() => {});
			await admin.from('reports').delete().eq('target_id', challengeId);
			await admin.from('organiser_dispute_actions').delete().eq('target_id', challengeId);
			await admin.from('challenges').delete().eq('id', challengeId);
			await admin.from('clubs').delete().eq('id', clubId);
			await deleteSagaUsers(users);
		}
	});
});
