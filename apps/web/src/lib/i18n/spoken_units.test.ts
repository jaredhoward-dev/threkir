import { test } from 'node:test';
import assert from 'node:assert/strict';

import { spokenUnits } from './spoken_units';

// The Dart half's cases, in apps/mobile_android/test/audio_cues_test.dart.
const say = (text: string) => spokenUnits(text, 'en');

test('spells out the short units in cues people type', () => {
	assert.equal(
		say('Hold 10 s, rest 10 s. Low back stays put.'),
		'Hold 10 seconds, rest 10 seconds. Low back stays put.'
	);
	assert.equal(
		say('Front-back for 30 s, then side to side. Hold a wall.'),
		'Front-back for 30 seconds, then side to side. Hold a wall.'
	);
	assert.equal(say('hold 10 s, switch'), 'hold 10 seconds, switch');
	assert.equal(say('4 s down, 1 s up'), '4 seconds down, 1 second up');
});

test('takes no space, singular, plural, decimals and ranges', () => {
	assert.equal(say('30s on, 1s off'), '30 seconds on, 1 second off');
	assert.equal(say('45 sec, 1 min, 2mins, 1 hr'), '45 seconds, 1 minute, 2 minutes, 1 hour');
	assert.equal(
		say('1.5 min at 20-24 kg or 50 lbs'),
		'1.5 minutes at 20-24 kilograms or 50 pounds'
	);
	assert.equal(say('5 KG'), '5 kilograms');
});

test('leaves words, full units, "m" and decades alone', () => {
	for (const text of [
		'10 slow reps',
		'3 sets, 10 minutes, 5 seconds',
		'3 minimum',
		'20 m out, 20 m back',
		"a 1980s song, and the runner's 2 sides",
		'3 S-curves',
		'U2 s'
	]) {
		assert.equal(say(text), text);
	}
});

test('leaves other languages as typed', () => {
	assert.equal(spokenUnits('10 s halten', 'de'), '10 s halten');
	assert.equal(spokenUnits('10 s, 1 min', 'pt-BR'), '10 s, 1 min');
});
