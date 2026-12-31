/// Single source of truth for the public share-event fetch shape.
/// Used by both:
///   - apps/web/src/routes/share/event/[id]/+page.ts (dev-server SSR).
///   - the production entity-SSR Lambda that owns /share/event/*.
///
/// Public-row discipline: an event is anon-readable only when its club is
/// public (events RLS inherits `clubs.is_public`), so the anon-key query
/// returns nothing for a private club's event and the caller degrades to
/// the branded fallback. The query selects only display-safe columns and
/// deliberately OMITS the precise meet point (meet_lat/meet_lng): the
/// event meet coordinate is privacy-sensitive (the discovery layer revoked
/// it — decisions §147), so structured data + unfurls use the CLUB's coarse
/// location_label instead, never the exact meet point.

import { createClient } from '@supabase/supabase-js';
import { isEntityId } from '../core/entity_id';
import { thrownMessage } from '../core/supabase_error';
import { emptyAnswers, type SharedLookupState } from './share_lookup_result';

export interface SharedEvent {
	id: string;
	club_id: string;
	title: string;
	description: string | null;
	starts_at: string;
	duration_min: number | null;
	distance_m: number | null;
	category: string | null;
	discipline: string | null;
	/// The event's host club — name + coarse location for the unfurl +
	/// JSON-LD organizer/location.
	club_name: string | null;
	club_slug: string | null;
	club_location: string | null;
	/// A runner's posted group run (decisions § 2982): its club is a hidden
	/// host club, so `club_name` is the host's name and there is no club page
	/// to link; the in-app page is `/events/<id>`.
	host_run: boolean;
}

export interface SharedEventLookup extends SharedLookupState {
	event: SharedEvent | null;
}

export interface SharedEventLookupConfig {
	supabaseUrl: string;
	supabaseAnonKey: string;
}

const { missing, unread } = emptyAnswers<SharedEventLookup>({ event: null });

/// Fetch a public event + its club's name/slug/location. Returns
/// `{ event: null }` when config is missing, the event doesn't exist or
/// belongs to a non-public club (anon RLS returns nothing), marked `unread`
/// when the fetch fails (logged).
export async function lookupSharedEvent(
	id: string,
	config: SharedEventLookupConfig | null,
): Promise<SharedEventLookup> {
	if (!config?.supabaseUrl || !config?.supabaseAnonKey) {
		return missing;
	}
	// A non-uuid segment — `/share/run/hello`, a crawler's mangled link, a
	// truncated paste — makes Postgres raise 22P02 on the uuid column. That
	// surfaces as a PostgREST error, so it took the `upstream_unreachable`
	// branch below: the tagged line a CloudWatch metric filter alarms on. Ten
	// such URLs inside ten minutes therefore paged the on-call engineer, from
	// anonymous traffic, and there is no WAF rate rule on /share/* or /og/*.
	// A malformed id is a clean not-found, not an outage.
	if (!isEntityId(id)) return missing;
	try {
		const supabase = createClient(config.supabaseUrl, config.supabaseAnonKey, {
			auth: { persistSession: false },
		});
		const { data: event, error } = await supabase
			.from('events')
			.select(
				'id, club_id, title, description, starts_at, duration_min, distance_m, category, discipline, clubs(name, slug, location_label, is_public, shadow_hidden, kind)',
			)
			.eq('id', id)
			.maybeSingle();
		// Non-null error (vs a clean data:null not-found) = Supabase
		// unreachable / 5xx. Tagged line
		// drives the entity-SSR-upstream-unreachable alarm.
		if (error) {
			console.error('[share-event] upstream_unreachable');
			return unread;
		}
		if (!event) return missing;
		const club = (event as { clubs?: { name?: string; slug?: string; location_label?: string; is_public?: boolean; shadow_hidden?: boolean; kind?: string } | null }).clubs ?? null;
		// RLS already blocks a private club's event for anon; never surface
		// one even if the embed shape shifts. A shadow-hidden (moderation
		// auto-hidden) club must also drop from this public surface, so its
		// events are not re-surfaced by a direct share link.
		if (club && (club.is_public === false || club.shadow_hidden === true)) return missing;
		const e = event as Record<string, unknown>;
		return {
			event: {
				id: e.id as string,
				club_id: e.club_id as string,
				title: (e.title as string) ?? '',
				description: (e.description as string | null) ?? null,
				starts_at: e.starts_at as string,
				duration_min: (e.duration_min as number | null) ?? null,
				distance_m: (e.distance_m as number | null) ?? null,
				category: (e.category as string | null) ?? null,
				discipline: (e.discipline as string | null) ?? null,
				club_name: club?.name ?? null,
				club_slug: club?.slug ?? null,
				club_location: club?.location_label ?? null,
				host_run: club?.kind === 'host',
			},
			unread: false,
		};
	} catch (err) {
		console.error(
			'[share-event] upstream_unreachable',
			thrownMessage(err),
		);
		return unread;
	}
}
