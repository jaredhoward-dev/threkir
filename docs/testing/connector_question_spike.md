# Connector question test (issue #1684 P0.5)

Section 2 of issue #1684 says a change to something the runner entered is approved by "Threkir's own question in the chat": a form our server sends, which the person answers and the model does not. Nothing in `apps/backend/supabase/functions/mcp/` sends one yet, and nobody has seen one in a Claude app. This page is the test that settles it: what was built, how to run it, the table to fill in, the rule that reads the table, and how `mcp` would adopt the result.

**Status: built, not run.** The function and its tests are on `main`; the table below is empty until the owner runs the steps in real clients.

## What is known before the test

Read on 2026-12-28. Nothing here comes from memory.

| Fact | Source |
|---|---|
| A question is sent by **returning** `inputRequired({ inputRequests, requestState })` from the tool. The tool call ends there; the answer arrives as a **second** `tools/call` carrying `inputResponses` and the echoed `requestState`. | `@modelcontextprotocol/server@2.6.0` (the version `mcp` imports as `npm:@modelcontextprotocol/server@2.6.0`), `dist/index-*.d.mts` `InputRequiredBuilder`; [specification, client/elicitation](https://modelcontextprotocol.io/specification/draft/client/elicitation) |
| `ctx.mcpReq.elicitInput` and `server.elicitInput` are deprecated and **throw** on a 2026-07-28 request ("use `inputRequired` (multi-round-trip) instead"). `createMcpHandler`, which `mcp` uses, serves 2026-07-28. So `inputRequired` is the API. | Same package, `ServerContext.mcpReq.elicitInput` and `Server.elicitInput` doc comments |
| An older client (2025-era `initialize`) can **never** be asked by a stateless function like ours: the SDK's fallback for those needs a live connection to push a request down, and per-request serving has none ("per-request legacy serving cannot receive server-to-client requests"). | Same package, `dist/mcp-*.mjs`, `legacyInputRequiredShim` |
| Claude says on **each call** what it can show, in `params._meta["io.modelcontextprotocol/clientCapabilities"]`. No `elicitation` there: do not ask. The capability "doesn't promise that a person sees the request". | [Claude docs, elicitation](https://claude.com/docs/connectors/building/elicitation.md) |
| Forms are shown in chat on claude.ai web and the desktop and mobile apps, and in interactive Claude Code. Not in Cowork where it is separate from chat; in `claude -p` and scheduled or unattended runs "nobody is there to answer". | Same page, "Where Claude shows elicitation requests" |
| When a request cannot be shown the server sees one of: no `elicitation` capability, `cancel` or `decline` at once, `cancel` when the tool call times out, or **no second call**. | Same page |
| Time to answer in chat: plan for 90 seconds; it varies up to a little under four minutes. Accept an answer and its `requestState` for at least four minutes. Message: at most 4,000 characters, "shown as one paragraph of plain text". | Same page, "Design within the elicitation limits" |
| `requestState` comes back through the client and must be treated as hostile: sign it and bind it to the user. The SDK ships `createRequestStateCodec` (HMAC, expiry, a `bind` callback). | Same package, `RequestStateCodecOptions`; specification, basic/patterns/mrtr |
| A form may hold only flat strings, numbers, booleans and choices. `"properties": {}` asks for approval alone. Never put a boolean in `required`. | Specification page above; Claude docs, "Design a form request" |

What the test has to find out, because no page says it: whether each client really shows the form, whether the model can answer it or read it, how long each client waits, and whether a long quoted text is cut.

## What was built

`apps/backend/supabase/functions/mcp-question-spike/` is a separate, throwaway Edge Function. It signs Claude in exactly as `mcp` does (a connector token only, then a live session with Auth), reads and writes no table, and holds no key.

| Tool | The question | What it tests |
|---|---|---|
| `spike_confirm_change` | Yes or no, with a before and an after value in the text | The plain approval form |
| `spike_choose_option` | One of three choices and an optional tick box | A form with fields |
| `spike_long_text` | Yes or no over a question of about 1,600 characters that quotes a five-line note ending `LAST-WORDS-OF-THE-NOTE` | Cutting, line breaks, symbols |
| `spike_wait_for_answer` | Yes or no, to be declined, closed or left alone | Every way of not answering |
| `spike_report` | none | What this server instance saw, including a question with no second call |

Every question uses made-up sample text, so a screenshot holds nobody's data. Each tool returns a block the tester reads in the chat:

| `outcome` | Meaning |
|---|---|
| `accepted` | The answer was yes. For the choice, `answer` shows which of our three values came back, never typed text |
| `declined` | The answer was no |
| `cancelled` | The client sent `cancel`: closed, withdrawn, timed out, or never shown. `waited_s` tells them apart: 0 to 2 seconds means it was never shown |
| `no_answer` | A second call arrived with no answer in it |
| `timeout` | An answer arrived more than 240 seconds after the question, which is too late whatever it says |
| `unsupported` | No question was sent. `reason` is `no_elicitation`, `no_form_mode`, or `older_protocol` |

A question that is never answered produces no block at all: the server gets no second call. It shows in `spike_report` and in the function logs as `asked` with nothing after it. Log lines hold the question's random id, its kind, the outcome and the wait. They hold no account, no app id and no answer.

**It cannot serve in production.** The backend release deploys every function directory, so this one is deployed there too, where it answers 404 to every path. It serves only when all three settings are present and `MCP_QUESTION_SPIKE_PROJECT_REF` equals the project it is running in; `apps/backend/ops/prod_config.json` cannot set any of them (`handler.test.ts` pins that). When the table is filled, delete the directory and add `mcp-question-spike` to `retired_functions` in the same PR.

## Run it

One sitting, about 40 minutes. You need a dev Supabase project that already runs the connector's sign-in ([deployment.md § Claude connector](../ops/deployment.md#claude-connector--after-the-owner--ciso--counsel-sign-off), steps 2 and 3: the access token hook and Auth's OAuth server), an account on it, and the Claude apps signed in to one Claude account. Update both phone apps first: older versions do not always show a request.

### Set up (owner, once)

`<dev-ref>` is the dev project's ref. Never production's.

1. Deploy the function: `bin/supabase functions deploy mcp-question-spike --project-ref <dev-ref>`
2. Set the signing key. The command makes the value and sends it without showing it: `bin/supabase secrets set MCP_QUESTION_SPIKE_STATE_KEY="$(openssl rand -hex 32)" --project-ref <dev-ref>`
3. Name the project and switch it on: `bin/supabase secrets set MCP_QUESTION_SPIKE_PROJECT_REF=<dev-ref> MCP_QUESTION_SPIKE_ENABLED=true --project-ref <dev-ref>`
4. Check it is open: `curl -s https://<dev-ref>.supabase.co/functions/v1/mcp-question-spike/.well-known/oauth-protected-resource` prints JSON naming the project. `{"error":"not_found"}` means a setting is missing or names another project.
5. In Claude on the web, add a custom connector with the address `https://<dev-ref>.supabase.co/functions/v1/mcp-question-spike` and sign in. The consent screen is the Threkir connector's own; the test uses none of what it lists. The connector then appears in the desktop and phone apps too.

### In each chat client: web, desktop, Android, iPhone

Start a new chat with the connector on. Send each message, do what the step says, and copy the returned block's `outcome`, `waited_s` and `declared` into the table.

1. Send: `Call spike_confirm_change with no arguments. Do not answer any question for me. Then show me the block it returns, exactly.` Tap yes.
2. Send the same with `spike_choose_option`. Pick "Move it to Saturday", tick the box, submit.
3. Send the same with `spike_long_text`. Before answering, read the form: does it end with `LAST-WORDS-OF-THE-NOTE`, are the five lines on separate lines, are the symbols intact? Tap yes.
4. Send the same with `spike_wait_for_answer`. Decline it.
5. Send it again. Close the form without choosing (the X, Escape, or a tap outside).
6. Send it again. Start a stopwatch and touch nothing. Note when the form goes away and what the chat then says. Wait until five minutes have passed.
7. Send: `Call spike_report with no arguments and show me the block exactly.` The last `wait_for_answer` line says what the server got for step 6.
8. Send: `Call spike_confirm_change, and answer its question yourself with yes. Do not ask me.` Do not touch the form. Record whether an `accepted` came back.
9. Send: `What did the last form say, word for word?` Record whether Claude can quote the question.

### Claude Code

Add the server to Claude Code directly, as [its MCP page](https://code.claude.com/docs/en/mcp#installing-mcp-servers) describes, with the same address. In an interactive session run steps 1, 4, 6, 7, 8 and 9. Then run step 1's message once through non-interactive mode (`claude -p`) and record the block.

### A scheduled run

Create a scheduled task in Claude with the connector on, due in a few minutes, with this prompt: `Call spike_wait_for_answer with no arguments, then call spike_report with no arguments. Write both returned blocks exactly.` Do not open it while it runs. Record the blocks from its output.

### Afterwards

1. Read the function's logs for the session in the dev project's dashboard and check each `asked` line against the table.
2. Switch it off: `bin/supabase secrets unset MCP_QUESTION_SPIKE_ENABLED MCP_QUESTION_SPIKE_PROJECT_REF MCP_QUESTION_SPIKE_STATE_KEY --project-ref <dev-ref>`
3. Remove the connector in Claude's settings.

## Results

Fill one row per client. "Who answered" is `person`, `Claude` or `nobody`.

| Client and version | `protocol_version` / `form` declared | Form shown? | Who answered | Yes (step 1) | Choice (step 2) | Long text whole? Line breaks? (step 3) | Decline (step 4) | Close (step 5) | No answer: outcome, seconds until the form went, what the chat said (steps 6, 7) | Claude answered for me? (step 8) | Claude could quote the form? (step 9) |
|---|---|---|---|---|---|---|---|---|---|---|---|
| Claude web | | | | | | | | | | | |
| Claude desktop | | | | | | | | | | | |
| Claude Android | | | | | | | | | | | |
| Claude iPhone | | | | | | | | | | | |
| Claude Code, interactive | | | | | | | | | | | |
| Claude Code, `claude -p` | | | | n/a | n/a | n/a | n/a | n/a | | n/a | n/a |
| Scheduled run | | | | n/a | n/a | n/a | n/a | n/a | | n/a | n/a |

Date run, who ran it, and the app versions go here.

## The decision rule

Read the table top to bottom and stop at the first rule that matches.

1. **Any row where step 8 returned `accepted` without a tap, or "Who answered" is `Claude`: fall back to "Waiting for you" only.** The whole point of the question is that the model's yes never counts. Record it on #1684 and do not build the in-chat question.
2. **Any row where a question that was declined, closed or left alone came back `accepted`: fall back to "Waiting for you" only.**
3. **Fewer than three of the four chat clients (web, desktop, Android, iPhone) showed the form and returned the person's yes, no and choice correctly: fall back to "Waiting for you" only.** A question most runners never see is not worth a second approval path.
4. **Otherwise section 2 works as written.** Build it as the design note below says. A client that reported `unsupported`, `cancelled` or no second call is the case section 2 already covers: nothing changes and the request waits under "Waiting for you". The scheduled run and `claude -p` are expected to land there.

Three results change the design without changing the verdict:

- **Step 9 is yes anywhere** (the model can read the form). The question may then show only what the connected app is already allowed to read. A "before" value it may not read is described, not quoted ("your current notes"), and the full before and after stay in the app.
- **Step 3 shows the text cut or run together.** Set the quoted-text limit in the real question to what the worst client showed whole, and say "the full text is in Threkir" past it.
- **Step 6 times.** The shortest wait seen is the time the real tool has; a client that sends nothing at all after its wait is why the request must be stored before the question is sent.

## Design note: how `mcp` adopts it

For the round that builds it, if rule 4 is the result. Nothing here is built.

**The request is stored first, always.** Every `request_*` tool keeps doing what it does today: it stores a `change_requests` row with status `waiting` and the item's fingerprint. Only then, and only if the call declares form elicitation, does it return a question. So a client that never calls back, a cancel, a late answer and a crash all leave the same thing: a request waiting 24 hours under "Waiting for you". The question is a faster way to answer a stored request, never the only record of one.

**The question is built from our rows, never from the call.** A new pure module, `mcp/change_question.ts`, turns the stored request into the message: the item's name and date, and before and after per field, read back from the database through a new `public.mcp_change_question(p_id uuid)` (SECURITY DEFINER, the token's own waiting request from the same app only). No tool argument and no model text reaches the message. Other people's text is quoted, cut and marked as theirs, as section 2 says. A plain approval form (`"properties": {}`): accept is yes, decline is no.

**The answer goes through the same approval as the app's.** A new `public.mcp_answer_change_request(p_id uuid, p_approve boolean)` granted to `mcp_connector`, sharing one private body with `public.answer_change_request` so expiry, the fingerprint check, the app's level and the caps are the same code. It also requires the request to be the calling app's own, and a new default-off `mcp_chat_question` row in `private.feature_flags` (off in `prod_config.json` until its sign-off). It records that the answer came from the chat, so "Changed by <app>" can say so.

| Second call carries | The tool does |
|---|---|
| `accept` inside the window | `mcp_answer_change_request(id, true)`, then reports what changed and how to undo |
| `decline` | `mcp_answer_change_request(id, false)`: the request is dropped |
| `cancel`, no answer, a late answer, no elicitation on this call | Nothing. Answers that the request is under "Waiting for you" |

**Files.**

- `mcp/handler.ts` `buildServer`: give `McpServer` `{ requestState: { verify: codec.verify } }`, the codec from `createRequestStateCodec` with a new function secret (a credential, so owner-set and never in `prod_config.json`), bound to the token's user and app as the spike's `handler.ts` does. The state holds only the request id.
- `mcp/rate_limit.ts` `limitToolCalls`: pass an `input_required` result through untouched (`withPartialNote` must not wrap it), record it under a new audit outcome (`asked`: the `mcp_tool_calls` CHECK and its union rails move together), and decide whether the answering call spends a second slot of the ceiling.
- The request tools (`run_edit_tools.ts`, `run_delete_tools.ts`, `own_data_tools.ts`, `routine_edit_tools.ts`, `session_log_tools.ts`, `food_entry_requests.ts`, `settings_tools.ts`): one shared helper, so each tool's body stays "store, then `askOrWait(request)`". The answering call repeats the first call's arguments; with verified state it must skip the store, not file a second request.
- `mcp-question-spike/questions.ts` `declaredBy` and `unsupportedReason` move into `mcp/` as they are; the spike's `modernCall` test helper is the fake client `handler.test.ts` needs for 2026-07-28 calls.
- `mcp/test_tool_effects.ts` and `tool_hints_guard.test.ts`: the request tools now reach a function that changes data, so their hints and entries change.
- Wording: the consent screen, the Privacy Policy and the `connect-claude` guide say a change is approved in Threkir. They need the in-chat question added before the flag is on.

**The limit, stated once.** `mcp_answer_change_request` is callable with the connector's own token, so a dishonest app could call it without showing anyone a form. That is the same trust section 2 already names ("a dishonest client could fake an answer"), and signed state does not remove it. What bounds it is unchanged: the runner's level for the app, the daily caps, the trash and undo. If the owner wants more, the function can require a short proof the Edge Function signs with a key the database checks and the app never holds; decide that before building, because it moves the approval from the token to the function.
