# Claude plugin: owner notes

`threkir-training/` is a Claude plugin: five skills that use the Threkir connector (the `mcp` Edge Function, issue #1650), plus a pointer to that connector. One folder serves Claude on the web, the desktop app, the mobile apps (once added to the account), Cowork and Claude Code. Its `README.md` is the public listing text; this file is for the owner and is not part of the plugin.

| Path | What it is |
|---|---|
| `threkir-training/.claude-plugin/plugin.json` | The manifest: name, version, description, author, license, privacy URL, icon |
| `threkir-training/.claude-plugin/icon.png` | A copy of `apps/web/static/icon-512.png` |
| `threkir-training/.mcp.json` | The connector's URL |
| `threkir-training/skills/weekly-training-review/SKILL.md` | "How did my week go?" |
| `threkir-training/skills/race-week-taper-check/SKILL.md` | "Am I easing off right before my race?" |
| `threkir-training/skills/log-a-workout/SKILL.md` | "Log the gym workout or run I just did" |
| `threkir-training/skills/fix-a-mistake/SKILL.md` | "That was logged wrong, undo or correct it" |
| `threkir-training/skills/weekly-tidy-up/SKILL.md` | "Tidy up my week" |

The two check-in skills only read, except that the taper check may draft a change with `draft_plan_change` and calls `save_plan_change` only after the runner says yes. Those tools are off unless the `mcp_training_write` flag is on (decisions § 3045, § 3113); the skill says what to do when it is missing.

The other three write (issue #1684 P5.11, decisions § 3249), each change one at a time after the runner's yes:

| Skill | Tools it may call that change something | Flags they need |
|---|---|---|
| Log a workout | `log_gym_workout`, `log_session`, `log_manual_run`, `mark_planned_workout` | `mcp_gym_log_write`, `mcp_training_write`, `mcp_plan_upkeep` |
| Fix a mistake | `undo_gym_workout`, `undo_manual_run`, `update_food_entry`, `delete_food_entry`, `correct_added_water`, `undo_plan_change`, `mark_planned_workout`; and the asks `request_gym_workout_edit`, `request_gym_workout_delete`, `request_gym_routine_edit`, `request_gym_routine_delete`, `request_session_edit`, `request_session_delete`, `request_run_edit`, `request_run_delete`, `request_water_total`, `request_saved_meal_edit`, `request_food_entry_edit`, `request_food_entry_delete` | the three above, `mcp_food_write`, `mcp_water_write`, `mcp_own_data_write` |
| Weekly tidy-up | `undo_gym_workout`, `undo_manual_run`, `delete_food_entry`, `mark_planned_workout`, `add_water`, `log_food`; and the asks `request_gym_workout_delete`, `request_run_delete`, `request_food_entry_delete`, `request_water_total` | the same |

A `request_` tool changes nothing: the runner approves it in Threkir under Waiting for you, and the skills say that it waits. `request_run_edit` asks to change a run's title, notes, activity type or did-not-finish, and to correct the distance, time or start of a run that was typed in; `request_run_delete` asks to delete a run, into Recently deleted. A recorded or imported run's distance, time and start cannot be changed, and the skills say so. A tool whose flag is off is not offered, and each skill then sends the runner to the app.

## Fill in the connector URL

`threkir-training/.mcp.json` points at the production project, `https://mcbgrgvegqcmdmtraikl.supabase.co/functions/v1/mcp`, the same URL the connector's own directory listing uses, so a runner with both sees one set of tools rather than two. To try the plugin against another project, edit the copy you zip or load, not the committed file.

Chat ignores a connector URL built from `${user_config.…}`, so the URL has to be written out. `scripts/check_claude_plugin.mjs` requires an `https://…/functions/v1/mcp` URL and no headers.

## Try it

The connector is on in production; a local or preview project needs `MCP_CONNECTOR_ENABLED=true` too ([deployment.md § Claude connector](../../docs/ops/deployment.md#claude-connector--after-the-owner--ciso--counsel-sign-off)).

- **claude.ai or the desktop app:** zip the `threkir-training` folder, then in Claude go to Customize, Plugins, Add, Upload plugin. Open the plugin, connect Threkir on its Connectors tab, sign in and Allow. In a new chat, ask "how did my week go?" or type `/` and pick a skill. The plugin then also shows on the phone.
- **Claude Code:** from `integrations/claude`, run `claude --plugin-dir ./threkir-training`. The skills are `/threkir-training:weekly-training-review`, `/threkir-training:race-week-taper-check`, `/threkir-training:log-a-workout`, `/threkir-training:fix-a-mistake` and `/threkir-training:weekly-tidy-up`. Claude Code's own OAuth sign-in is still blocked upstream (roadmap, Claude connector), so expect the connector to fail there for now.

Check each skill against an account with no plan, with a plan and no race, and with a race inside four weeks; and once with Strava or Health Connect runs, to see the skill say they are not counted. For the three writing skills, use a tester account with the write flags on: log a gym workout and a run, repeat a call with the same `request_id` and see nothing added twice, undo the gym workout, ask to edit a workout you logged in the app and see it under Waiting for you, then run the tidy-up on a week with a duplicate food entry and a day without water.

## Validate

```
claude plugin validate ./threkir-training
node scripts/check_claude_plugin.mjs
```

The first is Claude Code's own check, run from `integrations/claude`. The second runs from the repo root and in CI (the `parity-matrix` job): it checks what the directory blocks on that every tool a skill names is still registered by a file in `apps/backend/supabase/functions/mcp/`, and that every other backticked field or value a skill names is one those files use.

## Submit to the directory

The plugin is a separate submission from the connector. Submit the connector first (issue #1650's owner step, "MCP connector"), then the plugin:

1. At claude.ai/directory/manage, choose Submit new, then **Plugin bundle**.
2. Repository: this repo. Plugin path: `integrations/claude/threkir-training`. Branch: `main`. The directory reads and scans only that folder, and the repository is already public.
3. Validate, fix anything marked Blocking, and validate again on the new commit.
4. Data handling: the plugin reads personal data through the connector, including health data (runs, plan, follow-along sessions, gym workouts, food and water), and writes to the runner's own account through it; it sends nothing anywhere else and stores nothing; it is not meant for people under 18. Give the same answers as the connector's submission.
5. Compliance: a contact address and the four acknowledgements.
6. Submit. Leave auto-publish off until the first version is live.

Before you submit, decide on these:

- **License.** The manifest says `MIT` for this folder only, because the directory refuses a plugin with no license and the repo's own `LICENSE` grants nothing. The rest of the repo is unchanged. Change it if counsel prefers another license.
- **Icon.** The portal keeps the first icon it sees; later changes to `icon.png` do not change the listing.
- **Name.** `threkir-training` cannot change after release; `displayName` can.
- **Sign-off.** The plugin reads and writes only what the connector does, so the connector's owner, CISO and counsel sign-off covers it. Loop in the CISO before submitting.

Raise `version` in `plugin.json` with every change you want the listing to pick up.
