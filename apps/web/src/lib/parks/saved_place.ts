/**
 * The runner's saved place (issue #1586 S7, decisions § 2953).
 *
 * "Parks near you" measures from the device's fix or a looked-up place and
 * keeps neither. With the `saved_place` server gate open, a signed-in runner
 * may keep one place on their account: the database stores it to two decimals
 * (about 1 km), only its owner can read it, and it grades the `park_local`
 * badges. The CISO / security analyst and counsel review it before the gate is
 * opened in production (docs/features/park_courses.md § Saved place).
 *
 * The gate is the `saved_place` row of `private.feature_flags`, read through
 * `public.saved_place_enabled()`, so the save control can never show while the
 * server refuses the write. Fail-closed: a failed read is "off" and is not
 * cached, so a later mount can find out. Clearing is never gated.
 *
 * The mobile twin is `ApiClient.saveMyPlace` / `fetchMySavedPlace` /
 * `clearMySavedPlace` / `savedPlaceEnabled` in
 * `packages/api_client/lib/src/api_client.dart`, called from
 * `apps/mobile_android/lib/screens/collections_screen.dart`.
 */
import { supabase } from '../core/supabase';
import { dbError } from '../core/supabase_error';
import type { Database } from '../database.types';

export type SavedPlace = Database['public']['Tables']['user_saved_places']['Row'];

let probe: Promise<boolean> | null = null;

export function savedPlaceEnabled(): Promise<boolean> {
	if (probe) return probe;
	const read = (async () => {
		try {
			const { data, error } = await supabase.rpc('saved_place_enabled', undefined, { get: true });
			if (error) {
				probe = null;
				return false;
			}
			return data === true;
		} catch {
			probe = null;
			return false;
		}
	})();
	probe = read;
	return read;
}

/// The signed-in runner's saved place, or null. RLS returns only their own
/// row. Throws on a failed read.
export async function fetchMySavedPlace(): Promise<SavedPlace | null> {
	const { data, error } = await supabase.from('user_saved_places').select('*').maybeSingle();
	if (error) throw dbError(error);
	return data ?? null;
}

/// Saves (or moves) the runner's place. The server rounds it to two decimals
/// and refuses it while the gate is shut. Throws on a failed write.
///
/// It sends no label: the page's place name is a geocoded search result,
/// which can be a street address, and the stored place must stay coarse.
export async function saveMyPlace(lat: number, lng: number): Promise<SavedPlace> {
	const { data, error } = await supabase.rpc('set_saved_place', {
		p_lat: lat,
		p_lng: lng,
		p_label: null,
	});
	if (error) throw dbError(error);
	return data as SavedPlace;
}

/// Removes the runner's saved place. Throws on a failed write.
export async function clearMySavedPlace(): Promise<void> {
	const { error } = await supabase.rpc('clear_saved_place');
	if (error) throw dbError(error);
}
