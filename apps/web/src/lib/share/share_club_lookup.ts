/// Single source of truth for the public share-club fetch shape.
/// Used by both:
///   - apps/web/src/routes/share/club/[slug]/+page.ts (dev-server SSR).
///   - the production entity-SSR Lambda that owns /share/club/*.
///
/// A club is anon-readable only when `is_public = true` (clubs RLS), so
/// the anon-key query returns nothing for a private club and the caller
/// degrades to the branded fallback. Selects only display-safe columns.
/// Keyed by `slug` — the same identifier the in-app /clubs/[slug] URL
/// uses — so the share link mirrors the canonical club URL.

import { createClient } from '@supabase/supabase-js';
import { thrownMessage } from '../core/supabase_error';
import { emptyAnswers, type SharedLookupState } from './share_lookup_result';

export interface SharedClub {
	id: string;
	slug: string;
	name: string;
	description: string | null;
	avatar_url: string | null;
	location_label: string | null;
}

export interface SharedClubLookup extends SharedLookupState {
	club: SharedClub | null;
}

export interface SharedClubLookupConfig {
	supabaseUrl: string;
	supabaseAnonKey: string;
}

const { missing, unread } = emptyAnswers<SharedClubLookup>({ club: null });

/// Fetch a public club by slug. Returns `{ club: null }` when config is
/// missing or the club doesn't exist / isn't public (anon RLS returns
/// nothing), marked `unread` when the fetch fails (logged).
export async function lookupSharedClub(
	slug: string,
	config: SharedClubLookupConfig | null,
): Promise<SharedClubLookup> {
	if (!config?.supabaseUrl || !config?.supabaseAnonKey) {
		return missing;
	}
	// Postgres text cannot hold a NUL, so `/share/club/%00` would come back as
	// an error and read as an outage. It is a name no club can have.
	if (slug.includes('\0')) return missing;
	try {
		const supabase = createClient(config.supabaseUrl, config.supabaseAnonKey, {
			auth: { persistSession: false },
		});
		const { data: club, error } = await supabase
			.from('clubs')
			.select('id, slug, name, description, avatar_url, location_label, is_public')
			// shadow_hidden = a moderation auto-hide (migration 20270218_001):
			// hidden targets must "drop out of every PUBLIC / SEARCH / DISCOVERY
			// surface", and a /share/* page is one. Exclude them so a
			// moderation-hidden club can't be re-surfaced by its share link
			// (mirrors public_routes / public_profile_by_id, which both filter it).
			.eq('shadow_hidden', false)
			// A host club is a posted group run's hidden container (decisions
			// § 2982), never a club page to unfurl.
			.eq('kind', 'club')
			.eq('slug', slug)
			.maybeSingle();
		if (error) {
			console.error('[share-club] upstream_unreachable');
			return unread;
		}
		if (!club) return missing;
		const c = club as Record<string, unknown>;
		// Defence-in-depth: RLS already blocks a private club for anon.
		if (c.is_public === false) return missing;
		return {
			club: {
				id: c.id as string,
				slug: c.slug as string,
				name: (c.name as string) ?? '',
				description: (c.description as string | null) ?? null,
				avatar_url: (c.avatar_url as string | null) ?? null,
				location_label: (c.location_label as string | null) ?? null,
			},
			unread: false,
		};
	} catch (err) {
		console.error(
			'[share-club] upstream_unreachable',
			thrownMessage(err),
		);
		return unread;
	}
}
