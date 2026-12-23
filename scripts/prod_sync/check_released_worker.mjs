#!/usr/bin/env node
// Refuses a backend release while the deployed job worker cannot handle every
// job kind its migrations can queue (decisions § 3164). release-backend.yml
// runs it before anything touches production.
//
//   node scripts/prod_sync/check_released_worker.mjs          a release: HEAD's migrations
//   node scripts/prod_sync/check_released_worker.mjs --sync   a committing dispatch
//
// A dispatch applies no migration, so all it can queue comes from the one-off
// tasks added since the deployed backend, against that backend's kinds. With
// no such task it passes without looking at the worker, so a flag can still be
// turned off while the worker is behind.
//
// Reads git (the checkout needs every tag) and, through `gh api`, the release
// workflows' runs (GH_TOKEN with actions: read). Writes nothing.

import { spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';

import { admittedKinds, behindMessage, deployedRelease, handledKinds, unfinishedReleases, unhandledKinds } from './lib/job_kinds.mjs';

/** @typedef {import('./lib/job_kinds.mjs').WorkflowRun} WorkflowRun */

const ROOT = fileURLToPath(new URL('../..', import.meta.url));
const MIGRATIONS = 'apps/backend/supabase/migrations';
const TASKS = 'apps/backend/ops/tasks';
const WORKER = 'apps/job_worker/internal/worker.go';

/** @param {string} command @param {string[]} args */
function read(command, args) {
	const r = spawnSync(command, args, { cwd: ROOT, encoding: 'utf8', maxBuffer: 64 * 1024 * 1024 });
	if (r.status !== 0) throw new Error(`${command} ${args.join(' ')} failed: ${(r.stderr || String(r.error ?? '')).trim()}`);
	return r.stdout;
}

/** @param {string} ref @param {string} dir */
const sqlFiles = (ref, dir) =>
	read('git', ['ls-tree', '--name-only', ref, `${dir}/`]).split('\n').filter((path) => path.endsWith('.sql'));

/** @param {string} ref */
function kindsAt(ref) {
	const paths = read('git', ['grep', '-l', 'jobs_kind_chk', ref, '--', MIGRATIONS]).split('\n').filter((line) => line.endsWith('.sql'));
	return admittedKinds(paths.map((path) => ({ name: path.slice(path.lastIndexOf('/') + 1), sql: read('git', ['show', path]) })));
}

/** @param {string} workflow @param {string} [filter] @returns {WorkflowRun[]} */
function runsOf(workflow, filter = '') {
	const repo = process.env.GITHUB_REPOSITORY || '{owner}/{repo}';
	return JSON.parse(read('gh', ['api', `repos/${repo}/actions/workflows/${workflow}/runs?event=release&per_page=100${filter}`])).workflow_runs;
}

/** @param {string} app */
function deployed(app) {
	const release = deployedRelease(runsOf(`release-${app}.yml`, '&status=success'), app);
	if (!release) throw new Error(`no successful Release ${app} run was found, so the deployed ${app} is unknown`);
	return release;
}

/** @param {boolean} sync */
function check(sync) {
	let ref = 'HEAD';
	let releasing = process.env.RELEASE_TAG || 'this checkout';
	if (sync) {
		const backend = deployed('backend');
		const ran = new Set(sqlFiles(backend.sha, TASKS));
		const added = sqlFiles('HEAD', TASKS).filter((path) => !ran.has(path));
		if (added.length === 0) {
			console.log(`OK: no ops task is newer than ${backend.tag}, so this sync queues no job.`);
			return true;
		}
		console.log(`Ops tasks newer than ${backend.tag}: ${added.map((path) => path.slice(TASKS.length + 1)).join(', ')}`);
		ref = backend.sha;
		releasing = backend.tag;
	}
	const worker = deployed('worker');
	const admitted = kindsAt(ref);
	const unhandled = unhandledKinds(admitted, handledKinds(read('git', ['show', `${worker.sha}:${WORKER}`])));
	if (unhandled.length > 0) {
		const unfinished = unfinishedReleases(runsOf('release-worker.yml'), 'worker');
		console.error(`::error title=The job worker is behind::${behindMessage({ unhandled, releasing, worker: worker.tag, unfinished })}`);
		return false;
	}
	console.log(`OK: ${worker.tag}, the deployed worker, handles all ${admitted.length} job kinds ${releasing} can queue.`);
	return true;
}

const args = process.argv.slice(2);
if (args.some((arg) => arg !== '--sync')) {
	console.error('usage: node scripts/prod_sync/check_released_worker.mjs [--sync]');
	process.exit(2);
}
try {
	if (!check(args.includes('--sync'))) process.exit(1);
} catch (err) {
	const why = (err instanceof Error ? err.message : String(err)).replace(/\s*\n\s*/g, ' ');
	console.error(`::error title=The deployed worker could not be checked::${why}. This run has changed nothing in production.`);
	process.exit(1);
}
