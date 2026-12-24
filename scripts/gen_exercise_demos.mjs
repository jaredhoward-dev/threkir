#!/usr/bin/env node
// Writes the one file the phone apps bundle for exercise demonstrations
// (docs/features/exercise_demos.md): every pose file and every English how-to
// file under apps/web/src/lib/exercise_demos, minified, keyed and sorted by id.
//
//   apps/mobile_android/assets/exercise_demos/exercise_demos.json
//   apps/mobile_ios/assets/exercise_demos/exercise_demos.json     byte-identical
//
//   node scripts/gen_exercise_demos.mjs           rewrite both copies
//   node scripts/gen_exercise_demos.mjs --check   exit 1 if either is stale (CI)

import { mkdirSync, readFileSync, readdirSync, writeFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';

export const REPO_ROOT = join(dirname(fileURLToPath(import.meta.url)), '..');
export const DEMOS_DIR = join(REPO_ROOT, 'apps', 'web', 'src', 'lib', 'exercise_demos');
export const MOVEMENTS_DIR = join(DEMOS_DIR, 'movements');
export const HOWTO_DIR = join(DEMOS_DIR, 'howto', 'en');
export const OUTPUTS = [
	join(REPO_ROOT, 'apps', 'mobile_android', 'assets', 'exercise_demos', 'exercise_demos.json'),
	join(REPO_ROOT, 'apps', 'mobile_ios', 'assets', 'exercise_demos', 'exercise_demos.json'),
];

/**
 * The `.json` files of a folder, sorted by name; none when the folder is absent.
 *
 * @param {string} dir
 * @returns {{ name: string, path: string, text: string }[]}
 */
export function readJsonFiles(dir) {
	let names;
	try {
		names = readdirSync(dir);
	} catch {
		return [];
	}
	return names
		.filter((name) => name.endsWith('.json'))
		.sort()
		.map((name) => ({ name, path: join(dir, name), text: readFileSync(join(dir, name), 'utf8') }));
}

/**
 * @param {string} dir
 * @returns {Record<string, unknown>}
 */
function byId(dir) {
	const entries = readJsonFiles(dir).map(
		({ name, text }) => /** @type {[string, unknown]} */ ([name.slice(0, -'.json'.length), JSON.parse(text)]),
	);
	entries.sort(([a], [b]) => (a < b ? -1 : a > b ? 1 : 0));
	return Object.fromEntries(entries);
}

/**
 * @param {string} [movementsDir]
 * @param {string} [howtoDir]
 * @returns {string}
 */
export function renderBundle(movementsDir = MOVEMENTS_DIR, howtoDir = HOWTO_DIR) {
	return `${JSON.stringify({ movements: byId(movementsDir), howto: { en: byId(howtoDir) } })}\n`;
}

/**
 * @param {string} expected
 * @param {string[]} [outputs]
 * @returns {string[]}
 */
export function staleOutputs(expected, outputs = OUTPUTS) {
	return outputs.filter((path) => {
		try {
			return readFileSync(path, 'utf8') !== expected;
		} catch {
			return true;
		}
	});
}

function main() {
	const expected = renderBundle();
	if (process.argv.includes('--check')) {
		const stale = staleOutputs(expected);
		if (stale.length > 0) {
			for (const path of stale) console.error(`stale: ${path.slice(REPO_ROOT.length + 1)}`);
			console.error('Run `node scripts/gen_exercise_demos.mjs` (or `pnpm gen:exercise-demos`) and commit both files.');
			process.exit(1);
		}
		return;
	}
	for (const path of OUTPUTS) {
		mkdirSync(dirname(path), { recursive: true });
		writeFileSync(path, expected);
	}
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
	main();
}
