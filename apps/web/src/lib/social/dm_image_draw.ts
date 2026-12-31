import { DM_IMAGE_SIGNED_URL_SECONDS } from './dm_image.ts';

/// When the web `<img>` of a direct-message photo is first given a URL
/// (decisions § 3639). Web-only: a browser asks for the bytes when the photo
/// nears the screen, which may be long after the URL was signed, and a URL
/// that has lapsed by then is a failed load.

/** A URL in hand is drawn from only with this much of its life left. */
export const DM_IMAGE_DRAW_MARGIN_SECONDS = 30;

/** How far from the screen a photo is when it is given its URL. */
export const DM_IMAGE_NEAR_MARGIN = '600px';

export type DmImageDraw = 'wait' | 'draw' | 'sign';

/**
 * What a ready photo that has drawn nothing yet does: `wait` while it is far
 * from the screen, then `draw` from the URL signed at `signedAtMs` if that
 * will outlive the request, else `sign` a new one first. A clock that went
 * backwards is not trusted.
 */
export function dmImageDraw(near: boolean, signedAtMs: number, nowMs: number): DmImageDraw {
	if (!near) return 'wait';
	const ageMs = nowMs - signedAtMs;
	const usableMs = (DM_IMAGE_SIGNED_URL_SECONDS - DM_IMAGE_DRAW_MARGIN_SECONDS) * 1000;
	return ageMs >= 0 && ageMs < usableMs ? 'draw' : 'sign';
}
