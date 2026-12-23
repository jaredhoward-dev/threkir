/// Run with `cd apps/backend && deno test --allow-read --allow-env supabase/functions/strava-webhook/gate.test.ts`.

import { assertEquals } from 'https://deno.land/std@0.224.0/assert/mod.ts';
import type { RateLimitClient } from '../_shared/rate_limit.ts';
import { WEBHOOK_SECRET_HEADER } from '../_shared/webhook_security.ts';
import { refuseUncredentialed, secretRefusal } from './gate.ts';

const SECRET = 'a-webhook-secret-of-at-least-32-chars';

/// Allows `max` calls per key, or fails every one when `down`.
function limiter(max: number, down = false) {
	const spent = new Map<string, number>();
	const client = {
		rpc: (_name: string, args: { p_user_id: string }) => {
			const used = (spent.get(args.p_user_id) ?? 0) + 1;
			spent.set(args.p_user_id, used);
			return Promise.resolve(
				down
					? { data: null, error: { code: '57014' } }
					: { data: [{ allowed: used <= max, retry_after_seconds: 60 }], error: null },
			);
		},
	} as unknown as RateLimitClient;
	return { client, calls: () => [...spent.values()].reduce((a, b) => a + b, 0) };
}

const request = (secret: string | null, header?: string) =>
	new Request(`https://x.test/strava-webhook${secret === null ? '' : `?secret=${secret}`}`, {
		method: 'POST',
		headers: { 'cf-connecting-ip': '1.2.3.4', ...(header ? { [WEBHOOK_SECRET_HEADER]: header } : {}) },
	});

async function quietly(body: () => Promise<void>): Promise<void> {
	const warn = console.warn;
	console.warn = () => {};
	try {
		await body();
	} finally {
		console.warn = warn;
	}
}

Deno.test('deliveries with the secret are never counted, refused or held up by the limiter', async () => {
	const spent = limiter(0);
	const down = limiter(0, true);
	for (let i = 0; i < 200; i++) assertEquals(await secretRefusal(request(SECRET), SECRET, spent.client), null);
	assertEquals(await secretRefusal(request(null, SECRET), SECRET, down.client), null);
	assertEquals([spent.calls(), down.calls()], [0, 0]);
});

Deno.test('a wrong guess is counted, then throttled, and never slows Strava down', async () => {
	const { client, calls } = limiter(2);
	const answers: number[] = [];
	for (const req of [request(null), request('wrong'), request(SECRET, 'wrong-header'), request('wrong'), request(null)]) {
		answers.push((await secretRefusal(req, SECRET, client))!.status);
	}
	assertEquals(answers, [403, 403, 403, 429, 403]);
	assertEquals(calls(), 3, 'a request with no guess costs no write');
	assertEquals(await secretRefusal(request(SECRET), SECRET, client), null, 'same address, right secret');
});

Deno.test('an unauthenticated caller is refused when the count cannot be kept', async () => {
	await quietly(async () => {
		assertEquals((await refuseUncredentialed(request('wrong'), 'wrong', limiter(0, true).client)).status, 503);
	});
});
