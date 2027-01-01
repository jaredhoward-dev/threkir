/// Where the signed-in person manages or cancels their own Pro subscription.
///
/// RevenueCat gives every subscriber a management page of their own and has no
/// shared address to link to, so the page has to be looked up with the secret
/// key. The link opens that person's billing, so it is only ever looked up for
/// the caller and is never logged.
///
/// Auth: JWT-gated (config.toml default verify_jwt = true).

import { createClient } from 'npm:@supabase/supabase-js@2.121.0';
import type { Database } from '../_shared/database.ts';
import { publishableKey, secretKey } from '../_shared/api_keys.ts';
import { refuseConnectorTokens } from '../_shared/connector_token.ts';
import { withCors } from '../_shared/cors.ts';
import { checkRateLimit } from '../_shared/rate_limit.ts';
import { withSentry } from '../_shared/sentry.ts';
import { lookUpManagementUrl } from './lib.ts';

Deno.serve(withCors(refuseConnectorTokens(withSentry('manage-subscription', async (req: Request) => {
  if (req.method !== 'POST') {
    return Response.json({ error: 'method_not_allowed' }, { status: 405 });
  }

  const apiKey = Deno.env.get('REVENUECAT_SECRET_API_KEY');
  if (!apiKey) {
    return Response.json({ error: 'revenuecat_not_configured' }, { status: 503 });
  }

  const authHeader = req.headers.get('Authorization');
  if (!authHeader) {
    return Response.json({ error: 'unauthorized' }, { status: 401 });
  }
  const userClient = createClient<Database>(
    Deno.env.get('SUPABASE_URL')!,
    publishableKey(),
    { global: { headers: { Authorization: authHeader } } },
  );
  const { data: { user } } = await userClient.auth.getUser();
  if (!user) {
    return Response.json({ error: 'unauthorized' }, { status: 401 });
  }

  const service = createClient<Database>(Deno.env.get('SUPABASE_URL')!, secretKey());
  const denied = await checkRateLimit(service, user.id, 'manage-subscription', 20, 3600, {
    failClosed: true,
  });
  if (denied) return denied;

  // RevenueCat creates a customer for an id it has never seen, so someone who
  // has bought nothing is answered here and never named to it.
  const { data: profile, error: profileErr } = await service
    .from('user_profiles')
    .select('subscription_tier')
    .eq('id', user.id)
    .maybeSingle();
  if (profileErr) {
    console.error('manage-subscription: tier read failed (code):', profileErr.code ?? 'unknown');
    return Response.json({ error: 'lookup_failed' }, { status: 500 });
  }
  if (!profile?.subscription_tier || profile.subscription_tier === 'free') {
    return Response.json({ url: null });
  }

  const lookup = await lookUpManagementUrl(user.id, apiKey);
  if (lookup.kind === 'failed') {
    return Response.json({ error: 'lookup_failed' }, { status: 502 });
  }
  return Response.json({ url: lookup.url });
}))));
