import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync, readdirSync } from 'node:fs';
import { dirname, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import { messages as ja } from './locales/ja';

// Japanese text takes full-width parentheses （…） and full-width ？ and ！
// (ja locale guide). A half-width "(" right after Japanese text is a slip:
// "受取額(純額)" on the payouts page, quoted the same way in its help guide.
// A statute citation keeps its ASCII paragraph marks ("GDPR 第9条(2)(a)",
// "第9条2項(a)"). So is an ASCII "?" or "!" after Japanese text: fifteen
// confirmations read "退出しますか?" beside a catalogue that says "？" (#1374).

const HERE = dirname(fileURLToPath(import.meta.url));
const ARB = resolve(HERE, '../../../../mobile_android/lib/l10n/app_ja.arb');
const GUIDES = resolve(HERE, '../help/translations/ja');

const HALF_WIDTH_AFTER_JA = /[ぁ-んァ-ヶ一-龥ー々](?:\((?![0-9a-z]{1,2}\))|[?!])/u;

function offenders(entries: [string, string][]): string[] {
	return entries.filter(([, v]) => HALF_WIDTH_AFTER_JA.test(v)).map(([k, v]) => `${k}: ${v}`);
}

test('ja web catalogue: no half-width parenthesis, ? or ! after Japanese text', () => {
	assert.deepEqual(offenders(Object.entries(ja as Record<string, string>)), []);
});

test('ja ARB: no half-width parenthesis, ? or ! after Japanese text', () => {
	const arb = JSON.parse(readFileSync(ARB, 'utf8')) as Record<string, unknown>;
	const strings = Object.entries(arb).filter((e): e is [string, string] => typeof e[1] === 'string');
	assert.deepEqual(offenders(strings), []);
});

test('ja help guides: no half-width parenthesis, ? or ! after Japanese text', () => {
	const lines = readdirSync(GUIDES)
		.filter((f) => f.endsWith('.ts'))
		.flatMap((f) => readFileSync(resolve(GUIDES, f), 'utf8').split('\n').map((l, i) => [`${f}:${i + 1}`, l] as [string, string]));
	assert.deepEqual(offenders(lines), []);
});

test('the guard catches the slip it exists for', () => {
	assert.equal(offenders([['x', '受取額(純額)']]).length, 1);
	assert.equal(offenders([['x', '受取額（純額）']]).length, 0);
	assert.equal(offenders([['x', 'GDPR 第9条(2)(a)']]).length, 0);
	assert.equal(offenders([['x', '退出しますか?']]).length, 1);
	assert.equal(offenders([['x', 'コピーしました!']]).length, 1);
	assert.equal(offenders([['x', '退出しますか？']]).length, 0);
	assert.equal(offenders([['x', 'Strava?']]).length, 0);
});

// A label and its value are joined by a full-width 「：」 with no space after
// it ("自己ベスト：{pb}", "例：5:30"), the separator `common.labelValue` uses
// (decisions § 2714). The catalogues had drifted to ASCII ": " in about 530
// strings beside 90 written the other way (decisions § 2719). A colon inside
// a time, a ratio or a format hint ("10:00", "9:16", "h:mm:ss", "時 : 分 : 秒")
// has no Japanese text or placeholder right before it, so it is not matched.
const ASCII_COLON_AFTER_JA = /[ぁ-んァ-ヶ一-龥ー々）」』]:|\*\*: |\}: |\}:$|\}:(?=[ぁ-んァ-ヶ一-龥ー々])/u;

function colonOffenders(entries: [string, string][]): string[] {
	return entries.filter(([, v]) => ASCII_COLON_AFTER_JA.test(v)).map(([k, v]) => `${k}: ${v}`);
}

test('ja web catalogue: a label takes the full-width colon', () => {
	assert.deepEqual(colonOffenders(Object.entries(ja as Record<string, string>)), []);
});

test('ja ARB: a label takes the full-width colon', () => {
	const arb = JSON.parse(readFileSync(ARB, 'utf8')) as Record<string, unknown>;
	const strings = Object.entries(arb).filter((e): e is [string, string] => typeof e[1] === 'string' && !e[0].startsWith('@'));
	assert.deepEqual(colonOffenders(strings), []);
});

test('ja help guides: a label takes the full-width colon', () => {
	const lines = readdirSync(GUIDES)
		.filter((f) => f.endsWith('.ts'))
		.flatMap((f) => readFileSync(resolve(GUIDES, f), 'utf8').split('\n').map((l, i) => [`${f}:${i + 1}`, l] as [string, string]));
	assert.deepEqual(colonOffenders(lines), []);
});

test('the colon guard catches the slip and leaves times and formats alone', () => {
	for (const bad of ['自己ベスト: {pb}', '例: 5:30', '例:5:30', '{dow}: {dist}', '{name}:スタートラインがありません。', '**返金なし**: 表示されます。', '（ベース: ', '次で設定してください:']) {
		assert.equal(colonOffenders([['x', bad]]).length, 1, bad);
	}
	for (const ok of ['自己ベスト：{pb}', '例：5:30', '{dow}：{dist}', '投稿 4:5', '時 : 分 : 秒', 'h:mm:ss（例：3:45:00）', '12月31日 22:00', 'complete: false', '{h}:{mm}']) {
		assert.equal(colonOffenders([['x', ok]]).length, 0, ok);
	}
});
