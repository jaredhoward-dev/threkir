import { assertEquals } from 'https://deno.land/std@0.224.0/assert/mod.ts';
import { strictInput, unknownFields } from './strict_input.ts';

const SCHEMA = {
  type: 'object',
  properties: {
    title: { type: 'string' },
    open: { type: 'object', properties: { a: { type: 'string' } } },
    rows: { type: 'array', items: { type: 'object', properties: { n: { type: 'integer' } }, additionalProperties: false } },
  },
  required: ['title'],
  additionalProperties: false,
} as const;

Deno.test('unknownFields names every closed field by its path, and only closed ones', () => {
  assertEquals(unknownFields(SCHEMA, { title: 'T', open: { b: 1 }, rows: [{ n: 1 }, { n: 2, kg: 5 }], extra: true }), ['rows[1].kg', 'extra']);
  assertEquals(unknownFields(SCHEMA, { title: 'T', rows: null }), []);
  assertEquals(unknownFields(SCHEMA, JSON.parse('{"title":"T","toString":1}')), ['toString']);
});

Deno.test('strictInput keeps every other check and the schema it advertises', async () => {
  const input = strictInput<{ title: string }>(SCHEMA);
  const ok = await input['~standard'].validate({ title: 'T', rows: [{ n: 1 }] });
  assertEquals(ok.issues, undefined);
  const missing = await input['~standard'].validate({});
  assertEquals((missing.issues ?? []).length > 0, true);
  const unknown = await input['~standard'].validate({ title: 'T', rows: [{ kg: 1 }] });
  assertEquals(unknown.issues?.[0].message, 'unknown field rows[0].kg; nothing was saved');
});
