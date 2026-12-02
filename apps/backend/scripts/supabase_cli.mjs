#!/usr/bin/env node
// `bin/supabase` / `pnpm supabase`: the one way to run the Supabase CLI
// against this repo on a workstation. It runs the CLI version ci.yml pins,
// against a config that CLI can read.
//
// Why: config.toml names the Mailpit section `[local_smtp]`, which only CLI
// 2.108.0+ loads, while ci.yml pins 2.84.2 on purpose and CI renames the
// section in its own checkout (.github/actions/setup-supabase-cli/
// local_smtp_compat.sh). A workstation CLI between the two (2.95.4 is
// common) refuses the config outright — `'config.config' has invalid keys:
// local_smtp` — so `supabase start/status/db reset`, the e2e harness's
// `supabase status` and every script that shells out to the CLI failed
// locally while CI stayed green. And a CLI of another version formats
// `gen types` output differently (decisions § 2712).
//
// What it does:
//   1. Version: the installed `supabase` when it IS the pin; otherwise the
//      pinned release, downloaded once from GitHub into
//      ~/.cache/threkir/supabase-cli/<version>/ and verified against the
//      release's own checksums file, as setup-supabase-cli does in CI.
//      `npx supabase@<pin>` is NOT used: the npm package fetches its binary
//      in a postinstall that npm >= 11.16 skips, after which npx silently
//      runs whatever `supabase` is on PATH.
//   2. Config: when that CLI predates `[local_smtp]`, the CLI runs against a
//      temporary project dir that is a SIBLING of the real one
//      (apps/.supabase-cli-XXXX/ for apps/backend), holding the renamed
//      config.toml and a symlink to every other entry. A sibling, because
//      Edge Functions import `../../../../web/src/lib/...`, which only
//      resolves from the same depth. The repo's config.toml is never edited
//      (several sessions share one checkout), and the dir is removed on exit.
//
// THREKIR_SUPABASE_CLI=<path> runs that binary instead (still applying the
// config rename its version needs), e.g. offline with no cached pin.
//
// Run: bin/supabase <args...>   [--workdir <dir> or SUPABASE_WORKDIR; default apps/backend]
// Unit tests: node --test apps/backend/scripts/supabase_cli.test.mjs

import { execFileSync, spawn, spawnSync } from 'node:child_process';
import { createHash } from 'node:crypto';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const BACKEND = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const REPO = path.resolve(BACKEND, '..', '..');
const CI = path.join(REPO, '.github', 'workflows', 'ci.yml');

export const FIRST_WITH_LOCAL_SMTP = '2.108.0';
export const COMPAT_DIR_PREFIX = '.supabase-cli-';

/**
 * The one Supabase CLI version ci.yml installs. Every `setup-supabase-cli`
 * step names its `version:`; they must agree, or there is no single pin to
 * match.
 *
 * @param {string} ciYml
 * @returns {string}
 */
export function pinnedCliVersion(ciYml) {
	const versions = new Set();
	const lines = ciYml.split('\n');
	lines.forEach((line, i) => {
		if (!line.includes('./.github/actions/setup-supabase-cli')) return;
		for (const next of lines.slice(i + 1, i + 8)) {
			const m = /^\s+version:\s*['"]?([\d.]+)['"]?\s*$/.exec(next);
			if (m) {
				versions.add(m[1]);
				break;
			}
		}
	});
	if (versions.size !== 1) {
		throw new Error(`ci.yml's setup-supabase-cli steps name ${versions.size === 0 ? 'no' : 'several'} CLI versions (${[...versions].join(', ')}); expected one pin`);
	}
	return /** @type {string} */ ([...versions][0]);
}

/**
 * Numeric dotted-version comparison, the order `sort -V` gives
 * local_smtp_compat.sh.
 *
 * @param {string} a
 * @param {string} b
 * @returns {number} negative, zero or positive
 */
export function compareVersions(a, b) {
	const pa = a.split('.').map(Number);
	const pb = b.split('.').map(Number);
	for (let i = 0; i < Math.max(pa.length, pb.length); i++) {
		const d = (pa[i] ?? 0) - (pb[i] ?? 0);
		if (d !== 0) return d;
	}
	return 0;
}

/** @param {string} version */
export function readsLocalSmtp(version) {
	return compareVersions(version, FIRST_WITH_LOCAL_SMTP) >= 0;
}

/**
 * The same rename local_smtp_compat.sh's `sed 's/^\[local_smtp\]/[inbucket]/'`
 * makes; the test suite holds the two byte-identical on the committed config.
 *
 * @param {string} text
 */
export function toInbucket(text) {
	return text.replace(/^\[local_smtp\]/gm, '[inbucket]');
}

/**
 * The first line of `supabase --version`, or null when it is not a version.
 *
 * @param {string} out
 */
export function parseVersion(out) {
	const m = /^v?(\d+\.\d+\.\d+)\s*$/m.exec(out.trim().split('\n')[0] ?? '');
	return m ? /** @type {string} */ (m[1]) : null;
}

/**
 * Pull `--workdir <dir>` / `--workdir=<dir>` out of the arguments, resolved
 * against `cwd`. The wrapper hands the CLI the dir it must use instead.
 *
 * @param {string[]} args
 * @param {string} cwd
 * @returns {{ workdir: string | null, rest: string[] }}
 */
export function splitWorkdir(args, cwd) {
	/** @type {string | null} */
	let workdir = null;
	/** @type {string[]} */
	const rest = [];
	for (let i = 0; i < args.length; i++) {
		const a = /** @type {string} */ (args[i]);
		if (a === '--') {
			rest.push(...args.slice(i));
			break;
		}
		if (a === '--workdir') {
			const v = args[i + 1];
			if (v === undefined) throw new Error('--workdir needs a directory');
			workdir = path.resolve(cwd, v);
			i++;
		} else if (a.startsWith('--workdir=')) {
			workdir = path.resolve(cwd, a.slice('--workdir='.length));
		} else {
			rest.push(a);
		}
	}
	return { workdir, rest };
}

/**
 * The release asset suffix for this machine, as setup-supabase-cli names it.
 *
 * @param {string} platform
 * @param {string} arch
 */
export function releaseAsset(platform, arch) {
	/** @type {Record<string, string>} */
	const oses = { linux: 'linux', darwin: 'darwin' };
	/** @type {Record<string, string>} */
	const cpus = { x64: 'amd64', arm64: 'arm64' };
	const os_ = oses[platform];
	const cpu = cpus[arch];
	return os_ && cpu ? `${os_}_${cpu}` : null;
}

/**
 * The tarball the release's checksums file lists for `asset`, and its digest.
 * Upstream renamed the tarball between 2.84.2 (`supabase_linux_amd64.tar.gz`)
 * and 2.109.1 (`supabase_<ver>_linux_amd64.tar.gz`); the file that states the
 * digest names the asset, so read the name from it.
 *
 * @param {string} checksums
 * @param {string} asset
 * @returns {{ name: string, sha256: string } | null}
 */
export function tarballFromChecksums(checksums, asset) {
	for (const line of checksums.split('\n')) {
		const m = /^([0-9a-f]{64})\s+\*?(\S+)$/.exec(line.trim());
		if (m && /** @type {string} */ (m[2]).endsWith(`_${asset}.tar.gz`)) {
			return { name: /** @type {string} */ (m[2]), sha256: /** @type {string} */ (m[1]) };
		}
	}
	return null;
}

/**
 * True for a `supabase` that is one of these wrappers rather than the CLI —
 * bin/supabase in any checkout — so a PATH that holds bin/ cannot recurse.
 *
 * @param {string} file
 */
function isWrapper(file) {
	// One descriptor for the size check and the read, so the file judged is
	// the file read.
	const fd = fs.openSync(file, 'r');
	try {
		if (fs.fstatSync(fd).size >= 64 * 1024) return false;
		return fs.readFileSync(fd, 'utf8').includes('supabase_cli.mjs');
	} finally {
		fs.closeSync(fd);
	}
}

/**
 * The first executable `supabase` on `pathEnv` that is the real CLI.
 *
 * @param {string} pathEnv
 * @returns {string | null}
 */
export function findCliOnPath(pathEnv) {
	for (const dir of pathEnv.split(path.delimiter)) {
		if (!dir) continue;
		const file = path.join(dir, 'supabase');
		try {
			fs.accessSync(file, fs.constants.X_OK);
			if (!fs.statSync(file).isFile() || isWrapper(file)) continue;
			return file;
		} catch {
			continue;
		}
	}
	return null;
}

/**
 * Which binary to run: an explicit override, the installed CLI when it is
 * the pin, otherwise the cached pinned release.
 *
 * @param {{ pin: string, override?: string | null, installed: { path: string, version: string | null } | null }} o
 * @returns {{ kind: 'override' | 'installed' | 'pinned', path?: string }}
 */
export function chooseCli({ pin, override, installed }) {
	if (override) return { kind: 'override', path: override };
	if (installed && installed.version === pin) return { kind: 'installed', path: installed.path };
	return { kind: 'pinned' };
}

/** @param {string} file */
function sha256File(file) {
	return createHash('sha256').update(fs.readFileSync(file)).digest('hex');
}

/** @param {string} dir */
function cachedBinaryOk(dir) {
	const bin = path.join(dir, 'supabase');
	const digest = path.join(dir, 'supabase.sha256');
	try {
		return fs.readFileSync(digest, 'utf8').trim() === sha256File(bin);
	} catch {
		return false;
	}
}

/**
 * @param {string} url
 * @returns {Promise<Buffer>}
 */
async function download(url) {
	let last;
	for (let attempt = 1; attempt <= 4; attempt++) {
		try {
			const res = await fetch(url, { signal: AbortSignal.timeout(300_000) });
			if (!res.ok) throw new Error(`HTTP ${res.status}`);
			return Buffer.from(await res.arrayBuffer());
		} catch (e) {
			last = e;
			if (attempt < 4) await new Promise((r) => setTimeout(r, attempt * 2000));
		}
	}
	throw new Error(`could not download ${url}: ${String(last)}`);
}

/**
 * The pinned CLI's path under `cacheRoot`, downloading and verifying it first
 * when it is missing or its recorded digest no longer matches.
 *
 * @param {string} version
 * @param {string} cacheRoot
 */
export async function ensurePinnedCli(version, cacheRoot) {
	const dir = path.join(cacheRoot, version);
	if (cachedBinaryOk(dir)) return path.join(dir, 'supabase');

	const asset = releaseAsset(process.platform, process.arch);
	if (!asset) throw new Error(`no Supabase CLI release asset for ${process.platform}/${process.arch}; set THREKIR_SUPABASE_CLI to a ${version} binary`);
	console.error(`bin/supabase: installing Supabase CLI ${version} (the ci.yml pin) into ${dir}`);
	const base = `https://github.com/supabase/cli/releases/download/v${version}`;
	const checksums = await download(`${base}/checksums.txt`).catch(() => download(`${base}/supabase_${version}_checksums.txt`));
	const tarball = tarballFromChecksums(checksums.toString('utf8'), asset);
	if (!tarball) throw new Error(`the v${version} checksums file lists no ${asset} tarball`);
	const body = await download(`${base}/${tarball.name}`);
	const got = createHash('sha256').update(body).digest('hex');
	if (got !== tarball.sha256) throw new Error(`${tarball.name} sha256 ${got} does not match the release checksums (${tarball.sha256})`);

	// Built beside its final name and renamed into place, so two sessions
	// installing at once never see a half-written binary.
	fs.mkdirSync(cacheRoot, { recursive: true });
	const tmp = fs.mkdtempSync(path.join(cacheRoot, `.${version}-`));
	try {
		// The verified bytes go straight to tar; no copy of the download is
		// left on disk.
		execFileSync('tar', ['-xzf', '-', '-C', tmp, 'supabase'], { input: body });
		fs.chmodSync(path.join(tmp, 'supabase'), 0o755);
		fs.writeFileSync(path.join(tmp, 'supabase.sha256'), `${sha256File(path.join(tmp, 'supabase'))}\n`);
		fs.rmSync(dir, { recursive: true, force: true });
		try {
			fs.renameSync(tmp, dir);
		} catch (e) {
			if (!cachedBinaryOk(dir)) throw e;
		}
	} finally {
		fs.rmSync(tmp, { recursive: true, force: true });
	}
	return path.join(dir, 'supabase');
}

/**
 * The project dir a CLI of `version` can read: `source` itself, or — when
 * the CLI predates `[local_smtp]` and the config has one — a sibling dir
 * with the renamed config.toml and a symlink to everything else.
 *
 * @param {string} source a Supabase project dir (holds supabase/config.toml)
 * @param {string} version the CLI version that will read it
 * @returns {{ workdir: string, compat: boolean, cleanup: () => void }}
 */
export function prepareWorkdir(source, version) {
	const plain = { workdir: source, compat: false, cleanup: () => {} };
	const configPath = path.join(source, 'supabase', 'config.toml');
	if (readsLocalSmtp(version) || !fs.existsSync(configPath)) return plain;
	const config = fs.readFileSync(configPath, 'utf8');
	if (!/^\[local_smtp\]/m.test(config)) return plain;

	const workdir = fs.mkdtempSync(path.join(path.dirname(source), COMPAT_DIR_PREFIX));
	const cleanup = () => fs.rmSync(workdir, { recursive: true, force: true });
	try {
		for (const entry of fs.readdirSync(source)) {
			if (entry === 'supabase') continue;
			fs.symlinkSync(path.join(source, entry), path.join(workdir, entry));
		}
		fs.mkdirSync(path.join(workdir, 'supabase'));
		for (const entry of fs.readdirSync(path.join(source, 'supabase'))) {
			if (entry === 'config.toml') continue;
			fs.symlinkSync(path.join(source, 'supabase', entry), path.join(workdir, 'supabase', entry));
		}
		fs.writeFileSync(path.join(workdir, 'supabase', 'config.toml'), toInbucket(config));
	} catch (e) {
		cleanup();
		throw e;
	}
	return { workdir, compat: true, cleanup };
}

/**
 * True for a supabase/postgres image whose supautils is 3.2.0: builds .100
 * to .112 of 17.6.1 and 15.14.1 (supabase/postgres c53966ce87 moved the pin
 * to 3.2.0 at .100, 490c2b359c to 3.2.2 at .113). Its executor hook
 * segfaults the backend, and with it every session, when a `hint_roles`
 * role (anon, authenticated, service_role) is refused EXECUTE on a function
 * (supautils#196, fixed by supautils#190 in v3.2.2). CLI 2.84.7 to 2.101.0
 * pull such an image; the ci.yml pin's 17.6.1.095 has supautils 3.0.1,
 * which has no hint at all (decisions § 2721).
 *
 * @param {string} image e.g. public.ecr.aws/supabase/postgres:17.6.1.106
 */
export function hintRolesCrashImage(image) {
	const m = /\/postgres:(17\.6\.1|15\.14\.1)\.(\d+)$/.exec(image.trim());
	if (!m) return false;
	const build = Number(m[2]);
	return build >= 100 && build <= 112;
}

/**
 * True when `args` (the caller's, `--workdir` already removed) bring up a
 * database container: `start`, `db start`, `db reset`.
 *
 * @param {string[]} args
 */
export function startsDatabase(args) {
	const end = args.indexOf('--');
	const words = (end === -1 ? args : args.slice(0, end)).filter((a) => !a.startsWith('-'));
	return words[0] === 'start' || (words[0] === 'db' && (words[1] === 'start' || words[1] === 'reset'));
}

/**
 * The database container the CLI names for the project whose config this is.
 *
 * @param {string} config config.toml text
 * @returns {string | null}
 */
export function dbContainerName(config) {
	const m = /^project_id\s*=\s*"([^"]+)"/m.exec(config);
	return m ? `supabase_db_${m[1]}` : null;
}

export const SUPAUTILS_CONF = '/etc/postgresql-custom/supautils.conf';
export const HINT_ROLES_OFF = "supautils.hint_roles = ''";

/**
 * When the project's running database is a supautils 3.2.0 image, turn its
 * permission hint off in that container and reload, so a refused EXECUTE
 * raises 42501 instead of restarting the server. The edit is to the
 * container's own copy of supautils.conf, never the data volume, so nothing
 * outlives the container: a `bin/supabase stop` + `start` recreates it on
 * the pin's image, where there is nothing to turn off. `docker` runs one
 * docker command and returns its status and stdout.
 *
 * @param {string} container
 * @param {(args: string[]) => { status: number | null, stdout: string }} docker
 * @returns {{ image: string | null, applied: boolean }}
 */
export function disableHintRolesIfAffected(container, docker) {
	const inspect = docker(['inspect', '--format', '{{.State.Running}} {{.Config.Image}}', container]);
	if (inspect.status !== 0) return { image: null, applied: false };
	const [running, image = ''] = inspect.stdout.trim().split(/\s+/);
	if (running !== 'true' || !hintRolesCrashImage(image)) return { image, applied: false };

	const steps = [
		['exec', '-u', 'postgres', container, 'sed', '-i', `s/^supautils\\.hint_roles[[:space:]]*=.*/${HINT_ROLES_OFF}/`, SUPAUTILS_CONF],
		['exec', '-u', 'postgres', container, 'grep', '-qx', HINT_ROLES_OFF, SUPAUTILS_CONF],
		['exec', '-u', 'postgres', container, 'pg_ctl', 'reload', '-D', '/var/lib/postgresql/data'],
	];
	for (const step of steps) {
		if (docker(step).status !== 0) {
			throw new Error(`${container} runs ${image}, which segfaults when anon or authenticated is refused EXECUTE on a function, and its \`${step[4]}\` step failed while turning supautils.hint_roles off (decisions § 2721). Move the stack to the pinned image: bin/supabase stop && bin/supabase start`);
		}
	}
	return { image, applied: true };
}

/** @param {string[]} args */
function runDocker(args) {
	const r = spawnSync('docker', args, { encoding: 'utf8' });
	return { status: r.error ? null : r.status, stdout: r.stdout ?? '' };
}

/**
 * The CLI binary to run and its version.
 *
 * @param {NodeJS.ProcessEnv} env
 * @returns {Promise<{ path: string, version: string }>}
 */
export async function resolveCli(env = process.env) {
	const pin = pinnedCliVersion(fs.readFileSync(CI, 'utf8'));
	const versionOf = (/** @type {string} */ bin) => {
		const r = spawnSync(bin, ['--version'], { encoding: 'utf8' });
		return r.status === 0 ? parseVersion(r.stdout) : null;
	};
	const onPath = findCliOnPath(env.PATH ?? '');
	const choice = chooseCli({
		pin,
		override: env.THREKIR_SUPABASE_CLI || null,
		installed: onPath ? { path: onPath, version: versionOf(onPath) } : null,
	});
	if (choice.kind === 'pinned') {
		const cacheRoot = path.join(env.XDG_CACHE_HOME || path.join(os.homedir(), '.cache'), 'threkir', 'supabase-cli');
		return { path: await ensurePinnedCli(pin, cacheRoot), version: pin };
	}
	const bin = /** @type {string} */ (choice.path);
	const version = versionOf(bin);
	if (!version) throw new Error(`${bin} --version did not print a version`);
	return { path: bin, version };
}

async function main() {
	const { workdir: given, rest } = splitWorkdir(process.argv.slice(2), process.cwd());
	const source = given ?? (process.env.SUPABASE_WORKDIR ? path.resolve(process.env.SUPABASE_WORKDIR) : BACKEND);
	const cli = await resolveCli();
	const { workdir, cleanup } = prepareWorkdir(source, cli.version);

	// The project dir goes in SUPABASE_WORKDIR, which the CLI reads like
	// `--workdir`, so the argv is the caller's own: `--version` still works,
	// and a `pkill -f` on the CLI's command line (bin/payments-dev.sh) still
	// matches.
	const child = spawn(cli.path, rest, { stdio: 'inherit', env: { ...process.env, SUPABASE_WORKDIR: workdir } });
	// Ctrl-C reaches the CLI through the terminal's process group; forwarding
	// SIGINT as well would hand it two and cut its container teardown short.
	process.on('SIGINT', () => {});
	for (const sig of /** @type {const} */ (['SIGTERM', 'SIGHUP'])) process.on(sig, () => child.kill(sig));
	child.on('error', (e) => {
		cleanup();
		console.error(`bin/supabase: could not run ${cli.path}: ${e.message}`);
		process.exit(127);
	});
	child.on('exit', (code, signal) => {
		cleanup();
		let status = code ?? 128 + (signal ? os.constants.signals[signal] : 0);
		// After a start or reset whatever its exit code: an "already running"
		// stack another CLI started is exactly the one that needs this.
		const configPath = path.join(source, 'supabase', 'config.toml');
		const container = startsDatabase(rest) && fs.existsSync(configPath) ? dbContainerName(fs.readFileSync(configPath, 'utf8')) : null;
		if (container) {
			try {
				const { image, applied } = disableHintRolesIfAffected(container, runDocker);
				if (applied) {
					console.error(`bin/supabase: ${container} runs ${image}, whose supautils segfaults when anon or authenticated is refused EXECUTE on a function; turned supautils.hint_roles off in that container (decisions § 2721). \`bin/supabase stop && bin/supabase start\` moves it to the ci.yml pin's image.`);
				}
			} catch (e) {
				console.error(`bin/supabase: ${e instanceof Error ? e.message : String(e)}`);
				if (status === 0) status = 1;
			}
		}
		process.exit(status);
	});
}

if (process.argv[1] && fs.realpathSync(process.argv[1]) === fileURLToPath(import.meta.url)) {
	main().catch((e) => {
		console.error(`bin/supabase: ${e instanceof Error ? e.message : String(e)}`);
		process.exit(1);
	});
}
