#!/usr/bin/env node
// Writes fixtures/route_follow_cases.json: made-up routes, the runs that follow
// them, and what the route follower answers on every fix. The web, phone,
// recorder, Wear OS and Apple Watch suites all replay it, so the copies of the
// model cannot drift (docs/features/trail_navigation.md § Where the runner is).
//
// The generator is TypeScript that imports the web model, so it is bundled with
// apps/web's esbuild in memory, as gen_park_course_runs.mjs does.
// apps/web/src/lib/routes/route_follow.test.ts rebuilds the text and fails the
// web unit suite when the committed file is stale.
//
//   node scripts/gen_route_follow_cases.mjs           rewrite it
//   node scripts/gen_route_follow_cases.mjs --check   exit 1 if it is stale

import { readFileSync, writeFileSync } from 'node:fs';
import { createRequire } from 'node:module';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const REPO_ROOT = join(dirname(fileURLToPath(import.meta.url)), '..');
const FIXTURE = join(REPO_ROOT, 'fixtures', 'route_follow_cases.json');
const GENERATOR = join(REPO_ROOT, 'apps', 'web', 'src', 'lib', 'routes', 'route_follow_fixture.ts');

/** @returns {Promise<string>} */
async function build() {
	const require = createRequire(join(REPO_ROOT, 'apps', 'web', 'package.json'));
	/** @type {{ build(o: Record<string, unknown>): Promise<{ outputFiles: { text: string }[] }> }} */
	const esbuild = require('esbuild');
	const result = await esbuild.build({
		entryPoints: [GENERATOR],
		bundle: true,
		format: 'esm',
		platform: 'neutral',
		target: 'es2022',
		write: false,
		legalComments: 'none',
		charset: 'utf8',
		tsconfigRaw: {},
		absWorkingDir: REPO_ROOT,
	});
	const url = `data:text/javascript;base64,${Buffer.from(result.outputFiles[0].text).toString('base64')}`;
	const module = await import(url);
	return module.fixtureText();
}

const text = await build();
if (process.argv.includes('--check')) {
	if (readFileSync(FIXTURE, 'utf8') !== text) {
		console.error('fixtures/route_follow_cases.json is stale. Run: pnpm gen:route-follow');
		process.exit(1);
	}
	console.log('fixtures/route_follow_cases.json is up to date.');
} else {
	writeFileSync(FIXTURE, text);
	console.log(`wrote ${FIXTURE}`);
}
