// npx tsx --test src/lib/components/course_preview/video_send.test.ts
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';

import { sendVideo, type VideoLineCheck } from './video_send.ts';

async function done(line: VideoLineCheck, current = true): Promise<string[]> {
	const did: string[] = [];
	await sendVideo(async () => line, {
		current: () => current,
		send: async () => void did.push('send'),
		drop: () => did.push('drop'),
		remake: () => did.push('remake'),
	});
	return did;
}

test('a video goes only while its line is the run\'s', async () => {
	assert.deepEqual(await done('unchanged'), ['send']);
	assert.deepEqual(await done('stopped'), ['drop']);
});

test('a video of a replaced line is made again, not dropped without a word', async () => {
	assert.deepEqual(await done('replaced'), ['drop', 'remake']);
});

test('a video discarded while the check ran is left alone', async () => {
	assert.deepEqual(await done('unchanged', false), []);
	assert.deepEqual(await done('replaced', false), []);
});

test('the dialog makes it again through its own export', () => {
	const dialog = readFileSync(resolve(import.meta.dirname, '../CoursePreview3D.svelte'), 'utf-8');
	assert.match(dialog, /remake: \(\) => void exportVideo\(\),/);
});
