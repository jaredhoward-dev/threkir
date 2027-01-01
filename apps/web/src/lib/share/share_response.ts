/// What the share Lambdas answer for a lookup, stated once: found, not there,
/// or could not be read.

import type { LambdaFunctionURLResult } from 'aws-lambda';

import { notFoundShell } from './entity_spa_shell';
import type { SharedLookupState } from './share_lookup_result';

/// Five minutes, so a public row made private leaves the unfurl within minutes
/// (persona-hunt Round 3, Privacy #3) while a hot URL still costs one
/// invocation per window.
export const SHARE_CACHE_CONTROL =
	'public, max-age=300, s-maxage=300, stale-while-revalidate=60';

/// What a failure answers must not carry the window above. Cached at the edge,
/// a transient failure becomes a five-minute outage for every viewer who
/// shares a cache node with the request that tripped it (decisions § 969).
export const SHARE_NO_STORE = 'no-store';

function html(statusCode: number, cacheControl: string, body: string): LambdaFunctionURLResult {
	return {
		statusCode,
		headers: { 'content-type': 'text/html; charset=utf-8', 'cache-control': cacheControl },
		body,
	};
}

export function shareNotFoundResponse(
	spaShellHtml: string,
	notFoundTitle: string,
): LambdaFunctionURLResult {
	return html(404, SHARE_CACHE_CONTROL, notFoundShell(spaShellHtml, notFoundTitle));
}

/// `page` returns the served HTML, or null when the lookup found nothing. It
/// is never asked about a lookup that could not be read: that answers the
/// shell as it is, with no "not found" and no noindex for a crawler to keep,
/// and the app asks again from the reader's own browser.
export function sharePageResponse<L extends SharedLookupState>(
	spaShellHtml: string,
	lookup: L,
	notFoundTitle: string,
	page: (lookup: L) => string | null,
): LambdaFunctionURLResult {
	if (lookup.unread) return html(503, SHARE_NO_STORE, spaShellHtml);
	const body = page(lookup);
	return body === null
		? shareNotFoundResponse(spaShellHtml, notFoundTitle)
		: html(200, SHARE_CACHE_CONTROL, body);
}

/// A preview image, and whether its row could be read. An unfurl image is
/// always a 200, so a card drawn without its row must not be kept instead.
export interface ShareOgImage extends SharedLookupState {
	png: Buffer;
}

export function shareImageHeaders({ unread }: SharedLookupState): Record<string, string> {
	return {
		'content-type': 'image/png',
		'cache-control': unread ? SHARE_NO_STORE : SHARE_CACHE_CONTROL,
	};
}

/// Function URL binary responses must be base64-encoded.
export function shareImageResponse(image: ShareOgImage): LambdaFunctionURLResult {
	return {
		statusCode: 200,
		headers: shareImageHeaders(image),
		isBase64Encoded: true,
		body: image.png.toString('base64'),
	};
}
