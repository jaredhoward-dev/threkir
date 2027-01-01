// AWS Lambda Function URL handler for the share-route surface.
//
// Owns two paths, both routed to this Lambda's Function URL by
// CloudFront (see infra/modules/web-stack/main.tf for the behaviours):
//   - /share/route/<id>     per-route SPA-shell HTML with OG + JSON-LD
//   - /og/route/<id>.png    per-route og:image PNG (privacy-clipped track)
//
// Both are rendered at request time. Pre-fix, both were prerendered at
// build time via adapter-static with a 5k cap; a route made public
// post-build (or beyond the cap) served the SPA-shell fallback `<head>`
// (generic "Threkir" title, no per-route OG) and a 404 og:image until
// the next deploy, and a public→private flip stayed served from S3
// until overwritten. This Lambda fetches the route + clipped track at
// request time so every URL gets the right OG head AND a matching
// image, regardless of build cadence. Symmetric mirror of the
// share-run Lambda (persona Casual #4 + round-5 very-social).
//
// The @resvg native binary is bundled into the Lambda zip by
// build.mjs (esbuild keeps the `.node` arm64 addon as an asset); the
// function runs on arm64 / Node 24 with 512 MB to give the rasteriser
// headroom.

import type { LambdaFunctionURLEvent, LambdaFunctionURLResult } from 'aws-lambda';

import { lookupSharedRoute } from '../../../src/lib/share/share_route_lookup';
import { buildShareRouteHead } from '../../../src/lib/share/share_route_meta';
import { injectShareRouteMeta } from '../../../src/lib/share/share_route_spa_shell';
import { renderRouteOgPng } from '../../../src/lib/share/og_route_png';
import { siteOrigin } from '../../../src/lib/core/site_url';
import { shareMethodRefusal } from '../../../src/lib/share/share_method_gate';
import {
	SHARE_CACHE_CONTROL,
	SHARE_NO_STORE,
	shareImageResponse,
	sharePageResponse,
} from '../../../src/lib/share/share_response';
import { reportException } from '../../../src/lib/core/lambda_sentry';

// SPA-shell HTML embedded at build time by lambda/share-route/build.mjs.
// The bundler substitutes `__SPA_SHELL_HTML__` with the contents of
// `apps/web/build/index.html` so the Lambda has the exact SvelteKit
// fallback that S3 would otherwise serve. Each web release rebuilds
// the Lambda artifact so the embedded shell stays in lockstep with
// the deployed bundle.
declare const __SPA_SHELL_HTML__: string;

const HTML_PATH_RE = /^\/share\/route\/([^/]+)\/?$/;
const PNG_PATH_RE = /^\/og\/route\/([^/]+)\.png$/;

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
			return await handleHtml(htmlMatch[1], {
				supabaseUrl,
				supabaseAnonKey,
				siteUrl,
			});
		}

		const pngMatch = path.match(PNG_PATH_RE);
		if (pngMatch) {
			return await handlePng(pngMatch[1], { supabaseUrl, supabaseAnonKey });
		}

		// Anything else routed to this Lambda is a misconfiguration
		// (CloudFront behaviour should never send us paths other than
		// the patterns above). Return a 404 rather than guess.
		return jsonResponse(404, { error: 'not found' }, SHARE_CACHE_CONTROL);
	} catch (err) {
		console.error('[share-route lambda] unhandled_error', {
			path: event.rawPath,
			message: err instanceof Error ? err.message : String(err),
			stack: err instanceof Error ? err.stack : undefined,
		});
		await reportException('share-route', err, { path: event.rawPath });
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
	// withTrack: false — the <head> meta only needs the route's name +
	// distance + surface; the clipped track is the PNG path's concern.
	const lookup = await lookupSharedRoute(
		id,
		{ supabaseUrl: config.supabaseUrl, supabaseAnonKey: config.supabaseAnonKey },
		{ withTrack: false },
	);
	return sharePageResponse(__SPA_SHELL_HTML__, lookup, 'Route not found — Threkir', ({ route }) =>
		route &&
		injectShareRouteMeta(
			__SPA_SHELL_HTML__,
			buildShareRouteHead({ id, route, siteUrl: config.siteUrl }),
		),
	);
}

async function handlePng(
	id: string,
	config: { supabaseUrl: string; supabaseAnonKey: string },
): Promise<LambdaFunctionURLResult> {
	// renderRouteOgPng renders a generic branded card when the route
	// can't be loaded (private / deleted / never existed), so this
	// always resolves to a valid PNG and we return 200 — a social
	// unfurl must never break with a 404 image.
	const image = await renderRouteOgPng(
		id,
		config.supabaseUrl && config.supabaseAnonKey
			? {
					supabaseUrl: config.supabaseUrl,
					supabaseAnonKey: config.supabaseAnonKey,
				}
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
