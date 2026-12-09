import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readdirSync } from 'node:fs';
import { join, relative, resolve } from 'node:path';

import { ROBOTS_DISALLOW } from '../share/robots';
import { topLevelEntries } from '../share/sitemap';
import { ROUTE_SEO } from './route_registry';
import { buildEdgeManifest, routeIdFromPageFile } from './route_tree';

const routesDir = resolve(new URL('.', import.meta.url).pathname, '../../routes');

function pageRouteIds(): string[] {
	const ids: string[] = [];
	const walk = (dir: string) => {
		for (const entry of readdirSync(dir, { withFileTypes: true })) {
			const full = join(dir, entry.name);
			if (entry.isDirectory()) walk(full);
			else {
				const id = routeIdFromPageFile(relative(routesDir, full));
				if (id) ids.push(id === '/' ? '/' : id);
			}
		}
	};
	walk(routesDir);
	return ids.sort();
}

/// A concrete URL path for a route id, so robots prefixes can be tested against it.
function samplePath(id: string): string {
	return id.replace(/\[\[[^\]]+\]\]/g, 'x').replace(/\[[^\]]+\]/g, 'x');
}

const disallowed = (path: string) => ROBOTS_DISALLOW.some((p) => path.startsWith(p));

test('every page route is classified, and every classified route exists', () => {
	const ids = pageRouteIds();
	assert.ok(ids.length > 100, `read ${ids.length} routes; is the walk pointed at src/routes?`);
	const missing = ids.filter((id) => !(id in ROUTE_SEO));
	assert.deepEqual(
		missing,
		[],
		'add these routes to ROUTE_SEO in src/lib/seo/route_registry.ts (indexed, share, unlisted or disallowed)',
	);
	const stale = Object.keys(ROUTE_SEO).filter((id) => !ids.includes(id));
	assert.deepEqual(stale, [], 'these ROUTE_SEO rows name a route that no longer exists');
});

test('robots.txt disallows every disallowed route', () => {
	const open = Object.entries(ROUTE_SEO)
		.filter(([, seo]) => seo.kind === 'disallowed')
		.map(([id]) => id)
		.filter((id) => !disallowed(samplePath(id)));
	assert.deepEqual(open, [], 'add a Disallow prefix in src/lib/share/robots.ts covering these');
});

test('robots.txt blocks no indexed page and no listed share page', () => {
	const blocked = Object.entries(ROUTE_SEO)
		.filter(([, seo]) => seo.kind === 'indexed' || (seo.kind === 'share' && seo.listed))
		.map(([id]) => id)
		.filter((id) => disallowed(samplePath(id)));
	assert.deepEqual(blocked, []);
});

test('the sitemap lists every param-less indexed route and nothing else from the table', () => {
	const listed = topLevelEntries('https://threkir.com').map((e) => new URL(e.loc).pathname);
	const want = Object.entries(ROUTE_SEO)
		.filter(([id, seo]) => seo.kind === 'indexed' && !seo.enumeratedBy && !id.includes('['))
		.map(([id]) => id);
	assert.deepEqual(listed, want);
	for (const path of listed) assert.ok(!disallowed(path), `${path} is listed and disallowed`);
});

test('an indexed route with params names the source that enumerates it', () => {
	const unsourced = Object.entries(ROUTE_SEO)
		.filter(([id, seo]) => seo.kind === 'indexed' && id.includes('[') && !seo.enumeratedBy)
		.map(([id]) => id);
	assert.deepEqual(unsourced, []);
});

test('the real route tree fits the edge KeyValueStore limits', () => {
	const manifest = buildEdgeManifest({ routeIds: pageRouteIds(), files: [], version: 'test' });
	assert.ok(manifest['r:settings']?.includes('settings/privacy'));
});
