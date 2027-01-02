// Forgetting a Strava grant on our side: the user-initiated Disconnect in
// `strava-import` and the athlete-deauthorization event in `strava-webhook`.
// Both leave the integration in the same state: Vault token rows gone,
// `disconnected_at` stamped, sync cursor cleared.

import type { DbClient } from './database.ts';

export type StravaDisconnectResult = 'ok' | 'stamp_failed';

/// What a Disconnect starts from. [updatedAt] says when the link's tokens were
/// last stored, so it names the link that was read: `disconnect_integration`
/// ends that one and no newer one. Null when there is no link.
export type StravaLinkSeen = {
	updatedAt: string | null;
	accessToken: string;
	refreshToken: string | null;
	tokenExpiry: string | null;
};

/// Null when the link or its tokens could not be read, and then nothing can be
/// ended: ending it would drop tokens the revoke at Strava still needs. The
/// link is read before its tokens: a connect between the two leaves an
/// [updatedAt] older than the tokens, which ends nothing. Needs a service-role
/// client.
export async function readStravaLinkSeen(supabase: DbClient, userId: string): Promise<StravaLinkSeen | null> {
	const { data: link, error } = await supabase
		.from('integrations')
		.select('updated_at')
		.eq('user_id', userId)
		.eq('provider', 'strava')
		.maybeSingle();
	if (error) {
		console.error('strava disconnect: link not read (code):', error.code ?? 'unknown');
		return null;
	}
	const { data: tokenRows, error: tokensError } = await supabase.rpc('get_integration_tokens', {
		p_user_id: userId,
		p_provider: 'strava',
	});
	if (tokensError) {
		console.error('strava disconnect: tokens not read (code):', tokensError.code ?? 'unknown');
		return null;
	}
	const tokens = tokenRows?.[0];
	return {
		updatedAt: link?.updated_at ?? null,
		accessToken: tokens?.access_token ?? '',
		refreshToken: tokens?.refresh_token ?? null,
		tokenExpiry: tokens?.token_expiry ?? null,
	};
}

/// [seen] after our own refresh stored [accessToken], which moves the link's
/// `updated_at`. The new stamp is taken only while the link holds that token;
/// otherwise a connect stored another pair, and [seen] keeps naming the old one.
export async function stravaLinkAfterRefresh(
	supabase: DbClient,
	userId: string,
	seen: StravaLinkSeen,
	accessToken: string,
): Promise<StravaLinkSeen> {
	const now = await readStravaLinkSeen(supabase, userId);
	return now?.accessToken === accessToken ? now : { ...seen, accessToken };
}

/// Drop the runner's Strava tokens and stamp the link disconnected, in one
/// locked call (decisions § 3397). Idempotent. Needs a service-role client.
///
/// [deauth] is whether Strava ended its side. `failed` is kept on the row so
/// the runner can still be told after the tab or the app that asked is gone;
/// `skipped` leaves an earlier stamp alone, because a second Disconnect has no
/// token left to ask Strava with (decisions § 3380).
///
/// A link connected since [seenUpdatedAt] is left live and answers
/// `stamp_failed` too: every shipped client words that code as "still connected
/// here, try disconnecting again", which is what is true.
export async function disconnectStravaLocally(
	supabase: DbClient,
	userId: string,
	seenUpdatedAt: string | null,
	deauth: StravaDeauthOutcome,
): Promise<StravaDisconnectResult> {
	const { data, error } = await supabase.rpc('disconnect_integration', {
		p_user_id: userId,
		p_provider: 'strava',
		// Null is "there was no link"; the generated argument type cannot say so.
		p_seen_updated_at: seenUpdatedAt as string,
		p_revoke: deauth,
	});
	if (error) {
		console.error('strava disconnect: disconnect_integration failed (code):', error.code ?? 'unknown');
		return 'stamp_failed';
	}
	if (data === 'newer') {
		console.warn('strava disconnect: a newer link was kept');
		return 'stamp_failed';
	}
	return 'ok';
}

export type StravaWebhookEvent = {
	object_type?: string;
	object_id?: number;
	aspect_type?: string;
	owner_id?: number;
	event_time?: number;
	updates?: Record<string, unknown> | null;
};

/// Strava's deauthorization push: the athlete revoked our access from their
/// Strava settings. Strava sends `updates.authorized` as the string
/// `"false"`; a boolean is accepted too.
export function isAthleteDeauthorization(event: StravaWebhookEvent): boolean {
	if (event.object_type !== 'athlete' || event.aspect_type !== 'update') return false;
	const authorized = event.updates?.authorized;
	return authorized === 'false' || authorized === false;
}

/// Disconnect every live integration linked to the deauthorized Strava
/// athlete. Strava API terms require acting on this event; the tokens are
/// already dead at Strava's end, so no `/oauth/deauthorize` call is made.
///
/// The database judges each link and cuts it under one lock, so a late or
/// replayed event cannot cut a grant made since (decisions § 3171, § 3183).
/// Too close to call is `undecided`: the worker asks Strava.
export async function disconnectDeauthorizedAthlete(
	supabase: DbClient,
	athleteId: number,
	eventTime: number,
): Promise<{ disconnected: number; failed: number; undecided: number }> {
	const { data, error } = await supabase.rpc('disconnect_deauthorized_athlete', {
		p_provider: 'strava',
		p_external_id: String(athleteId),
		p_event_time: eventTime,
	});
	if (error || !data) {
		console.error('strava deauthorization: teardown failed (code):', error?.code ?? 'unknown');
		return { disconnected: 0, failed: 1, undecided: 0 };
	}
	const count = (outcome: string) => data.filter((link) => link.outcome === outcome).length;
	return { disconnected: count('disconnected'), failed: 0, undecided: count('undecided') };
}

export type StravaDeauthOutcome = 'ok' | 'skipped' | 'failed';

/// POST /oauth/deauthorize with [accessToken]. Strava revokes the athlete's
/// grant to this app as a whole, every token it ever issued for that athlete
/// included, so a caller must never use it on a grant another live
/// integration still holds. Never throws.
export async function deauthorizeStravaToken(
	accessToken: string | null | undefined,
	fetchImpl: typeof fetch = fetch,
): Promise<StravaDeauthOutcome> {
	if (!accessToken) return 'skipped';
	try {
		const r = await fetchImpl('https://www.strava.com/oauth/deauthorize', {
			method: 'POST',
			headers: { Authorization: `Bearer ${accessToken}` },
		});
		await r.body?.cancel();
		return r.ok ? 'ok' : 'failed';
	} catch (_) {
		return 'failed';
	}
}

/// The outcome when [userId]'s grant is theirs to revoke but no access token
/// is stored to do it with. `skipped` only when no live link names an athlete:
/// a link still live without its tokens is what a Disconnect that dropped the
/// tokens and then failed to stamp the row leaves behind, and nothing says
/// Strava ended its side (decisions § 3348). A failed lookup is `failed` for
/// the same reason.
export async function tokenlessDeauthOutcome(
	supabase: DbClient,
	userId: string,
): Promise<StravaDeauthOutcome> {
	const { data, error } = await supabase
		.from('integrations')
		.select('external_id')
		.eq('user_id', userId)
		.eq('provider', 'strava')
		.is('disconnected_at', null)
		.maybeSingle();
	if (error) {
		console.error('strava disconnect: live link lookup failed (code):', error.code ?? 'unknown');
		return 'failed';
	}
	return data?.external_id ? 'failed' : 'skipped';
}

export type AthleteHolders =
	| { status: 'ok'; userIds: string[] }
	| { status: 'lookup_failed' };

/// The users whose LIVE integration is linked to [athleteId], most recently
/// updated first. Needs a service-role client: the lookup crosses users.
export async function liveStravaAthleteHolders(
	supabase: DbClient,
	athleteId: string,
): Promise<AthleteHolders> {
	const { data, error } = await supabase
		.from('integrations')
		.select('user_id')
		.eq('provider', 'strava')
		.eq('external_id', athleteId)
		.is('disconnected_at', null)
		.order('updated_at', { ascending: false, nullsFirst: false });
	if (error) {
		console.error('strava: athlete holder lookup failed (code):', error.code ?? 'unknown');
		return { status: 'lookup_failed' };
	}
	return { status: 'ok', userIds: (data ?? []).map((r) => r.user_id) };
}

export type AthleteOwner =
	| { status: 'none' }
	| { status: 'one'; userId: string }
	| { status: 'many'; userId: string; holders: number }
	| { status: 'lookup_failed' };

/// Which user a Strava event for [athleteId] belongs to. More than one live
/// holder predates `integrations_live_external_id_uniq` (decisions § 2622):
/// the most recently updated link wins, the same row
/// `private.resolve_duplicate_athlete_links` keeps.
export async function resolveStravaAthleteOwner(
	supabase: DbClient,
	athleteId: string,
): Promise<AthleteOwner> {
	const holders = await liveStravaAthleteHolders(supabase, athleteId);
	if (holders.status === 'lookup_failed') return holders;
	const [first] = holders.userIds;
	if (first === undefined) return { status: 'none' };
	if (holders.userIds.length === 1) return { status: 'one', userId: first };
	return { status: 'many', userId: first, holders: holders.userIds.length };
}

export type OwnGrantRevoke = 'revoke' | 'shared' | 'lookup_failed';

/// Whether [userId]'s own Strava grant may be revoked, given the athlete's
/// live holders. Only when no OTHER user holds the athlete live: a
/// deauthorize revokes the athlete's whole grant to this app, so with a
/// duplicate link that predates `integrations_live_external_id_uniq`
/// (decisions § 2622) it would cut the other account off too. A failed
/// lookup does not revoke: cutting someone else off is irreversible, a
/// grant left live is not (the athlete can revoke it in Strava's settings).
export function ownGrantRevokeDecision(userId: string, holders: AthleteHolders): OwnGrantRevoke {
	if (holders.status === 'lookup_failed') return 'lookup_failed';
	return holders.userIds.some((id) => id !== userId) ? 'shared' : 'revoke';
}

/// Look up [userId]'s linked Strava athlete and decide whether revoking that
/// user's grant (on Disconnect or account deletion) is safe. Read-only.
/// Needs a service-role client: the holder lookup crosses users. A user with
/// no Strava row or no athlete id on it has nothing anyone else could share,
/// so the revoke proceeds as before.
export async function ownStravaGrantRevocable(
	supabase: DbClient,
	userId: string,
): Promise<OwnGrantRevoke> {
	const { data, error } = await supabase
		.from('integrations')
		.select('external_id')
		.eq('user_id', userId)
		.eq('provider', 'strava')
		.maybeSingle();
	if (error) {
		console.error('strava: own link lookup failed (code):', error.code ?? 'unknown');
		return 'lookup_failed';
	}
	const athleteId = data?.external_id;
	if (!athleteId) return 'revoke';
	return ownGrantRevokeDecision(userId, await liveStravaAthleteHolders(supabase, athleteId));
}
