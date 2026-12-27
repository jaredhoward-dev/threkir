import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

/**
 * Every write to the session's draft row takes its turn.
 *
 * The autosave fires every ten seconds and takes a network round trip. A
 * discard or a finish that reads `draftId` while the first autosave is still
 * creating the row sees null: the discard deletes nothing and the row lands
 * afterwards as a draft to resume, the finish creates a second workout beside
 * it. `serialWrites` (gym_session_draft.ts, tested there) is the queue; this
 * pins that the runner's three writers all go through it.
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
	const calls = [...src.matchAll(/await (createGymWorkout|updateGymWorkout|deleteGymWorkout)\(/g)];
	assert.equal(calls.length, 7, 'a new writer must take a turn too: add it here');
	for (const name of ['durableSave', 'discardSession', 'finish', 'saveFinishAgain']) {
		assert.ok(body(name).includes('inTurn('), `${name} writes outside the queue`);
	}
});

test('the discard marks the session abandoned before it waits, and reads the draft id after', () => {
	const discard = body('discardSession');
	const abandoned = discard.indexOf('abandoned = true');
	const turn = discard.indexOf('await inTurn(');
	const read = discard.indexOf('const id = draftId');
	assert.ok(abandoned >= 0 && turn > abandoned, 'a queued autosave must see the discard');
	assert.ok(read > turn, 'the id is read once the write before it has landed');
});

test('an autosave that waited its turn checks again whether the session is over', () => {
	const write = body('writeDraft');
	assert.ok(write.includes('if (abandoned || saving) return true;'));
});

test('a draft save that was passed while stalled undoes what it wrote late', () => {
	const write = body('writeDraft');
	const created = write.indexOf('await createGymWorkout(');
	const dropped = write.indexOf("await deleteGymWorkout(created.id, 'for_good')");
	const kept = write.indexOf('draftId = created.id');
	assert.ok(created >= 0 && dropped > created && kept > dropped, 'a late first save is removed, not adopted');
	assert.match(write, /finally \{\s*if \(turn\.overtaken\(\)\) void saveFinishAgain\(\);/);
	const finish = body('finish');
	assert.ok(finish.includes('finishedWrite = {'), 'the finish is kept to write again');
	assert.ok(body('saveFinishAgain').includes('updateGymWorkout(done.id, done.patch, done.sets)'));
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
		body('discardSession').includes('if (!id || loggedAlready) return;'),
		'a discard must not delete the workout that was finished elsewhere',
	);
	assert.ok(!body('finish').includes('loggedAlready'), 'Finish still writes: the server accepts it');
});
