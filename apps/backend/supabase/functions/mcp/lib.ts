/// Pure helpers for the Claude connector's MCP endpoint (issue #1650): the
/// URLs it advertises, the RFC 9728 protected resource metadata, the claim
/// check that tells a connector's OAuth token from a first-party app session,
/// and the run summary shape the tools return.

/// Runs whose data came through a platform whose terms limit passing it to a
/// third party or an AI stay out, and their HR and records go with them:
/// - healthkit, healthconnect: until counsel clears it (Apple App Review
///   5.1.2(i) / 5.1.3(i), Google's health permissions policy; issue #1650
///   research comment).
/// - strava: Strava's API Agreement bars sharing Strava data with third
///   parties and using it with AI. `runs.source` does not tell an API sync
///   from the runner's own export, so both stay out.
/// - garmin: today only the runner's own Garmin export, but a Garmin Connect
///   API sync would write the same source under terms of the same kind, so it
///   stays out until rows carry which one they came from.
export const EXCLUDED_RUN_SOURCES = ['healthkit', 'healthconnect', 'strava', 'garmin'] as const;

export const RECENT_RUNS_DEFAULT_DAYS = 14;
export const RECENT_RUNS_MAX_DAYS = 90;
export const RECENT_RUNS_DEFAULT_LIMIT = 20;
export const RECENT_RUNS_MAX_LIMIT = 50;

const PRM_SUFFIX = '/.well-known/oauth-protected-resource';

/// The connector's public URL: the resource identifier Claude sends as RFC
/// 8707 `resource`. `base` is the project's public origin (API_EXTERNAL_URL
/// locally, the injected SUPABASE_URL hosted).
export function resourceUrl(base: string): string {
  return `${base.replace(/\/+$/, '')}/functions/v1/mcp`;
}

export function protectedResourceMetadataUrl(resource: string): string {
  return `${resource}${PRM_SUFFIX}`;
}

export function isProtectedResourceMetadataPath(pathname: string): boolean {
  return pathname.endsWith(PRM_SUFFIX);
}

/// Supabase Auth on the same project is the only authorization server; Claude
/// uses the first entry only.
export function protectedResourceMetadata(resource: string): Record<string, unknown> {
  return {
    resource,
    authorization_servers: [`${new URL(resource).origin}/auth/v1`],
    bearer_methods_supported: ['header'],
    resource_name: 'Threkir',
  };
}

export interface ConnectorClaims {
  userId: string;
  clientId: string;
  expiresAt: number;
}

/// Reads the claims of a token Auth has ALREADY verified. Returns null for a
/// token that is not an OAuth client's: a first-party app session carries no
/// `client_id`, and accepting one would let any signed-in session reach the
/// connector. Until Supabase binds `aud` to the resource (supabase/auth#2610),
/// this is the check that keeps app tokens out.
export function connectorClaims(token: string): ConnectorClaims | null {
  const parts = token.split('.');
  if (parts.length !== 3) return null;
  let payload: unknown;
  try {
    const b64 = parts[1].replace(/-/g, '+').replace(/_/g, '/');
    payload = JSON.parse(atob(b64 + '='.repeat((4 - (b64.length % 4)) % 4)));
  } catch {
    return null;
  }
  if (!payload || typeof payload !== 'object') return null;
  const p = payload as Record<string, unknown>;
  if (typeof p.client_id !== 'string' || p.client_id === '') return null;
  if (typeof p.sub !== 'string' || p.sub === '') return null;
  if (typeof p.exp !== 'number') return null;
  if (p.role !== 'authenticated') return null;
  return { userId: p.sub, clientId: p.client_id, expiresAt: p.exp };
}

/// Auth's `GET /auth/v1/user` answer for the token: 200 while the session
/// behind it lives; 401/403 for a bad or expired token and for a revoked
/// grant (`session_not_found`). Anything else is Auth failing, not the token,
/// and throws so the caller answers 500 rather than a sign-in-restarting 401.
export function sessionCheckFromStatus(status: number): 'live' | 'invalid' {
  if (status === 200) return 'live';
  if (status === 401 || status === 403) return 'invalid';
  throw new Error(`auth_user_check_failed:${status}`);
}

/// `null` when no Origin is sent (Claude's servers send none); otherwise
/// whether it is allowed. The MCP transport spec requires the check, against
/// DNS rebinding from a browser.
export function originAllowed(origin: string | null, allowed: readonly string[]): boolean {
  if (origin === null) return true;
  return allowed.includes(origin);
}

export interface RunRow {
  id: string;
  started_at: string;
  activity_type: string;
  distance_m: number;
  duration_s: number;
  elevation_gain_m: number | null;
  is_dnf: boolean;
  source: string;
}

export interface RunSummary {
  run_id: string;
  started_at: string;
  activity_type: string;
  distance_km: number;
  duration_s: number;
  pace_s_per_km: number | null;
  elevation_gain_m: number | null;
  did_not_finish: boolean;
  source: string;
}

/// Summary only: no track, coordinates, HR, notes or provider ids.
export function summarizeRun(row: RunRow): RunSummary {
  const km = row.distance_m / 1000;
  return {
    run_id: row.id,
    started_at: row.started_at,
    activity_type: row.activity_type,
    distance_km: Math.round(km * 100) / 100,
    duration_s: row.duration_s,
    pace_s_per_km: km >= 0.01 && row.duration_s > 0 ? Math.round(row.duration_s / km) : null,
    elevation_gain_m: row.elevation_gain_m === null ? null : Math.round(row.elevation_gain_m),
    did_not_finish: row.is_dnf,
    source: row.source,
  };
}
