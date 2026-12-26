import { expect, test } from '../fixtures/test';
import { USER_A } from '../fixtures/users';

/**
 * Editing a sent message: Cancel and Save remove themselves with the form they
 * close, so focus goes back to the message's Edit button or on to the composer
 * (WCAG 2.4.3, decisions § 3413).
 */

const sse = (messageId: string, reply: string) =>
	[
		['meta', { tier: 'pro', limits: { daily_limit: 20 }, user_message_id: messageId }],
		['token', { text: reply }],
		['done', { assistant_message_id: null }],
	]
		.map(([event, data]) => `event: ${event}\ndata: ${JSON.stringify(data)}\n\n`)
		.join('');

test.describe('/coach: focus after editing a message', () => {
	test.use({ storageState: USER_A.storageStatePath });

	test('Cancel gives focus back to Edit, and Save & resend moves it to the composer', async ({ page, mockRoute }) => {
		let sent = 0;
		await mockRoute(page, '**/api/coach', (route) =>
			route.fulfill({
				status: 200,
				contentType: 'text/event-stream',
				body: sse(crypto.randomUUID(), `Reply ${++sent} from the coach`),
			}),
		);
		await page.goto('/coach');
		const composer = page.locator('form.composer textarea');
		await expect(composer).toBeVisible({ timeout: 10_000 });
		await composer.fill('e2e edit focus');
		await page.locator('form.composer button[type="submit"]').click();
		await expect(page.locator('.bubble', { hasText: 'Reply 1 from the coach' })).toBeVisible();

		const mine = page.locator('.bubble.user').last();
		const edit = mine.getByRole('button', { name: 'Edit', exact: true });
		await edit.click();
		await mine.getByRole('button', { name: 'Cancel', exact: true }).press('Enter');
		await expect(mine.getByRole('textbox')).toHaveCount(0);
		await expect(edit).toBeFocused();

		await edit.press('Enter');
		await mine.getByRole('textbox', { name: 'Edit your message' }).fill('e2e edit focus, again');
		await mine.getByRole('button', { name: 'Save & resend' }).press('Enter');
		await expect(composer).toBeFocused();
		await expect(page.locator('.bubble', { hasText: 'Reply 2 from the coach' })).toBeVisible();
	});
});
