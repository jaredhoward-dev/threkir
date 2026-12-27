// Two build-time modules over the Learn guides. Registered in
// `vite.config.ts`; never imported by the app (it reads the guides with
// `node:fs`).
//
// Counting words needs the markdown source, and importing that into the app
// shipped all 63 guide files a second time, as text, to every /learn reader.
// So the count runs here, and the app imports `virtual:learn-reading-minutes`:
// one number per guide (decisions § 3395).
//
// The bodies are `virtual:learn-guide-bodies`, a table of one loader per
// language, and `virtual:learn-guide-bodies/<locale>`, every guide's compiled
// body in that language. One chunk per language rather than per file: a reader
// opens guides in one language, and 63 chunks of 2 KB each cost more in
// headers and lost compression than the text they would save (§ 3411).

import { readdirSync, readFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import type { Plugin, ViteDevServer } from 'vite';
import { DEFAULT_LOCALE, estimateReadingMinutes } from './guides_index.ts';

export const READING_MINUTES_ID = 'virtual:learn-reading-minutes';
export const BODIES_ID = 'virtual:learn-guide-bodies';

/// The English files only: a localized file is a translation of the same
/// guide, and its word count differs by language, not by how much there is to
/// read. `<slug>.<locale>.md` is a translation, `<slug>.md` the English guide.
export function englishGuideFiles(guidesDir: string): string[] {
	return readdirSync(guidesDir)
		.filter((file) => /^[^.]+\.md$/.test(file))
		.sort();
}

export function readingMinutesBySlug(guidesDir: string): Record<string, number> {
	return Object.fromEntries(
		englishGuideFiles(guidesDir).map((file) => [
			file.slice(0, -'.md'.length),
			estimateReadingMinutes(readFileSync(join(guidesDir, file), 'utf8')),
		]),
	);
}

/// Every guide file by locale, then by slug: `<slug>.md` is English,
/// `<slug>.<locale>.md` a translation. A locale outside this set of characters
/// would break out of the generated string, so it fails the build.
export function guideFilesByLocale(guidesDir: string): Map<string, Map<string, string>> {
	const byLocale = new Map<string, Map<string, string>>();
	for (const file of readdirSync(guidesDir).sort()) {
		if (!file.endsWith('.md')) continue;
		const match = /^([a-z0-9-]+)(?:\.([A-Za-z-]+))?\.md$/.exec(file);
		if (!match) throw new Error(`${file} is not <slug>.md or <slug>.<locale>.md`);
		const [, slug, locale = DEFAULT_LOCALE] = match;
		if (!byLocale.has(locale)) byLocale.set(locale, new Map());
		byLocale.get(locale)!.set(slug, file);
	}
	return byLocale;
}

export function bodyLoadersModule(guidesDir: string): string {
	// Quoted as they are: `guideFilesByLocale` let through letters and hyphens only.
	const lines = [...guideFilesByLocale(guidesDir).keys()].map(
		(locale) => `\t"${locale}": () => import("${BODIES_ID}/${locale}").then((m) => m.default),`,
	);
	return `export default {\n${lines.join('\n')}\n};\n`;
}

export function bodiesModule(guidesDir: string, locale: string): string | null {
	const files = guideFilesByLocale(guidesDir).get(locale);
	if (!files) return null;
	const entries = [...files];
	const imports = entries.map(([, file], i) => `import g${i} from ${JSON.stringify(join(guidesDir, file))};`);
	const members = entries.map(([slug], i) => `\t${JSON.stringify(slug)}: g${i},`);
	return `${imports.join('\n')}\nexport default {\n${members.join('\n')}\n};\n`;
}

export function learnGuides(options: { guidesDir: string }): Plugin {
	const { guidesDir } = options;
	return {
		name: 'learn-guides',
		resolveId(id) {
			return id === READING_MINUTES_ID || id === BODIES_ID || id.startsWith(`${BODIES_ID}/`) ? `\0${id}` : null;
		},
		// `addWatchFile` covers the guides there are; one added or removed while
		// the dev server runs is a new list.
		configureServer(server: ViteDevServer) {
			const listChanged = (file: string) => {
				if (dirname(file) !== guidesDir) return;
				const locales = [...guideFilesByLocale(guidesDir).keys()];
				for (const id of [READING_MINUTES_ID, BODIES_ID, ...locales.map((l) => `${BODIES_ID}/${l}`)]) {
					const module = server.moduleGraph.getModuleById(`\0${id}`);
					if (module) server.moduleGraph.invalidateModule(module);
				}
			};
			server.watcher.on('add', listChanged);
			server.watcher.on('unlink', listChanged);
		},
		load(id) {
			if (id === `\0${READING_MINUTES_ID}`) {
				for (const file of englishGuideFiles(guidesDir)) this.addWatchFile(join(guidesDir, file));
				return `export default ${JSON.stringify(readingMinutesBySlug(guidesDir))};\n`;
			}
			if (id === `\0${BODIES_ID}`) return bodyLoadersModule(guidesDir);
			if (id.startsWith(`\0${BODIES_ID}/`)) return bodiesModule(guidesDir, id.slice(BODIES_ID.length + 2));
			return null;
		},
	};
}
