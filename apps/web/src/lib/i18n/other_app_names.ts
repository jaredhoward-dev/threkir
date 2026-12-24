// The scanner behind `other_app_names_guard.test.ts`: finds another company's
// name in catalogue values and in the text a source file hands a reader, and
// checks each against the allowed places (`other_app_names_allowed.ts`).
// The rule is in docs/architecture/conventions.md § Other companies' names.

import { readdirSync, readFileSync } from 'node:fs';
import { join, relative } from 'node:path';

import { stripComments } from '../core/strip_comments';

export const REASONS = [
	'connect',
	'import',
	'send_files',
	'filter_by_source',
	'repair',
	'device_health_app',
	'legal',
] as const;
export type Reason = (typeof REASONS)[number];

export interface Brand {
	name: string;
	/** Catalogue values: any case, any script, attached to its neighbours or not. */
	inText: RegExp;
	/** Source literals: the display form only, so `'strava'` the enum value is not a mention. */
	inSource: RegExp;
}

function brand(name: string, text: string, extra: string[] = []): Brand {
	const latin = `(?<![A-Za-z])(?:${text})(?![a-z])`;
	return {
		name,
		inText: new RegExp([latin, ...extra].join('|'), 'i'),
		inSource: new RegExp(`(?<![A-Za-z])(?:${name.replace(/ /g, '\\s+')})(?![a-z])`),
	};
}

/** A word that is also ordinary vocabulary somewhere: matched as a capitalised name only. */
function properNoun(name: string): Brand {
	const re = new RegExp(`(?<![A-Za-z])${name}(?![a-z])`);
	return { name, inText: re, inSource: re };
}

// Fitness and mapping apps, services and devices of other companies. Not here,
// on purpose: parkrun (an event a runner took part in, not an app), the
// platforms this app itself ships on (Apple Watch, Wear OS, Android, iPhone),
// and suppliers named for payment, attribution or an assistant (Stripe,
// OpenStreetMap, MapTiler, Open Food Facts, Anthropic).
export const BRANDS: Brand[] = [
	brand('Strava', 'strava', ['ストラバ']),
	brand('Garmin', 'garmin', ['ガーミン']),
	brand('Komoot', 'komoot', ['コムート']),
	brand('Google Maps', 'google\\s*maps', ['google\\s*マップ', 'グーグル\\s*マップ']),
	brand('Google Earth', 'google\\s*earth', ['google\\s*アース', 'グーグル\\s*アース']),
	brand('Apple Maps', 'apple\\s*maps|apple\\s*plans|plans\\s*d\\Wapple|apple\\s*karten|mapas\\s*d[ae]\\s*apple', [
		'apple\\s*マップ',
	]),
	brand('Waze', 'waze'),
	brand('HealthKit', 'health\\s*kit', ['ヘルスキット']),
	brand(
		'Apple Health',
		'apple\\s*health(?!\\s*kit)|apple\\s*sant[ée]|apple\\s*salud|apple\\s*sa[úu]de|salud\\s*de\\s*apple|sa[úu]de\\s*da\\s*apple|sant[ée]\\s*d\\Wapple',
		['ヘルスケア'],
	),
	brand('Health Connect', 'health\\s*connect|sant[ée]\\s*connect|salud\\s*conectada|conex[ãa]o\\s*sa[úu]de', ['ヘルスコネクト']),
	brand('Google Fit', 'google\\s*fit'),
	brand('Samsung Health', 'samsung\\s*health'),
	brand('Fitbit', 'fitbit'),
	brand('Suunto', 'suunto'),
	properNoun('Polar'),
	properNoun('Coros'),
	brand('COROS', 'COROS'),
	brand('Wahoo', 'wahoo'),
	brand('Nike Run Club', 'nike'),
	brand('Runkeeper', 'runkeeper'),
	brand('MapMyRun', 'mapmyrun|map\\s*my\\s*run'),
	brand('TrainingPeaks', 'training\\s*peaks'),
	brand('Zwift', 'zwift'),
	brand('Peloton', 'peloton'),
	brand('AllTrails', 'alltrails'),
	brand('Runna', 'runna'),
	brand('Oura', 'oura'),
	brand('Whoop', 'whoop'),
	brand('MyFitnessPal', 'myfitnesspal'),
	brand('RunSignUp', 'runsignup'),
	brand('UltraSignup', 'ultrasignup'),
];

/** Apple asks for "Apple Health" in anything a person reads; no place is allowed to say this. */
export const NEVER = 'HealthKit';

/** Only these may be named under `device_health_app`. */
export const DEVICE_HEALTH_APPS = ['Apple Health', 'Health Connect'];

export function brandsIn(text: string, form: 'inText' | 'inSource' = 'inText'): string[] {
	return BRANDS.filter((b) => b[form].test(text)).map((b) => b.name);
}

export interface AllowedKey {
	/** An exact key, or a prefix when it ends in `*`. */
	key: string;
	reason: Reason;
}
export interface AllowedFile {
	/** Path from `apps/web`; a `*` stands for one folder or file name. */
	file: string;
	reason: Reason;
}

export type Catalogues = Record<string, Record<string, string>>;

export interface Finding {
	where: string;
	locales: string[];
	brands: string[];
	problem: 'not_allowed' | 'healthkit' | 'wrong_reason' | 'stale';
}

function matches(entry: AllowedKey, key: string): boolean {
	return entry.key.endsWith('*') ? key.startsWith(entry.key.slice(0, -1)) : entry.key === key;
}

export function checkCatalogues(catalogues: Catalogues, allowed: AllowedKey[]): Finding[] {
	const byKey = new Map<string, Map<string, string[]>>();
	for (const [locale, dict] of Object.entries(catalogues)) {
		for (const [key, value] of Object.entries(dict)) {
			const found = brandsIn(value);
			if (found.length === 0) continue;
			if (!byKey.has(key)) byKey.set(key, new Map());
			byKey.get(key)!.set(locale, found);
		}
	}

	const out: Finding[] = [];
	for (const [key, perLocale] of byKey) {
		const entry = allowed.find((a) => matches(a, key));
		const pick = (test: (b: string) => boolean): Finding | null => {
			const locales = [...perLocale].filter(([, bs]) => bs.some(test)).map(([l]) => l);
			if (locales.length === 0) return null;
			const brands = [...new Set([...perLocale.values()].flat().filter(test))];
			return { where: key, locales, brands, problem: 'not_allowed' };
		};
		const never = pick((b) => b === NEVER);
		if (never) out.push({ ...never, problem: 'healthkit' });
		const rest = pick((b) => b !== NEVER);
		if (!rest) continue;
		if (!entry) out.push(rest);
		else if (entry.reason === 'device_health_app') {
			const wrong = pick((b) => b !== NEVER && !DEVICE_HEALTH_APPS.includes(b));
			if (wrong) out.push({ ...wrong, problem: 'wrong_reason' });
		}
	}

	for (const entry of allowed) {
		const used = [...byKey.keys()].some((key) => matches(entry, key));
		if (!used) out.push({ where: entry.key, locales: [], brands: [], problem: 'stale' });
	}
	return out;
}

const KEY_LIKE = /^[\w-]+(?:\.[\w-]+)+$/;
const URL = /(?:https?:\/\/|www\.)[^\s'"`)]+|[\w.-]+\.(?:com|org|net|io|app)\b[^\s'"`)]*/g;
const IMPORT_LINE = /^\s*(?:import|export)\b[^\n]*\bfrom\b[^\n]*$|\bimport\s*\([^)]*\)/gm;

/**
 * The text a source file can put in front of a reader: string literals, and
 * in a `.svelte` file the text between tags. Comments, import paths, URLs and
 * dotted catalogue keys are dropped.
 */
export function readerText(source: string, svelte: boolean): string[] {
	let text = stripComments(source).replace(/<!--[\s\S]*?-->/g, ' ');
	text = text.replace(IMPORT_LINE, ' ');
	const out: string[] = [];
	const literal = /(['"`])((?:(?!\1)[^\\\n]|\\.)*)\1/g;
	let m: RegExpExecArray | null;
	while ((m = literal.exec(text))) out.push(m[2]);
	if (svelte) {
		const markup = text.replace(/<(script|style)\b[\s\S]*?<\/\1>/g, ' ');
		const node = />([^<>{}]+)</g;
		while ((m = node.exec(markup))) out.push(m[1]);
	}
	return out
		.map((s) => s.replace(URL, ' ').trim())
		.filter((s) => s.length > 0 && !KEY_LIKE.test(s));
}

export function sourceBrands(source: string, svelte: boolean): string[] {
	const found = new Set<string>();
	for (const piece of readerText(source, svelte)) {
		for (const b of brandsIn(piece, 'inSource')) found.add(b);
	}
	return [...found];
}

function fileMatches(entry: AllowedFile, file: string): boolean {
	const pattern = entry.file.split('*').map((part) => part.replace(/[.+?^${}()|[\]\\]/g, '\\$&'));
	return new RegExp(`^${pattern.join('[^/]+')}$`).test(file);
}

export function checkSources(files: Record<string, string>, allowed: AllowedFile[]): Finding[] {
	const out: Finding[] = [];
	const seen = new Set<string>();
	for (const [file, source] of Object.entries(files)) {
		const brands = sourceBrands(source, file.endsWith('.svelte'));
		if (brands.length === 0) continue;
		seen.add(file);
		if (brands.includes(NEVER)) {
			out.push({ where: file, locales: [], brands: [NEVER], problem: 'healthkit' });
		}
		const rest = brands.filter((b) => b !== NEVER);
		if (rest.length === 0) continue;
		const entry = allowed.find((a) => fileMatches(a, file));
		if (!entry) out.push({ where: file, locales: [], brands: rest, problem: 'not_allowed' });
		else if (entry.reason === 'device_health_app') {
			const wrong = rest.filter((b) => !DEVICE_HEALTH_APPS.includes(b));
			if (wrong.length > 0) {
				out.push({ where: file, locales: [], brands: wrong, problem: 'wrong_reason' });
			}
		}
	}
	for (const entry of allowed) {
		if (![...seen].some((file) => fileMatches(entry, file))) {
			out.push({ where: entry.file, locales: [], brands: [], problem: 'stale' });
		}
	}
	return out;
}

const SCANNED = /\.(?:svelte|ts|js|md|svx)$/;
const NOT_SCANNED =
	/\.test\.ts$|\.d\.ts$|database\.types\.ts$|[\\/]i18n[\\/]locales[\\/]|[\\/]i18n[\\/]other_app_names/;

/** Every scanned file under `apps/web/src/{routes,lib}`, keyed by its path from `apps/web`. */
export function readSources(webRoot: string): Record<string, string> {
	const out: Record<string, string> = {};
	const walk = (dir: string) => {
		for (const entry of readdirSync(dir, { withFileTypes: true })) {
			const path = join(dir, entry.name);
			if (entry.isDirectory()) walk(path);
			else if (SCANNED.test(entry.name) && !NOT_SCANNED.test(path)) {
				out[relative(webRoot, path).replace(/\\/g, '/')] = readFileSync(path, 'utf-8');
			}
		}
	};
	walk(join(webRoot, 'src', 'routes'));
	walk(join(webRoot, 'src', 'lib'));
	return out;
}

export function describe(f: Finding): string {
	const brands = f.brands.join(', ');
	const locales = f.locales.length > 0 ? ` [${f.locales.join(', ')}]` : '';
	if (f.problem === 'stale') return `${f.where}: allowed, but names no other company any more`;
	if (f.problem === 'healthkit') return `${f.where}${locales}: says HealthKit`;
	if (f.problem === 'wrong_reason') {
		return `${f.where}${locales}: names ${brands} under device_health_app`;
	}
	return `${f.where}${locales}: names ${brands}`;
}
