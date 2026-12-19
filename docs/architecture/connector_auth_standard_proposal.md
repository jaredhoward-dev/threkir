# Connector auth: a proposed estate standard

> **Status: proposal for the templates `base`, not yet adopted.** It answers templates issue #70 ("Practice: one standard for remote MCP servers with OAuth sign-in") from threkir's side. Nothing here binds threkir or any other project until the standard merges on `base` (`docs/practices/backend.md`). Until then, threkir's connector follows its own decisions (§ 3031 to § 3046 in [decisions.md](decisions.md)), and this page says where they already meet the proposal and where they do not.

The concern: **an MCP connector that lets a third-party AI client (Claude) act on one user's data in a product**, after that user signs in and agrees. Two estate projects build one: threkir (issue #1650, draft PR #1651, built) and FeohLedger (issue #890, researched 2026-12-17, nothing built). They chose different authorization servers and different token models. Under the estate rule "one standard per shared concern", the second way is the trigger to settle one standard before FeohLedger starts building.

## Sources (checked 2026-12-18)

- MCP authorization spec, current version **2026-07-28** (release tag published 2026-07-28; the previous one was 2025-11-25): https://modelcontextprotocol.io/specification/2026-07-28/basic/authorization
  - The authorization server MUST implement OAuth 2.1. The MCP server MUST publish RFC 9728 protected resource metadata. The authorization server MUST publish RFC 8414 or OIDC Discovery metadata.
  - Client registration: CIMD is a SHOULD for authorization servers and clients. DCR is a MAY and is "deprecated and retained for backwards compatibility with authorization servers that do not support Client ID Metadata Documents".
  - Clients MUST send the RFC 8707 `resource` parameter. Servers "MUST validate that access tokens were issued specifically for them as the intended audience" and "MUST NOT accept or transit any other tokens".
  - An insufficient scope SHOULD get a 403 with `error="insufficient_scope"`, which drives step-up authorization.
  - Authorization servers SHOULD return `iss` (RFC 9207), and the spec expects to make this a MUST.
  - MCP servers SHOULD NOT list `offline_access` in their own `scopes_supported`.
- Claude's connector client: https://claude.com/docs/connectors/building/authentication
  - Supported types: `oauth_dcr` and `oauth_cimd` (both on by default), `oauth_anthropic_creds` (entered in the developer portal), `custom_connection`, `static_headers` (custom connectors only), and `none`. Machine-to-machine `client_credentials` is not supported.
  - Claude uses CIMD only when the authorization server metadata advertises `client_id_metadata_document_supported: true` **and** lists `none` in `token_endpoint_auth_methods_supported`. Otherwise it falls back to DCR. For high-traffic directory servers the docs prefer CIMD or Anthropic-held credentials, because DCR registers a new client on every fresh connection.
  - Sign-in starts only on a **401** with `WWW-Authenticate: Bearer resource_metadata="…"`. The metadata's `resource` must equal the URL the user enters, and Claude uses only the first entry in `authorization_servers`.
  - S256 PKCE is used on every request. Callbacks: `https://claude.ai/api/mcp/auth_callback` for web, desktop, mobile and Cowork. Claude Code uses a loopback redirect (`localhost` and `127.0.0.1`) matched without the port.
  - Token endpoint: form-encoded requests, `invalid_grant` for a dead refresh token, rotation for public clients.
  - Timeouts: 10 s for discovery, registration and token; 30 s for refresh.
  - The authorization server must be reachable from Anthropic's egress range.
  - The consent screen must show the redirect URI's host, and should warn when only loopback redirects are registered.
- Claude review criteria and the Software Directory Policy, as read in the two research comments (threkir #1650, FeohLedger #890, both 2026-12-17): https://claude.com/docs/connectors/building/review-criteria , https://support.claude.com/en/articles/13145358-anthropic-software-directory-policy
- Supabase Auth OAuth 2.1 server: https://supabase.com/docs/guides/auth/oauth-server and https://supabase.com/docs/guides/auth/oauth-server/mcp-authentication
  - The docs list DCR, mandatory PKCE, the scopes `openid email profile phone`, and the custom access token hook applying to OAuth tokens. They don't mention CIMD or resource indicators.
  - Latest release: v2.200.0 (2026-12-17). These upstream items were all still **open** on 2026-12-18:
    - CIMD: supabase/auth#2895 (last updated 2026-10-31)
    - loopback redirects on any port: #2871 (2026-11-04)
    - RFC 8707 `resource` → `aud`: #2610 (2026-12-13) and PR #2894 (2026-11-08)
    - custom scopes: #2977 (2026-12-01)
    - a 400 on `resource`, `offline_access` or a public client: #2820 (2026-11-05). Threkir's local spike on v2.200.0 completed a sign-in anyway, so this one is to be re-checked on the hosted project.

## Where the two connectors differ

| Concern | threkir (built, PR #1651) | FeohLedger (planned, #890) |
|---|---|---|
| Stack | Supabase Edge Function (Deno), `@modelcontextprotocol/server` 2.5.0, stateless | FastAPI, `mcp==2.3.0` mounted at `/mcp`, `TokenVerifier` |
| Authorization server | **Platform:** Supabase Auth's OAuth 2.1 server, plus a consent page in the web app | **In-house:** a small OAuth 2.1 server on code the repo already has (`joserfc`, hashed secrets, signed single-use state), with a consent page in the SPA |
| Client registration | DCR only (Supabase has no CIMD yet) | CIMD first, then DCR; Anthropic-held credentials optional |
| Token | A JWT signed like a first-party session, with `aud = authenticated`. A `client_id` claim marks it, and a custom access token hook sets `role = mcp_connector`. | An opaque random token, stored hashed with its `resource`, and valid only where the MCP verifier looks it up |
| Audience (RFC 8707) | **Not bound** (upstream #2610). Compensated: the MCP server accepts only tokens with `client_id` and role `mcp_connector`. | Bound: the stored `resource` must equal the `/mcp` URL |
| Scopes | None: Auth refuses custom scopes (#2977). One grant covers every tool, and the consent screen describes it in plain words, including tools a flag may turn on later. | `ap:read` now; `ap:approve` later through a 403 `insufficient_scope` step-up. Scopes narrow access, and role and segregation-of-duties gates still run per tool. |
| Least privilege below the MCP server | A closed-by-default Postgres role with column grants and restrictive per-table policies. Its definer functions are the only write path. | Tool code calls internal services with the user's permissions rebuilt (`resolve_session_membership`, `effective_permissions`); no database role |
| Refusal at other entry points | Needed, because the token is a valid session JWT. A wrapper on every Edge Function, a check in every web bearer handler, the Go worker's single verifier, and Realtime. Guard tests find these entry points by behaviour. | Mostly structural: an opaque MCP token isn't a session JWT, so `get_authenticated_user` already rejects it. That still needs a test. |
| Revocation | Takes effect on the next request: a per-call `GET /auth/v1/user` (403 once the grant is gone), plus `private.mcp_session_live()` in every policy and definer function | Takes effect on the next request: the token row is revoked, and membership and permissions are re-resolved on every call |
| Tenancy | One user, no tenant | The tenant comes from the grant, chosen on the consent screen, never from a header |
| Rate limit | Per user: 30 a minute and 1,000 a UTC day. A refused call spends nothing, an unreachable limiter refuses (fails closed), and the refusal is a tool result with `isError` and the wait. | `check_rate_limit` scope `mcp`, **per grant**; the windows aren't decided |
| Feature gating | `MCP_CONNECTOR_ENABLED` makes every path, discovery included, a 404. Each tool group has a `private.feature_flags` row that is off when absent, read once per request, and leaves `tools/list` honest. Sensitive data also needs the user's own consent stamp. | A plan entitlement or new feature flag (a product decision still open) |
| Audit | Tool calls recorded with argument names only (§ 3051); grants, refreshes and revokes not yet | `dispatch_audit` on grant, refresh, revoke and every tool call, recording argument shapes only |
| Consent screen | Client name and redirect host; a warning when a Claude/Anthropic-named client returns to another host; follows only `https:` or loopback redirects; plain-language can / change / cannot lists in seven locales | Client name, redirect host, an org picker and scopes |
| Connected apps | A Settings card listing Auth's grants, removed behind a confirm dialog | An org settings list: admins see every grant, users see their own |

Neither is wrong for its stack. They differ because one product already has a platform authorization server and the other has none. The standard should therefore fix the **contract**: what a connector must guarantee and how that's proven. It should pick the authorization server per stack, by a rule, not name one product.

## Proposed standard

### 1. Authorization server: reuse the product's own sign-in, never a second identity

- **Use the authorization server that issues the product's own sessions when it meets the conformance list in § 2.** If it has gaps, use it anyway and record a compensation for each gap (§ 3), as long as every gap is tracked upstream. Otherwise, build a small in-house OAuth 2.1 authorization server on the product's existing session, secret-hashing and signed-state code, with a maintained JOSE library.
- **Rejected: a hosted identity provider** (Auth0, WorkOS, Stytch and similar). Users would have a second login next to the product's own, and it adds a sub-processor that holds user identities. Revisit if a project needs enterprise SSO in Claude (Enterprise Managed Auth), which those providers already implement.
- **Rejected: the MCP SDKs' embedded authorization servers.** The Python SDK's `auth_server_provider` is documented as predating the current spec and not for new servers (FeohLedger #890).
- The MCP server is **only a resource server**. It holds no secret key and no service role (threkir § 3031, FeohLedger #890 point 1).

### 2. Conformance list (every connector, whatever the stack)

1. RFC 9728 protected resource metadata. Its `resource` is exactly the URL users enter, and our authorization server is the first and only entry in `authorization_servers`.
2. Every missing, invalid, expired or revoked token gets a **401** with `WWW-Authenticate: Bearer resource_metadata="…"`, sent before the MCP SDK parses the body.
3. Authorization server metadata (RFC 8414) with `code_challenge_methods_supported: ["S256"]`, `iss` in authorization responses (RFC 9207), and `authorization_response_iss_parameter_supported: true`.
4. **Client registration order: CIMD, then DCR, then optionally Anthropic-held credentials for the directory listing.** CIMD means `client_id_metadata_document_supported: true` plus `none` in `token_endpoint_auth_methods_supported`, and a metadata fetch guarded against SSRF, with a timeout and a cache. DCR stays on as long as Claude falls back to it. A DCR registrant's name is untrusted text (see § 7).
5. Redirects: `https://claude.ai/api/mcp/auth_callback` exactly, plus loopback `http://localhost/callback` and `http://127.0.0.1/callback` matched without the port, for Claude Code.
6. Grants: authorization code with S256 PKCE only; refresh tokens rotated, with `invalid_grant` for a dead one; a form-encoded `/token`; JSON `/register`.
7. Responses within 10 s for discovery, registration and token, and 30 s for refresh. Reachable from Anthropic's published egress range, so check any WAF.
8. **The audience is the MCP resource (RFC 8707).** The resource server refuses a token issued for anything else and never passes a token through to another service.

### 3. Token shape: the consenting user, one product, one tenant, least privilege enforced below the MCP server

- The token **acts as the consenting user**: in a multi-tenant product, that user in the one tenant picked on the consent screen, with the tenant taken from the grant. It is never a service role, an org-wide API key or a shared credential.
- **Every tool call runs the product's own authorization again:** row policies, role and permission gates, segregation of duties. Scopes only narrow what that allows. A tool filters by the token's user even where a sharing policy (a coach, a public row) would show more.
- **Least privilege is enforced where the data is, not only in the MCP server.** Pick one of these:
  - **(a) An opaque token**, stored hashed, that only the MCP verifier accepts. This is the default for an in-house authorization server: the token opens nothing else by construction.
  - **(b) A platform session token** (such as a Supabase JWT). Here the token is a valid session everywhere, so the project MUST:
    - mark it by a claim the platform sets (`client_id`);
    - give it a database role that is **closed by default**: column grants on what the tools read, plus restrictive policies limiting it to the token's own rows while the grant lives;
    - refuse it at **every other entry point**: server functions, web handlers, workers, storage and realtime;
    - check all of this with guard tests that find the entry points by what they do, not from a list.
- Where the platform cannot bind the audience, scopes or CIMD, each gap is a **recorded deviation** naming the upstream issue, the compensation, and what removes it when the issue lands.

### 4. Scopes and consent to writes

- Start with a single read scope (`<product>:read`). Each write capability gets its own scope (`<product>:<verb>`), requested by step-up: a 403 `insufficient_scope` naming every scope the call needs at once.
- Tool annotations follow Claude's review criteria: a `title`; `readOnlyHint` on reads; `destructiveHint` where a write deletes or overwrites; a name of 64 characters or fewer; no catch-all query tool; specific errors; no money movement without a human in the loop.
- **Where the authorization server cannot issue custom scopes**, the consent screen names every capability the grant could ever reach, including those a server flag turns on later, because a grant isn't asked for again when a flag flips. Each write group sits behind its own fail-closed flag (§ 6). This is a deviation, and it ends when scopes arrive.

### 5. Revocation

- Revocation takes effect **on the next request**, not when the token expires. The resource server, or the database policies it relies on, checks that the grant is live on every call.
- Users get a **Connected apps** list in settings, with client name, redirect host and the date of the grant. Removing one is confirmed, not undoable, because the client has to sign in again. In a multi-tenant product, admins see and can revoke every grant in their tenant.
- If a user is removed or demoted, or their account is deleted, the next call loses access. Account deletion removes their grants.

### 6. Gating, rate limits and audit

- **A master switch, off by default:** with it off, every path of the connector, discovery included, is a 404. It is turned on through the project's audited production-config path, after the sign-offs (owner, CISO or Security Analyst, counsel where personal or regulated data is exposed).
- **One fail-closed flag per tool group** (reads of sensitive data, each write group). The flags are read per request, so `tools/list` only shows what is enabled; a failed read counts as off. Data a flag gates is also unreadable at the data layer while the flag is off, not just hidden from `tools/list`. Special-category data (health, financial identifiers) additionally needs the user's own in-product consent.
- **A rate limit per principal (user, or user plus tenant), not per client,** so connecting a second client doesn't double it.
  - Two windows: a burst window above any real conversation and a daily cap.
  - A refused call spends nothing.
  - If the limiter can't be reached, the call is refused (fail closed).
  - The refusal is a tool result with `isError: true` and the wait, not a JSON-RPC error.
  - The numbers live in one place that changes through review.
- **An audit event for each grant, refresh, revoke and tool call,** recording the tool name, the argument shapes and the outcome. Never values, personal data or tokens.

### 7. Consent copy

- **Show:** the client name, with the redirect host next to it; what the client can see, what it can change, and what it can never reach, in plain words rather than scope strings; and, in a multi-tenant product, the tenant.
- **Warn:** when the client name claims a brand (Claude, Anthropic) but the redirect host isn't that brand's or a loopback address, and when the only redirects are loopback.
- **Redirect:** follow the answer's redirect only to `https:` or to a loopback `http:` address.
- **Disclose:** the privacy policy and the sub-processor list name the AI provider as a recipient the user chooses. Every shipped locale carries the copy, and a test pins the consent screen, the policy and the tool list to each other.

### 8. Tests every connector ships

1. **Discovery and challenge:** the metadata body, and the 401 header on a missing, malformed, expired or revoked token.
2. **Wrong tokens refused at the MCP server:** a first-party session token, a token for another resource, a forged token.
3. **Connector token refused everywhere else:** a guard that finds every entry point accepting a user credential, by behaviour, and fails when one doesn't refuse.
4. **Isolation:** user A can't read user B, including through sharing, coach or public policies and across tenants. For model (b), a database test of the role's closure: no grant through PUBLIC, no unlisted column, nothing in storage or realtime.
5. **Revocation on the next call**, end to end against the real authorization server.
6. **Rate limit:** the ceiling, a refused call spending nothing, and fail-closed behaviour when the limiter is unreachable.
7. **Flags:** off removes the tool from `tools/list` *and* makes the data unreadable at the data layer.
8. **Annotations:** every tool has a title and hints, and names are 64 characters or fewer.
9. **No secret key in the MCP server:** a static guard.
10. **Before submission:** the MCP Inspector CLI against staging, then the connector added as a custom connector in Claude (web and Claude Code), and a sandbox account filled with sample data for Verified review.

Run memory-heavy suites one at a time, and leave end-to-end runs to CI.

## What is threkir-specific (not part of the standard)

- The Supabase mechanics: the custom access token hook, the `mcp_connector` role, the `pg_depend` closure walk over `to public` policies, `private.mcp_session_live()` on `auth.sessions`, Realtime's `apply_rls` behaviour, and the per-call `GET /auth/v1/user`. These are how threkir meets § 3(b) and § 5. A Python or in-house stack meets them differently.
- The data rules: summaries only; no GPS tracks, heart rate or HealthKit / Health Connect / Strava / Garmin runs; food behind health-data consent. These come from threkir's health-data and store policies.
- The specific numbers (30 a minute, 1,000 a day) and the seven locales.

FeohLedger-specific: tenant selection on consent, segregation-of-duties gates per tool, and the money-movement rule for `ap:approve`.

## How threkir would move onto the standard

Threkir built ahead of the standard (decision § 3050 records it) and already meets most of it. To close the rest:

1. **Audit events** (§ 6): **tool calls closed** (decisions § 3051, migration `20280222100000`): every `tools/call` writes one `mcp_tool_calls` row with the tool, the argument names only and the outcome, kept 90 days, readable by the runner and in their export. Grant, refresh and revoke are Supabase Auth's own events, which the `mcp` function never sees; whether Auth's audit log records them for OAuth clients on the hosted project is not yet checked.
2. **Rate limit per principal**: already per user. No change.
3. **Stays on Supabase Auth, as a recorded deviation** from § 2.4 (CIMD), § 2.5 (loopback on any port), § 2.8 (audience) and § 4 (scopes), each compensated as § 3036, § 3039 and § 3032 describe. Each deviation ends when its upstream item lands: supabase/auth#2895 (CIMD), #2871 (loopback), #2610 / PR #2894 (audience), #2977 (scopes). Then, in that order: advertise CIMD; bind `aud` to the MCP URL and check it in the `mcp` function, *keeping* the role and the refusals; split the writes into a `training:write` scope with step-up. Moving threkir to an in-house authorization server was rejected: it would add a second sign-in implementation beside Supabase Auth only to close gaps that upstream is already fixing, and the compensations are tested.
4. **Re-check supabase/auth#2820** (400 on `resource` / public client) on the hosted project before it goes live. It is already a deployment checklist step.
