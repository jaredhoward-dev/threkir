/// POST /functions/v1/deletion-status (decisions § 3421). Handler and contract
/// in handler.ts.
///
/// `verify_jwt = false` in config.toml: the phone asks after its session has
/// ended, with the publishable key alone. A ticket is issued only to a session
/// Auth accepts, and only a valid ticket is answered.

import { createClient } from 'npm:@supabase/supabase-js@2.120.1';
import type { Database, DbClient } from '../_shared/database.ts';
import { publishableKey, secretKey } from '../_shared/api_keys.ts';
import { checkRateLimit, ipBucketKey } from '../_shared/rate_limit.ts';
import { withSentry } from '../_shared/sentry.ts';
import { refuseConnectorTokens } from '../_shared/connector_token.ts';
import { makeDeletionStatusHandler } from './handler.ts';

export const DELETION_STATUS_PER_HOUR = 30;

let admin: DbClient | null = null;

function adminClient(): DbClient {
  if (!admin) admin = createClient<Database>(Deno.env.get('SUPABASE_URL')!, secretKey());
  return admin;
}

const handler = makeDeletionStatusHandler({
  secret: secretKey,
  resolveUser: async (req) => {
    const authHeader = req.headers.get('Authorization');
    if (!authHeader) return null;
    const caller = createClient<Database>(Deno.env.get('SUPABASE_URL')!, publishableKey(), {
      global: { headers: { Authorization: authHeader } },
    });
    try {
      const { data: { user } } = await caller.auth.getUser();
      return user?.id ?? null;
    } catch {
      return null;
    }
  },
  limitUser: (userId) =>
    checkRateLimit(adminClient(), userId, 'deletion-status', DELETION_STATUS_PER_HOUR, 3600, {
      failClosed: true,
    }),
  limitAddress: async (req) =>
    checkRateLimit(
      adminClient(),
      await ipBucketKey(req),
      'deletion-status:address',
      DELETION_STATUS_PER_HOUR,
      3600,
      { failClosed: true },
    ),
  lookUp: async (userId) => {
    const { data, error } = await adminClient().auth.admin.getUserById(userId);
    return { user: data?.user ?? null, error };
  },
});

Deno.serve(refuseConnectorTokens(withSentry('deletion-status', handler)));
