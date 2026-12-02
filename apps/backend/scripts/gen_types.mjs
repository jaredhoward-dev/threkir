#!/usr/bin/env node
// `npm run gen:types` / `gen:types:check`: generate apps/web/src/lib/database.types.ts
// from the local stack with the Supabase CLI version CI pins, not whatever
// CLI the workstation has.
//
// Why: `supabase gen types` formats its output differently across CLI
// versions. A newer local CLI (3.2.0) rewrote the whole 10k-line file instead
// of adding one column's three lines, and `gen:types:check` in CI (pinned
// 2.84.2) would have flagged every line. So the CLI is chosen, and its
// config made readable, by supabase_cli.mjs — the module behind bin/supabase
// — which runs the ci.yml pin (the installed CLI when it is that version)
// against a renamed copy of config.toml when the pin predates `[local_smtp]`.
//
// Run: node scripts/gen_types.mjs [--check]   (from apps/backend)

import { spawnSync } from 'node:child_process';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

import { prepareWorkdir, resolveCli } from './supabase_cli.mjs';

const BACKEND = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const REPO = path.resolve(BACKEND, '..', '..');
const TYPES = path.join(REPO, 'apps', 'web', 'src', 'lib', 'database.types.ts');

/**
 * Drop the CLI's non-type lines from its stdout, as the old one-liner did.
 *
 * @param {string} out
 */
export function stripCliNoise(out) {
	return out
		.split('\n')
		.filter((l) => !l.startsWith('Connecting to db') && !l.startsWith('{"_tag":"Error"'))
		.join('\n');
}

async function main() {
	const check = process.argv.includes('--check');
	const cli = await resolveCli();
	const { workdir, cleanup } = prepareWorkdir(BACKEND, cli.version);
	try {
		const r = spawnSync(cli.path, ['gen', 'types', 'typescript', '--local', '--workdir', workdir], {
			encoding: 'utf8',
			maxBuffer: 64 * 1024 * 1024,
		});
		if (r.status !== 0) {
			process.stderr.write(r.stderr);
			throw new Error(`supabase ${cli.version} gen types failed (exit ${r.status}); is the local stack running?`);
		}
		const types = stripCliNoise(r.stdout);
		if (!check) {
			fs.writeFileSync(TYPES, types);
			console.error(`wrote ${path.relative(REPO, TYPES)} with Supabase CLI ${cli.version}`);
			return;
		}
		if (fs.readFileSync(TYPES, 'utf8') === types) return;
		const diff = spawnSync('diff', ['-u', TYPES, '-'], { input: types, encoding: 'utf8' });
		process.stdout.write(diff.stdout);
		process.exitCode = 1;
	} finally {
		cleanup();
	}
}

if (process.argv[1] && fs.realpathSync(process.argv[1]) === fileURLToPath(import.meta.url)) {
	main().catch((e) => {
		console.error(e instanceof Error ? e.message : String(e));
		process.exitCode = 1;
	});
}
