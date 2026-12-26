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
	const calls = [...src.matchAll(/await (?:row\.save|deleteGymWorkout|removeLiveGymWorkout)\(|inTurn\(\(\) => row\.save\(/g)];
	assert.equal(calls.length, 6, 'a new writer must take a turn too: add it here');
	for (const name of ['durableSave', 'discardSession', 'finish', 'settleLateSave']) {
		assert.ok(body(name).includes('inTurn('), `${name} writes outside the queue`);
	}
});

test('every save goes to the row whose id was chosen up front', () => {
	assert.equal(src.match(/createGymWorkout\(\{/g)?.length, 1, 'a second create is a second row');
	assert.match(src, /create: \(id, fields\) =>\s*createGymWorkout\(\{ id, /);
	assert.equal(src.match(/updateGymWorkout\(/g)?.length, 1);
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
	assert.ok(settle.includes('if (finishedWrite) await row.save(finishedWrite);'));
	assert.ok(settle.includes("else if (discardedForGood) await deleteGymWorkout(row.id, 'for_good');"));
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

test('a draft the server refuses over a finished workout ends the saving, not the session', () => {
	const write = body('writeDraft');
	const refused = write.indexOf('if (isDraftOverFinishedError(e)) {');
	const logged = write.indexOf("console.error('gym session durable save failed', e)");
	assert.ok(refused >= 0 && logged > refused, 'the refusal is read before the failure is reported');
	assert.match(write, /isDraftOverFinishedError\(e\)\) \{\s*loggedAlready = true;\s*return true;/);
	assert.ok(write.includes('if (loggedAlready) return true;'), 'a queued save is not sent again');
	assert.ok(body('durableSave').includes('loggedAlready'), 'nor is the next tick');
	assert.ok(
		body('discardSession').includes('if (!row.sent() || loggedAlready) return;'),
		'a discard must not delete the workout that was finished elsewhere',
	);
	assert.ok(!body('finish').includes('loggedAlready'), 'Finish still writes: the server accepts it');
});
