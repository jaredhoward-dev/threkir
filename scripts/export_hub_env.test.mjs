import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

import { exportHubValue, policyAllowsFetch } from './export_hub_env.mjs';

const root = join(dirname(fileURLToPath(import.meta.url)), '..');
const HUB = 'https://live.threkir.com';

/** @param {string} path */
const read = (path) => readFileSync(join(root, path), 'utf8');

test('a websocket source does not allow a fetch', () => {
	const before = "default-src 'self'; connect-src 'self' https://api.threkir.com wss://*.threkir.com";
	assert.equal(policyAllowsFetch(before, HUB), false);
	assert.equal(policyAllowsFetch(`${before} ${HUB}`, HUB), true);
	assert.equal(policyAllowsFetch("connect-src https://*.threkir.com", HUB), true);
	assert.equal(policyAllowsFetch("connect-src https://*.other.com https://notlive.threkir.com", HUB), false);
	assert.equal(policyAllowsFetch("default-src 'self'", HUB), false);
	assert.equal(policyAllowsFetch(null, HUB), true);
});

test('the site is built for the worker only when the live policy allows it', () => {
	assert.deepEqual(exportHubValue({ hubUrl: HUB, policy: `connect-src ${HUB}` }), { value: HUB, warning: null });
	const blocked = exportHubValue({ hubUrl: HUB, policy: "connect-src 'self'" });
	assert.equal(blocked.value, '');
	assert.match(blocked.warning ?? '', /terraform/);
	assert.deepEqual(exportHubValue({ hubUrl: '', policy: "connect-src 'self'" }), { value: '', warning: null });
});

test('the policy in infra allows the export service the docs and phones name', () => {
	const connect = /"connect-src ([^"]*)"/.exec(read('infra/modules/web-stack/main.tf'));
	assert.ok(connect, 'the connect-src directive moved');
	assert.equal(policyAllowsFetch(`connect-src ${connect[1]}`, HUB), true);
	assert.ok(
		read('apps/job_worker/deployment.md').includes(`PUBLIC_LIVE_HUB_URL=${HUB}`),
		'the job worker docs no longer name the live hub',
	);
});

test('the web release sets the export service from the live hub, before it builds', () => {
	const wf = read('.github/workflows/release-web.yml');
	const step = wf.indexOf('node scripts/export_hub_env.mjs apps/web/.env');
	assert.ok(step > 0, 'release-web.yml no longer sets PUBLIC_EXPORT_HUB_URL');
	assert.ok(step > wf.indexOf('cat <<EOF > apps/web/.env'), 'the .env is written first');
	assert.ok(step < wf.indexOf('npm run build --workspace=apps/web'), 'the build reads it');
	const block = wf.slice(wf.lastIndexOf('- name:', step), step);
	assert.match(block, /PUBLIC_LIVE_HUB_URL: \$\{\{ secrets\.PUBLIC_LIVE_HUB_URL \}\}/);
});
