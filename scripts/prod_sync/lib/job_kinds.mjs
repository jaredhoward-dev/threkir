// Which job kinds a backend release can queue, and which of them the deployed
// job worker handles (decisions § 3164). A worker without a handler fails the
// job as an unknown kind and nothing queues it again, so the release refuses
// to start while the deployed worker is behind.
//
// Pure: check_released_worker.mjs reads git and GitHub and passes the text in.

import { splitSqlStatements } from '../../../apps/backend/scripts/sql_lex.mjs';

/**
 * Kinds the constraint admits that nothing queues yet, each with the reason.
 * An entry lets a release go out ahead of the worker that handles the kind, so
 * remove it in the change that first queues one.
 *
 * @type {ReadonlyMap<string, string>}
 */
export const KINDS_NOTHING_QUEUES = new Map();

/**
 * The kinds the last jobs_kind_chk in the migrations admits. The constraint is
 * dropped and added again whenever a kind is added, so the last one in version
 * order is the list. Throws rather than guess: a definition this cannot read
 * must stop a release, not pass it.
 *
 * @param {{ name: string, sql: string }[]} migrations
 * @returns {string[]}
 */
export function admittedKinds(migrations) {
	/** @param {string} name */
	const version = (name) => name.split('_')[0];
	const sorted = [...migrations].sort((a, b) =>
		version(a.name) < version(b.name) ? -1 : version(a.name) > version(b.name) ? 1 : a.name < b.name ? -1 : 1,
	);
	/** @type {string[] | null} */
	let kinds = null;
	for (const { name, sql } of sorted) {
		if (!sql.includes('jobs_kind_chk')) continue;
		for (const statement of splitSqlStatements(sql)) {
			if (!/^\s*alter\s+table\b/i.test(statement)) continue;
			if (/\bdrop\s+constraint\s+(?:if\s+exists\s+)?jobs_kind_chk\b/i.test(statement)) kinds = null;
			if (!/\badd\s+constraint\s+jobs_kind_chk\b/i.test(statement)) continue;
			const list = /\badd\s+constraint\s+jobs_kind_chk\s+check\s*\(\s*kind\s+in\s*\(([^)]*)\)\s*\)/i.exec(statement)?.[1];
			const items = list?.split(',').map((item) => /^\s*'([a-z0-9_]+)'\s*$/.exec(item)?.[1]);
			if (!items || items.some((item) => item === undefined)) {
				throw new Error(`${name} defines jobs_kind_chk in a form this check cannot read; it expects check (kind in ('a', 'b'))`);
			}
			kinds = /** @type {string[]} */ (items);
		}
	}
	if (!kinds) throw new Error('the migrations end with no jobs_kind_chk on public.jobs, so the kinds they can queue are unknown');
	return [...kinds].sort();
}

/**
 * The kinds `Worker.dispatch` has a case for, from worker.go's source.
 *
 * @param {string} source
 * @returns {string[]}
 */
export function handledKinds(source) {
	const body = /^func \(w \*Worker\) dispatch\([^\n]*\{\n([\s\S]*?)^\}/m.exec(source)?.[1];
	if (body === undefined || !/^\tswitch job\.Kind \{$/m.test(body)) {
		throw new Error('worker.go has no `func (w *Worker) dispatch` that switches on job.Kind');
	}
	/** @type {string[]} */
	const kinds = [];
	// One tab deep only: a deeper case belongs to some other switch.
	for (const [, labels] of body.matchAll(/^\tcase ([^\n]*?):/gm)) {
		for (const label of labels.split(',')) {
			const kind = /^\s*"([a-z0-9_]+)"\s*$/.exec(label)?.[1];
			if (!kind) throw new Error(`worker.go's dispatch has a case this check cannot read: ${labels}`);
			kinds.push(kind);
		}
	}
	if (kinds.length === 0) throw new Error("worker.go's dispatch handles no kind");
	return kinds.sort();
}

/**
 * @param {string[]} admitted
 * @param {string[]} handled
 * @param {ReadonlyMap<string, string>} [exempt]
 * @returns {string[]}
 */
export function unhandledKinds(admitted, handled, exempt = KINDS_NOTHING_QUEUES) {
	return admitted.filter((kind) => !handled.includes(kind) && !exempt.has(kind));
}

/**
 * @typedef {{ event: string, head_branch: string | null, head_sha: string, status: string, conclusion: string | null, run_started_at: string, updated_at: string }} WorkflowRun
 */

/** The longest GitHub lets a run last, its wait for approval included. */
const LONGEST_RUN_MS = 35 * 24 * 60 * 60 * 1000;

/**
 * When a completed run finished. GitHub gives no such field: `updated_at` is
 * the finish until GitHub touches the run again about 100 days later, which
 * made worker@1.0.0 read as the newest deploy (decisions § 3426). A touch
 * later than a run can last is not a finish, so the start stands in for it.
 *
 * @param {WorkflowRun} run
 */
function finishedAt(run) {
	const started = Date.parse(run.run_started_at);
	const updated = Date.parse(run.updated_at);
	return updated - started > LONGEST_RUN_MS ? started : updated;
}

/**
 * The release that is live for `app`: the release run that finished last with
 * success. Publishing a release deploys nothing until its run is approved and
 * passes, and a rollback runs an older tag's workflow again, so neither the
 * newest tag nor the newest release answers this.
 *
 * @param {WorkflowRun[]} runs
 * @param {string} app
 * @returns {{ tag: string, sha: string } | null}
 */
export function deployedRelease(runs, app) {
	const done = releaseRuns(runs, app)
		.filter((r) => r.status === 'completed' && r.conclusion === 'success')
		.sort((a, b) => finishedAt(b) - finishedAt(a));
	return done.length > 0 ? { tag: String(done[0].head_branch), sha: done[0].head_sha } : null;
}

/**
 * Tags of `app` whose release run has not finished, most often because it is
 * waiting for its approval.
 *
 * @param {WorkflowRun[]} runs
 * @param {string} app
 * @returns {string[]}
 */
export function unfinishedReleases(runs, app) {
	return releaseRuns(runs, app)
		.filter((r) => r.status !== 'completed')
		.map((r) => String(r.head_branch));
}

/** @param {WorkflowRun[]} runs @param {string} app */
function releaseRuns(runs, app) {
	return runs.filter((r) => r.event === 'release' && r.head_branch?.startsWith(`${app}@`));
}

/**
 * @param {{ unhandled: string[], releasing: string, worker: string, unfinished: string[] }} found
 * @returns {string}
 */
export function behindMessage({ unhandled, releasing, worker, unfinished }) {
	const waiting = unfinished.length > 0 ? ` ${unfinished.join(', ')} is published but its Release worker run has not finished: approve it and let it pass.` : '';
	return (
		`${releasing} can queue job kinds the deployed worker does not handle: ${unhandled.join(', ')}. ` +
		`Compared ${releasing} with ${worker}, the worker whose release run last succeeded. ` +
		`That worker fails each such job as an unknown kind and nothing queues it again. This run has changed nothing in production.${waiting} ` +
		`Order: release a worker@* whose dispatch has a case for each kind, wait for its Release worker run to succeed, then re-run this one. ` +
		`See docs/ops/releasing.md, "The worker goes first".`
	);
}
