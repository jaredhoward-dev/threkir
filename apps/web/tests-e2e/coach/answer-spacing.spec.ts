import { expect, test } from '../fixtures/test';
import { USER_A } from '../fixtures/users';

test.use({ storageState: USER_A.storageStatePath });

test('the line breaks between an answer\'s blocks are not drawn as blank lines', async ({ page, mockRoute }) => {
	await mockRoute(page, '**/api/coach', (route) =>
		route.fulfill({
			status: 200,
			contentType: 'text/event-stream',
			body: [
				'event: meta\ndata: {"tier":"free"}\n\n',
				`event: token\ndata: ${JSON.stringify({ text: 'First paragraph.\n\n- One\n- Two\n\nLast paragraph.' })}\n\n`,
				'event: done\ndata: {"assistant_message_id":null}\n\n',
			].join(''),
		})
	);
	await page.goto('/messages/coach');
	await page.locator('form.composer textarea').fill('e2e answer spacing');
	await page.locator('form.composer button[type="submit"]').click();
	const answer = page.locator('.bubble .md', { hasText: 'Last paragraph.' });
	await expect(answer).toBeVisible({ timeout: 10_000 });
	const gaps = await answer.evaluate((md) => {
		const line = parseFloat(getComputedStyle(md).lineHeight) || md.querySelector('p')!.getBoundingClientRect().height;
		const blocks = [...md.querySelectorAll('p, li')].map((el) => el.getBoundingClientRect());
		return blocks.slice(1).map((box, i) => (box.top - blocks[i].bottom) / line);
	});
	expect(gaps).toHaveLength(3);
	for (const gap of gaps) expect(gap).toBeLessThan(0.6);
});
