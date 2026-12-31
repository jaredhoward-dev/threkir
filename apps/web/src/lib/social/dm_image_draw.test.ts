import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';

import {
	DM_IMAGE_FAST_RECHECK_MS,
	DM_IMAGE_SIGNED_URL_REFRESH_LEAD_SECONDS,
	DM_IMAGE_SIGNED_URL_SECONDS,
	DM_IMAGE_SLOW_RECHECK_MS,
} from './dm_image.ts';
import { DM_IMAGE_ARRIVAL_SIGN_TRIES, DM_IMAGE_DRAW_MARGIN_SECONDS, dmImageDraw, dmImageSignRetry } from './dm_image_draw.ts';

const SIGNED = 1_800_000_000_000;
const after = (seconds: number) => SIGNED + seconds * 1000;

test('a photo far from the screen is given no URL, however fresh or old the one in hand', () => {
	assert.equal(dmImageDraw(false, SIGNED, after(0)), 'wait');
	assert.equal(dmImageDraw(false, SIGNED, after(59)), 'wait');
	assert.equal(dmImageDraw(false, SIGNED, after(600)), 'wait');
});

test('a photo that nears the screen draws from a URL signed moments ago', () => {
	assert.equal(dmImageDraw(true, SIGNED, after(0)), 'use_url');
	assert.equal(dmImageDraw(true, SIGNED, after(45)), 'use_url');
});

test('a photo first scrolled to more than two minutes after signing signs again before any request', () => {
	assert.equal(dmImageDraw(true, SIGNED, after(DM_IMAGE_SIGNED_URL_SECONDS + 1)), 'sign');
	assert.equal(dmImageDraw(true, SIGNED, after(10 * 60)), 'sign');
});

test('a URL about to lapse is not drawn from: the request must finish inside its life', () => {
	const edge = DM_IMAGE_SIGNED_URL_SECONDS - DM_IMAGE_DRAW_MARGIN_SECONDS;
	assert.equal(dmImageDraw(true, SIGNED, after(edge) - 1), 'use_url');
	assert.equal(dmImageDraw(true, SIGNED, after(edge)), 'sign');
	assert.equal(dmImageDraw(true, SIGNED, after(DM_IMAGE_SIGNED_URL_SECONDS - 1)), 'sign');
});

test('the URL a renewal left in hand is always fresh enough to draw from', () => {
	// Renewals come every (life - lead) seconds while the tab is in front, so
	// the URL in hand is at most that old; the draw margin must leave room.
	const renewEvery = DM_IMAGE_SIGNED_URL_SECONDS - DM_IMAGE_SIGNED_URL_REFRESH_LEAD_SECONDS;
	assert.ok(renewEvery < DM_IMAGE_SIGNED_URL_SECONDS - DM_IMAGE_DRAW_MARGIN_SECONDS);
	assert.equal(dmImageDraw(true, SIGNED, after(renewEvery)), 'use_url');
});

test('a clock that went backwards signs again instead of trusting the age', () => {
	assert.equal(dmImageDraw(true, SIGNED, after(-5)), 'sign');
});

test('a signing that fails on arrival is tried a few times fast, then the photo says it is unavailable', () => {
	for (let failures = 1; failures < DM_IMAGE_ARRIVAL_SIGN_TRIES; failures++) {
		assert.deepEqual(dmImageSignRetry(failures), { unavailable: false, againMs: DM_IMAGE_FAST_RECHECK_MS });
	}
	assert.deepEqual(dmImageSignRetry(DM_IMAGE_ARRIVAL_SIGN_TRIES), { unavailable: true, againMs: DM_IMAGE_SLOW_RECHECK_MS });
	assert.deepEqual(dmImageSignRetry(DM_IMAGE_ARRIVAL_SIGN_TRIES + 20), { unavailable: true, againMs: DM_IMAGE_SLOW_RECHECK_MS });
	assert.ok(DM_IMAGE_ARRIVAL_SIGN_TRIES * DM_IMAGE_FAST_RECHECK_MS <= 15_000, 'the empty box is short-lived');
});

test('the component shows a photo that cannot be signed on arrival as text, and draws every photo before print', () => {
	const source = readFileSync(new URL('../components/DmImage.svelte', import.meta.url), 'utf8');
	assert.match(source, /dmImageSignRetry\(\+\+signFails\)/);
	assert.match(source, /view\.url && !\(failed && !src\)/);
	assert.match(source, /\{:else if signing\}[\s\S]*?messages\.photoProcessing/);
	assert.match(source, /addEventListener\('beforeprint', arrive\)/);
	assert.match(source, /\{#if src\}\s*<img/, 'the <img> mounts only once it has a URL');
});
