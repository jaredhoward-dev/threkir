/// Single source of truth for the public share-profile fetch shape.
/// Used by both:
///   - apps/web/src/routes/share/profile/[id]/+page.ts (dev-server SSR).
///   - the production entity-SSR Lambda that owns /share/profile/*.
///
/// Reads through the `public_profile_by_id` SECURITY DEFINER RPC (migration
/// 20261011_001), which is the ONLY anon-granted projection of user_profiles
/// — it returns the display-safe columns (id, display_name, avatar_url) and
/// nothing else. No private profile fields, settings, or location ever reach
/// this surface.

import { createClient } from '@supabase/supabase-js';
import { isEntityId } from '../core/entity_id';
import { thrownMessage } from '../core/supabase_error';
import { emptyAnswers, type SharedLookupState } from './share_lookup_result';

export interface SharedProfile {
	id: string;
	display_name: string | null;
	avatar_url: string | null;
}

export interface SharedProfileLookup extends SharedLookupState {
	profile: SharedProfile | null;
}

export interface SharedProfileLookupConfig {
	supabaseUrl: string;
	supabaseAnonKey: string;
}

const { missing, unread } = emptyAnswers<SharedProfileLookup>({ profile: null });

/// Fetch a public profile by user id. Returns `{ profile: null }` when
/// config is missing or the profile doesn't exist, marked `unread` when the
/// RPC fails (logged).
export async function lookupSharedProfile(
	id: string,
	config: SharedProfileLookupConfig | null,
): Promise<SharedProfileLookup> {
	if (!config?.supabaseUrl || !config?.supabaseAnonKey) {
		return missing;
	}
	// A non-uuid segment makes Postgres raise 22P02 on the RPC's uuid
	// argument, which lands in the tagged upstream_unreachable branch the
	// CloudWatch alarm keys off. A malformed id is a not-found, not an outage
	// (same guard as share_run_lookup).
	if (!isEntityId(id)) return missing;
	try {
		const supabase = createClient(config.supabaseUrl, config.supabaseAnonKey, {
			auth: { persistSession: false },
		});
		const { data, error } = await supabase
			.rpc('public_profile_by_id', { p_id: id }, { get: true })
			.maybeSingle();
		if (error) {
			console.error('[share-profile] upstream_unreachable');
			return unread;
		}
		if (!data) return missing;
		const p = data as { id?: string; display_name?: string | null; avatar_url?: string | null };
		return {
			profile: {
				id: p.id ?? id,
				display_name: p.display_name ?? null,
				avatar_url: p.avatar_url ?? null,
			},
			unread: false,
		};
	} catch (err) {
		console.error(
			'[share-profile] upstream_unreachable',
			thrownMessage(err),
		);
		return unread;
	}
}
