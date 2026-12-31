import { DM_IMAGE_FAST_RECHECK_MS, DM_IMAGE_SIGNED_URL_SECONDS, DM_IMAGE_SLOW_RECHECK_MS } from './dm_image.ts';

/// When the web `<img>` of a direct-message photo is first given a URL
/// (decisions § 3639). Web-only: a browser asks for the bytes when the photo
/// nears the screen, which may be long after the URL was signed, and a URL
/// that has lapsed by then is a failed load.

/** A URL in hand is drawn from only with this much of its life left. */
export const DM_IMAGE_DRAW_MARGIN_SECONDS = 30;

/** How far from the screen a photo is when it is given its URL. */
export const DM_IMAGE_NEAR_MARGIN = '600px';

export type DmImageDraw = 'wait' | 'use_url' | 'sign';

/**
 * What a ready photo that has drawn nothing yet does: `wait` while it is far
 * from the screen, then `use_url` from the URL signed at `signedAtMs` if that
 * will outlive the request, else `sign` a new one first. A clock that went
 * backwards is not trusted.
 */
export function dmImageDraw(near: boolean, signedAtMs: number, nowMs: number): DmImageDraw {
	if (!near) return 'wait';
	const ageMs = nowMs - signedAtMs;
	const usableMs = (DM_IMAGE_SIGNED_URL_SECONDS - DM_IMAGE_DRAW_MARGIN_SECONDS) * 1000;
	return ageMs >= 0 && ageMs < usableMs ? 'use_url' : 'sign';
}

/** Signings in a row that may fail before a photo on screen with nothing drawn says it is unavailable. */
export const DM_IMAGE_ARRIVAL_SIGN_TRIES = 3;

/**
 * What a ready photo that reached the screen with no usable URL does after
 * `failures` signings in a row failed: it tries again on the fast cadence
 * while it still says it is being prepared, then says it is unavailable and
 * drops to the slow cadence in case the read comes back.
 */
export function dmImageSignRetry(failures: number): { unavailable: boolean; againMs: number } {
	const unavailable = failures >= DM_IMAGE_ARRIVAL_SIGN_TRIES;
	return { unavailable, againMs: unavailable ? DM_IMAGE_SLOW_RECHECK_MS : DM_IMAGE_FAST_RECHECK_MS };
}
