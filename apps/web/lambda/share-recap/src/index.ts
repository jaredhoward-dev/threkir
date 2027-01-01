// AWS Lambda Function URL handler for the share-recap surface.
//
// Owns two paths, both routed to this Lambda's Function URL by CloudFront
// (see infra/modules/web-stack/main.tf for the behaviours):
//   - /recap/share/<id>     per-recap SPA-shell HTML with OG tags
//   - /og/recap/<id>.png    per-recap og:image PNG
//
// Both render at request time. Under adapter-static the SvelteKit routes
// would otherwise only exist for ids known at build time, so a recap
// published after the last build would serve the generic SPA `<head>` for
// the HTML and a 404 for the PNG — a posted link would unfurl as the
// homepage card with a broken image. This Lambda fetches the frozen snapshot
// + display name per request so every link gets the right per-recap head AND
// a matching image regardless of build cadence. Mirrors the share-run Lambda.
//
// The @resvg native binary is bundled into the zip by build.mjs; the function
// runs on arm64 / Node 24 with 512 MB headroom for the rasteriser.

import type { LambdaFunctionURLEvent, LambdaFunctionURLResult } from 'aws-lambda';

import { lookupSharedRecap } from '../../../src/lib/share/share_recap_lookup';
import { buildShareRecapMeta } from '../../../src/lib/share/share_recap_meta';
import { injectShareRecapMeta } from '../../../src/lib/share/share_recap_spa_shell';
import { renderRecapOgPng } from '../../../src/lib/share/og_recap_png';
import { siteOrigin } from '../../../src/lib/core/site_url';
import { shareMethodRefusal } from '../../../src/lib/share/share_method_gate';
import {
	SHARE_CACHE_CONTROL,
	SHARE_NO_STORE,
	shareImageResponse,
	sharePageResponse,
} from '../../../src/lib/share/share_response';
import { reportException } from '../../../src/lib/core/lambda_sentry';

declare const __SPA_SHELL_HTML__: string;

const HTML_PATH_RE = /^\/recap\/share\/([^/]+)\/?$/;
const PNG_PATH_RE = /^\/og\/recap\/([^/]+)\.png$/;

export const handler = async (
	event: LambdaFunctionURLEvent,
): Promise<LambdaFunctionURLResult> => {
	try {
		const refused = shareMethodRefusal(event.requestContext?.http?.method);
		if (refused) return refused;

		const supabaseUrl = process.env.PUBLIC_SUPABASE_URL ?? '';
		const supabaseAnonKey = process.env.PUBLIC_SUPABASE_ANON_KEY ?? '';
		// `siteOrigin`, not `?? DEFAULT_SITE_URL`: `??` fires only on
		// null/undefined, so a `PUBLIC_SITE_URL=""` in the function's env
		// survives as the empty string and every og:url / og:image below
		// comes out root-relative (decisions § 895).
		const siteUrl = siteOrigin(process.env.PUBLIC_SITE_URL);

		const path = event.rawPath || '/';
		const htmlMatch = path.match(HTML_PATH_RE);
		if (htmlMatch) {
			return await handleHtml(htmlMatch[1], { supabaseUrl, supabaseAnonKey, siteUrl });
		}
		const pngMatch = path.match(PNG_PATH_RE);
		if (pngMatch) {
			return await handlePng(pngMatch[1], { supabaseUrl, supabaseAnonKey });
		}
		return jsonResponse(404, { error: 'not found' }, SHARE_CACHE_CONTROL);
	} catch (err) {
		console.error('[share-recap lambda] unhandled_error', {
			path: event.rawPath,
			message: err instanceof Error ? err.message : String(err),
			stack: err instanceof Error ? err.stack : undefined,
		});
		await reportException('share-recap', err, { path: event.rawPath });
		return jsonResponse(503, { error: 'temporarily unavailable' }, SHARE_NO_STORE);
	}
};

interface HtmlConfig {
	supabaseUrl: string;
	supabaseAnonKey: string;
	siteUrl: string;
}

async function handleHtml(
	id: string,
	config: HtmlConfig,
): Promise<LambdaFunctionURLResult> {
	const lookup = await lookupSharedRecap(id, {
		supabaseUrl: config.supabaseUrl,
		supabaseAnonKey: config.supabaseAnonKey,
	});
	return sharePageResponse(__SPA_SHELL_HTML__, lookup, 'Recap not found — Threkir', ({ recap }) =>
		recap &&
		injectShareRecapMeta(
			__SPA_SHELL_HTML__,
			buildShareRecapMeta({ id, recap, siteUrl: config.siteUrl }),
		),
	);
}

async function handlePng(
	id: string,
	config: { supabaseUrl: string; supabaseAnonKey: string },
): Promise<LambdaFunctionURLResult> {
	// renderRecapOgPng renders a generic branded card when the recap can't be
	// loaded (never published / revoked / never existed), so this always
	// resolves to a valid PNG and returns 200 — an unfurl must never break.
	const image = await renderRecapOgPng(
		id,
		config.supabaseUrl && config.supabaseAnonKey
			? { supabaseUrl: config.supabaseUrl, supabaseAnonKey: config.supabaseAnonKey }
			: null,
	);
	return shareImageResponse(image);
}

function jsonResponse(
	statusCode: number,
	body: unknown,
	cacheControl: string,
): LambdaFunctionURLResult {
	return {
		statusCode,
		headers: { 'content-type': 'application/json', 'cache-control': cacheControl },
		body: JSON.stringify(body),
	};
}
