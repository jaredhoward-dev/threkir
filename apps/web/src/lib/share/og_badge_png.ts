/// Request-time PNG renderer for /og/badge/<id>.png. Shared by the production
/// share-badge Lambda and the SvelteKit endpoint so the SVG card + the
/// missing-badge fallback behave identically in dev and prod.
///
/// A badge that doesn't resolve (private, deleted, never existed) renders a
/// generic branded card rather than throwing — the caller returns it with HTTP
/// 200 so a social unfurl never shows a broken image. `unread` says the badge
/// could not be asked for, so the caller must not let that card be cached.

import { buildBadgeOgSvg } from './og_badge_image';
import { renderOgPng } from './og_png_render';
import type { ShareOgImage } from './share_response';
import { lookupSharedBadge, type SharedBadgeLookupConfig } from './share_badge_lookup';

export async function renderBadgeOgPng(
	id: string,
	config: SharedBadgeLookupConfig | null,
): Promise<ShareOgImage> {
	const lookup = await lookupSharedBadge(id, config);
	const png = renderOgPng('badge', () =>
		buildBadgeOgSvg({
			badge_key: lookup.badge?.badge_key,
			tier: lookup.badge?.tier,
			earned_at: lookup.badge?.earned_at,
			displayName: lookup.displayName,
		}),
	);
	return { png, unread: lookup.unread };
}
