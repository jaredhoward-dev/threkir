import type { Page } from '@playwright/test';

import { expect, test } from '../fixtures/test';
import { USER_A } from '../fixtures/users';

/**
 * A page destroyed while its mount is still awaiting must not open a channel
 * or start a poll afterwards (decisions § 2722).
 *
 * Under the dev server a signed-in reader on an anon-reachable page gets the
 * page mounted twice: once in the root layout's signed-out branch, which keeps
 * the server's markup while it hydrates (§ 2710), and again inside the app
 * shell once the layout mounts. The first copy is destroyed while its
 * `onMount` is still awaiting `auth.ready()` and the club load, so its
 * `onDestroy` found no channel to remove, and the subscription it opened a
 * moment later outlived it. supabase-js hands back the existing channel for a
 * topic, so the live copy's `.on()` threw on the already-joined one and it
 * logged `subscribeRealtime failed; falling back to poll`: the page on screen
 * had no realtime at all, and the dead copy's channel was never left.
 *
 * Production reaches the same code by navigating away from a club before its
 * load finishes.
 */

type Frames = { joins: number; leaves: number };

function watchTopic(page: Page, topicPrefix: string): Frames {
	const frames: Frames = { joins: 0, leaves: 0 };
	page.on('websocket', (ws) => {
		ws.on('framesent', (frame) => {
			const text = typeof frame.payload === 'string' ? frame.payload : frame.payload.toString('utf8');
			if (!text.includes(topicPrefix)) return;
			if (text.includes('phx_join')) frames.joins += 1;
			if (text.includes('phx_leave')) frames.leaves += 1;
		});
	});
	return frames;
}

test.describe('signed in: an anon-reachable page with a realtime channel', () => {
	test.use({ storageState: USER_A.storageStatePath });

	test('/clubs/[slug] opens one channel, uses it, and leaves it', async ({ page }) => {
		const frames = watchTopic(page, 'realtime:club-');
		const fallbacks: string[] = [];
		page.on('console', (msg) => {
			if (msg.text().includes('subscribeRealtime failed')) fallbacks.push(msg.text());
		});

		await page.goto('/clubs/richmond-run-club');
		await expect(page.locator('.app-shell main')).toBeVisible();
		// Set only by the copy on screen, from its own channel's SUBSCRIBED
		// ack: the dead copy's channel can't stand in for it.
		await expect(page.locator('.app-shell .realtime-ready')).toBeVisible({ timeout: 20_000 });
		expect(frames.joins).toBe(1);
		expect(fallbacks).toEqual([]);

		// Leaving the page in the app (a reload would just drop the socket)
		// leaves the channel: every join it sent is matched by a leave.
		await page.locator('.sidebar a.logo').click();
		await expect(page).toHaveURL(/\/dashboard$/);
		await expect.poll(() => frames.leaves).toBe(frames.joins);
	});
});
