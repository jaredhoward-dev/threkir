import { test } from 'node:test';
import assert from 'node:assert/strict';
import {
	SHARE_FALLBACK_ID,
	releaseShareFallback,
	renderShareFallback,
	spliceShareFallback,
} from './share_body_fallback';
import { injectEntityHead, notFoundShell } from './entity_spa_shell';
import { injectShareRunMeta } from './share_run_spa_shell';
import { injectShareRouteMeta } from './share_route_spa_shell';
import { injectShareRecapMeta } from './share_recap_spa_shell';

const SHELL = `<!doctype html>
<html lang="en" dir="ltr">
<head>
<meta charset="utf-8" />
</head>
<body data-sveltekit-preload-data="hover">
<div style="display: contents"><script>__sveltekit_x = {}; import('/_app/start.js');</script></div>
</body>
</html>`;

const INJ = `"></h1><img src=x onerror=alert(1)><script>alert(2)</script>`;

function fallbackOf(html: string): string | null {
	const m = html.match(/<main id="share-fallback">[\s\S]*?<\/main>/);
	return m ? m[0] : null;
}

test('the fallback goes straight after <body>, before the app mount element', () => {
	const out = spliceShareFallback(SHELL, { title: 'Lake Loop — Threkir', description: 'A loop.' });
	const main = out.indexOf(`<main id="${SHARE_FALLBACK_ID}">`);
	assert.ok(main > out.indexOf('<body data-sveltekit-preload-data="hover">'));
	assert.ok(main < out.indexOf('<div style="display: contents">'));
	assert.equal(out.split('<main').length, 2, 'one fallback, once');
});

test('the heading drops the tab title\'s site suffix; description and paragraphs follow', () => {
	const html = renderShareFallback({
		title: 'Lake Loop — Threkir',
		description: 'A 5 km loop.',
		paragraphs: ['Start on Lake Trail.', '', '  '],
	});
	assert.match(html, /<h1>Lake Loop<\/h1>/);
	assert.match(html, /<p>A 5 km loop\.<\/p>\n<p>Start on Lake Trail\.<\/p>/);
	assert.equal(html.split('<p>').length, 3, 'blank paragraphs are dropped');
});

test('every value is escaped: a hostile title or description stays text', () => {
	const html = renderShareFallback({ title: INJ, description: INJ, paragraphs: [INJ] });
	assert.equal(html.includes('<img'), false);
	assert.equal(html.includes('<script'), false);
	assert.equal(html.split('</h1>').length, 2, 'an injected </h1> did not close the heading');
	assert.ok(html.includes('&lt;img'));
	assert.ok(html.includes('&quot;'));
});

test('a document with no </head> before its <body> is returned unchanged', () => {
	for (const broken of ['<html><body>no head</body></html>', '', '<html><head></head></html>']) {
		assert.equal(spliceShareFallback(broken, { title: 't', description: 'd' }), broken);
	}
});

test('a <body> spelled inside the head does not take the fallback', () => {
	const shell = SHELL.replace('</head>', '<meta name="x" content="<body>"></head>');
	const out = spliceShareFallback(shell, { title: 't', description: 'd' });
	assert.ok(out.indexOf('<main') > out.indexOf('</head>'));
});

test('every share injector puts the entity text in the body', () => {
	const run = injectShareRunMeta(SHELL, {
		title: 'Sunrise long run — Threkir',
		description: '21.1 km in 1:45:00.',
		canonical: 'https://threkir.com/share/run/r-1',
		ogImageUrl: 'https://threkir.com/og/run/r-1.png',
	});
	assert.match(fallbackOf(run) ?? '', /<h1>Sunrise long run<\/h1>\n<p>21\.1 km in 1:45:00\.<\/p>/);

	const route = injectShareRouteMeta(SHELL, {
		title: 'River path — Threkir',
		description: 'A 10 km route.',
		canonical: 'https://threkir.com/share/route/x',
		ogImageUrl: 'https://threkir.com/og/route/x.png',
		jsonLd: '{}',
	});
	assert.match(fallbackOf(route) ?? '', /<h1>River path<\/h1>/);

	const recap = injectShareRecapMeta(SHELL, {
		title: 'Sam’s 2026 in running — Threkir',
		description: 'A year-in-running recap.',
		ogUrl: 'https://threkir.com/recap/share/x',
		ogImageUrl: 'https://threkir.com/og/recap/x.png',
	});
	assert.match(fallbackOf(recap) ?? '', /<p>A year-in-running recap\.<\/p>/);

	const entity = injectEntityHead(SHELL, '<title>Club — Threkir</title>', {
		title: 'Club — Threkir',
		description: 'A running club.',
	});
	assert.match(fallbackOf(entity) ?? '', /<h1>Club<\/h1>/);
});

test('the not-found shell carries no entity text in its body', () => {
	assert.equal(fallbackOf(notFoundShell(SHELL, 'Not found — Threkir')), null);
	assert.equal(fallbackOf(injectEntityHead(SHELL, '<title>x</title>')), null);
});

test('releaseShareFallback removes the element, and is a no-op without one', () => {
	let removed = 0;
	const el = { remove: () => void removed++ };
	releaseShareFallback({
		getElementById: (id: string) => (id === SHARE_FALLBACK_ID ? el : null),
	} as never);
	assert.equal(removed, 1);
	releaseShareFallback({ getElementById: () => null } as never);
	assert.equal(removed, 1);
});
