// The trophy grid's words come from the reader's catalogue, by badge id, for
// a recap built here and for one read back out of a published snapshot.
// Invocation: npx tsx --test src/lib/share/recap_badge_text.test.ts

import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

import { interpolate } from '../i18n/interpolate';
import { en } from '../i18n/locales/en';
import { messages as fr } from '../i18n/locales/fr';
import { messages as de } from '../i18n/locales/de';
import { messages as es } from '../i18n/locales/es';
import { messages as ja } from '../i18n/locales/ja';
import { messages as ptBR } from '../i18n/locales/pt-BR';
import { messages as ptPT } from '../i18n/locales/pt-PT';
import { SUPPORTED_LOCALES } from '../i18n/locale';
import type { MessageKey } from '../i18n/messages';
import { RECAP_BADGE_IDS } from '../runs/recap';
import { recapBadgeFromSnapshot, recapBadgesFromSnapshot, recapBadgeText, recapEarnedLine } from './recap_card_text';

const tEn = (key: MessageKey, params?: Record<string, string | number>) => interpolate(en[key], params, 'en');
const tFr = (key: MessageKey, params?: Record<string, string | number>) => interpolate(fr[key], params, 'fr');

test('every badge id has a label and a detail in English', () => {
	for (const id of RECAP_BADGE_IDS) {
		const { label, detail } = recapBadgeText({ id, icon: 'x', value: id === 'early' || id === 'night' ? '05:10' : 4 }, tEn, 'km');
		assert.ok(label.length > 0, id);
		assert.ok(detail.length > 0, id);
		assert.doesNotMatch(detail, /[{}]/, `${id} left a placeholder: ${detail}`);
		assert.doesNotMatch(label, /[{}]/, `${id} left a placeholder: ${label}`);
	}
});

test('a counted detail is a plural in the reader\'s language', () => {
	assert.equal(recapBadgeText({ id: 'pr-1', icon: 'trophy', value: 1 }, tEn, 'km').detail, '1 personal record');
	assert.equal(recapBadgeText({ id: 'pr-1', icon: 'trophy', value: 2 }, tEn, 'km').detail, '2 personal records');
	assert.equal(recapBadgeText({ id: 'streak-7', icon: 'x', value: 9 }, tFr, 'km').label, 'Série d\'une semaine');
	assert.equal(recapBadgeText({ id: 'night', icon: 'x', value: '22:15' }, tEn, 'km').detail, 'Out at 22:15');
});

test('a badge that names a distance names it in the reader\'s unit and number format', () => {
	assert.equal(recapBadgeText({ id: 'long-marathon', icon: 'x' }, tEn, 'km').detail, '42.2 km in one run');
	assert.equal(recapBadgeText({ id: 'long-marathon', icon: 'x' }, tEn, 'mi').detail, '26.2 mi in one run');
	assert.equal(recapBadgeText({ id: 'long-half', icon: 'x' }, tEn, 'mi').detail, '13.1 mi in one run');
	assert.equal(recapBadgeText({ id: 'long-ultra', icon: 'x' }, tEn, 'km').detail, '50 km+ in one run');
	assert.equal(recapBadgeText({ id: 'long-ultra', icon: 'x' }, tEn, 'mi').detail, '31.1 mi+ in one run');
	assert.equal(recapBadgeText({ id: 'dist-2000', icon: 'x' }, tEn, 'km', 'en').label, '2,000 km');
	assert.equal(recapBadgeText({ id: 'dist-2000', icon: 'x' }, tEn, 'mi', 'en').label, '1,243 mi');
	assert.equal(recapBadgeText({ id: 'dist-100', icon: 'x' }, tEn, 'mi', 'en').detail, '62 mi on the year');
	assert.equal(recapBadgeText({ id: 'elev-5000', icon: 'x' }, tEn, 'km', 'en').label, '5,000 m climbed');
	assert.equal(recapBadgeText({ id: 'elev-5000', icon: 'x' }, tEn, 'mi', 'en').label, '16,404 ft climbed');
	assert.equal(recapBadgeText({ id: 'long-marathon', icon: 'x' }, tFr, 'km', 'fr').detail, '42,2 km en une course');
	assert.equal(recapBadgeText({ id: 'dist-1000', icon: 'x' }, tFr, 'km', 'fr').label, 'Club des 1\u202f000 km');
});

test('no recap badge string hard-codes a distance unit in any locale', () => {
	const locales = { en, fr, de, es, ja, ptBR, ptPT } as Record<string, Record<string, string>>;
	for (const [loc, cat] of Object.entries(locales)) {
		for (const [key, value] of Object.entries(cat)) {
			if (!key.startsWith('recap.badge')) continue;
			assert.doesNotMatch(value, /\d\s?(km|mi)\b/, `${loc} ${key} hard-codes a distance: ${value}`);
		}
	}
});

test('a counted badge without its value shows the label alone', () => {
	assert.deepEqual(recapBadgeText({ id: 'months-6', icon: 'x' }, tEn, 'km'), { label: 'Half the year', detail: '' });
});

test('a snapshot badge keeps its value, and an old English one gives it back from the detail', () => {
	assert.deepEqual(recapBadgeFromSnapshot({ id: 'streak-14', icon: 'local_fire_department', value: 16 }), {
		id: 'streak-14',
		icon: 'local_fire_department',
		value: 16,
	});
	assert.deepEqual(
		recapBadgeFromSnapshot({ id: 'streak-14', icon: 'local_fire_department', label: 'Fortnight streak', detail: '16 days in a row' }),
		{ id: 'streak-14', icon: 'local_fire_department', value: 16 },
	);
	assert.deepEqual(
		recapBadgeFromSnapshot({ id: 'night', icon: 'bedtime', label: 'Night owl', detail: 'Out at 22:15' }),
		{ id: 'night', icon: 'bedtime', value: '22:15' },
	);
	assert.deepEqual(recapBadgeFromSnapshot({ id: 'dist-100', icon: 'route', label: 'Century', detail: '100 km on the year' }), {
		id: 'dist-100',
		icon: 'route',
	});
});

test('a snapshot badge this build does not know is dropped', () => {
	assert.equal(recapBadgeFromSnapshot({ id: 'dist-9000', icon: 'public' }), null);
	assert.equal(recapBadgeFromSnapshot(null), null);
	assert.equal(recapBadgeFromSnapshot('dist-100'), null);
});

test("an old month snapshot loses the trophies its year's counts earned, a new one keeps them", () => {
	const badges = ['runs-50', 'pr-5', 'photo-1'].map((id) => ({ id, icon: 'x', value: 5 }));
	const ids = (s: Parameters<typeof recapBadgesFromSnapshot>[0]) => recapBadgesFromSnapshot(s).map((b) => b.id);
	assert.deepEqual(ids({ month: 3, badges }), ['runs-50']);
	assert.deepEqual(ids({ month: 3, countsPeriod: 'month', badges }), ['runs-50', 'pr-5', 'photo-1']);
	assert.deepEqual(ids({ badges }), ['runs-50', 'pr-5', 'photo-1']);
	assert.deepEqual(ids({ month: 3, badges: 'none' }), []);
});

test('the trophy count names the month on a month recap and the year on a year one, as each language writes it', () => {
	const cats = { en, de, fr, es, 'pt-PT': ptPT, 'pt-BR': ptBR, ja } as Record<string, Record<MessageKey, string>>;
	const line = (loc: string, n: number, month?: number) =>
		recapEarnedLine(
			{ year: 2026, month, badges: Array.from({ length: n }, () => ({ id: 'early' as const, icon: 'x' })) },
			(key, params) => interpolate(cats[loc][key], params, loc),
			loc,
		);
	const expected: Record<string, [string, string, string]> = {
		en: ['1 earned in March 2026', '7 earned in March 2026', '7 earned in 2026'],
		de: ['1 im März 2026 erhalten', '7 im März 2026 erhalten', '7 in 2026 erhalten'],
		fr: ['1 gagné en mars 2026', '7 gagnés en mars 2026', '7 gagnés en 2026'],
		es: ['1 ganado en marzo de 2026', '7 ganados en marzo de 2026', '7 ganados en 2026'],
		'pt-PT': ['1 conquistado em março de 2026', '7 conquistados em março de 2026', '7 conquistados em 2026'],
		'pt-BR': ['1 conquistado em março de 2026', '7 conquistados em março de 2026', '7 conquistados em 2026'],
		ja: ['2026年3月に1個獲得', '2026年3月に7個獲得', '2026年に7個獲得'],
	};
	assert.deepEqual(Object.keys(expected).sort(), [...SUPPORTED_LOCALES].sort());
	for (const loc of SUPPORTED_LOCALES) {
		assert.deepEqual([line(loc, 1, 3), line(loc, 7, 3), line(loc, 7)], expected[loc], loc);
	}
});

test('the page and the video take the trophy count from the one line', () => {
	const read = (p: string) => readFileSync(new URL(p, import.meta.url), 'utf8');
	for (const file of ['../components/RecapView.svelte', './recap_slideshow.ts']) {
		assert.match(read(file), /recapEarnedLine\(recap, t, /, file);
		assert.doesNotMatch(read(file), /recap\.earnedIn/, file);
	}
});
