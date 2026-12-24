import { copyFileSync, existsSync, mkdirSync, readdirSync, statSync } from 'node:fs';
import { basename, join, resolve } from 'node:path';
import { pathToFileURL } from 'node:url';

import { FORM_PARTS, FORM_SCHEMES, formBaselineName } from '../fixtures/form-parts.ts';

/**
 * Copies the form part images a CI run drew into the committed baselines.
 *
 * `cross-cutting/form-parts.spec.ts` fails when a baseline is missing or
 * different, and the failing shard uploads its `test-results`, which holds
 * each part as `<part>-<scheme>-actual.png`. This reads a downloaded copy of
 * that artifact, so every baseline comes from the runner that compares it.
 *
 * Run from apps/web: `pnpm adopt:form-baselines <downloaded artifact dir>`.
 * docs/testing/testing.md § Form part image baselines.
 */

export const FORM_BASELINE_DIR = resolve(
	import.meta.dirname,
	'..',
	'cross-cutting',
	'form-parts.spec.ts-snapshots'
);

export const formBaselineNames = (): string[] =>
	FORM_PARTS.flatMap((part) => FORM_SCHEMES.map((scheme) => formBaselineName(part, scheme)));

function walk(dir: string): string[] {
	return readdirSync(dir).flatMap((entry) => {
		const path = join(dir, entry);
		return statSync(path).isDirectory() ? walk(path) : [path];
	});
}

export interface Adoption {
	adopted: string[];
	notInArtifact: string[];
}

export function adoptFormBaselines(artifactDir: string, baselineDir = FORM_BASELINE_DIR): Adoption {
	if (!existsSync(artifactDir)) throw new Error(`No such directory: ${artifactDir}`);
	const drawn = new Map<string, { path: string; attempt: number }>();
	for (const path of walk(artifactDir)) {
		const attempt = Number(/-retry(\d+)[\\/][^\\/]+$/.exec(path)?.[1] ?? 0);
		const seen = drawn.get(basename(path));
		if (!seen || attempt >= seen.attempt) drawn.set(basename(path), { path, attempt });
	}

	const adopted: string[] = [];
	const notInArtifact: string[] = [];
	for (const name of formBaselineNames()) {
		const actual = drawn.get(name.replace(/\.png$/, '-actual.png'));
		if (!actual) {
			notInArtifact.push(name);
			continue;
		}
		mkdirSync(baselineDir, { recursive: true });
		copyFileSync(actual.path, join(baselineDir, name));
		adopted.push(name);
	}
	return { adopted, notInArtifact };
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
	const artifactDir = process.argv[2];
	if (!artifactDir) {
		console.error('Usage: pnpm adopt:form-baselines <downloaded playwright-report artifact dir>');
		process.exit(2);
	}
	const { adopted, notInArtifact } = adoptFormBaselines(resolve(artifactDir));
	for (const name of adopted) console.log(`adopted   ${name}`);
	for (const name of notInArtifact) console.log(`unchanged ${name} (the run did not redraw it)`);
	if (adopted.length === 0) {
		console.error(
			`No form part image found under ${artifactDir}. It must be the playwright-report artifact ` +
				'of the e2e-web shard that failed cross-cutting/form-parts.spec.ts.'
		);
		process.exit(1);
	}
	console.log(`Review the images in ${FORM_BASELINE_DIR}, then commit them.`);
}
