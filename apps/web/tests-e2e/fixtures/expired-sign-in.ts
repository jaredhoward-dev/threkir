import type { BrowserContext, Page } from '@playwright/test';

import { expect } from './test.ts';

const PREFIX = 'base64-';

/** Ages the stored access token past its expiry; answers the sign-in as it was. */
export async function expireSignIn(context: BrowserContext): Promise<string> {
	const chunks = (await context.cookies())
		.filter((c) => /^sb-.*-auth-token(\.\d+)?$/.test(c.name))
		.sort((a, b) => a.name.localeCompare(b.name, 'en', { numeric: true }));
	const whole = chunks.map((c) => c.value).join('');
	expect(whole.startsWith(PREFIX), 'the stored sign-in cookie changed shape').toBe(true);
	const json = Buffer.from(whole.slice(PREFIX.length), 'base64url').toString('utf-8');
	const expired = String(Math.floor(Date.now() / 1000) - 600);
	const aged = json.replace(/"expires_at":\d+/, `"expires_at":${expired}`);
	expect(aged).not.toBe(json);

	// Same length, so the same chunks hold it.
	let rest = PREFIX + Buffer.from(aged, 'utf-8').toString('base64url');
	expect(rest).toHaveLength(whole.length);
	await context.addCookies(
		chunks.map((c) => {
			const value = rest.slice(0, c.value.length);
			rest = rest.slice(c.value.length);
			return { ...c, value };
		})
	);
	return json;
}

/**
 * Hands the page its sign-in back in place, as a refresh that lands or a
 * sign-in in another tab does, without waiting out the minute supabase-js
 * remembers a failed refresh for.
 */
export async function signInReturns(page: Page, signIn: string): Promise<void> {
	await page.evaluate(async (json) => {
		const { access_token, refresh_token } = JSON.parse(json) as { access_token: string; refresh_token: string };
		const client = (
			window as unknown as {
				__supabase: { auth: { setSession(s: object): Promise<{ error: unknown }> } };
			}
		).__supabase;
		const { error } = await client.auth.setSession({ access_token, refresh_token });
		if (error) throw error;
	}, signIn);
}
