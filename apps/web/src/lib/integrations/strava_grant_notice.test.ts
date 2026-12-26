import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { dirname, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const HERE = dirname(fileURLToPath(import.meta.url));
const read = (path: string) => readFileSync(resolve(HERE, path), 'utf8');

test('the "may still be listed" dialog opens only for the account that disconnected', () => {
	const store = read('strava_grant_notice.svelte.ts');
	assert.match(store, /get open\(\)[^{]*\{\s*return this\.#owner !== null && this\.#owner === auth\.user\?\.id;/);
});

test('the account is read before the disconnect is asked, not after it answers', () => {
	const page = read('../../routes/settings/integrations/+page.svelte');
	const owner = page.indexOf('const ownerId = auth.user?.id');
	const asked = page.indexOf('await disconnectIntegration(');
	assert.ok(owner > 0 && asked > owner);
	assert.match(page.slice(asked), /stravaGrantNotice\.show\(ownerId, /);
});

test('the root layout draws the dialog, so leaving the page does not close it', () => {
	assert.match(read('../../routes/+layout.svelte'), /stravaGrantNotice\.dialog/);
});

test('closing the dialog either way clears the stored notice while the account is still the open one', () => {
	const dialog = read('../components/StravaGrantDialog.svelte');
	assert.match(dialog, /function close\(\) \{\s*void clearStravaRevokeUnconfirmed\(\);\s*stravaGrantNotice\.dismiss\(\);/);
	assert.match(dialog, /oncancel=\{close\}/);
	assert.match(dialog, /onconfirm=\{\(\) => \{[^}]*\bclose\(\);/);
	assert.equal(dialog.split('stravaGrantNotice.dismiss()').length - 1, 1);
});

test('the stored notice is read after a connect has settled it, for the account it was read for', () => {
	const page = read('../../routes/settings/integrations/+page.svelte');
	const connected = page.indexOf('await completeStravaOAuth(');
	const told = page.indexOf('void tellUnconfirmedRevoke();');
	assert.ok(connected > 0 && told > connected);
	assert.match(
		page,
		/const ownerId = auth\.user\?\.id \?\? null;\s*if \(await fetchStravaRevokeUnconfirmed\(\)\) stravaGrantNotice\.show\(ownerId, /,
	);
});
