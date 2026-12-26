// Invocation: npx tsx --test src/lib/parks/closure_note.test.ts

import { test } from 'node:test';
import { strict as assert } from 'node:assert';
import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';

import { readClosureNote } from './closure_note.ts';

const LEAD = 'Closed: the National Park Service lists the Limberlost Trail as closed.';
const PAGE = 'https://www.nps.gov/shen/planyourvisit/conditions.htm';

test('the sweep\'s note gives its sentence and its source apart', () => {
	assert.deepEqual(readClosureNote(`${LEAD} Source: National Park Service, ${PAGE}`), {
		text: LEAD,
		source: { name: 'National Park Service', url: PAGE },
	});
});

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
	assert.match(page, /\{@const note = readClosureNote\(row\.note\)\}/);
	assert.match(page, /\{@const noteSource = row\.url \? null : note\.source\}/);
	assert.match(page, /<ClosureSourceLink source=\{noteSource\} \/>/);
	assert.doesNotMatch(page, /\{row\.note\}/);
});

test('a note with no source is left whole', () => {
	for (const note of ['Bridge out past the second ford.', 'Source of the creek is flooded, see https://example.org/x']) {
		assert.deepEqual(readClosureNote(note), { text: note, source: null });
	}
	assert.deepEqual(readClosureNote(null), { text: '', source: null });
	assert.deepEqual(readClosureNote('   '), { text: '', source: null });
});

test('only a plain http or https address becomes a link', () => {
	for (const address of [
		'javascript:alert(1)',
		'JaVaScRiPt:alert(1)',
		'data:text/html,<script>alert(1)</script>',
		'//evil.example/x',
		'/admin',
		'ftp://www.nps.gov/x',
		'https://',
		'https://user:pw@www.nps.gov/x',
		'https://www.nps.gov@evil.example/x',
		'www.nps.gov/x',
	]) {
		const note = `${LEAD} Source: National Park Service, ${address}`;
		assert.deepEqual(readClosureNote(note), { text: note, source: null }, address);
	}
	assert.equal(readClosureNote(`${LEAD} Source: County Parks, http://parks.example/a?b=1#c`).source?.url, 'http://parks.example/a?b=1#c');
});

test('an address with anything after it is not taken for the source', () => {
	const note = `${LEAD} Source: National Park Service, ${PAGE} and the ranger station`;
	assert.deepEqual(readClosureNote(note), { text: note, source: null });
});

test('markup in a note stays text', () => {
	const note = '<img src=x onerror=alert(1)> Source: <b>NPS</b>, https://www.nps.gov/"onmouseover="x';
	const read = readClosureNote(note);
	assert.equal(read.text, '<img src=x onerror=alert(1)>');
	assert.equal(read.source?.name, '<b>NPS</b>');
	assert.equal(read.source?.url, 'https://www.nps.gov/%22onmouseover=%22x');
});
