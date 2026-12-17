#!/usr/bin/env node
// Decides PUBLIC_EXPORT_HUB_URL for a web release and appends it to the .env
// the build reads.
//
// The exports run on the job worker at the same origin as the live hub, so the
// value is PUBLIC_LIVE_HUB_URL and there is no second secret to keep in step.
// The browser only reaches that origin if the site's content security policy
// allows it, and the policy is applied by an operator's `terraform apply`
// (infra/modules/web-stack/main.tf), not by this release. A site built for the
// worker under a policy that blocks it has no working export at all, so the
// LIVE policy is asked first: until it allows the origin the value is left
// empty, the site keeps the older export path, and the release says so.
//
// Run: node scripts/export_hub_env.mjs <env file> <site origin>
// Unit tests: node --test scripts/export_hub_env.test.mjs

import { appendFileSync } from 'node:fs';
import { pathToFileURL } from 'node:url';

/**
 * Whether a content security policy lets a page fetch from `origin`.
 *
 * @param {string | null} policy
 * @param {string} origin
 * @returns {boolean}
 */
export function policyAllowsFetch(policy, origin) {
	if (!policy) return true;
	const directives = new Map(
		policy
			.split(';')
			.map((d) => d.trim().split(/\s+/))
			.filter((d) => d[0])
			.map(([name, ...sources]) => [name.toLowerCase(), sources]),
	);
	const sources = directives.get('connect-src') ?? directives.get('default-src');
	if (!sources) return true;
	const { protocol, host } = new URL(origin);
	return sources.some((s) => {
		if (s === '*') return true;
		const m = /^([a-z]+):\/\/(\*\.)?([^/*]+)\/?$/.exec(s);
		// A wss: source does not cover an https: fetch, which is the whole
		// reason `wss://*.threkir.com` was not enough.
		if (!m || `${m[1]}:` !== protocol) return false;
		return m[2] ? host.endsWith(`.${m[3]}`) : host === m[3];
	});
}

/**
 * @param {{ hubUrl: string, policy: string | null }} input
 * @returns {{ value: string, warning: string | null }}
 */
export function exportHubValue({ hubUrl, policy }) {
	const hub = hubUrl.trim();
	if (hub === '') return { value: '', warning: null };
	const origin = new URL(hub).origin;
	if (policyAllowsFetch(policy, origin)) return { value: hub, warning: null };
	return {
		value: '',
		warning:
			`The live site's connect-src does not allow ${origin}, so this release keeps the older ` +
			'export path. Apply infra/envs/prod with terraform, then release the web again.',
	};
}

async function main() {
	const [envFile, site] = process.argv.slice(2);
	if (!envFile || !site) {
		console.error('usage: export_hub_env.mjs <env file> <site origin>');
		process.exit(2);
	}
	const hubUrl = process.env.PUBLIC_LIVE_HUB_URL ?? '';
	/** @type {string | null} */
	let policy = "connect-src 'none'";
	try {
		const res = await fetch(site, { method: 'HEAD', signal: AbortSignal.timeout(20_000) });
		policy = res.headers.get('content-security-policy');
	} catch (e) {
		console.log(`could not read the live policy: ${e instanceof Error ? e.message : String(e)}`);
	}
	const { value, warning } = exportHubValue({ hubUrl, policy });
	if (warning) console.log(`::warning::${warning}`);
	appendFileSync(envFile, `PUBLIC_EXPORT_HUB_URL=${value}\n`);
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) await main();
