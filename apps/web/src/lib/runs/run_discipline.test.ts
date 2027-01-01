import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { en } from '../i18n/locales/en';
import { type Discipline, disciplineKey, runDiscipline } from './run_discipline';

const { cases } = JSON.parse(
	readFileSync(new URL('../../../../../fixtures/run_discipline_cases.json', import.meta.url), 'utf-8'),
) as { cases: [unknown, string | null][] };

test('every stored sub_sport has the shared answer, and an unknown one has none', () => {
	for (const [stored, expected] of cases) {
		assert.equal(runDiscipline(stored), expected, JSON.stringify(stored));
	}
	assert.equal(runDiscipline(undefined), null);
});

test('every word has a catalogue entry, and no entry is left without one', () => {
	const keys = new Set(
		cases.flatMap(([, word]) => (word === null ? [] : [disciplineKey(word as Discipline)])),
	);
	for (const key of keys) assert.ok(key in en, key);
	const named = Object.keys(en).filter((k) => k.startsWith('discipline.'));
	assert.deepEqual([...keys].filter((k) => k.startsWith('discipline.')).sort(), named.sort());
});

test('a run page reads the word, never the stored code', () => {
	const page = readFileSync(new URL('../../routes/runs/[id]/+page.svelte', import.meta.url), 'utf-8');
	assert.equal(page.match(/METADATA_KEYS\.sub_sport/g)?.length, 1);
	assert.match(page, /runDiscipline\([^;]*METADATA_KEYS\.sub_sport/);
});
