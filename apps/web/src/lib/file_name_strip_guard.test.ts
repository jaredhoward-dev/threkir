// A download named after what a person typed goes through `safeFileStem`
// (routes/file_name.ts), which keeps every script. An ASCII-only strip turned a
// route called 皇居ランニング into a file called ".gpx" (decisions § 3434).
//
// Every negated ASCII class in the source is listed here with what it is for, so
// a new one is a decision rather than a copy. `file_name_strip_guard_test.dart`
// is the phone's half.
import assert from 'node:assert/strict';
import { readdirSync, readFileSync } from 'node:fs';
import { dirname, join, relative } from 'node:path';
import { test } from 'node:test';
import { fileURLToPath } from 'node:url';

import { stripComments, stripSvelteComments } from './core/strip_comments';

const SRC = join(dirname(fileURLToPath(import.meta.url)), '..');
const ASCII_ONLY = /\[\^[^\]\n]*(?:a-z|\\w)[^\]\n]*\]/gi;

const LISTED: Record<string, { count: number; why: string }> = {
	'lib/components/LicenseList.svelte': { count: 2, why: 'element ids from package names' },
	'lib/core/signup_source.ts': { count: 1, why: 'campaign tag, stored not shown' },
	'lib/routes/route_marker_import.ts': { count: 1, why: 'keyword matching on imported labels' },
	'lib/settings/settings_search.ts': { count: 1, why: 'element ids from setting keys' },
	'lib/social/club_slug.ts': { count: 1, why: 'club web address' },
	'lib/social/group_run.ts': { count: 2, why: 'matches an rpc error code, strips nothing' },
};

function asciiOnlyCount(source: string, file = 'x.ts'): number {
	const code = file.endsWith('.svelte') ? stripSvelteComments(source) : stripComments(source);
	return code.match(ASCII_ONLY)?.length ?? 0;
}

test('the pattern sees the strip this guard is about, and not a Unicode one', () => {
	assert.equal(asciiOnlyCount("name.replace(/[^a-zA-Z0-9-_ ]/g, '')"), 1);
	assert.equal(asciiOnlyCount("name.replace(/[^\\w-]+/g, '-')"), 1);
	assert.equal(asciiOnlyCount("name.replace(/[^\\p{L}\\p{N}]+/gu, '-')"), 0);
});

test('every download named after typed text goes through safeFileStem', () => {
	const calls: Record<string, string[]> = {
		'lib/format/svg_raster.ts': ["safeFileStem(title, 'event')"],
		'lib/social/event_ics.ts': ["safeFileStem(title, 'event')"],
		'routes/plans/[id]/+page.svelte': [
			"`${safeFileStem(plan?.name ?? '', 'plan')}.md`",
			"`${safeFileStem(plan?.name ?? '', 'plan')}.json`",
		],
		'routes/runs/[id]/+page.svelte': [
			"safeFileStem(shareImageTitle, 'run')",
			"`${safeFileStem(title, 'run')}.gpx`",
		],
	};
	for (const [file, expected] of Object.entries(calls)) {
		const source = readFileSync(join(SRC, file), 'utf8');
		for (const call of expected) assert.ok(source.includes(call), `${file} must call ${call}`);
	}
});

test('no ASCII-only strip is left unlisted, and no listing is stale', () => {
	const found: Record<string, number> = {};
	for (const file of readdirSync(SRC, { recursive: true, encoding: 'utf8' })) {
		if (!/\.(ts|svelte)$/.test(file) || file.endsWith('.test.ts')) continue;
		const count = asciiOnlyCount(readFileSync(join(SRC, file), 'utf8'), file);
		if (count > 0) found[relative(SRC, join(SRC, file))] = count;
	}
	assert.deepEqual(
		found,
		Object.fromEntries(Object.entries(LISTED).map(([file, { count }]) => [file, count])),
		'a file named from typed text uses safeFileStem; anything else is listed with its reason',
	);
});
