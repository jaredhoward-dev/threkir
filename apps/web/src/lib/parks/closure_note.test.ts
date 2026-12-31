// Invocation: npx tsx --test src/lib/parks/closure_note.test.ts

import { test } from 'node:test';
import { strict as assert } from 'node:assert';
import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';

import { readClosureNote, type ClosureSource } from './closure_note.ts';

interface Case {
	name: string;
	note: string | null;
	text: string;
	source: ClosureSource | null;
}

const { cases } = JSON.parse(
	readFileSync(fileURLToPath(new URL('../../../../../fixtures/closure_note_cases.json', import.meta.url)), 'utf8'),
) as { cases: Case[] };

for (const c of cases) {
	test(`readClosureNote: ${c.name}`, () => {
		assert.deepEqual(readClosureNote(c.note), { text: c.text, source: c.source });
	});
}

test('the form read here is the form close_park_courses_for_alerts writes', () => {
	const sql = readFileSync(
		fileURLToPath(
			new URL('../../../../backend/supabase/migrations/20280526100000_park_course_alert_close.sql', import.meta.url),
		),
		'utf8',
	);
	assert.ok(sql.includes("|| ' as closed. Source: National Park Service, ';"));
	assert.ok(sql.includes("v_note := v_lead || coalesce(v_row.url, v_page);"));
});

test('/admin/reports reads the source out of the course note and out of each history note', () => {
	const page = readFileSync(
		fileURLToPath(new URL('../../routes/admin/reports/+page.svelte', import.meta.url)),
		'utf8',
	);
	const panel = page.slice(
		page.indexOf('data-testid="admin-course-panel"'),
		page.indexOf('data-testid="admin-dispute-panel"'),
	);
	assert.match(panel, /readClosureNote\(course\.status_note\)/);
	assert.match(panel, /readClosureNote\(h\.note\)/);
	assert.equal(panel.match(/<ClosureSourceLink /g)?.length, 2);
	assert.doesNotMatch(panel, /courseStatusLine\([^\n]*course\.status_note/);
	assert.doesNotMatch(panel, /\{h\.note\}/);
});

test('/admin/park-alerts/activity reads the source out of the note, and links it only when the row links no alert', () => {
	const page = readFileSync(
		fileURLToPath(new URL('../../routes/admin/park-alerts/activity/+page.svelte', import.meta.url)),
		'utf8',
	);
	assert.match(page, /\{const note = \$derived\(readClosureNote\(row\.note\)\)\}/);
	assert.match(page, /\{const noteSource = \$derived\(row\.url \? null : note\.source\)\}/);
	assert.match(page, /<ClosureSourceLink source=\{noteSource\} \/>/);
	assert.doesNotMatch(page, /\{row\.note\}/);
});
