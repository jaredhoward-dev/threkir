import { test } from 'node:test';
import assert from 'node:assert/strict';

import {
	EDGE_VERSION_KEY,
	buildEdgeManifest,
	edgeMatches,
	edgePatterns,
	routeIdFromPageFile,
} from './route_tree';

test('routeIdFromPageFile reads the id and drops route groups', () => {
	assert.equal(routeIdFromPageFile('+page.svelte'), '/');
	assert.equal(routeIdFromPageFile('runs/[id]/+page.svelte'), '/runs/[id]');
	assert.equal(routeIdFromPageFile('(app)/feed/+page.svelte'), '/feed');
	assert.equal(routeIdFromPageFile('runs/+page.ts'), null);
});

test('edgePatterns: params, optional params and rest params', () => {
	assert.deepEqual(edgePatterns('/runs/[id]'), ['runs/*']);
	assert.deepEqual(edgePatterns('/segments/[id=uuid]'), ['segments/*']);
	assert.deepEqual(edgePatterns('/messages/[[id]]'), ['messages', 'messages/*']);
	assert.deepEqual(edgePatterns('/docs/[...rest]'), ['docs/**']);
});

test('edgeMatches: exact segments, one-segment params, trailing slash', () => {
	assert.ok(edgeMatches('runs/*', '/runs/abc'));
	assert.ok(edgeMatches('runs/*', '/runs/abc/'));
	assert.ok(!edgeMatches('runs/*', '/runs'));
	assert.ok(!edgeMatches('runs/*', '/runs/abc/def'));
	assert.ok(!edgeMatches('runs/*', '/runs//'));
	assert.ok(edgeMatches('docs/**', '/docs/a/b/c'));
	assert.ok(edgeMatches('settings', '/settings'));
	assert.ok(!edgeMatches('settings', '/settingsx'));
});

test('buildEdgeManifest groups routes by first segment and maps prerendered files', () => {
	const m = buildEdgeManifest({
		routeIds: ['/', '/runs', '/runs/[id]', '/messages/[[id]]', '/learn', '/learn/[slug]'],
		prerendered: ['/', '/learn', '/learn/[slug]'],
		files: [
			'index.html',
			'200.html',
			'learn.html',
			'learn/couch-to-5k.html',
			'robots.txt',
			'_app/immutable/x.js',
			'.well-known/apple-app-site-association',
		],
		version: '123',
	});
	assert.deepEqual(m, {
		[EDGE_VERSION_KEY]: '123',
		'r:messages': 'messages;messages/*',
		'r:runs': 'runs;runs/*',
		'p:/.well-known/apple-app-site-association': '.well-known/apple-app-site-association',
		'p:/learn': 'learn.html',
		'p:/learn/couch-to-5k': 'learn/couch-to-5k.html',
	});
});

test('buildEdgeManifest refuses a value over the KeyValueStore limit', () => {
	const routeIds = Array.from({ length: 80 }, (_, i) => `/settings/a-long-settings-page-name-${i}`);
	assert.throws(() => buildEdgeManifest({ routeIds, files: [], version: '1' }), /value limit/);
});
