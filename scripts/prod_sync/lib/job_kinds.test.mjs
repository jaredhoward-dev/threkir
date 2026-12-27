// Run: node --test scripts/prod_sync/lib/job_kinds.test.mjs

import { strict as assert } from 'node:assert';
import fs from 'node:fs';
import path from 'node:path';
import { test } from 'node:test';
import { fileURLToPath } from 'node:url';

import {
	KINDS_NOTHING_QUEUES,
	admittedKinds,
	behindMessage,
	deployedRelease,
	handledKinds,
	unfinishedReleases,
	unhandledKinds,
} from './job_kinds.mjs';

const ROOT = fileURLToPath(new URL('../../..', import.meta.url));
const MIGRATIONS = path.join(ROOT, 'apps/backend/supabase/migrations');
// The newest migration backend@1.0.57 released.
const LAST_IN_1_0_57 = '20280321100000';

/** @param {string} [upTo] */
const migrations = (upTo = '99999999999999') =>
	fs
		.readdirSync(MIGRATIONS)
		.filter((name) => name.endsWith('.sql') && name.split('_')[0] <= upTo)
		.map((name) => ({ name, sql: fs.readFileSync(path.join(MIGRATIONS, name), 'utf8') }));

/** The dispatch of worker@1.0.20, copied from its tag. */
const worker1020 = fs.readFileSync(new URL('../testdata/worker_1_0_20_dispatch.go.txt', import.meta.url), 'utf8');
const workerHere = fs.readFileSync(path.join(ROOT, 'apps/job_worker/internal/worker.go'), 'utf8');

/** @param {string} list */
const chk = (list) => `alter table public.jobs add constraint jobs_kind_chk check (kind in (${list})) not valid;`;
/** @param {string} cases */
const dispatch = (cases) =>
	`func (w *Worker) dispatch(ctx context.Context, job *Job) error {\n\tswitch job.Kind {\n${cases}\n\tdefault:\n\t\treturn nil\n\t}\n}\n`;

test('backend@1.0.57 against worker@1.0.20 is refused for run_climb and run_motion', () => {
	assert.deepEqual(unhandledKinds(admittedKinds(migrations(LAST_IN_1_0_57)), handledKinds(worker1020)), ['run_climb', 'run_motion']);
});

test('the release before it, whose kinds worker@1.0.20 handles, passes', () => {
	assert.deepEqual(unhandledKinds(admittedKinds(migrations('20280302100000')), handledKinds(worker1020)), []);
});

test('the worker in this tree handles every kind its migrations admit', () => {
	assert.deepEqual(unhandledKinds(admittedKinds(migrations()), handledKinds(workerHere)), []);
});

test('the last constraint in version order wins, whatever order the files come in', () => {
	assert.deepEqual(
		admittedKinds([
			{ name: '20270101000002_b.sql', sql: `alter table public.jobs drop constraint jobs_kind_chk;\n${chk("'a', 'b'")}` },
			{ name: '20270101_001_a.sql', sql: chk("'a'") },
		]),
		['a', 'b'],
	);
});

test('a constraint named in a comment or a function body is not a definition', () => {
	assert.deepEqual(
		admittedKinds([
			{ name: '1_a.sql', sql: chk("'a'") },
			{ name: '2_b.sql', sql: `-- ${chk("'x'")}\ncreate function f() returns void language plpgsql as $$ begin ${chk("'y'")} end; $$;` },
		]),
		['a'],
	);
});

test('a constraint this cannot read, or none at all, throws rather than passes', () => {
	const old = { name: '1_a.sql', sql: chk("'a'") };
	const rewritten = "alter table jobs add constraint jobs_kind_chk check (kind = any (array['a', 'b']));";
	assert.throws(() => admittedKinds([old, { name: '2_b.sql', sql: rewritten }]), /2_b\.sql defines jobs_kind_chk in a form/);
	assert.throws(() => admittedKinds([old, { name: '2_b.sql', sql: 'alter table jobs drop constraint jobs_kind_chk;' }]), /no jobs_kind_chk/);
	assert.throws(() => admittedKinds([]), /no jobs_kind_chk/);
});

test('dispatch cases are read whole: several labels, no commented-out case, no nested switch', () => {
	const source = dispatch('\tcase "a", "b":\n\t\tswitch x {\n\t\tcase "nested":\n\t\t}\n\t// case "gone":\n\tcase "c":\n\t\treturn nil');
	assert.deepEqual(handledKinds(`${source}\nfunc other() {\n\tswitch y {\n\tcase "elsewhere":\n\t}\n}\n`), ['a', 'b', 'c']);
});

test('a dispatch this cannot read throws rather than passes', () => {
	assert.throws(() => handledKinds('package internal\n'), /has no `func/);
	assert.throws(() => handledKinds(dispatch('\tcase kindA:\n\t\treturn nil')), /cannot read: kindA/);
	assert.throws(() => handledKinds(dispatch('')), /handles no kind/);
});

test('an exempt kind passes, and every exemption is a kind the constraint still admits, with a reason', () => {
	assert.deepEqual(unhandledKinds(['a', 'b', 'c'], ['a'], new Map([['b', 'nothing queues it yet']])), ['c']);
	const admitted = admittedKinds(migrations());
	for (const [kind, reason] of KINDS_NOTHING_QUEUES) {
		assert.ok(admitted.includes(kind), `${kind} is exempt but jobs_kind_chk no longer admits it`);
		assert.ok(reason.trim().length > 0, `${kind} is exempt without a reason`);
	}
});

/** @param {Partial<import('./job_kinds.mjs').WorkflowRun>} over */
const run = (over) => ({
	event: 'release',
	head_branch: 'worker@1.0.20',
	head_sha: 'sha20',
	status: 'completed',
	conclusion: 'success',
	run_started_at: '2026-12-19T18:11:36Z',
	updated_at: '2026-12-19T20:48:31Z',
	...over,
});

test('the deployed worker is the last release run to succeed, not the newest release', () => {
	const waiting = run({ head_branch: 'worker@1.0.21', head_sha: 'sha21', status: 'waiting', conclusion: null, updated_at: '2026-12-22T01:00:00Z' });
	const failed = run({ head_branch: 'worker@1.0.22', head_sha: 'sha22', conclusion: 'failure', updated_at: '2026-12-22T02:00:00Z' });
	// Every published release starts every release workflow; the others skip.
	const other = run({ head_branch: 'web@1.44.0', conclusion: 'skipped', updated_at: '2026-12-22T03:00:00Z' });
	const runs = [other, failed, waiting, run({})];
	assert.deepEqual(deployedRelease(runs, 'worker'), { tag: 'worker@1.0.20', sha: 'sha20' });
	assert.deepEqual(unfinishedReleases(runs, 'worker'), ['worker@1.0.21']);
	assert.equal(deployedRelease([other, failed, waiting], 'worker'), null);
});

test('a rollback, an older tag run again, is the deployed worker', () => {
	const rolledBack = run({ head_branch: 'worker@1.0.19', head_sha: 'sha19', run_started_at: '2026-12-22T03:50:00Z', updated_at: '2026-12-22T04:00:00Z' });
	assert.deepEqual(deployedRelease([run({}), rolledBack], 'worker'), { tag: 'worker@1.0.19', sha: 'sha19' });
});

test('an older run GitHub touches months later is not the deployed worker', () => {
	const touched = run({ head_branch: 'worker@1.0.0', head_sha: 'sha0', run_started_at: '2026-09-18T00:09:55Z', updated_at: '2026-12-26T08:13:15Z' });
	assert.deepEqual(deployedRelease([touched, run({})], 'worker'), { tag: 'worker@1.0.20', sha: 'sha20' });
	assert.deepEqual(deployedRelease([touched], 'worker'), { tag: 'worker@1.0.0', sha: 'sha0' });
});

test('a release approved weeks after it was published counts from its approval', () => {
	const late = run({ head_branch: 'worker@1.0.19', head_sha: 'sha19', run_started_at: '2026-12-01T00:00:00Z', updated_at: '2026-12-20T00:00:00Z' });
	assert.deepEqual(deployedRelease([run({}), late], 'worker'), { tag: 'worker@1.0.19', sha: 'sha19' });
});

test('the refusal names the kinds, both releases and the order, on one line', () => {
	const message = behindMessage({ unhandled: ['run_climb', 'run_motion'], releasing: 'backend@1.0.57', worker: 'worker@1.0.20', unfinished: ['worker@1.0.21'] });
	for (const part of ['run_climb, run_motion', 'backend@1.0.57', 'worker@1.0.20', 'worker@1.0.21 is published but', 'Order: release a worker@*']) {
		assert.ok(message.includes(part), `missing: ${part}`);
	}
	assert.doesNotMatch(message, /\n/);
});

test('release-backend.yml runs the check before any step that reaches production', () => {
	const steps = fs
		.readFileSync(path.join(ROOT, '.github/workflows/release-backend.yml'), 'utf8')
		.split(/^ {4}steps:$/m)[1]
		.split(/^ {6}- /m)
		.slice(1);
	const check = steps.findIndex((step) => step.includes('check_released_worker.mjs'));
	assert.notEqual(check, -1, 'no step runs the check');
	assert.match(steps[check], /^ {8}if: github\.event_name == 'release' \|\| !inputs\.dry_run$/m);
	assert.doesNotMatch(steps[check], /continue-on-error/);
	const production = steps.flatMap((step, i) => (/\$\{\{ secrets\./.test(step) ? [i] : []));
	assert.ok(production.length >= 3, 'found too few steps that read a production secret');
	assert.ok(production.every((i) => i > check), 'a step reads a production secret before the check');
	assert.ok(steps.findIndex((step) => step.startsWith('uses: actions/setup-node@')) < check, 'Node is set up after the check');
});
