import type { Browser } from '@playwright/test';

import { expect, test } from '../fixtures/test';

import { readRow } from '../fixtures/db-read';
import { acceptCookieConsent } from '../fixtures/helpers';
import { getAdminClient, getUserClient } from '../fixtures/local-supabase';
import { createSagaUsers, deleteSagaUsers, type SagaUser } from '../fixtures/saga-users';

/**
 * /messages/group/[id]: where keyboard focus is once a control has taken
 * itself away (WCAG 2.4.3, decisions § 3370, § 3385). Load earlier leaves when
 * the first message is shown, and an inline edit's form leaves when it saves
 * or is cancelled. The 1:1 thread is held to the same in dm-thread-paging and
 * dm-edit; the member sheet's forms are in group-member-management.
 *
 * The group is seeded through the RPCs as its own users, as that spec does.
 * Messages are planted after the owner joined, since a member reads nothing
 * from before they did.
 */

test.describe.configure({ timeout: 90_000 });

const COUNT = 60;
const PAGE = 50;

test.describe('/messages/group: focus after a control leaves', () => {
	const stamp = Date.now().toString(36);
	let users: SagaUser[] = [];
	let owner: SagaUser;
	let bea: SagaUser;
	let cal: SagaUser;
	let groupId = '';

	test.beforeEach(async () => {
		users = await createSagaUsers(3, { displayNames: [`Owner ${stamp}`, `Bea ${stamp}`, `Cal ${stamp}`] });
		[owner, bea, cal] = users;
		const { error: followError } = await getAdminClient()
			.from('user_follows')
			.insert([bea, cal].map((u) => ({ follower_id: owner.id, followee_id: u.id })));
		if (followError) throw new Error(`follow seed failed: ${followError.message}`);
		const ownerClient = await getUserClient(owner);
		const { data, error } = await ownerClient.rpc('create_group_conversation', {
			p_title: `Focus crew ${stamp}`,
			p_invitees: [bea.id, cal.id],
		});
		if (error || typeof data !== 'string') throw new Error(`group seed failed: ${error?.message}`);
		groupId = data;
		const beaClient = await getUserClient(bea);
		const { error: acceptError } = await beaClient.rpc('accept_group_invite', { p_conversation_id: groupId });
		if (acceptError) throw new Error(`accept seed failed: ${acceptError.message}`);
	});

	test.afterEach(async () => {
		const admin = getAdminClient();
		if (groupId) {
			await admin.from('direct_messages').delete().eq('conversation_id', groupId);
			await admin.from('conversations').delete().eq('id', groupId);
		}
		groupId = '';
		if (users.length > 0) await deleteSagaUsers(users);
		users = [];
	});

	async function plant(sender: SagaUser, bodies: string[]) {
		const joined = await readRow(
			"the owner's place in the group",
			getAdminClient()
				.from('conversation_participants')
				.select('joined_at')
				.eq('conversation_id', groupId)
				.eq('user_id', owner.id)
				.single(),
		);
		const base = Date.parse(joined.joined_at as string);
		const { error } = await getAdminClient()
			.from('direct_messages')
			.insert(
				bodies.map((body, i) => ({
					sender_id: sender.id,
					conversation_id: groupId,
					body,
					created_at: new Date(base + 1 + i).toISOString(),
				})),
			);
		if (error) throw new Error(`message seed failed: ${error.message}`);
	}

	async function openAs(browser: Browser, user: SagaUser) {
		const ctx = await browser.newContext({ storageState: user.storageStatePath });
		await acceptCookieConsent(ctx);
		const page = await ctx.newPage();
		await page.goto(`/messages/group/${groupId}`);
		return { ctx, page };
	}

	test('Load earlier lands on the message that was the oldest shown', async ({ browser }) => {
		const label = (i: number) => `early ${stamp} #${String(i).padStart(2, '0')}`;
		await plant(bea, Array.from({ length: COUNT }, (_, k) => label(k + 1)));

		const o = await openAs(browser, owner);
		try {
			const bubbles = o.page.getByTestId('dm-bubble');
			await expect(bubbles).toHaveCount(PAGE, { timeout: 15_000 });
			const oldestShown = bubbles.filter({ hasText: label(COUNT - PAGE + 1) });
			await expect(oldestShown).toHaveCount(1);

			const loadEarlier = o.page.getByRole('button', { name: 'Load earlier messages' });
			await loadEarlier.press('Enter');
			await expect(bubbles).toHaveCount(COUNT, { timeout: 10_000 });
			await expect(loadEarlier).toHaveCount(0);
			await expect(oldestShown).toBeFocused();
		} finally {
			await o.ctx.close();
		}
	});

	test("an inline edit takes focus, then gives it back to that message's Edit, saved or cancelled", async ({ browser }) => {
		await plant(owner, [`first ${stamp}`, `second ${stamp}`]);

		const o = await openAs(browser, owner);
		try {
			const second = o.page.getByTestId('dm-bubble').filter({ hasText: `second ${stamp}` });
			await second.getByTestId('dm-edit').click({ timeout: 15_000 });
			const input = o.page.getByTestId('dm-edit-input');
			await input.fill('never saved');
			await input.press('Escape');
			await expect(input).toHaveCount(0);
			await expect(second.getByTestId('dm-edit')).toBeFocused();

			await second.getByTestId('dm-edit').press('Enter');
			await expect(input).toBeFocused();
			await input.fill(`fixed ${stamp}`);
			await input.press('Enter');
			const fixed = o.page.getByTestId('dm-bubble').filter({ hasText: `fixed ${stamp}` });
			await expect(fixed).toBeVisible({ timeout: 10_000 });
			await expect(input).toHaveCount(0);
			await expect(fixed.getByTestId('dm-edit')).toBeFocused();
		} finally {
			await o.ctx.close();
		}
	});
});
