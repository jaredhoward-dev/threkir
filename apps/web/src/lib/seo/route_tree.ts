// The page routes of `src/routes`, read from the file tree, and the edge
// manifest the CloudFront router (`infra/modules/web-stack/functions/
// site_router.js`) answers from.
//
// The site is static files on S3 behind CloudFront. A path with no file behind
// it used to fall to the distribution's 403 -> /200.html mapping and answer 200
// with the empty app shell: a soft 404 for a typo, and the same empty shell for
// every prerendered `/learn/*` page, whose file is `learn/<slug>.html` and was
// never asked for by that name. The router now looks each extensionless path up
// in a CloudFront KeyValueStore the web release writes from this manifest:
// a prerendered page is served from its `.html` file, an app route gets the
// shell, and anything else is a real 404 (decisions § 2896). The manifest ships
// with the web release, not with Terraform, so a new route never waits on an
// infra apply.

/// Present in every manifest; the router serves the old fallback until it sees it.
export const EDGE_VERSION_KEY = '_v';
/// `r:<first segment>` -> the route patterns under that segment, `;`-joined.
export const EDGE_ROUTES_PREFIX = 'r:';
/// `p:<path>` -> the S3 key that serves that exact path.
export const EDGE_FILE_PREFIX = 'p:';
/// CloudFront KeyValueStore's value limit is 1 KB; keys are capped at 512 bytes.
export const EDGE_MAX_VALUE_BYTES = 1024;
export const EDGE_MAX_KEY_BYTES = 512;

/// `runs/[id]/+page.svelte` (relative to src/routes) -> `/runs/[id]`.
/// Route groups (`(app)`) add no URL segment, so they are dropped.
export function routeIdFromPageFile(rel: string): string | null {
	const parts = rel.split('/');
	if (parts.at(-1) !== '+page.svelte') return null;
	const segs = parts.slice(0, -1).filter((s) => !/^\(.*\)$/.test(s));
	return '/' + segs.join('/');
}

/// The URL shapes one route id matches, as `/`-joined segments: a param is `*`
/// (one segment), a rest param `**` (any number), and an optional param yields
/// a pattern with and without it.
export function edgePatterns(routeId: string): string[] {
	let out: string[][] = [[]];
	for (const seg of routeId.split('/').filter(Boolean)) {
		if (/^\[\[[^\]]+\]\]$/.test(seg)) {
			out = out.flatMap((p) => [p, [...p, '*']]);
		} else if (/^\[\.\.\.[^\]]+\]$/.test(seg)) {
			out = out.map((p) => [...p, '**']);
		} else if (seg.includes('[')) {
			out = out.map((p) => [...p, '*']);
		} else {
			out = out.map((p) => [...p, seg]);
		}
	}
	return out.map((p) => p.join('/'));
}

/// Mirrors the router's own matcher, so the manifest can be tested without it.
export function edgeMatches(pattern: string, path: string): boolean {
	const p = pattern.split('/');
	const s = path.replace(/^\/|\/$/g, '').split('/');
	for (let i = 0; i < p.length; i++) {
		if (p[i] === '**') return true;
		if (i >= s.length || s[i] === '') return false;
		if (p[i] !== '*' && p[i] !== s[i]) return false;
	}
	return p.length === s.length;
}

/// The manifest for one build. The input file list is the build output's paths relative
/// to `build/`. Prerendered `x.html` / `x/index.html` pages are served for `/x`;
/// an extensionless file (apple-app-site-association) is served as itself.
/// The landing page and the shell are excluded: `/` is the distribution's
/// default root object and the shell is what an app route is rewritten to.
/// A `prerendered` route gets no pattern: its every valid URL is a file, so an
/// unknown `/learn/<slug>` is a 404 rather than the shell.
export function buildEdgeManifest(input: {
	routeIds: readonly string[];
	prerendered?: readonly string[];
	files: readonly string[];
	version: string;
}): Record<string, string> {
	const manifest: Record<string, string> = { [EDGE_VERSION_KEY]: input.version };
	const prerendered = new Set(input.prerendered ?? []);

	const bySegment = new Map<string, Set<string>>();
	for (const id of input.routeIds) {
		if (prerendered.has(id)) continue;
		for (const pattern of edgePatterns(id)) {
			const first = pattern.split('/')[0];
			if (first === '' || first === '*' || first === '**') continue;
			if (!bySegment.has(first)) bySegment.set(first, new Set());
			bySegment.get(first)!.add(pattern);
		}
	}
	for (const [first, patterns] of [...bySegment].sort(([a], [b]) => a.localeCompare(b))) {
		manifest[EDGE_ROUTES_PREFIX + first] = [...patterns].sort().join(';');
	}

	for (const file of [...input.files].sort()) {
		if (file === 'index.html' || file === '200.html' || file.startsWith('_app/')) continue;
		const last = file.split('/').at(-1)!;
		if (file.endsWith('/index.html')) {
			manifest[EDGE_FILE_PREFIX + '/' + file.slice(0, -'/index.html'.length)] = file;
		} else if (file.endsWith('.html')) {
			manifest[EDGE_FILE_PREFIX + '/' + file.slice(0, -'.html'.length)] = file;
		} else if (!last.includes('.')) {
			manifest[EDGE_FILE_PREFIX + '/' + file] = file;
		}
	}

	for (const [key, value] of Object.entries(manifest)) {
		if (byteLength(key) > EDGE_MAX_KEY_BYTES) {
			throw new Error(`edge manifest: key over ${EDGE_MAX_KEY_BYTES} bytes: ${key}`);
		}
		if (byteLength(value) > EDGE_MAX_VALUE_BYTES) {
			throw new Error(
				`edge manifest: ${key} is ${byteLength(value)} bytes, over the KeyValueStore's ` +
					`${EDGE_MAX_VALUE_BYTES}-byte value limit; split that segment's patterns across keys`,
			);
		}
	}
	return manifest;
}

function byteLength(s: string): number {
	return new TextEncoder().encode(s).length;
}
