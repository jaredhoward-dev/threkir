import type { RequestHandler } from './$types';
import { PUBLIC_SUPABASE_ANON_KEY, PUBLIC_SUPABASE_URL } from '$app/env/public';
import { renderRunOgPng } from '#lib/share/og_run_png.ts';
import { shareImageHeaders } from '#lib/share/share_response.ts';

// Per-run og:image PNG renderer. Served at REQUEST time, never
// prerendered: under adapter-static a prerendered route only exists
// for ids known at build time, so a run created after the last build
// would 404 and its social unfurl would show a broken image. In prod
// CloudFront routes /og/run/* to the share-run Lambda (which calls the
// same renderRunOgPng helper); this endpoint owns the path under the
// SvelteKit dev server. Persona-hunt round-5 finding very-social
// (image 404) + Casual #4 (the HTML head).
export const prerender = false;

export const GET: RequestHandler = async ({ params }) => {
	// renderRunOgPng falls back to a generic branded card when the run
	// can't be loaded (private / deleted / never existed), so a missing
	// run yields a 200 image, never a 404 — an unfurl must never break.
	const image = await renderRunOgPng(
		params.id,
		PUBLIC_SUPABASE_URL && PUBLIC_SUPABASE_ANON_KEY
			? { supabaseUrl: PUBLIC_SUPABASE_URL, supabaseAnonKey: PUBLIC_SUPABASE_ANON_KEY }
			: null,
	);
	return new Response(new Uint8Array(image.png), { headers: shareImageHeaders(image) });
};
