// Storing a Strava connection, and reading one that may be used.
//
// The link becomes live in the last write, once its tokens are stored, so no
// reader ever meets a live link without tokens, or one athlete's link with
// another's tokens (decisions § 3179). Every reader treats a row with
// `disconnected_at` set as not connected: the refresh sweep, both webhook
// receivers, the status shown to the runner, and the live-athlete index.

import type { DbClient } from '../_shared/database.ts';
import type { StravaTokens } from '../_shared/strava.ts';

export type StoreLinkResult = 'ok' | 'already_linked' | 'store_failed' | 'tokens_failed';

/// `supabase` is the runner's own client. `admin` drops the tokens of a link
/// that was refused, which only the service role may do.
export async function storeStravaLink(
	supabase: DbClient,
	admin: DbClient,
	userId: string,
	athleteId: string,
	tokens: StravaTokens,
): Promise<StoreLinkResult> {
	// `set_integration_tokens` would create a missing row live, so the row is
	// created first, as not connected.
	const parked = { disconnected_at: new Date().toISOString() };
	const { error: createErr } = await supabase.from('integrations').upsert(
		{ user_id: userId, provider: 'strava', ...parked },
		{ onConflict: 'user_id,provider', ignoreDuplicates: true },
	);
	if (createErr) return storeFailed('create', createErr);

	// A live link to another athlete is taken down before its tokens are
	// replaced. One to the same athlete stays live: new tokens keep it whole.
	const { error: parkErr } = await supabase.from('integrations').update(parked)
		.eq('user_id', userId)
		.eq('provider', 'strava')
		.is('disconnected_at', null)
		.or(`external_id.is.null,external_id.neq.${athleteId}`);
	if (parkErr) return storeFailed('park', parkErr);

	const { error: tokErr } = await supabase.rpc('set_integration_tokens', {
		p_user_id: userId,
		p_provider: 'strava',
		p_access_token: tokens.access_token,
		p_refresh_token: tokens.refresh_token,
		p_token_expiry: new Date(tokens.expires_at * 1000).toISOString(),
	});
	if (tokErr) {
		// The code only: the Vault message can carry a secret's label, which
		// holds the runner's id.
		console.error('strava-import: tokens not stored (code):', tokErr.code ?? 'unknown');
		return 'tokens_failed';
	}

	// `sync_cursor` is cleared because a connect starts a fresh 90-day walk: a
	// resume point left by the previous connection describes a window of a
	// possibly different athlete's list. The tokens must still be there: a
	// disconnect may have dropped them since the last step.
	const { data: live, error: liveErr } = await supabase.from('integrations').update({
		external_id: athleteId,
		scope: tokens.scope ?? '',
		sync_cursor: null,
		disconnected_at: null,
		disconnected_reason: null,
		revoke_unconfirmed_at: null,
	}).eq('user_id', userId)
		.eq('provider', 'strava')
		.not('access_token_secret_id', 'is', null)
		.select('id');
	if (!liveErr && live?.length === 1) return 'ok';

	await dropParkedTokens(admin, userId);
	// integrations_live_external_id_uniq: another account's connect of the same
	// athlete committed after the holder lookup.
	if (liveErr?.code === '23505') return 'already_linked';
	return storeFailed('go live', liveErr);
}

function storeFailed(step: string, error: { code?: string } | null): 'store_failed' {
	console.error('strava-import: integration not stored', { step, code: error?.code ?? 'unknown' });
	return 'store_failed';
}

/// Best effort: tokens left on a row that is not live are used by nobody and
/// replaced by the next connect. A row that is still live keeps its tokens.
async function dropParkedTokens(admin: DbClient, userId: string): Promise<void> {
	const { data: row, error } = await admin.from('integrations')
		.select('disconnected_at')
		.eq('user_id', userId)
		.eq('provider', 'strava')
		.maybeSingle();
	if (error || !row?.disconnected_at) return;
	const { error: dropErr } = await admin.rpc('delete_user_provider_secrets', {
		p_user_id: userId,
		p_provider: 'strava',
	});
	if (dropErr) console.warn('strava-import: refused tokens left in Vault (code):', dropErr.code ?? 'unknown');
}

/// The tokens of the runner's live link, or null when there is none to use.
export async function readLiveStravaTokens(supabase: DbClient, userId: string) {
	const { data: row, error } = await supabase.from('integrations')
		.select('disconnected_at')
		.eq('user_id', userId)
		.eq('provider', 'strava')
		.maybeSingle();
	if (error || !row || row.disconnected_at !== null) return null;
	const { data: tokenRows, error: tokenErr } = await supabase.rpc('get_integration_tokens', {
		p_user_id: userId,
		p_provider: 'strava',
	});
	const tokenRow = tokenRows?.[0];
	return tokenErr || !tokenRow?.access_token ? null : tokenRow;
}
