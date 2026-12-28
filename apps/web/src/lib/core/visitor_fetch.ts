// While a stored sign-in cannot be refreshed, supabase-js sends every request
// with the anon key. Row-level security then answers zero rows, or changes
// none, without an error, so a runner's own page reads as empty and an edit as
// saved. This refuses the request instead, and every reader gets an error it
// already handles (decisions § 3527). Pure, so it runs under `tsx --test`;
// `supabase.ts` binds it to the app's client.

import type { SessionRead } from './session_read';
import { SIGN_IN_UNREAD } from './supabase_error';

/// Auth is not here, so signing in, signing out and the refresh itself are
/// never held.
const SERVICES = /^\/(rest|storage|functions)\/v1\//;
const TABLE = /^\/rest\/v1\/(?!rpc\/)/;

/// Held on every page: row-level security drops an update or a delete without
/// saying so, and no table takes a write from a visitor. An RPC and a Storage
/// POST can be a read (signing a photo's address), so those are not.
function changesRows(method: string, pathname: string): boolean {
	if (method === 'DELETE') return true;
	return method !== 'GET' && method !== 'HEAD' && TABLE.test(pathname);
}

/// 504 because no answer about the request was reached: readers take a 4xx for
/// a verdict, and postgrest-js asks again by itself on a 503.
function refusal(): Response {
	const message = 'The stored sign-in could not be refreshed';
	return new Response(JSON.stringify({ code: SIGN_IN_UNREAD, error: SIGN_IN_UNREAD, message }), {
		status: 504,
		headers: { 'content-type': 'application/json' },
	});
}

export function visitorFetch(opts: {
	anonKey: string;
	readSignIn: () => Promise<SessionRead>;
	/// Whether the page on screen is one a signed-out visitor may open.
	openToVisitors: () => boolean;
	send: typeof fetch;
}): typeof fetch {
	return async (input, init) => {
		const { pathname } = new URL(input instanceof Request ? input.url : input);
		if (!SERVICES.test(pathname)) return opts.send(input, init);

		const headers = new Headers(init?.headers);
		const bearer = headers.get('Authorization');
		if (bearer !== null && bearer !== `Bearer ${opts.anonKey}`) return opts.send(input, init);

		const method = (init?.method ?? 'GET').toUpperCase();
		if (opts.openToVisitors() && !changesRows(method, pathname)) return opts.send(input, init);

		const { session, error } = await opts.readSignIn();
		if (error) return refusal();
		if (!session) return opts.send(input, init);
		// Another tab refreshed it since the client looked.
		headers.set('Authorization', `Bearer ${session.access_token}`);
		return opts.send(input, { ...init, headers });
	};
}
