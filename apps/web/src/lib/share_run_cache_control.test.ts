// Source-level guard on the share-run Lambda + og:image Cache-Control
// headers. Persona-hunt Round 3 finding Privacy #3 — pre-fix the
// 1-hour TTL pinned a public→private visibility flip to a 1h
// propagation window on the OG unfurl. The fix shortens both the
// Lambda's response header AND the prerendered og:image PNG's
// response header to 5 min with a 60 s stale-while-revalidate. A
// regression that bumps either back to 3600 (or anything longer than
// ~10 min) would reintroduce the privacy hole.
//
// The windows are read off the shared answer itself; that the Lambdas and
// route handlers use it is asserted on their source.

import { test } from 'node:test';
import assert from 'node:assert/strict';

import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';

import { shareImageHeaders, shareImageResponse, sharePageResponse } from './share/share_response.ts';

const __dirname = new URL('.', import.meta.url).pathname;

function read(...parts: string[]): string {
	return readFileSync(resolve(...parts), 'utf-8');
}

const FIVE_MINUTES = 'public, max-age=300, s-maxage=300, stale-while-revalidate=60';

test('every share answer about a row caps the public→private flip window at ~5 min', () => {
	// The 404 too: on a longer TTL a run just made public could not un-404
	// until it was up, the inverse of the privacy hole. A read that failed is
	// kept by nothing (decisions § 3672).
	const page = (unread: boolean, body: string | null) =>
		sharePageResponse('<head></head>', { unread }, 'gone', () => body) as {
			headers: Record<string, string>;
		};
	assert.equal(page(false, 'a run').headers['cache-control'], FIVE_MINUTES);
	assert.equal(page(false, null).headers['cache-control'], FIVE_MINUTES);
	assert.equal(page(true, null).headers['cache-control'], 'no-store');
	assert.equal(shareImageHeaders({ unread: false })['cache-control'], FIVE_MINUTES);
});

test('the run and route Lambdas and preview images take their caching from the shared answer', () => {
	const files: [string[], RegExp][] = [
		[['..', '..', 'lambda', 'share-run', 'src', 'index.ts'], /return sharePageResponse\(/],
		[['..', '..', 'lambda', 'share-run', 'src', 'index.ts'], /return shareImageResponse\(/],
		[['..', '..', 'lambda', 'share-route', 'src', 'index.ts'], /return sharePageResponse\(/],
		[['..', '..', 'lambda', 'share-route', 'src', 'index.ts'], /return shareImageResponse\(/],
		[['..', 'routes', 'og', 'run', '[id].png', '+server.ts'], /headers: shareImageHeaders\(/],
		[['..', 'routes', 'og', 'route', '[id].png', '+server.ts'], /headers: shareImageHeaders\(/],
	];
	for (const [path, answer] of files) {
		const src = read(__dirname, ...path);
		assert.match(src, answer, path.join('/'));
		assert.doesNotMatch(src, /max-age=/, `${path.join('/')} sets a window of its own`);
	}
});

test('og/run/[id].png is request-time (prerender = false), not build-time', () => {
	const src = read(
		__dirname,
		'..',
		'routes',
		'og',
		'run',
		'[id].png',
		'+server.ts',
	);
	// Under adapter-static a prerendered route only exists for ids
	// known at build time, so a run created after the last build would
	// 404 and its social unfurl would show a broken image. The fix
	// pins this endpoint to request-time rendering. Persona-hunt
	// round-5 finding very-social.
	assert.match(
		src,
		/export const prerender = false/,
		'og/run/[id].png must render at request time so runs created ' +
			'after the last build still get an og:image. A `prerender = ' +
			'true` here regresses to the build-time-only 404.',
	);
});

test('share-run Lambda serves the og:image PNG path with a 200 fallback', () => {
	const src = read(
		__dirname,
		'..',
		'..',
		'lambda',
		'share-run',
		'src',
		'index.ts',
	);
	// The Lambda owns /og/run/<id>.png in prod (CloudFront routes it
	// here). It must match the path and render via the shared helper.
	assert.match(
		src,
		/\\\/og\\\/run\\\//,
		'The share-run Lambda must match /og/run/<id>.png — CloudFront ' +
			'routes that path to it. Persona-hunt round-5 very-social.',
	);
	assert.match(
		src,
		/renderRunOgPng/,
		'The Lambda must render the PNG via the shared renderRunOgPng ' +
			'helper so dev + prod produce the same card + fallback.',
	);
	// The PNG handler returns 200 even for a missing run — the renderer
	// falls back to a generic branded card. A 404 here would break the
	// unfurl image, which is the exact bug being fixed.
	const image = shareImageResponse({ png: Buffer.from('x'), unread: true });
	assert.equal(
		(image as { statusCode: number }).statusCode,
		200,
		'The PNG path must return HTTP 200 (generic fallback card for ' +
			'private / deleted runs), never a 404 — a broken unfurl ' +
			'image is the bug. Persona-hunt round-5 very-social.',
	);
});

test('CloudFront routes /og/run/* to the share-run Lambda', () => {
	const tf = read(
		__dirname,
		'..',
		'..',
		'..',
		'..',
		'infra',
		'modules',
		'web-stack',
		'main.tf',
	);
	// Without this behaviour the PNG falls through to the S3 default
	// origin, which only has build-time-prerendered files — the
	// original 404. Persona-hunt round-5 very-social.
	assert.match(
		tf,
		/path_pattern\s*=\s*"\/og\/run\/\*"[\s\S]*?target_origin_id\s*=\s*"lambda-share-run"/,
		'CloudFront must route /og/run/* to the share-run Lambda so ' +
			'runs created after the last build get a request-time ' +
			'og:image. Persona-hunt round-5 very-social.',
	);
});

test('CloudFront cache policy for /share/run/* matches the origin TTL', () => {
	const tf = read(
		__dirname,
		'..',
		'..',
		'..',
		'..',
		'infra',
		'modules',
		'web-stack',
		'main.tf',
	);
	// CloudFront's default_ttl + max_ttl on the share_run cache
	// policy clamps how long the edge holds the response. A 3600
	// here would mean a 1h stale window even when the Lambda's
	// Cache-Control said 300 (max_ttl is the ceiling).
	assert.match(
		tf,
		/resource "aws_cloudfront_cache_policy" "share_run"[\s\S]*?default_ttl = 300/,
		'CloudFront cache policy for /share/run/* must default_ttl = 300 ' +
			'so the edge honours the Lambda\'s 5-min TTL. A 3600 here ' +
			'would silently override the origin.',
	);
	assert.match(
		tf,
		/resource "aws_cloudfront_cache_policy" "share_run"[\s\S]*?max_ttl     = 300/,
		'CloudFront cache policy max_ttl must also be 300; max_ttl ' +
			'caps the TTL regardless of what the origin Cache-Control ' +
			'says, so a higher max_ttl alone wouldn\'t cause the bug — ' +
			'but a lower max_ttl is what enforces the 5-min ceiling ' +
			'if the Lambda ever drifted.',
	);
});
