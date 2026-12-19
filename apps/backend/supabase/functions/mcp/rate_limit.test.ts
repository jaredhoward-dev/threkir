import { assertEquals } from 'https://deno.land/std@0.224.0/assert/mod.ts';
import { rateLimitedText, toolCallRefusal, waitText } from './rate_limit.ts';

const AUTH = { token: 't', clientId: 'c', scopes: [], extra: { userId: 'u' } };

Deno.test('waitText rounds up to the unit a person reads', () => {
  assertEquals(waitText(0), '1 second');
  assertEquals(waitText(1), '1 second');
  assertEquals(waitText(42.2), '43 seconds');
  assertEquals(waitText(60), '1 minute');
  assertEquals(waitText(61), '2 minutes');
  assertEquals(waitText(3600), '1 hour');
  assertEquals(waitText(86_399), '24 hours');
});

Deno.test('toolCallRefusal: allowed is no refusal, refused names the wait, a failure refuses', async () => {
  assertEquals(await toolCallRefusal(() => Promise.resolve({ allowed: true }), AUTH), null);
  assertEquals(
    await toolCallRefusal(() => Promise.resolve({ allowed: false, retryAfterSeconds: 90 }), AUTH),
    { content: [{ type: 'text', text: rateLimitedText(90) }], isError: true },
  );
  assertEquals((await toolCallRefusal(() => Promise.reject(new Error('x')), AUTH))?.isError, true);
});

Deno.test('toolCallRefusal: no verified token refuses without asking the limiter', async () => {
  let asked = false;
  const r = await toolCallRefusal(() => {
    asked = true;
    return Promise.resolve({ allowed: true });
  }, undefined);
  assertEquals(r?.isError, true);
  assertEquals(asked, false);
});
