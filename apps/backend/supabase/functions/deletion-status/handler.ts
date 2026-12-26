// Whether a deleted account is really gone, for the phone that asked for the
// deletion and never heard the answer (decisions § 3421).
//
// Two questions on one POST:
//   {"issue": true} with the account's session  -> {ticket}
//   {"user_id", "ticket"} with no session       -> {gone: true | false}
//
// The phone erases its only copy of unsynced runs on `gone: true`, so that
// answer has exactly one source: Auth's admin lookup saying `user_not_found`.
// Everything else is `gone: false` or a refusal, and neither erases anything.
//
// The ticket is an HMAC of the user id under the project's secret key, so
// nothing is stored for it. It is not needed to be sure the account is gone;
// it stops a stranger holding a user id from asking whether that person left.
// This function deletes nothing and never calls one that does: a runner who
// saw a failure and changed their mind must be able to be asked about safely.

import { readJsonWithLimit } from '../_shared/body_limit.ts';
import { timingSafeEqual } from '../_shared/webhook_security.ts';

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;

export interface AuthLookup {
  user: unknown;
  error: unknown;
}

export interface DeletionStatusDeps {
  secret: () => string;
  resolveUser: (req: Request) => Promise<string | null>;
  limitUser: (userId: string) => Promise<Response | null>;
  limitAddress: (req: Request) => Promise<Response | null>;
  lookUp: (userId: string) => Promise<AuthLookup>;
}

export async function deletionTicket(userId: string, secret: string): Promise<string> {
  const enc = new TextEncoder();
  const key = await crypto.subtle.importKey(
    'raw',
    enc.encode(secret),
    { name: 'HMAC', hash: 'SHA-256' },
    false,
    ['sign'],
  );
  const mac = await crypto.subtle.sign('HMAC', key, enc.encode(`threkir-deletion-status-v1:${userId}`));
  return Array.from(new Uint8Array(mac), (b) => b.toString(16).padStart(2, '0')).join('');
}

/// What Auth's admin lookup of a user id says. `null` is no answer: an
/// outage, a rate limit, a rejected key or a shape this does not know.
export function accountGone({ user, error }: AuthLookup): boolean | null {
  if (user) return false;
  if (!error || typeof error !== 'object') return null;
  const { name, status, code } = error as { name?: unknown; status?: unknown; code?: unknown };
  return name === 'AuthApiError' && status === 404 && code === 'user_not_found' ? true : null;
}

export function makeDeletionStatusHandler(deps: DeletionStatusDeps): (req: Request) => Promise<Response> {
  return async (req) => {
    if (req.method !== 'POST') return Response.json({ error: 'method_not_allowed' }, { status: 405 });
    const guarded = await readJsonWithLimit(req, 256);
    if ('tooLarge' in guarded) return guarded.tooLarge;
    const body = guarded.body as { issue?: unknown; user_id?: unknown; ticket?: unknown } | null;

    if (body?.issue === true) {
      const userId = await deps.resolveUser(req);
      if (!userId) return Response.json({ error: 'unauthorized' }, { status: 401 });
      const denied = await deps.limitUser(userId);
      if (denied) return denied;
      return Response.json({ ticket: await deletionTicket(userId, deps.secret()) });
    }

    const userId = body?.user_id;
    const ticket = body?.ticket;
    if (typeof userId !== 'string' || !UUID.test(userId) || typeof ticket !== 'string') {
      return Response.json({ error: 'invalid_request' }, { status: 400 });
    }
    const denied = await deps.limitAddress(req);
    if (denied) return denied;
    if (!timingSafeEqual(ticket, await deletionTicket(userId, deps.secret()))) {
      return Response.json({ error: 'invalid_ticket' }, { status: 403 });
    }
    let gone: boolean | null = null;
    try {
      gone = accountGone(await deps.lookUp(userId));
    } catch (e) {
      console.error('deletion-status: lookup threw:', e instanceof Error ? e.name : 'unknown');
    }
    if (gone === null) return Response.json({ error: 'unavailable' }, { status: 503 });
    return Response.json({ gone });
  };
}
