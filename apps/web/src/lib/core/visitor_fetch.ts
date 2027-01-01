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
/// saying so, and no table takes a write from a visitor. With nobody signed in
/// it is refused outright: the server can end the sign-in during the request
/// itself (decisions § 3535). An RPC and a Storage POST can be a read (signing
/// a photo's address), so those are not.
function changesRows(method: string, pathname: string): boolean {
	if (method === 'DELETE') return true;
	return method !== 'GET' && method !== 'HEAD' && TABLE.test(pathname);
}

/// What answers only for the runner who is signed in. Asked as a visitor it
/// reads as none, so it is held on a page open to visitors too, where the rest
/// of the page goes out as one.
const OWN =
	/^\/rest\/v1\/(notifications|saved_routes|body_metrics|user_settings|user_device_settings|rpc\/(get_my_profile|dm_threads|park_ticks|park_collection_ticks|park_course_records|park_course_month_runners|global_segment_(leaderboard|completions|board_standing)))$/;

/// The same, for a table that also holds public rows: a filter on the runner's
/// own id asks for theirs, and a visitor's answer would be the public few.
const OWNER_COLUMNS = ['user_id', 'owner_id'];
function asksForTheirOwn(params: URLSearchParams, runner: string | null): boolean {
	return runner !== null && OWNER_COLUMNS.some((c) => params.getAll(c).includes(`eq.${runner}`));
}

function refusal(status: number, code: string, message: string): Response {
	return new Response(JSON.stringify({ code, error: code, message }), {
		status,
		headers: { 'content-type': 'application/json' },
	});
}

export function visitorFetch(opts: {
	anonKey: string;
	readSignIn: () => Promise<SessionRead>;
	/// Whether the page on screen may be read as a signed-out visitor
	/// (`readsAsVisitor`).
	openToVisitors: () => boolean;
	/// The runner this page is open for, or null before one is known.
	runner: () => string | null;
	send: typeof fetch;
}): typeof fetch {
	return async (input, init) => {
		const { pathname, searchParams } = new URL(input instanceof Request ? input.url : input);
		if (!SERVICES.test(pathname)) return opts.send(input, init);

		const headers = new Headers(init?.headers);
		const bearer = headers.get('Authorization');
		if (bearer !== null && bearer !== `Bearer ${opts.anonKey}`) return opts.send(input, init);

		const method = (init?.method ?? 'GET').toUpperCase();
		const own = OWN.test(pathname) || asksForTheirOwn(searchParams, opts.runner());
		if (opts.openToVisitors() && !changesRows(method, pathname) && !own) return opts.send(input, init);

		const { session, error } = await opts.readSignIn();
		// 504 because no answer about the request was reached: readers take a 4xx
		// for a verdict, and postgrest-js asks again by itself on a 503.
		if (error) return refusal(504, SIGN_IN_UNREAD, 'The stored sign-in could not be refreshed');
		if (!session) {
			// `errorCopy` and the import report both know this sentence.
			return changesRows(method, pathname) ? refusal(401, 'signed_out', 'Not signed in') : opts.send(input, init);
		}
		// Another tab refreshed it since the client looked.
		headers.set('Authorization', `Bearer ${session.access_token}`);
		return opts.send(input, { ...init, headers });
	};
}
