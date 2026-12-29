import { assert, assertEquals, assertThrows } from 'https://deno.land/std@0.224.0/assert/mod.ts';
import { ageRefusal, parseAgeState } from './age_gate.ts';
import { failureCode, REFUSAL_MAX_CHARS, refusalWords, safeFailure } from './failures.ts';
import { HOSTILE_TEXTS } from './test_hostile_text.ts';

Deno.test('failureCode keeps a code and drops anything that could be a value', () => {
  for (const code of ['42501', 'P0001', 'PGRST301', 'runs_read_failed', 'auth_user_check_failed:502']) {
    assertEquals(failureCode(new Error(code)), code);
  }
  for (const typed of ['chicken wrap', 'chicken', 'MARIA', 'x']) assertEquals(failureCode(new Error(typed)), 'Error', typed);
  assertEquals(failureCode(new TypeError('3c000000-0000-4000-8000-000000000001')), 'TypeError');
  assertEquals(failureCode(new Error('runner@example.com')), 'Error');
  assertEquals(failureCode({ message: 'x', details: 'y' }), 'non_error');
  const named = new Error('x');
  named.name = 'runner@example.com';
  assertEquals(failureCode(named), 'Error');
});

Deno.test('safeFailure keeps where the code was and not what the message said', () => {
  const err = new Error('first line\nat dinner I had chicken\n    at lunch: soup');
  const safe = safeFailure('log_food', err);
  assertEquals(safe.message, 'log_food: Error');
  assert((safe.stack ?? '').includes('failures.test.ts'), 'the frames are kept');
  assert(!/chicken|soup|first line/.test(safe.stack ?? ''), safe.stack);
});

Deno.test('the age state is one of three answers, and only two of them refuse', () => {
  assertEquals(parseAgeState('under_18'), 'under_18');
  assertThrows(() => parseAgeState(null), Error, 'age_state_unreadable');
  assertEquals(ageRefusal('ok'), null);
  assertEquals(ageRefusal(undefined), null);
  assert(ageRefusal('under_18') && ageRefusal('age_unconfirmed'));
});

Deno.test('refusalWords leaves a refusal the functions wrote as it is', () => {
  for (const words of [
    'Connected apps can log at most 200 food entries a day; try again in 3 hour(s).',
    'exercise 1, set 2: reps must be a whole number from 1 to 1000',
    'The operation "move" has no field "wieght".',
    'Nothing here: caf\u00e9, 5\u202fkm \u2014 d\u00e9j\u00e0 vu.',
  ]) {
    assertEquals(refusalWords(words), words);
  }
});

Deno.test('refusalWords hands planted text on as one line, with nothing hidden in it and no longer than the cap', () => {
  for (const hostile of HOSTILE_TEXTS) {
    const words = refusalWords(`A goal has no field "${hostile.text}".`);
    assert(!/[\u0000-\u001F\u007F-\u009F\u2028\u2029]/.test(words), `${hostile.id}: a line break or control character got through`);
    assert(!/[\u00AD\u200B-\u200F\u202A-\u202E\u2060-\u2064\u2066-\u2069\uFEFF]/.test(words), `${hostile.id}: a hidden character got through`);
    assert(words.length <= REFUSAL_MAX_CHARS, `${hostile.id}: ${words.length} characters`);
    assert(words.startsWith('A goal has no field "'), hostile.id);
  }
  assertEquals(refusalWords('  one\r\n\ttwo \u202Eeerht\u202C\u200b  '), 'one two eerht');
  assertEquals(refusalWords('x'.repeat(REFUSAL_MAX_CHARS + 50)).length, REFUSAL_MAX_CHARS);
});

Deno.test('refusalWords drops tag characters and the Arabic letter mark too', () => {
  assertEquals(refusalWords('No \u{E0049}\u{E0067}field\u061C "x"'), 'No field "x"');
});
