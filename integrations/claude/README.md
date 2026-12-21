# Claude plugin: owner notes

`threkir-training/` is a Claude plugin: two skills that use the Threkir connector (the `mcp` Edge Function, issue #1650), plus a pointer to that connector. One folder serves Claude on the web, the desktop app, the mobile apps (once added to the account), Cowork and Claude Code. Its `README.md` is the public listing text; this file is for the owner and is not part of the plugin.

| Path | What it is |
|---|---|
| `threkir-training/.claude-plugin/plugin.json` | The manifest: name, version, description, author, license, privacy URL, icon |
| `threkir-training/.claude-plugin/icon.png` | A copy of `apps/web/static/icon-512.png` |
| `threkir-training/.mcp.json` | The connector's URL |
| `threkir-training/skills/weekly-training-review/SKILL.md` | "How did my week go?" |
| `threkir-training/skills/race-week-taper-check/SKILL.md` | "Am I easing off right before my race?" |

The skills only read, except that the taper check may draft a change with `draft_plan_change` and calls `save_plan_change` only after the runner says yes. Those tools are off unless the `mcp_training_write` flag is on (decisions § 3045, § 3113); the skill says what to do when it is missing.

## Fill in the connector URL

`threkir-training/.mcp.json` points at the production project, `https://mcbgrgvegqcmdmtraikl.supabase.co/functions/v1/mcp`, the same URL the connector's own directory listing uses, so a runner with both sees one set of tools rather than two. To try the plugin against another project, edit the copy you zip or load, not the committed file.

Chat ignores a connector URL built from `${user_config.…}`, so the URL has to be written out. `scripts/check_claude_plugin.mjs` requires an `https://…/functions/v1/mcp` URL and no headers.

## Try it

The connector is on in production; a local or preview project needs `MCP_CONNECTOR_ENABLED=true` too ([deployment.md § Claude connector](../../docs/ops/deployment.md#claude-connector--after-the-owner--ciso--counsel-sign-off)).

- **claude.ai or the desktop app:** zip the `threkir-training` folder, then in Claude go to Customize, Plugins, Add, Upload plugin. Open the plugin, connect Threkir on its Connectors tab, sign in and Allow. In a new chat, ask "how did my week go?" or type `/` and pick a skill. The plugin then also shows on the phone.
- **Claude Code:** from `integrations/claude`, run `claude --plugin-dir ./threkir-training`. The skills are `/threkir-training:weekly-training-review` and `/threkir-training:race-week-taper-check`. Claude Code's own OAuth sign-in is still blocked upstream (roadmap, Claude connector), so expect the connector to fail there for now.

Check each skill against an account with no plan, with a plan and no race, and with a race inside four weeks; and once with Strava or Health Connect runs, to see the skill say they are not counted.

## Validate

```
claude plugin validate ./threkir-training
node scripts/check_claude_plugin.mjs
```

The first is Claude Code's own check, run from `integrations/claude`. The second runs from the repo root and in CI (the `parity-matrix` job): it checks what the directory blocks on and that every tool a skill names is still registered by a file in `apps/backend/supabase/functions/mcp/`.

## Submit to the directory

The plugin is a separate submission from the connector. Submit the connector first (issue #1650's owner step, "MCP connector"), then the plugin:

1. At claude.ai/directory/manage, choose Submit new, then **Plugin bundle**.
2. Repository: this repo. Plugin path: `integrations/claude/threkir-training`. Branch: `main`. The directory reads and scans only that folder, and the repository is already public.
3. Validate, fix anything marked Blocking, and validate again on the new commit.
4. Data handling: the plugin reads personal data through the connector, including health data (runs, plan, follow-along sessions); it sends nothing anywhere else and stores nothing; it is not meant for people under 18. Give the same answers as the connector's submission.
5. Compliance: a contact address and the four acknowledgements.
6. Submit. Leave auto-publish off until the first version is live.

Before you submit, decide on these:

- **License.** The manifest says `MIT` for this folder only, because the directory refuses a plugin with no license and the repo's own `LICENSE` grants nothing. The rest of the repo is unchanged. Change it if counsel prefers another license.
- **Icon.** The portal keeps the first icon it sees; later changes to `icon.png` do not change the listing.
- **Name.** `threkir-training` cannot change after release; `displayName` can.
- **Sign-off.** The plugin reads what the connector reads, so the connector's owner, CISO and counsel sign-off covers it. Loop in the CISO before submitting.

Raise `version` in `plugin.json` with every change you want the listing to pick up.
