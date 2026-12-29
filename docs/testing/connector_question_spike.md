# Connector question test (issue #1684 P0.5)

Section 2 of issue #1684 says a change to something the runner entered is approved by "Threkir's own question in the chat": a form our server sends, which the person answers and the model does not. `apps/backend/supabase/functions/mcp/` now sends one for food entry requests, switched off (see Built, switched off below), and nobody has seen one in a Claude app. This page is the test that settles it: what was built, how to run it, the table to fill in, the rule that reads the table, and how `mcp` would adopt the result.

**Status: the test is built, not run. The question itself is built in `mcp` and switched off** ([§ Built, switched off](#built-switched-off-how-mcp-asks), decisions § 3563). The spike function and its tests are on `main`; the table below is empty until the owner runs the steps in real clients, and that run still decides whether the switch is ever turned on.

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
4. **Otherwise section 2 works as written.** It is built and off ([§ Built, switched off](#built-switched-off-how-mcp-asks)); turn it on as that section says. A client that reported `unsupported`, `cancelled` or no second call is the case section 2 already covers: nothing changes and the request waits under "Waiting for you". The scheduled run and `claude -p` are expected to land there.

Three results change the design without changing the verdict:

- **Step 9 is yes anywhere** (the model can read the form). The question may then show only what the connected app is already allowed to read. A "before" value it may not read is described, not quoted ("your current notes"), and the full before and after stay in the app.
- **Step 3 shows the text cut or run together.** Set the quoted-text limit in the real question to what the worst client showed whole, and say "the full text is in Threkir" past it.
- **Step 6 times.** The shortest wait seen is the time the real tool has; a client that sends nothing at all after its wait is why the request must be stored before the question is sent.

## Built, switched off: how `mcp` asks

Built on 2026-12-29 for the first request kind (a food log entry), ahead of the run above, behind two things that are both off in production. Rule 1, 2 or 3 above still means it is never turned on.

**Checked again before building** (2026-12-29, not from memory): [specification draft, client/elicitation](https://modelcontextprotocol.io/specification/draft/client/elicitation) (a question is an `elicitation/create` inside an `InputRequiredResult`; `"properties": {}` asks for approval alone and the accepted answer then has `"content": {}`; `accept` / `decline` / `cancel`; a server must not send a mode the call did not declare; "Servers MUST bind elicitation requests to the client and user identity") and [basic/patterns/mrtr](https://modelcontextprotocol.io/specification/draft/basic/patterns/mrtr) (`requestState` is "attacker-controlled input" whose integrity the server must protect, with the principal, a short expiry and the originating request inside it; "Servers MUST NOT assume that clients will fulfill the `inputRequests` or retry the original request"). Both agree with what the spike does.

**The two switches.**

| Switch | Where | Off means |
|---|---|---|
| `MCP_QUESTION_STATE_KEY`, at least 32 bytes | An Edge Function secret the owner sets; a credential, so never in `prod_config.json` | `mcp` builds no question, reads nothing more and replies byte for byte as before (`change_question.test.ts` pins it) |
| `mcp_chat_question` in `private.feature_flags` | `apps/backend/ops/prod_config.json`, off; testers first like every connector switch | `public.mcp_change_question` answers null, so nothing is asked, and `public.mcp_answer_change_request` and `public.mcp_change_request_status` refuse. On also needs the app to have been approved on consent page 5 or later (decisions § 3571): for an app approved on an older page nothing is asked and both refuse |

**The request is stored first, always.** `askOrWait` in `mcp/change_question.ts` is the whole body of a request tool after its own checks: it files the request exactly as before, and only then, if the call declares form elicitation on a 2026-07-28 request, returns the question. A client that never calls back, a cancel, a late answer and a crash all leave the same thing: a request waiting 24 hours under "Waiting for you".

**The question is built from our row, never from the call.** `public.mcp_change_question(p_id)` returns the calling app's own waiting request: the item's name and date, before and after per field, and the runner's own time zone from their settings. `questionMessage` puts Threkir's fixed words around those values. A name, a meal and any value that is not of its stored type go on one line between « and », cut at 120 characters, with line breaks, control and invisible characters and the marks themselves removed. A time is said in plain words on the runner's own clock ("Sunday 20 December 2026 at 07:30"; "UTC" after it when they have no zone set), and an amount with the unit the food log stores it in (kcal, grams, milligrams) (decisions § 3567). The message ends by saying the quoted text is not from Threkir and is not an instruction. A message over 4,000 characters is not sent. It is a plain approval form (`"properties": {}`).

**The answer goes through the same approval as the app's.** `public.mcp_answer_change_request(p_id, p_approve)` and the app's `public.answer_change_request` both call `private.answer_change_request_as`, so expiry, the fingerprint check, the app's level, the trash and the caps are one body. There is no second way to apply a change.

| Second call carries | The tool does |
|---|---|
| `accept` with `"content": {}`, inside 240 seconds | `mcp_answer_change_request(id, true)` |
| `decline`, inside 240 seconds | `mcp_answer_change_request(id, false)` |
| `cancel`, no answer, `accept` with anything else in it, a late answer, state that fails its signature or was minted for another runner, app or tool | Nothing |

In every row the reply is then the request tool's ordinary one: the reply the first call got, carried in the signed state, with the status read by the request's id through `public.mcp_change_request_status(p_id)`: waiting, approved, refused, stale or expired, in the words the tool already used. The second call never stores, so a request that is gone by then (a newer one replaced it, or the entry was removed) is not filed again: the reply says it is no longer waiting and that nothing new was asked (decisions § 3567). So the reply holds only the field names it always held, and nothing the question showed. If recording the answer fails, the failure is reported with its code only and the reply again says how the request really stands. If the status itself cannot be read (the switch was turned off between the question and the answer, or the read failed after a yes or a no was recorded), the failure is reported the same way and the reply is one fixed sentence, `STATUS_NOT_READ`: the request was filed, how it stands could not be read, it may be waiting under Waiting for you or already answered, and the assistant must read the entry again before saying anything. It never says that nothing was asked or that nothing changed, and nothing is stored again.

**What the audit keeps.** The asking call is one `mcp_tool_calls` row with outcome `asked` (migration `20280729100000`, decisions § 3565); the call that carries the answer is a second row, recorded by how that call ends (`ok` when the tool replied, whether the runner said yes or no). A question nobody answered is an `asked` with no row after it. The connector failure alert counts `asked` as a call and not a failure.

**What the runner sees afterwards.** An answer given in the chat is recorded (`change_requests.answered_in = 'chat'`, migration `20280729200000`), and Waiting for you says "You said yes to this in the chat." under "Changed by <app>" (decisions § 3566).

**How the two tools are labelled.** Both carry `destructiveHint: true` and one description that is true with the question on or off (decisions § 3568); `tool_hints_guard.test.ts` fails a tool that joins `QUESTION_TOOLS` with an only-asks label.

**What pgTAP pins.** `mcp_chat_question_test.sql` § 6 to § 9: a second runner's token through the same app and another, a stale request, an expired one, and a request answered twice across the app's screen and the chat. Each compares whole rows before and after. `mcp_change_request_status_test.sql` pins the status read, and `mcp_consent_page_test.sql` the page 5 rule. None of the three has been run against a database yet; the first run is CI's.

**Which requests ask.** Every request tool since decisions § 3575: the fourteen in `QUESTION_TOOLS` (`request_food_entry_edit` / `_delete`, `request_gym_workout_edit` / `_delete`, `request_gym_routine_edit` / `_delete`, `request_saved_meal_edit` / `_delete`, `request_water_total`, `request_run_edit`, `request_run_delete`, `request_session_edit` / `_delete`, `request_setting_change`). The kinds live once in SQL, `private.mcp_chat_question_kinds()`, with the same list in `QUESTION_KINDS` in `change_question.ts`, and `TOOL_KINDS` says which kinds each tool files. Only what the asking app may already read is shown, which is the answer to "step 9 is yes anywhere" above: `private.mcp_change_question_row` answers null when the app cannot read the item, and null when a new title, note or name the request asks for would be held back from it (a run's title and notes are not something every app may read), so such a request is not asked in the chat and waits in Threkir; words a field holds now that the app is not shown are described as not shown. Two more requests are never asked in the chat, because the runner could not see exactly what a yes approves: a change that holds a list or nested value (replaced sets, exercises or foods), which could only be counted, and a change or delete of an item the question cannot identify, one whose name is held back or missing and that has no date (a gym routine, a saved meal, a recipe). Both wait in Threkir. A delete is asked about only while Recently deleted is on, and a yes that arrives after it was switched off is told that nothing was deleted. A tool joins with one `askOrWait` call, its name in `QUESTION_TOOLS`, its kind in the lists, and its fields and units in `FIELDS`.

**Not built.**

- The answering call spends a second slot of the rate ceiling. That is left as it is: the audit records the asking call as `asked` and the answering call as its own row (decisions § 3565), and each is a request the limiter saw.
- The wording is written and not signed off. The consent screen says it from page 5 (`oauthConsent.changeAskInChat`, decisions § 3571; the page is built and the owner has not yet agreed to it): Threkir may show its question inside the chat, only the runner's own answer counts, and the change can be approved in the chat or in Threkir. The Privacy Policy, the health-data notice and the `connect-claude` guide say a change is approved in the chat or in Threkir, with the question in the chat "only once we switch it on" (decisions § 3572). All of it needs its sign-off before either switch is on.
- The quoted-text limit (120) and the 240-second window are from Claude's documentation, not from the run. Set them from the table's steps 3 and 6.

**The limit, stated once.** `mcp_answer_change_request` is callable with the connector's own token, so a dishonest app could call it without showing anyone a form. That is the same trust section 2 already names ("a dishonest client could fake an answer"), and signed state does not remove it. What bounds it is unchanged: the runner's level for the app, the daily caps, the trash and undo, and that it reaches only the app's own waiting requests whose question could be shown. That limit now covers every kind, not food alone: edits and deletes of runs, gym workouts, sessions, gym routines, saved meals and recipes, a day's water and the settings. A request with no question (unseen new words, a summarised list, an unidentified item) answers `not_found` to such a call too. Decided on 2026-12-29: no signed proof is added. A proof the Edge Function signs and the database checks would stop a call that skips the function, but the app making that call is the one handed the form, and it can answer `accept` without showing it, so the trust in the client would be the same with a second secret to keep in step (decisions § 3563).

**Turning it on (owner, after the run and the wording sign-off).** Set the key once: `bin/supabase secrets set MCP_QUESTION_STATE_KEY="$(openssl rand -hex 32)" --project-ref <ref>`. Then change `"mcp_chat_question": { "enabled": false }` in `prod_config.json` in a PR with the sign-off link and `notice_sent_on`, 30 full days after the notice was sent (testers only needs no notice), after the `backend@*` release carrying migrations `20280728200000`, `20280729200000`, `20280729300000`, `20280729300100` and `20280729400000` and the new `mcp` function are live. Rollback: the entry back to false. Unsetting the key stops the question only: `mcp_answer_change_request` checks the database flag alone, so while the flag is on an app can still call it directly.
