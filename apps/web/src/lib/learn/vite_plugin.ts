// Build-time reading estimate for every Learn guide. Registered in
// `vite.config.ts`; never imported by the app (it reads the guides with
// `node:fs`).
//
// Counting words needs the markdown source, and importing that into the app
// shipped all 63 guide files a second time, as text, to every /learn reader.
// So the count runs here, and the app imports `virtual:learn-reading-minutes`:
// one number per guide (decisions § 3395).

import { readdirSync, readFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import type { Plugin, ViteDevServer } from 'vite';
import { estimateReadingMinutes } from './guides_index.ts';

export const READING_MINUTES_ID = 'virtual:learn-reading-minutes';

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

export function learnReadingMinutes(options: { guidesDir: string }): Plugin {
	const { guidesDir } = options;
	return {
		name: 'learn-reading-minutes',
		resolveId(id) {
			return id === READING_MINUTES_ID ? `\0${id}` : null;
		},
		// `addWatchFile` covers the guides there are; one added or removed while
		// the dev server runs is a new list.
		configureServer(server: ViteDevServer) {
			const listChanged = (file: string) => {
				if (dirname(file) !== guidesDir) return;
				const module = server.moduleGraph.getModuleById(`\0${READING_MINUTES_ID}`);
				if (module) server.moduleGraph.invalidateModule(module);
			};
			server.watcher.on('add', listChanged);
			server.watcher.on('unlink', listChanged);
		},
		load(id) {
			if (id !== `\0${READING_MINUTES_ID}`) return null;
			for (const file of englishGuideFiles(guidesDir)) this.addWatchFile(join(guidesDir, file));
			return `export default ${JSON.stringify(readingMinutesBySlug(guidesDir))};\n`;
		},
	};
}
