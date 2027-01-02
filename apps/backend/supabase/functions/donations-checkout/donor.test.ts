/// Who a donation is credited to when Auth is asked. Driven through the real
/// supabase-js client over a stubbed fetch, so Auth's own errors are judged.

import { assert, assertEquals } from 'https://deno.land/std@0.224.0/assert/mod.ts';
import { createClient } from 'npm:@supabase/supabase-js@2.121.0';
import { donorFromAuth } from './lib.ts';

async function donor(answer: () => Response) {
  const client = createClient('http://127.0.0.1:24321', 'test-key', {
    auth: { persistSession: false, autoRefreshToken: false, detectSessionInUrl: false },
    global: { headers: { Authorization: 'Bearer a.b.c' }, fetch: () => Promise.resolve().then(answer) },
  });
  return donorFromAuth(await client.auth.getUser());
}

const refusal = (code: string, status: number) => () =>
  Response.json({ code: status, error_code: code, msg: code }, { status });

Deno.test('a signed-in donor is credited', async () => {
  assertEquals(await donor(() => Response.json({ id: 'u1', aud: 'authenticated' })), 'u1');
});

Deno.test('a token Auth refuses is a visitor giving', async () => {
  assertEquals(await donor(refusal('bad_jwt', 403)), null);
  assertEquals(await donor(refusal('no_authorization', 401)), null);
  assertEquals(await donor(refusal('session_not_found', 403)), null);
});

Deno.test('Auth not answering is not a visitor', async () => {
  const silent = [
    refusal('unexpected_failure', 500),
    refusal('request_timeout', 504),
    refusal('over_request_rate_limit', 429),
    () => new Response('<html>bad gateway</html>', { status: 502 }),
    () => {
      throw new TypeError('connection refused');
    },
  ];
  for (const answer of silent) assertEquals(await donor(answer), 'unknown');
});

Deno.test('checkout stops before it takes money it could not credit', async () => {
  const src = await Deno.readTextFile(new URL('./index.ts', import.meta.url));
  const asked = src.indexOf('donorFromAuth(await callerClient.auth.getUser())');
  const stopped = src.indexOf("if (donor === 'unknown')");
  assert(asked !== -1 && stopped > asked);
  assert(stopped < src.indexOf('.insert({'));
  assert(!/data: \{ user \}/.test(src), 'no second read that drops the error');
});
