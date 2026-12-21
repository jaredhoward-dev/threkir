import { assert, assertEquals, assertThrows } from 'https://deno.land/std@0.224.0/assert/mod.ts';
import { ageRefusal, parseAgeState } from './age_gate.ts';
import { failureCode, safeFailure } from './failures.ts';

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
