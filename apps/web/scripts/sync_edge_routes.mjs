// Writes the edge route manifest for one web build into the CloudFront
// KeyValueStore the `site_router` function reads (decisions § 2896).
//
//   tsx scripts/sync_edge_routes.mjs --kvs-name threkir-web-prod-routes
//   tsx scripts/sync_edge_routes.mjs --print          # the manifest, no AWS call
//
// Run from apps/web after `vite build`. The manifest is built by
// `src/lib/seo/route_tree.ts` from `src/routes` (every page route; routes whose
// +page.ts prerenders are served by their files instead) and from `build/`.
//
// Order matters, because the router reads the store live: every changed key is
// put first, the `_v` marker last among the puts (until a store has `_v`, the
// router passes everything through), and stale keys are deleted only after.
// UpdateKeys takes at most 50 keys a call and needs the store's current ETag,
// which each call returns.
//
// A store that does not exist yet (the Terraform that creates it not applied)
// is a warning and exit 0: nothing reads a store that is not there.

import { execFileSync } from 'node:child_process';
import { appendFileSync, readFileSync, readdirSync } from 'node:fs';
import { join, relative, resolve } from 'node:path';

import {
	EDGE_VERSION_KEY,
	buildEdgeManifest,
	routeIdFromPageFile,
} from '../src/lib/seo/route_tree.ts';

const WEB = resolve(import.meta.dirname, '..');
const ROUTES = join(WEB, 'src/routes');
const BUILD = join(WEB, 'build');
const BATCH = 50;

/** @param {string} dir @returns {string[]} */
function walk(dir) {
	/** @type {string[]} */
	const out = [];
	for (const e of readdirSync(dir, { withFileTypes: true })) {
		const full = join(dir, e.name);
		if (e.isDirectory()) out.push(...walk(full));
		else out.push(full);
	}
	return out;
}

/** @returns {Record<string, string>} */
export function manifestForBuild() {
	/** @type {string[]} */
	const routeIds = [];
	/** @type {string[]} */
	const prerendered = [];
	for (const file of walk(ROUTES)) {
		const rel = relative(ROUTES, file);
		const id = routeIdFromPageFile(rel);
		if (id) routeIds.push(id);
		if (rel.endsWith('+page.ts') && /export const prerender\s*=\s*true/.test(readFileSync(file, 'utf8'))) {
			const pageId = routeIdFromPageFile(rel.replace(/\+page\.ts$/, '+page.svelte'));
			if (pageId) prerendered.push(pageId);
		}
	}
	const files = walk(BUILD).map((f) => relative(BUILD, f));
	const version = String(JSON.parse(readFileSync(join(BUILD, '_app/version.json'), 'utf8')).version);
	return buildEdgeManifest({ routeIds, prerendered, files, version });
}

/** @param {string[]} args */
function aws(args) {
	return JSON.parse(execFileSync('aws', [...args, '--output', 'json'], { encoding: 'utf8' }));
}

/** @param {string} name */
function sync(name) {
	let arn;
	try {
		arn = aws(['cloudfront', 'describe-key-value-store', '--name', name]).KeyValueStore.ARN;
	} catch (e) {
		// Before the owner applies the web-stack and github-oidc Terraform the
		// store is missing and the deploy role may not read it yet. Both mean
		// "not set up": the router is not deployed either, so skip. Anything
		// else is a real failure.
		const stderr = String(/** @type {{ stderr?: unknown }} */ (e).stderr ?? e);
		if (/NoSuchResource|EntityNotFound|AccessDenied/.test(stderr)) {
			console.log(`::warning::KeyValueStore ${name} not readable (${stderr.trim().split('\n').at(-1)}); edge routing stays on the 200 fallback until the web-stack Terraform is applied`);
			return;
		}
		throw e;
	}
	const manifest = manifestForBuild();

	/** @type {Record<string, string>} */
	const current = {};
	let token;
	do {
		const page = aws([
			'cloudfront-keyvaluestore', 'list-keys', '--kvs-arn', arn,
			...(token ? ['--next-token', token] : []),
		]);
		for (const item of page.Items ?? []) current[item.Key] = item.Value;
		token = page.NextToken;
	} while (token);

	const puts = Object.entries(manifest)
		.filter(([k, v]) => current[k] !== v && k !== EDGE_VERSION_KEY)
		.map(([Key, Value]) => ({ Key, Value }));
	if (current[EDGE_VERSION_KEY] !== manifest[EDGE_VERSION_KEY]) {
		puts.push({ Key: EDGE_VERSION_KEY, Value: manifest[EDGE_VERSION_KEY] });
	}
	const deletes = Object.keys(current)
		.filter((k) => !(k in manifest))
		.map((Key) => ({ Key }));

	let etag = aws(['cloudfront-keyvaluestore', 'describe-key-value-store', '--kvs-arn', arn]).ETag;
	/** @param {'--puts' | '--deletes'} flag @param {object[]} items */
	const send = (flag, items) => {
		for (let i = 0; i < items.length; i += BATCH) {
			const res = aws([
				'cloudfront-keyvaluestore', 'update-keys', '--kvs-arn', arn, '--if-match', etag,
				flag, JSON.stringify(items.slice(i, i + BATCH)),
			]);
			etag = res.ETag;
		}
	};
	send('--puts', puts);
	send('--deletes', deletes);
	if (process.env.GITHUB_OUTPUT) appendFileSync(process.env.GITHUB_OUTPUT, 'synced=true\n');
	console.log(`edge routes: ${puts.length} put, ${deletes.length} deleted, ${Object.keys(manifest).length} keys, version ${manifest[EDGE_VERSION_KEY]}`);
}

const args = process.argv.slice(2);
if (args.includes('--print')) {
	console.log(JSON.stringify(manifestForBuild(), null, 2));
} else {
	const i = args.indexOf('--kvs-name');
	if (i === -1 || !args[i + 1]) {
		console.error('usage: sync_edge_routes.mjs --kvs-name <name> | --print');
		process.exit(2);
	}
	sync(args[i + 1]);
}
