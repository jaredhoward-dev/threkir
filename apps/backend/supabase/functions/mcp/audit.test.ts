import { assertEquals } from 'https://deno.land/std@0.224.0/assert/mod.ts';
import { inputRequired } from 'npm:@modelcontextprotocol/server@2.6.0';
import { AUDIT_MAX_ARG_KEYS, argumentShape, auditToolCall, outcomeOf } from './audit.ts';

const AUTH = { token: 't', clientId: 'c', scopes: [], extra: { userId: 'u' } };

Deno.test('argumentShape keeps the sorted names and never a value', () => {
  assertEquals(argumentShape({ to: '2026-12-01', from: '2026-11-01', limit: 5 }), ['from', 'limit', 'to']);
  assertEquals(argumentShape({ entries: [{ name: 'oats', kcal: 300 }] }), ['entries']);
  assertEquals(argumentShape(undefined), []);
  assertEquals(argumentShape(null), []);
  assertEquals(argumentShape(['a']), []);
});

Deno.test('argumentShape drops a key that could carry a value', () => {
  assertEquals(argumentShape({ 'runner@example.com': 1, 'My Note': 2, days: 7, ['x'.repeat(65)]: 3 }), ['days']);
});

Deno.test('argumentShape keeps at most the cap', () => {
  const many = Object.fromEntries(Array.from({ length: 50 }, (_, i) => [`k${String(i).padStart(2, '0')}`, i]));
  assertEquals(argumentShape(many).length, AUDIT_MAX_ARG_KEYS);
});

Deno.test('outcomeOf: an error result is a refusal, anything else ok', () => {
  assertEquals(outcomeOf({ content: [], isError: true }), 'refused');
  assertEquals(outcomeOf({ content: [] }), 'ok');
  assertEquals(outcomeOf(null), 'ok');
});

Deno.test('outcomeOf: a reply that is a question to the runner is asked', () => {
  const question = inputRequired({
    inputRequests: { q: inputRequired.elicit({ message: 'Change it?', requestedSchema: { type: 'object', properties: {} } }) },
    requestState: 'state',
  });
  assertEquals(outcomeOf(question), 'asked');
  assertEquals(outcomeOf(inputRequired({ requestState: 'state' })), 'asked');
  assertEquals(outcomeOf({ content: [{ type: 'text', text: 'input_required' }] }), 'ok');
  assertEquals(outcomeOf({ content: [], structuredContent: { resultType: 'input_required' } }), 'ok');
  assertEquals(outcomeOf([{ resultType: 'input_required' }]), 'ok');
});

Deno.test('auditToolCall swallows a failed write and skips a call with no token', async () => {
  let asked = 0;
  await auditToolCall(() => {
    asked++;
    return Promise.reject(new Error('x'));
  }, AUTH, 'list_recent_runs', {}, 'ok');
  await auditToolCall(() => {
    asked++;
    return Promise.resolve();
  }, undefined, 'list_recent_runs', {}, 'ok');
  assertEquals(asked, 1);
});
