// Forgetting a Strava grant on our side. Shared by the user-initiated
// Disconnect in `strava-import` and the athlete-deauthorization event in
// `strava-webhook`, so both leave the integration in the same state: Vault
// token rows gone, `disconnected_at` stamped, sync cursor cleared.

import type { DbClient } from './database.ts';

export type StravaDisconnectReason = 'user_initiated' | 'athlete_deauthorized';

export type StravaDisconnectResult = 'ok' | 'vault_cleanup_failed' | 'stamp_failed';

/// Drop the user's Strava tokens from Vault and stamp the integration row
/// disconnected. Idempotent. Needs a service-role client:
/// `delete_user_provider_secrets` is granted to service_role only.
export async function disconnectStravaLocally(
	supabase: DbClient,
	userId: string,
	reason: StravaDisconnectReason,
): Promise<StravaDisconnectResult> {
	const { error: rpcErr } = await supabase.rpc('delete_user_provider_secrets', {
		p_user_id: userId,
		p_provider: 'strava',
	});
	if (rpcErr) {
		console.error('strava disconnect: delete_user_provider_secrets failed (code):', rpcErr.code ?? 'unknown');
		return 'vault_cleanup_failed';
	}

	// The row is kept, not deleted, so the UI offers Reconnect and the
	// token-refresh sweep skips it (20261004_001).
	const { error: stampErr } = await supabase
		.from('integrations')
		.update({
			disconnected_at: new Date().toISOString(),
			disconnected_reason: reason,
			sync_cursor: null,
		})
		.eq('user_id', userId)
		.eq('provider', 'strava');
	if (stampErr) {
		console.error('strava disconnect: stamp disconnected_at failed (code):', stampErr.code ?? 'unknown');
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

/// How far Strava's clock and the database's may disagree. Lockstep with
/// stravaDeauthClockSkew in the worker's handler_strava_event.go.
export const DEAUTH_CLOCK_SKEW_MS = 2 * 60_000;

/// Disconnect every live integration linked to the deauthorized Strava
/// athlete. Strava API terms require acting on this event; the tokens are
/// already dead at Strava's end, so no `/oauth/deauthorize` call is made.
///
/// A late or replayed event must not cut a grant made since (decisions
/// § 3171). `updated_at` moves when tokens are stored, and Strava refreshes no
/// revoked grant, so tokens stored after the event came from a new connect and
/// are kept. Too close to call is `undecided`: the worker asks Strava.
export async function disconnectDeauthorizedAthlete(
	supabase: DbClient,
	athleteId: number,
	eventTime: number,
): Promise<{ disconnected: number; failed: number; undecided: number }> {
	const { data, error } = await supabase
		.from('integrations')
		.select('user_id, updated_at')
		.eq('provider', 'strava')
		.eq('external_id', String(athleteId))
		.is('disconnected_at', null);
	if (error) {
		console.error('strava deauthorization: integration lookup failed (code):', error.code ?? 'unknown');
		return { disconnected: 0, failed: 1, undecided: 0 };
	}
	let disconnected = 0;
	let failed = 0;
	let undecided = 0;
	for (const row of data ?? []) {
		const after = row.updated_at ? Date.parse(row.updated_at) - eventTime * 1000 : -Infinity;
		if (after > DEAUTH_CLOCK_SKEW_MS) continue;
		if (after >= -DEAUTH_CLOCK_SKEW_MS) {
			undecided++;
			continue;
		}
		const result = await disconnectStravaLocally(supabase, row.user_id, 'athlete_deauthorized');
		if (result === 'ok') disconnected++;
		else failed++;
	}
	return { disconnected, failed, undecided };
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
