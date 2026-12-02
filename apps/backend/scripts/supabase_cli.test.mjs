// Run: node --test apps/backend/scripts/supabase_cli.test.mjs

import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import test from 'node:test';
import { fileURLToPath } from 'node:url';

import {
	chooseCli,
	compareVersions,
	COMPAT_DIR_PREFIX,
	dbContainerName,
	disableHintRolesIfAffected,
	findCliOnPath,
	HINT_ROLES_OFF,
	hintRolesCrashImage,
	parseVersion,
	pinnedCliVersion,
	prepareWorkdir,
	readsLocalSmtp,
	releaseAsset,
	splitWorkdir,
	startsDatabase,
	SUPAUTILS_CONF,
	tarballFromChecksums,
	toInbucket,
} from './supabase_cli.mjs';

const HERE = path.dirname(fileURLToPath(import.meta.url));
const REPO = path.resolve(HERE, '..', '..', '..');
const CI = path.join(REPO, '.github', 'workflows', 'ci.yml');
const CONFIG = path.join(REPO, 'apps', 'backend', 'supabase', 'config.toml');
const COMPAT_SH = path.join(REPO, '.github', 'actions', 'setup-supabase-cli', 'local_smtp_compat.sh');
const WRAPPER = path.join(REPO, 'bin', 'supabase');

/** @param {string} prefix */
function scratch(prefix) {
	return fs.mkdtempSync(path.join(os.tmpdir(), prefix));
}

test('pinnedCliVersion reads the one version every setup-supabase-cli step names', () => {
	const yml = `
      - uses: ./.github/actions/setup-supabase-cli
        id: supabase_cli
        with:
          version: 2.84.2
      - uses: ./.github/actions/setup-supabase-cli
        with:
          version: '2.84.2'
`;
	assert.equal(pinnedCliVersion(yml), '2.84.2');
});

test('pinnedCliVersion refuses no pin and two pins', () => {
	assert.throws(() => pinnedCliVersion('jobs: {}'), /no CLI versions/);
	const two = `
      - uses: ./.github/actions/setup-supabase-cli
        with:
          version: 2.84.2
      - uses: ./.github/actions/setup-supabase-cli
        with:
          version: 3.2.0
`;
	assert.throws(() => pinnedCliVersion(two), /several CLI versions \(2\.84\.2, 3\.2\.0\)/);
});

test('the real ci.yml names exactly one Supabase CLI pin', () => {
	assert.match(pinnedCliVersion(fs.readFileSync(CI, 'utf8')), /^\d+\.\d+\.\d+$/);
});

test('compareVersions orders numerically, not as strings', () => {
	assert.ok(compareVersions('2.95.4', '2.108.0') < 0);
	assert.ok(compareVersions('2.108.0', '2.108.0') === 0);
	assert.ok(compareVersions('3.0.0', '2.119.9') > 0);
	assert.ok(compareVersions('2.84.2', '2.9.0') > 0);
});

test('readsLocalSmtp splits at 2.108.0, the same line local_smtp_compat.sh draws', () => {
	for (const v of ['2.84.2', '2.95.4', '2.107.9', '1.200.3']) assert.equal(readsLocalSmtp(v), false, v);
	for (const v of ['2.108.0', '2.109.1', '3.0.0']) assert.equal(readsLocalSmtp(v), true, v);
	for (const v of ['2.84.2', '2.95.4', '2.108.0', '3.0.0']) {
		const dir = scratch('compat-agree-');
		try {
			const config = path.join(dir, 'config.toml');
			fs.writeFileSync(config, '[local_smtp]\nport = 1\n');
			const r = spawnSync('bash', [COMPAT_SH, v, config], { encoding: 'utf8' });
			assert.equal(r.status, 0, r.stderr);
			const renamed = fs.readFileSync(config, 'utf8').startsWith('[inbucket]');
			assert.equal(renamed, !readsLocalSmtp(v), `the shell shim and the wrapper disagree about ${v}`);
		} finally {
			fs.rmSync(dir, { recursive: true, force: true });
		}
	}
});

test('toInbucket matches local_smtp_compat.sh byte for byte on the committed config', () => {
	const dir = scratch('compat-bytes-');
	try {
		const copy = path.join(dir, 'config.toml');
		fs.copyFileSync(CONFIG, copy);
		const r = spawnSync('bash', [COMPAT_SH, '2.84.2', copy], { encoding: 'utf8' });
		assert.equal(r.status, 0, r.stderr);
		const committed = fs.readFileSync(CONFIG, 'utf8');
		assert.equal(toInbucket(committed), fs.readFileSync(copy, 'utf8'));
		assert.notEqual(toInbucket(committed), committed, 'the committed config has no [local_smtp] left to rename');
	} finally {
		fs.rmSync(dir, { recursive: true, force: true });
	}
});

test('toInbucket renames only a section header at the start of a line', () => {
	assert.equal(toInbucket('# see [local_smtp]\n[local_smtp]\nx = "[local_smtp]"\n'), '# see [local_smtp]\n[inbucket]\nx = "[local_smtp]"\n');
});

test('parseVersion reads the first line of `supabase --version`', () => {
	assert.equal(parseVersion('2.95.4\n'), '2.95.4');
	assert.equal(parseVersion('v2.84.2'), '2.84.2');
	assert.equal(parseVersion('2.95.4\nA new version of Supabase CLI is available: v3.5.0\n'), '2.95.4');
	assert.equal(parseVersion('command not found'), null);
});

test('chooseCli takes an override, then the installed CLI only at the pin, else the pinned release', () => {
	const installed = { path: '/usr/bin/supabase', version: '2.84.2' };
	assert.deepEqual(chooseCli({ pin: '2.84.2', override: '/opt/s', installed }), { kind: 'override', path: '/opt/s' });
	assert.deepEqual(chooseCli({ pin: '2.84.2', installed }), { kind: 'installed', path: '/usr/bin/supabase' });
	assert.deepEqual(chooseCli({ pin: '2.84.2', installed: { path: '/usr/bin/supabase', version: '2.95.4' } }), { kind: 'pinned' });
	assert.deepEqual(chooseCli({ pin: '2.84.2', installed: { path: '/usr/bin/supabase', version: null } }), { kind: 'pinned' });
	assert.deepEqual(chooseCli({ pin: '2.84.2', installed: null }), { kind: 'pinned' });
});

test('splitWorkdir pulls --workdir out in both spellings, resolved against cwd', () => {
	assert.deepEqual(splitWorkdir(['status', '-o', 'env'], '/r'), { workdir: null, rest: ['status', '-o', 'env'] });
	assert.deepEqual(splitWorkdir(['--workdir', 'apps/backend', 'status'], '/r'), { workdir: '/r/apps/backend', rest: ['status'] });
	assert.deepEqual(splitWorkdir(['db', 'reset', '--workdir=/iso'], '/r'), { workdir: '/iso', rest: ['db', 'reset'] });
	assert.deepEqual(splitWorkdir(['functions', 'serve', '--', '--workdir', 'x'], '/r'), { workdir: null, rest: ['functions', 'serve', '--', '--workdir', 'x'] });
	assert.throws(() => splitWorkdir(['status', '--workdir'], '/r'), /needs a directory/);
});

test('releaseAsset names the setup-supabase-cli assets and nothing else', () => {
	assert.equal(releaseAsset('linux', 'x64'), 'linux_amd64');
	assert.equal(releaseAsset('linux', 'arm64'), 'linux_arm64');
	assert.equal(releaseAsset('darwin', 'arm64'), 'darwin_arm64');
	assert.equal(releaseAsset('win32', 'x64'), null);
});

test('tarballFromChecksums reads both upstream naming schemes and skips the packages', () => {
	const a = 'a'.repeat(64);
	const b = 'b'.repeat(64);
	const old = `${a}  supabase_2.84.2_linux_amd64.deb\n${b}  supabase_linux_amd64.tar.gz\n`;
	assert.deepEqual(tarballFromChecksums(old, 'linux_amd64'), { name: 'supabase_linux_amd64.tar.gz', sha256: b });
	const next = `${a}  supabase_2.109.1_darwin_arm64.tar.gz\n${b}  supabase_2.109.1_linux_amd64.tar.gz\n`;
	assert.deepEqual(tarballFromChecksums(next, 'linux_amd64'), { name: 'supabase_2.109.1_linux_amd64.tar.gz', sha256: b });
	assert.equal(tarballFromChecksums(old, 'linux_arm64'), null);
});

test('findCliOnPath skips bin/supabase so a PATH holding bin/ cannot recurse', () => {
	const dir = scratch('find-cli-');
	try {
		const real = path.join(dir, 'real');
		fs.mkdirSync(real);
		fs.writeFileSync(path.join(real, 'supabase'), '#!/bin/sh\necho 2.84.2\n', { mode: 0o755 });
		const pathEnv = [path.join(REPO, 'bin'), path.join(dir, 'missing'), real].join(path.delimiter);
		assert.equal(findCliOnPath(pathEnv), path.join(real, 'supabase'));
		assert.equal(findCliOnPath(path.join(REPO, 'bin')), null);
	} finally {
		fs.rmSync(dir, { recursive: true, force: true });
	}
});

/** A project shaped like apps/backend, under `<root>/apps/backend`. */
function fakeProject(/** @type {string} */ config) {
	const root = scratch('fake-repo-');
	const backend = path.join(root, 'apps', 'backend');
	fs.mkdirSync(path.join(backend, 'supabase', 'functions', 'fn'), { recursive: true });
	fs.mkdirSync(path.join(backend, 'supabase', 'migrations'));
	fs.mkdirSync(path.join(root, 'apps', 'web', 'src'), { recursive: true });
	fs.writeFileSync(path.join(root, 'apps', 'web', 'src', 'shared.ts'), 'export const x = 1;\n');
	fs.writeFileSync(path.join(backend, 'supabase', 'config.toml'), config);
	fs.writeFileSync(path.join(backend, 'supabase', 'seed.sql'), 'select 1;\n');
	fs.writeFileSync(path.join(backend, 'supabase', 'migrations', '20260101_001_a.sql'), 'select 1;\n');
	fs.writeFileSync(path.join(backend, '.env.local'), 'A=1\n');
	return { root, backend };
}

test('prepareWorkdir leaves the project alone for a CLI that reads [local_smtp], or a config without it', () => {
	const { root, backend } = fakeProject('[local_smtp]\nport = 24324\n');
	try {
		for (const v of ['2.108.0', '3.5.0']) {
			const w = prepareWorkdir(backend, v);
			assert.equal(w.workdir, backend);
			assert.equal(w.compat, false);
		}
		fs.writeFileSync(path.join(backend, 'supabase', 'config.toml'), '[inbucket]\nport = 24324\n');
		assert.equal(prepareWorkdir(backend, '2.84.2').workdir, backend);
	} finally {
		fs.rmSync(root, { recursive: true, force: true });
	}
});

test('prepareWorkdir builds a renamed sibling project for an older CLI and cleans it up', () => {
	const config = 'project_id = "p"\n\n[local_smtp]\nport = 24324\n';
	const { root, backend } = fakeProject(config);
	try {
		const w = prepareWorkdir(backend, '2.95.4');
		assert.equal(w.compat, true);
		assert.equal(path.dirname(w.workdir), path.join(root, 'apps'), 'must be a sibling of the project');
		assert.ok(path.basename(w.workdir).startsWith(COMPAT_DIR_PREFIX));
		assert.equal(fs.readFileSync(path.join(w.workdir, 'supabase', 'config.toml'), 'utf8'), toInbucket(config));
		assert.equal(fs.readFileSync(path.join(backend, 'supabase', 'config.toml'), 'utf8'), config, 'the real config must not change');
		assert.equal(fs.readFileSync(path.join(w.workdir, 'supabase', 'seed.sql'), 'utf8'), 'select 1;\n');
		assert.deepEqual(fs.readdirSync(path.join(w.workdir, 'supabase', 'migrations')), ['20260101_001_a.sql']);
		assert.equal(fs.readFileSync(path.join(w.workdir, '.env.local'), 'utf8'), 'A=1\n');
		// An Edge Function's `../../../../web/...` import, taken lexically from
		// the compat dir as the CLI does, lands on the real web tree.
		const fromFn = path.join(w.workdir, 'supabase', 'functions', 'fn', '..', '..', '..', '..', 'web', 'src', 'shared.ts');
		assert.equal(fs.readFileSync(fromFn, 'utf8'), 'export const x = 1;\n');

		w.cleanup();
		assert.equal(fs.existsSync(w.workdir), false);
		assert.equal(fs.readFileSync(path.join(backend, 'supabase', 'seed.sql'), 'utf8'), 'select 1;\n', 'cleanup must not follow the symlinks');
		assert.deepEqual(fs.readdirSync(path.join(backend, 'supabase', 'migrations')), ['20260101_001_a.sql']);
		assert.deepEqual(fs.readdirSync(path.join(root, 'apps')).sort(), ['backend', 'web']);
	} finally {
		fs.rmSync(root, { recursive: true, force: true });
	}
});

test('bin/supabase runs the override CLI against the renamed config via SUPABASE_WORKDIR and removes the compat dir', () => {
	const { root, backend } = fakeProject('[local_smtp]\nport = 24324\n');
	try {
		// A stub CLI that reports 2.95.4 and records what it was handed.
		const stub = path.join(root, 'stub-supabase');
		const log = path.join(root, 'log');
		fs.writeFileSync(
			stub,
			`#!/bin/sh\nif [ "$1" = "--version" ]; then echo 2.95.4; exit 0; fi\n` +
				`{ echo "args=$*"; echo "workdir=$SUPABASE_WORKDIR"; head -n1 "$SUPABASE_WORKDIR/supabase/config.toml"; } > "${log}"\nexit 7\n`,
			{ mode: 0o755 },
		);
		const r = spawnSync(WRAPPER, ['status', '-o', 'env', '--workdir', backend], {
			encoding: 'utf8',
			env: { ...process.env, THREKIR_SUPABASE_CLI: stub },
		});
		assert.equal(r.status, 7, `the CLI's exit code must pass through: ${r.stderr}`);
		const [args, workdir, header] = fs.readFileSync(log, 'utf8').trim().split('\n');
		assert.equal(args, 'args=status -o env', "the caller's argv reaches the CLI unchanged, --workdir removed");
		assert.ok(workdir?.startsWith(`workdir=${path.join(root, 'apps', COMPAT_DIR_PREFIX)}`), workdir);
		assert.equal(header, '[inbucket]');
		assert.deepEqual(fs.readdirSync(path.join(root, 'apps')).sort(), ['backend', 'web'], 'the compat dir was left behind');
		assert.equal(fs.readFileSync(path.join(backend, 'supabase', 'config.toml'), 'utf8'), '[local_smtp]\nport = 24324\n');
	} finally {
		fs.rmSync(root, { recursive: true, force: true });
	}
});

test('the compat dir name is gitignored', () => {
	const r = spawnSync('git', ['check-ignore', '-q', `apps/${COMPAT_DIR_PREFIX}abc123/supabase/config.toml`], { cwd: REPO });
	assert.equal(r.status, 0, `add ${COMPAT_DIR_PREFIX}*/ to .gitignore`);
});

test('hintRolesCrashImage is true for exactly the supautils 3.2.0 builds, .100 to .112', () => {
	for (const tag of ['17.6.1.100', '17.6.1.102', '17.6.1.104', '17.6.1.106', '17.6.1.112', '15.14.1.104']) {
		assert.equal(hintRolesCrashImage(`public.ecr.aws/supabase/postgres:${tag}`), true, tag);
	}
	assert.equal(hintRolesCrashImage('supabase/postgres:17.6.1.106'), true, 'the Docker Hub name');
	assert.equal(hintRolesCrashImage('ghcr.io/supabase/postgres:17.6.1.106'), true, "CI's registry");
	// .095 is the ci.yml pin's image (supautils 3.0.1, no hint); .113 brought 3.2.2.
	for (const tag of ['17.6.1.095', '17.6.1.099', '17.6.1.113', '17.6.1.143', '17.6.1.158', '17.11.0.002', '15.8.1.085']) {
		assert.equal(hintRolesCrashImage(`public.ecr.aws/supabase/postgres:${tag}`), false, tag);
	}
	assert.equal(hintRolesCrashImage('public.ecr.aws/supabase/postgres-meta:17.6.1.106'), false, 'another image');
});

test('startsDatabase matches start, db start and db reset, flags anywhere', () => {
	for (const args of [['start'], ['start', '-x', 'studio'], ['--debug', 'start'], ['db', 'reset'], ['db', 'reset', '--no-seed'], ['db', 'start']]) {
		assert.equal(startsDatabase(args), true, args.join(' '));
	}
	for (const args of [['status'], ['stop'], ['db', 'push'], ['test', 'db'], ['gen', 'types', '--local'], ['functions', 'serve'], ['--', 'start']]) {
		assert.equal(startsDatabase(args), false, args.join(' '));
	}
});

test("dbContainerName names the CLI's db container for the config's project_id", () => {
	assert.equal(dbContainerName('project_id = "project-running"\n[api]\nport = 24321\n'), 'supabase_db_project-running');
	assert.equal(dbContainerName('[api]\nport = 24321\n'), null);
	assert.ok(dbContainerName(fs.readFileSync(CONFIG, 'utf8'))?.startsWith('supabase_db_'));
});

/**
 * A docker that answers `inspect` with `inspectOut` and every other command
 * with `failOn`'s status when its argv contains that word, recording each call.
 *
 * @param {{ status: number, stdout: string }} inspectOut
 * @param {string | null} [failOn]
 */
function fakeDocker(inspectOut, failOn = null) {
	/** @type {string[][]} */
	const calls = [];
	const docker = (/** @type {string[]} */ args) => {
		calls.push(args);
		if (args[0] === 'inspect') return inspectOut;
		return { status: failOn && args.includes(failOn) ? 1 : 0, stdout: '' };
	};
	return { calls, docker };
}

test('disableHintRolesIfAffected rewrites the setting and reloads on an affected image', () => {
	const { calls, docker } = fakeDocker({ status: 0, stdout: 'true public.ecr.aws/supabase/postgres:17.6.1.106\n' });
	assert.deepEqual(disableHintRolesIfAffected('supabase_db_x', docker), { image: 'public.ecr.aws/supabase/postgres:17.6.1.106', applied: true });
	assert.equal(calls.length, 4);
	const [, sed, check, reload] = calls;
	assert.deepEqual(sed?.slice(0, 6), ['exec', '-u', 'postgres', 'supabase_db_x', 'sed', '-i']);
	assert.equal(sed?.at(-1), SUPAUTILS_CONF, 'the container copy, never the data volume');
	assert.deepEqual(check, ['exec', '-u', 'postgres', 'supabase_db_x', 'grep', '-qx', HINT_ROLES_OFF, SUPAUTILS_CONF]);
	assert.deepEqual(reload?.slice(4, 6), ['pg_ctl', 'reload']);
	// The sed expression, run here, turns the image's line into the checked one.
	const expr = /** @type {string} */ (sed?.[6]);
	const r = spawnSync('sed', [expr], { input: "supautils.privileged_role = 'x'\nsupautils.hint_roles = 'anon, authenticated, service_role'\n", encoding: 'utf8' });
	assert.equal(r.stdout, `supautils.privileged_role = 'x'\n${HINT_ROLES_OFF}\n`);
});

test('disableHintRolesIfAffected leaves an unaffected, stopped or missing container alone', () => {
	for (const out of [
		{ status: 0, stdout: 'true public.ecr.aws/supabase/postgres:17.6.1.095' },
		{ status: 0, stdout: 'true public.ecr.aws/supabase/postgres:17.6.1.113' },
		{ status: 0, stdout: 'false public.ecr.aws/supabase/postgres:17.6.1.106' },
		{ status: 1, stdout: '' },
	]) {
		const { calls, docker } = fakeDocker(out);
		assert.equal(disableHintRolesIfAffected('supabase_db_x', docker).applied, false, out.stdout);
		assert.equal(calls.length, 1, 'only the inspect');
	}
});

test('disableHintRolesIfAffected fails loudly when a step does not land', () => {
	for (const word of ['sed', 'grep', 'pg_ctl']) {
		const { docker } = fakeDocker({ status: 0, stdout: 'true supabase/postgres:17.6.1.106' }, word);
		assert.throws(() => disableHintRolesIfAffected('supabase_db_x', docker), /segfaults[\s\S]*bin\/supabase stop && bin\/supabase start/, word);
	}
});
