// Runs every guard ci.yml runs that needs only the tree, several at a time, and
// prints the ones that fail. The list is read from ci.yml, so a new guard is
// included the day it is added; a hand-kept list let one go red on a pushed head.
//
//   node scripts/run_ci_guards.mjs          # run them
//   node scripts/run_ci_guards.mjs --list   # print them

import { spawn } from 'node:child_process';
import { readFileSync } from 'node:fs';
import { availableParallelism } from 'node:os';
import { dirname, resolve } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..');

/**
 * Guards that need a build, a database or a running stack. Their own
 * `.test.mjs` suites need none of those and still run.
 * @type {Record<string, string>}
 */
export const NEEDS_MORE = {
	'check_web_bundle_budget.mjs': 'a production web build',
	'check_web_removed_kit_apis.mjs': 'a production web build',
	'check_web_dev_only_code.mjs': 'a production web build',
	'check_pgtap_refusal_assertions.mjs': 'a migrated database, named with --db-url',
	'check_edge_function_test_vacuity.mjs': 'the Edge Function toolchain, for minutes',
	'check_served_envelope_mutations.mjs': 'a running functions stack',
};

/**
 * @param {string} workflow the text of ci.yml
 * @returns {string[]} the commands, once each, in alphabetical order
 */
export function guardCommands(workflow) {
	/** @type {Set<string>} */
	const found = new Set();
	for (const m of workflow.matchAll(/if ! (node (?:--test )?[^;\n]+?); then/g)) found.add(m[1].trim());
	for (const m of workflow.matchAll(/^\s*(?:- )?run: (node [^\n|>]+)$/gm)) found.add(m[1].trim());
	return [...found]
		.filter((command) => !command.includes('$'))
		.filter((command) => !Object.keys(NEEDS_MORE).some((script) => command.includes(script)))
		.sort();
}

/**
 * @param {string} command
 * @returns {Promise<{ command: string, code: number | null, output: string }>}
 */
function run(command) {
	return new Promise((done) => {
		const child = spawn('bash', ['-c', command], { cwd: ROOT, stdio: ['ignore', 'pipe', 'pipe'] });
		let output = '';
		child.stdout.on('data', (chunk) => (output += chunk));
		child.stderr.on('data', (chunk) => (output += chunk));
		child.on('close', (code) => done({ command, code, output }));
	});
}

async function main() {
	const commands = guardCommands(readFileSync(resolve(ROOT, '.github/workflows/ci.yml'), 'utf8'));
	if (process.argv.includes('--list')) {
		console.log(commands.join('\n'));
		return;
	}
	let next = 0;
	let failed = 0;
	const worker = async () => {
		while (next < commands.length) {
			const result = await run(commands[next++]);
			if (result.code === 0) continue;
			failed++;
			const lines = result.output.trimEnd().split('\n');
			const telling = lines.filter((line) => /✖|::error|^not ok|\[FAIL|AssertionError/.test(line));
			console.log(`FAILED ${result.command}`);
			for (const line of (telling.length > 0 ? telling : lines).slice(-8)) console.log(`    ${line.slice(0, 300)}`);
		}
	};
	const width = Math.max(2, Math.min(6, Math.floor(availableParallelism() / 2)));
	await Promise.all(Array.from({ length: width }, worker));
	console.log(`${commands.length - failed} of ${commands.length} guards pass`);
	for (const [script, need] of Object.entries(NEEDS_MORE)) console.log(`not run: ${script} (needs ${need})`);
	if (failed > 0) process.exitCode = 1;
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) await main();
