/// The refund sweep's handler (handler.ts) driven through every gate and the
/// refund loop with a fake service client and a recording refund transport
/// (decisions § 1839). No stack, no network, no Stripe.
///
/// Run with `cd apps/backend && deno test --allow-read --allow-env
/// supabase/functions/events-refund-sweep/handler.test.ts`.

import { assert, assertEquals } from 'https://deno.land/std@0.224.0/assert/mod.ts';
import type { DbClient } from '../_shared/database.ts';
import { buildRefundParams, refundIdempotencyKey, unrecordedPaymentRefundKey } from '../events-cancel/lib.ts';
import { StripeRefundError, type StripeRefunds } from '../events-cancel/refund.ts';
import { makeRefundSweepHandler } from './handler.ts';
import { SWEEP_BATCH_LIMIT } from './lib.ts';

const SECRET = 'c'.repeat(40);
const NONE: RpcResult = { data: [], error: null };

interface Rpc {
  name: string;
  args: Record<string, unknown>;
}
type RpcResult = { data: unknown; error: { code: string } | null };

/// `rpc()` answers from `rpcs[name]`; `.from()` (the owed mark, the stamp and
/// its rollback, the attempt) resolves to no error and is recorded.
function fakeService(rpcs: Record<string, RpcResult>) {
  const rpcCalls: Rpc[] = [];
  const writes: string[] = [];
  const updates: string[] = [];
  const client = {
    rpc(name: string, args: Record<string, unknown>) {
      rpcCalls.push({ name, args });
      return Promise.resolve(rpcs[name] ?? { data: null, error: { code: 'unscripted' } });
    },
    from(table: string) {
      writes.push(table);
      const builder: Record<string, unknown> = {};
      for (const name of ['select', 'eq', 'neq', 'in', 'is']) builder[name] = () => builder;
      builder.update = () => (updates.push(table), builder);
      builder.maybeSingle = () => Promise.resolve({ data: { id: 'row', state: 'refund_due', refund_attempt: 0 }, error: null });
      builder.then = (resolve: (v: unknown) => unknown) => Promise.resolve({ data: [], error: null }).then(resolve);
      return builder;
    },
  };
  return { rpcCalls, writes, updates, client: client as unknown as DbClient };
}

function harness(opts: {
  env?: Record<string, string | undefined>;
  rpcs?: Record<string, RpcResult>;
  failKeys?: Record<string, unknown>;
}) {
  const env: Record<string, string | undefined> = {
    CRON_SECRET: SECRET,
    STRIPE_SECRET_KEY: 'sk_test_sweep',
    ...(opts.env ?? {}),
  };
  const service = fakeService(opts.rpcs ?? {});
  let clientsBuilt = 0;
  const transportKeys: string[] = [];
  const refunds: Array<{ params: unknown; key: string }> = [];
  const handler = makeRefundSweepHandler({
    getEnv: (name) => env[name],
    serviceClient: () => {
      clientsBuilt += 1;
      return service.client;
    },
    transport: (key: string): StripeRefunds => {
      transportKeys.push(key);
      return {
        isRefunded: () => Promise.resolve(false),
        create: (params, idempotencyKey) => {
          refunds.push({ params, key: idempotencyKey });
          const fail = opts.failKeys?.[idempotencyKey];
          return fail === undefined ? Promise.resolve({}) : Promise.reject(fail);
        },
      };
    },
  });
  return {
    handler,
    service,
    refunds,
    transportKeys,
    clientsBuilt: () => clientsBuilt,
  };
}

function post(authorization?: string): Request {
  const headers = new Headers();
  if (authorization !== undefined) headers.set('Authorization', authorization);
  return new Request('http://localhost/events-refund-sweep', { method: 'POST', headers, body: '{}' });
}

const allowed: RpcResult = { data: [{ allowed: true, retry_after_seconds: 0 }], error: null };

Deno.test('no bearer: 403, and nothing is built, counted or read', async () => {
  const h = harness({});
  const res = await h.handler(post());
  assertEquals(res.status, 403);
  assertEquals(await res.json(), { error: 'forbidden' });
  assertEquals(h.clientsBuilt(), 0);
  assertEquals(h.service.rpcCalls, []);
});

Deno.test('CRON_SECRET unset or short: 503 whatever the caller sent', async () => {
  for (const secret of [undefined, '', 'short-secret']) {
    const h = harness({ env: { CRON_SECRET: secret } });
    const res = await h.handler(post(`Bearer ${SECRET}`));
    assertEquals(res.status, 503, `secret ${JSON.stringify(secret)}`);
    assertEquals(await res.json(), { error: 'cron_not_configured' });
    assertEquals(h.clientsBuilt(), 0);
  }
});

Deno.test('a wrong bearer spends the anon bucket, then 403s', async () => {
  const h = harness({ rpcs: { check_rate_limit: allowed } });
  const res = await h.handler(post('Bearer ' + 'x'.repeat(40)));
  assertEquals(res.status, 403);
  assertEquals(h.service.rpcCalls.length, 1);
  const [call] = h.service.rpcCalls;
  assertEquals(call.name, 'check_rate_limit');
  assertEquals(
    { bucket: call.args.p_bucket, max: call.args.p_max, window: call.args.p_window_seconds },
    { bucket: 'events-refund-sweep:anon', max: 60, window: 3600 },
  );
  assert(!h.service.rpcCalls.some((c) => c.name === 'event_orders_owed_refund'));
});

Deno.test('a wrong bearer over the limit is 429, and a limiter outage fails closed', async () => {
  const limited = harness({
    rpcs: { check_rate_limit: { data: [{ allowed: false, retry_after_seconds: 30 }], error: null } },
  });
  assertEquals((await limited.handler(post('Bearer nope'))).status, 429);

  const down = harness({ rpcs: { check_rate_limit: { data: null, error: { code: '57014' } } } });
  assertEquals((await down.handler(post('Bearer nope'))).status, 503);
});

Deno.test('Stripe unset: 503 before a single row is read', async () => {
  const h = harness({ env: { STRIPE_SECRET_KEY: undefined } });
  const res = await h.handler(post(`Bearer ${SECRET}`));
  assertEquals(res.status, 503);
  assertEquals(await res.json(), { error: 'stripe_not_configured' });
  assertEquals(h.clientsBuilt(), 0, 'no client, so no read');
  assertEquals(h.transportKeys, []);
});

Deno.test('a worklist read error is a 500 that refunds nothing', async () => {
  const h = harness({
    rpcs: { event_orders_owed_refund: { data: null, error: { code: '57014' } } },
  });
  const res = await h.handler(post(`Bearer ${SECRET}`));
  assertEquals(res.status, 500);
  assertEquals(await res.json(), { error: 'sweep_read_failed' });
  assertEquals(h.refunds, []);
});

Deno.test('each worklist is read once, at SWEEP_BATCH_LIMIT', async () => {
  const h = harness({ rpcs: { event_orders_owed_refund: NONE, unmatched_refunds_due: NONE } });
  await h.handler(post(`Bearer ${SECRET}`));
  assertEquals(h.service.rpcCalls, [
    { name: 'event_orders_owed_refund', args: { p_limit: SWEEP_BATCH_LIMIT } },
    { name: 'unmatched_refunds_due', args: { p_limit: SWEEP_BATCH_LIMIT } },
  ]);
});

Deno.test('an empty worklist is a 200 that sends nothing', async () => {
  const h = harness({ rpcs: { event_orders_owed_refund: NONE, unmatched_refunds_due: NONE } });
  const res = await h.handler(post(`Bearer ${SECRET}`));
  assertEquals(res.status, 200);
  assertEquals(await res.json(), {
    ok: true,
    scanned: 0,
    refunds: {
      outcome: 'complete',
      initiated: 0,
      already_refunded: 0,
      returned_by_hand: 0,
      released: 0,
      failed: 0,
      failed_order_ids: [],
    },
  });
  assertEquals(h.refunds, []);
});

Deno.test('a run refunds each owed order under its own key and counts every outcome', async () => {
  const h = harness({
    rpcs: {
      event_orders_owed_refund: {
        data: [
          { id: 'o-sent', status: 'paid', stripe_payment_intent_id: 'pi_sent' },
          { id: 'o-done', status: 'partially_refunded', stripe_payment_intent_id: 'pi_done' },
          { id: 'o-refused', status: 'paid', stripe_payment_intent_id: 'pi_refused' },
          { id: 'o-no-pi', status: 'paid', stripe_payment_intent_id: null },
        ],
        error: null,
      },
      unmatched_refunds_due: NONE,
    },
    failKeys: {
      [refundIdempotencyKey('o-done', 0)]: new StripeRefundError('already', 'charge_already_refunded', 400, true),
      [refundIdempotencyKey('o-refused', 0)]: new StripeRefundError('declined', 'card_declined', 402, true),
    },
  });
  const res = await h.handler(post(`Bearer ${SECRET}`));
  assertEquals(res.status, 200, 'a refund that fails again is reported, not raised');
  assertEquals(await res.json(), {
    ok: true,
    scanned: 4,
    refunds: {
      outcome: 'incomplete',
      initiated: 1,
      already_refunded: 1,
      returned_by_hand: 0,
      released: 0,
      failed: 2,
      failed_order_ids: ['o-refused', 'o-no-pi'],
    },
  });
  assertEquals(h.transportKeys, ['sk_test_sweep'], 'one transport for the run, from the real key');
  assertEquals(h.refunds, [
    { params: buildRefundParams('pi_sent'), key: refundIdempotencyKey('o-sent', 0) },
    { params: buildRefundParams('pi_done'), key: refundIdempotencyKey('o-done', 0) },
    { params: buildRefundParams('pi_refused'), key: refundIdempotencyKey('o-refused', 0) },
  ]);
});

Deno.test('a payment with no order is refunded under the key the webhook used, and only then leaves the list', async () => {
  const h = harness({
    rpcs: {
      event_orders_owed_refund: NONE,
      unmatched_refunds_due: {
        data: [
          { record_id: 'gone-1', stripe_payment_intent_id: 'pi_1' },
          { record_id: 'gone-2', stripe_payment_intent_id: 'pi_2' },
        ],
        error: null,
      },
    },
    failKeys: { [unrecordedPaymentRefundKey('gone-2', 'pi_2')]: new StripeRefundError('declined', 'card_declined', 402, true) },
  });
  const body = await (await h.handler(post(`Bearer ${SECRET}`))).json();
  assertEquals([body.scanned, body.refunds.initiated, body.refunds.failed_order_ids], [2, 1, ['gone-2']]);
  assertEquals(h.refunds.map((r) => r.key), [
    unrecordedPaymentRefundKey('gone-1', 'pi_1'),
    unrecordedPaymentRefundKey('gone-2', 'pi_2'),
  ]);
  assertEquals(h.service.updates, ['unmatched_payments'], 'the refused one stays listed');
});

Deno.test('an unread list of payments without an order is a 500 before any refund', async () => {
  const h = harness({
    rpcs: {
      event_orders_owed_refund: { data: [{ id: 'o', status: 'paid', stripe_payment_intent_id: 'pi' }], error: null },
      unmatched_refunds_due: { data: null, error: { code: '57014' } },
    },
  });
  assertEquals((await h.handler(post(`Bearer ${SECRET}`))).status, 500);
  assertEquals(h.refunds, []);
});
