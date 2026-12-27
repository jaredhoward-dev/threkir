// The small link index against the full one it stands in for: a "How this
// works" link must lead where the whole index would have sent it.
//   npx tsx --test src/lib/help/links.test.ts
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { DEFAULT_LOCALE, SUPPORTED_LOCALES } from '../i18n/locale';
import { createHelpIndex } from './catalogue';
import { createLinkIndex, withFetchedTitles } from './links';
import { mergeFetchedGuides } from './translate';
import type { Guide, GuideLink, LocalizedGuide } from './types';

const here = dirname(fileURLToPath(import.meta.url));
const REPO = join(here, '../../../../..');
const STATIC = join(here, '../../../static/help-guides');
const read = (path: string): unknown => JSON.parse(readFileSync(path, 'utf8'));

const guides = read(join(REPO, 'apps/mobile_android/assets/help/guides.en.json')) as LocalizedGuide[];
const english = (read(join(here, 'links.en.json')) as Omit<GuideLink, 'lang'>[]).map((l) => ({ ...l, lang: DEFAULT_LOCALE }));
const routes = [...new Set(guides.flatMap((g) => g.routes ?? []))];

for (const locale of SUPPORTED_LOCALES) {
	test(`${locale}: every route and every guide id gives the full index's guides, titles and order`, () => {
		const isEnglish = locale === DEFAULT_LOCALE;
		const full = createHelpIndex<Guide & { lang: string }>(
			isEnglish ? guides : mergeFetchedGuides(guides, read(join(STATIC, `guides.${locale}.json`)), locale),
			locale,
		);
		const links = createLinkIndex(
			isEnglish ? english : withFetchedTitles(english, read(join(STATIC, `links.${locale}.json`)), locale),
			locale,
		);
		const shown = (g: { id: string; title: string; lang: string } | undefined) => g && [g.id, g.title, g.lang];
		assert.ok(routes.length > 10);
		for (const route of routes) {
			assert.deepEqual(links.linksForRoute(route).map(shown), full.guidesForRoute(route).map(shown), route);
		}
		for (const { id } of guides) assert.deepEqual(shown(links.linkFor(id)), shown(full.guideFor(id)), id);
		assert.deepEqual(links.linksForRoute('/no-such-route'), []);
		assert.equal(links.linkFor('no-such-guide'), undefined);
	});
}

test('a titles file that is not one leaves every title English and marked so', () => {
	for (const raw of [null, 'x', [], {}, { [english[0].id]: 3 }, { [english[0].id]: ' ' }]) {
		assert.deepEqual(withFetchedTitles(english, raw, 'de'), english);
	}
});

test('the link index carries no guide text', () => {
	const keys = new Set(english.flatMap((l) => Object.keys(l)));
	assert.deepEqual([...keys].sort(), ['category', 'id', 'kind', 'lang', 'routes', 'title']);
});
