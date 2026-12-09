import { test } from 'node:test';
import assert from 'node:assert/strict';
import {
	SITE_DESCRIPTION,
	buildOrganizationJsonLd,
	buildMobileApplicationJsonLd,
	buildWebSiteJsonLd,
} from './site_meta';
import { PLATFORMS } from '../marketing/platforms';

// ---------------- buildOrganizationJsonLd ----------------

test('buildOrganizationJsonLd — Organization node with absolute url + logo', () => {
	const parsed = JSON.parse(buildOrganizationJsonLd('https://threkir.com'));
	assert.equal(parsed['@context'], 'https://schema.org');
	assert.equal(parsed['@type'], 'Organization');
	assert.equal(parsed.name, 'Threkir');
	assert.equal(parsed.url, 'https://threkir.com/');
	assert.match(parsed.logo, /^https:\/\/threkir\.com\/icon-512\.png\?v=[0-9a-f]{10}$/);
	assert.equal(parsed.description, SITE_DESCRIPTION);
});

test('buildOrganizationJsonLd — trailing slash on base is normalised (single slash)', () => {
	const parsed = JSON.parse(buildOrganizationJsonLd('https://threkir.com/'));
	assert.equal(parsed.url, 'https://threkir.com/');
	assert.match(parsed.logo, /^https:\/\/threkir\.com\/icon-512\.png\?v=[0-9a-f]{10}$/);
});

test('buildOrganizationJsonLd — null base yields root-relative urls', () => {
	const parsed = JSON.parse(buildOrganizationJsonLd(null));
	assert.equal(parsed.url, '/');
	assert.match(parsed.logo, /^\/icon-512\.png\?v=[0-9a-f]{10}$/);
});

test('buildOrganizationJsonLd — carries no sameAs (omitted until real profiles exist)', () => {
	const parsed = JSON.parse(buildOrganizationJsonLd('https://threkir.com'));
	assert.equal('sameAs' in parsed, false);
});

// ---------------- buildWebSiteJsonLd ----------------

test('buildWebSiteJsonLd — WebSite node with name + url + description', () => {
	const parsed = JSON.parse(buildWebSiteJsonLd('https://threkir.com'));
	assert.equal(parsed['@type'], 'WebSite');
	assert.equal(parsed.name, 'Threkir');
	assert.equal(parsed.url, 'https://threkir.com/');
	assert.equal(parsed.description, SITE_DESCRIPTION);
});

test('buildWebSiteJsonLd — no SearchAction (no public search endpoint to target)', () => {
	const parsed = JSON.parse(buildWebSiteJsonLd('https://threkir.com'));
	assert.equal('potentialAction' in parsed, false);
});

// ---------------- buildMobileApplicationJsonLd ----------------

test('buildMobileApplicationJsonLd — one node per live store listing in the registry', () => {
	const nodes = buildMobileApplicationJsonLd(PLATFORMS).map((n) => JSON.parse(n));
	const listings = new Set(PLATFORMS.filter((p) => p.status === 'live' && p.storeUrl).map((p) => p.storeUrl));
	assert.equal(nodes.length, listings.size);
	assert.deepEqual(new Set(nodes.map((n) => n.url)), listings);
	for (const n of nodes) {
		assert.equal(n['@context'], 'https://schema.org');
		assert.equal(n['@type'], 'MobileApplication');
		assert.equal(n.name, 'Threkir');
		assert.equal(n.applicationCategory, 'HealthApplication');
		assert.equal(n.downloadUrl, n.url);
		assert.equal(n.installUrl, n.url);
		assert.deepEqual(n.offers, { '@type': 'Offer', price: '0', priceCurrency: 'USD' });
	}
});

test('buildMobileApplicationJsonLd — a shared listing names every OS it serves once', () => {
	const nodes = buildMobileApplicationJsonLd([
		{ name: 'Web', status: 'live' },
		{ name: 'Android', status: 'live', storeUrl: 'https://play.example/app' },
		{ name: 'iOS', status: 'live', storeUrl: 'https://apps.example/app' },
		{ name: 'Apple Watch', status: 'live', storeUrl: 'https://apps.example/app' },
	]).map((n) => JSON.parse(n));
	assert.deepEqual(
		nodes.map((n) => [n.url, n.operatingSystem]),
		[
			['https://play.example/app', 'Android'],
			['https://apps.example/app', 'iOS, watchOS'],
		],
	);
});

test('buildMobileApplicationJsonLd — a platform in testing, or with no listing, is left out', () => {
	assert.deepEqual(
		buildMobileApplicationJsonLd([
			{ name: 'Wear OS', status: 'testing', storeUrl: 'https://play.example/app' },
			{ name: 'Android', status: 'live' },
		]),
		[],
	);
});

test('buildMobileApplicationJsonLd — claims no rating, review count or download count', () => {
	for (const raw of buildMobileApplicationJsonLd(PLATFORMS)) {
		const n = JSON.parse(raw);
		for (const key of ['aggregateRating', 'review', 'interactionStatistic', 'downloads']) {
			assert.equal(key in n, false, key);
		}
	}
});

// ---------------- escaping ----------------

test('JSON-LD payloads escape the script-terminating characters', () => {
	// Every builder must serialise through serialiseJsonLd so a `</script>` can never
	// terminate the injected element early. The base is templated, not
	// user input, but the escape is defence-in-depth + keeps the payload
	// valid when dropped into HTML verbatim.
	const raw = buildOrganizationJsonLd('https://threkir.com');
	assert.equal(raw.includes('<'), false);
	assert.equal(raw.includes('>'), false);
	// The escaped form must still parse back to valid JSON.
	assert.doesNotThrow(() => JSON.parse(raw));
});
