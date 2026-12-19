# Claude connector: Supabase OAuth server spike (2026-12-18)

Issue #1650. The question: does Supabase Auth's OAuth 2.1 server (beta) complete the sign-in Claude's connector client runs, and does the token it issues read training data under RLS? The research comment on #1650 named upstream issue supabase/auth#2820 (a 400 on the consent lookup with `resource`, `offline_access` or a public client) as the blocker to settle first.

**Scope: the local stack only.** Auth image `gotrue:v2.200.0` (the latest release, 2026-12-17, pinned through the CLI's gitignored `supabase/.temp/gotrue-version` override), CLI 2.84.2 (the CI pin), the `[auth.oauth_server]` block in `config.toml`, the CLI's default local ES256 signing key. No hosted project was touched, so **hosted behaviour is not tested**: the hosted dev project's Auth version, signing keys and gateway may differ.

Reproduce, from the repo root:

```
heavy bin/supabase start -x studio,imgproxy,vector,logflare,supavisor,realtime,edge-runtime,storage-api
heavy node apps/backend/scripts/spike/claude_connector_oauth.mjs
heavy bin/supabase stop
```

The script prints one line per step with its HTTP status and error code. It never prints a token, code, key or password; for JWTs it prints claim names and only `aud`, `client_id`, `role`, `iss` and `scope`. To test another Auth version, write it to `apps/backend/supabase/.temp/gotrue-version` before `start`.

## Result

The full Claude web flow passes locally. #2820 does not reproduce on v2.200.0. Five gaps remain, none of which blocks a personal connector, and two of which the MCP function has to close itself.

| Step | Result |
|---|---|
| Discovery, issuer-relative (`/auth/v1/.well-known/oauth-authorization-server`, and the OIDC one) | 200 |
| Discovery, RFC 8414 path-inserted (`/.well-known/oauth-authorization-server/auth/v1`) | 404 locally: the local gateway routes only `/auth/v1/*`. Supabase documents this path for hosted projects; not checked there |
| Metadata: `none` auth method, S256, `offline_access` in `scopes_supported` | Listed (also lists `plain` PKCE) |
| Metadata: CIMD (`client_id_metadata_document_supported`) | Absent, so Claude falls back to DCR (#2895 still open) |
| DCR, public client, `token_endpoint_auth_method: none`, Claude callback | 201, `client_type: public`, no secret |
| DCR, loopback `http://localhost:<port>/callback`, and portless `http://127.0.0.1/callback` | 201 |
| No `apikey` header needed on discovery, DCR, authorize, token (local gateway) | Confirmed locally; hosted not checked |
| Authorize + consent lookup, public client: `openid`; `+offline_access`; `+resource`; all together (Claude's request) | 302 to `/oauth/consent?authorization_id=…`, then `GET /oauth/authorizations/{id}` 200 in every case (**#2820 does not reproduce**) |
| Consent lookup payload | `authorization_id, client {id, name}, redirect_uri, scope, user`: enough for a consent screen |
| Deny | 200, redirect to the client with `error=access_denied` and the same `state` |
| Custom scope `training:read` | Refused: `invalid_request`, `unsupported scope: training:read` (#2977) |
| Claude Code loopback, registered port | Passes |
| Claude Code loopback, a different port, or `127.0.0.1` for `localhost` | 400 `validation_failed` (invalid redirect_uri): **Claude Code cannot connect** until #2871 lands |
| Approve, code exchange (form-encoded, PKCE, `resource` sent) | 200, `refresh_token` present, `expires_in` 3600; no `scope` field in the response |
| Code replay | 400 `error=invalid_grant` |
| Access token | ES256 with `kid`; claims `aal, amr, app_metadata, aud, client_id, email, exp, iat, is_anonymous, iss, phone, role, scope, session_id, sub, user_metadata`; `aud = authenticated`, `role = authenticated`, `client_id` = the DCR client id, `scope` = the granted scopes. A first-party session token has the same claims minus `client_id` and `scope` |
| Audience | **Not bound to the MCP resource** (`aud = authenticated`, #2610 / #2894) |
| RLS: own runs | Read (14 rows for the second seed user) |
| RLS: another user's runs | 0 rows, with a positive control (the owner's session reads 225) |
| RLS: a coach's OAuth token reading an athlete's runs | **Reads them** (14 rows): the coach-read policy applies to OAuth tokens too, so every tool must filter `user_id = auth.uid()` |
| Refresh, public client | 200, refresh token rotated |
| Rotated-out refresh token | The immediate parent stays usable (GoTrue's concurrency allowance); a grandparent is refused after the 10 s reuse interval |
| Error shape on a dead refresh token | **400 with `error_code: refresh_token_already_used` / `refresh_token_not_found`, no `error: invalid_grant`**. Claude's docs ask for `invalid_grant`, "not `invalid_request` or a custom code". Code-exchange errors do carry `error=invalid_grant` |
| Reuse detection revokes the family | No: the newest token in the family kept working after a grandparent replay |
| List grants `GET /user/oauth/grants`, revoke `DELETE /user/oauth/grants?client_id=` | 200 (1 grant), 204 |
| Refresh after revoke | Refused (400, same non-OAuth error shape) |
| Access token after revoke | **Still reads data through PostgREST until it expires** (up to an hour): PostgREST verifies the signature only. Closed by the `mcp_connector` role's live-session policy (decisions § 3036); not re-run through this script |

## What the build has to do because of this

Build status (2026-12-18, decisions § 3031): the first three bullets are done in `functions/mcp/`. The function checks every token with `GET /auth/v1/user`, which answers 403 `session_not_found` once the grant is revoked (verified locally), so revocation needs no table of our own; a token without `client_id` is refused; every query filters on the token's user.

The token itself is narrowed in the database (decisions § 3036, migration `20280219100000`): Auth's custom access token hook gives a token carrying `client_id` the `mcp_connector` role, which PostgREST runs as. That role selects only the columns the MCP function reads, of the token user's own rows (a restrictive policy keeps the coach, club and public-row policies from widening it), writes nothing, holds nothing in Storage, and reads nothing once the token's `auth.sessions` row is gone, so a revoked grant stops at PostgREST at once rather than after an hour. `aud` stays `authenticated` (still #2610). Every other Edge Function that takes a user's JWT wraps its handler in `refuseConnectorTokens` (`functions/_shared/connector_token.ts`), and the web's coach, route and plan handlers call `isConnectorToken` (`apps/web/src/lib/core/connector_token.ts`) after `parseAuthHeader`: a token carrying `client_id` or role `mcp_connector` gets 403 `connector_token_not_allowed`, because those functions act with the service role once they know the caller (decisions § 3039). `connector_token.test.ts` on each side fails when a function or handler that reads a bearer skips the check; `mcp` is the one exemption.

The consent screen and the connected-apps card are built on web (decisions § 3032, [web_app_auth.md § Threkir as an OAuth server](../features/web_app_auth.md#threkir-as-an-oauth-server-the-consent-screen-issue-1650)): the screen describes the read-only access in plain words in place of the refused `training:read` scope, and the card lists and revokes Auth's own grants.


- **Revocation check in the function.** On every call, confirm the token's `session_id` still exists (an RPC over `auth.sessions`, or our own `mcp_grants` row the revoke deletes), so a revoked grant stops at once rather than after an hour.
- **Treat a token without `client_id` as not ours** (401). Together with the grant check this stands in for the missing audience binding.
- **Filter every query on `user_id = auth.uid()`**: the coach-read policy is live for OAuth tokens.
- **Gate `training:read` in our own grant table**, not as an OAuth scope, until #2977 lands.
- **Refresh error shape**: if Claude does not treat the custom code as a dead refresh, users see failures instead of a re-auth prompt. Raise upstream; until fixed, test it from the real Claude client on the dev project.
- **Claude Code**: blocked by #2871 for the OAuth path; the stdio fallback below covers it.

## Fallbacks, if hosted behaves differently

Ranked by how soon the owner can read his own training from Claude.

1. **Personal custom connector with a static bearer token.** Claude's docs list `static_headers` for custom connectors on every plan, entered once by the person adding the connector, with standard header names such as `authorization`. An Edge Function that accepts a long-lived per-user token, stored hashed (the `plan_calendar_feeds` pattern), and maps it to the user through a security-definer read scoped to that user. Effort: about a day (table, rotate and revoke RPCs, the function, tests). Cost: nothing beyond the current plan. Downside: the function must enforce the user scoping itself because the token is not a Supabase JWT, so RLS does not apply directly; not acceptable for the directory listing.
2. **Local stdio MCP server for Claude Code only**, signing in with the owner's own Supabase session (refresh token kept in the OS keyring). Effort: half a day. Cost: none. RLS applies as usual. Claude Code only; not the Claude apps or Duet.
3. **An OAuth shim in the Edge Function** wrapping Supabase sign-in. Not recommended: it rebuilds the authorization server this spike shows already works, and doubles the security surface.

## Not tested here

- Anything on a hosted project: the Auth version it runs, whether the dev project uses asymmetric signing keys (`@supabase/server` requires them), the path-inserted discovery URL, whether its gateway wants an `apikey` header on the OAuth endpoints, reachability from Anthropic's egress range.
- Protected resource metadata and the 401 `WWW-Authenticate` handshake: those are served by the MCP function (`@supabase/server`), which does not exist yet.
- A real Claude client end to end.
