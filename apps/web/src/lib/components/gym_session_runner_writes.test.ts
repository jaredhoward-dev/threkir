import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

/**
 * Every write to the session's draft row takes its turn.
 *
 * The autosave fires every ten seconds and takes a network round trip. A
 * discard that goes ahead while the first autosave is still creating the row
 * deletes nothing, and the row lands afterwards as a draft to resume.
 * `serialWrites` is the queue and `sessionRow` the one row they all write
 * (gym_session_draft.ts, tested there); this pins that the runner's writers go
 * through both.
 *
 * Source-level because the runner is a component a DOM-free unit test cannot
 * mount.
 */
const src = readFileSync(new URL('./GymSessionRunner.svelte', import.meta.url), 'utf8');

function body(name: string): string {
	const start = src.search(new RegExp(`\\tfunction ${name}\\(|\\tasync function ${name}\\(`));
	assert.ok(start >= 0, `${name} not found: renamed?`);
	const end = src.indexOf('\n\t}\n', start);
	return src.slice(start, end);
}

test('a row is created, updated or deleted only inside a turn', () => {
	const calls = [...src.matchAll(/await (?:saveRow|discardGymSession|removeLiveGymWorkout)\(|inTurn\(\(\) => saveRow\(/g)];
	assert.equal(calls.length, 6, 'a new writer must take a turn too: add it here');
	assert.equal(src.match(/row\.save\(/g)?.length, 1, 'only saveRow writes the row, and then forgets the copy kept for a reload');
	for (const name of ['durableSave', 'discardSession', 'finish', 'settleLateSave']) {
		assert.ok(body(name).includes('inTurn('), `${name} writes outside the queue`);
	}
});

test('every save goes to the row whose id was chosen up front', () => {
	assert.equal(src.match(/createGymWorkout\(\{/g)?.length, 1, 'a second create is a second row');
	const create = src.slice(src.indexOf('create: async (id, fields)'), src.indexOf('update: writeOver'));
	assert.match(create, /await sendGymCreate\(\s*trail,\s*made,\s*\(saveId\) => sendCreate\(id, made, saveId\),\s*keepForReload,/);
	assert.match(create, /resendFirstSave\(trail, \(made\) => sendCreate\(id, made, made\.saveId\), keepForReload\)/);
	assert.match(src, /const sendCreate = [^;]*createGymWorkout\(\{\s*id,\s*save_id: saveId,/);
	assert.match(src, /update: writeOver,/);
	assert.match(body('writeOver'), /saveGymEdit\(gymEditServer, id, \{/, 'over the version read, never by id alone');
});

test('the discard marks the session abandoned before it waits, and looks for the row after', () => {
	const discard = body('discardSession');
	const abandoned = discard.indexOf('abandoned = true');
	const turn = discard.indexOf('await inTurn(');
	const read = discard.indexOf('row.sent()');
	assert.ok(abandoned >= 0 && turn > abandoned, 'a queued autosave must see the discard');
	assert.ok(read > turn, 'the row is looked for once the write before it has landed');
});

test('an autosave that waited its turn checks again whether the session is over', () => {
	const write = body('writeDraft');
	assert.ok(write.includes('if (abandoned || saving) return true;'));
});

test('a draft save that was passed while stalled undoes what it wrote late', () => {
	assert.match(body('writeDraft'), /finally \{\s*if \(turn\.overtaken\(\)\) void settleLateSave\(created\);/);
	assert.ok(body('finish').includes('finishedWrite = fields'), 'the finish is kept to write again');
	const settle = body('settleLateSave');
	assert.ok(settle.includes('if (finishedWrite) await saveRow(finishedWrite);'));
	assert.ok(settle.includes("else if (discardedForGood) await discardGymSession(row.id, 'for_good');"));
	assert.match(
		body('discardSession'),
		/=== 'trashed'\) \{\s*discardedToTrash = true;\s*toastMovedToTrash\([^)]*\);\s*\} else discardedForGood = true;/,
		'a copy the runner was told they can restore is not erased',
	);
	assert.ok(
		settle.includes('else if (discardedToTrash && created) await removeLiveGymWorkout(row.id);'),
		'a first save that lands after the discard is taken out, and nothing else is',
	);
});

test('a session finished on another device is said, and its sets still saved', () => {
	const over = body('writeOver');
	assert.match(over, /finishedElsewhere = !finishedWrite;/);
	assert.ok(
		!/finishedElsewhere/.test(body('writeDraft') + body('durableSave') + body('finish') + body('leaveKeepingDraft')),
		'every later save still writes: a set logged after it is not dropped (decisions § 3420)',
	);
	assert.match(src, /<div class="live-region" role="status">\s*\{#if finishedElsewhere\}\s*<p/);
	assert.match(src, /\{#if !finishedElsewhere\}\s*<button[^>]*?class="btn btn-danger"/, 'nothing offers to discard it');
});

test('sets kept from both devices are said, in the runner and in the editor', () => {
	assert.match(body('writeOver'), /if \(saved\.keptBoth\) showToast\(t\('gym\.keptBoth'\)\);/);
	const editor = readFileSync(new URL('./GymEditor.svelte', import.meta.url), 'utf8');
	assert.match(editor, /keptBoth = saved\?\.keptBoth \?\? false;/);
	assert.match(editor, /keptBoth \? 'gym\.keptBoth' : 'gym\.created'/);
	assert.match(editor, /saved\?\.keptBoth \? 'gym\.keptBoth' : /);
});

test('a discard reads the workout first and leaves one finished elsewhere', () => {
	const discard = body('discardSession');
	const read = discard.indexOf('gymEditServer.save(row.id, null, {}, null)');
	const kept = discard.indexOf('!hasSessionDraft(held.copy.row.metadata)');
	const gone = discard.indexOf('await discardGymSession(row.id)');
	assert.ok(read >= 0 && kept > read && gone > kept);
});

test('nothing is kept for a reload once the runner has signed out', () => {
	assert.match(body('keepForReload'), /if \(!userId \|\| abandoned \|\| auth\.user\?\.id !== userId\) return;/);
});

test('a discarded session is not brought back by a save still on its way', () => {
	assert.match(body('writeOver'), /bringBack: \(\) => \(bringingBack = !abandoned && /);
});
