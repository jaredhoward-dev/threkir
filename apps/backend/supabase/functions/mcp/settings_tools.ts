/// Five display settings (issue #1684 P5.9, decisions § 3269), behind the
/// `mcp_settings` flag: list_settings reads them, and request_setting_change
/// asks the runner to approve a new value for one. The database holds the list
/// and refuses every other setting by name (migration 20280527100000,
/// private.mcp_setting_choices); SETTINGS below is the same list, and
/// settings_tools.test.ts fails when the two differ.
///
/// A change is a request like the ones in own_data_tools.ts: nothing changes
/// until the runner approves it, in Threkir or on Threkir's own question in the
/// chat (change_question.ts), where a yes applies it within the same call. So
/// the tool carries `destructiveHint: true` and one description true with the
/// question on or off (decisions § 3568). An approved change shows in Threkir
/// as changed by this app with an undo.

import { fromJsonSchema, type McpServer } from 'npm:@modelcontextprotocol/server@2.6.0';
import { askOrWait, type ChatQuestion } from './change_question.ts';
import { ANSWERED_BY_THE_RUNNER } from './food_entry_requests.ts';
import { GymWriteError } from './gym_tools.ts';
import { type AskedChange, askedText, OWN_CHANGES_WAITING, OWN_EDITS_A_DAY, ownDataErrorText, WHERE_TO_ANSWER } from './own_data_tools.ts';
import { strictInput } from './strict_input.ts';
import { REQUEST_ID_PATTERN } from './training_writes.ts';

/// Each setting a connected app may read and ask to change, with every value it
/// takes. Display and convenience only.
export const SETTINGS = {
  default_activity_type: ['run', 'walk', 'hike', 'cycle', 'stroller'],
  preferred_unit: ['km', 'mi'],
  units_pace_format: ['min_per_km', 'min_per_mi', 'kph', 'mph'],
  week_start_day: ['monday', 'sunday'],
  weight_unit: ['kg', 'lbs'],
} as const;

export type SettingName = keyof typeof SETTINGS;
export const SETTING_NAMES = Object.keys(SETTINGS) as SettingName[];

const MEANS: Record<SettingName, string> = {
  default_activity_type: 'what a new recording starts as',
  preferred_unit: 'kilometres or miles for distances',
  units_pace_format: 'how pace or speed is shown',
  week_start_day: 'the first day of the week in totals, goals and plans',
  weight_unit: 'kilograms or pounds for lifted weights (a unit, never a weight)',
};

export function isSettingName(v: unknown): v is SettingName {
  return typeof v === 'string' && Object.hasOwn(SETTINGS, v);
}

export type SettingRow = { setting: string; value: string | null; choices: string[]; app_default: string };
export type SettingsRow = { settings: SettingRow[] };
export type SettingChangeRequest = { request_id: string; setting: string; value: string | null };

export interface SettingsDeps {
  /// Each calls its SECURITY DEFINER function as the user and throws a
  /// GymWriteError for a refusal it raised.
  list: (token: string) => Promise<SettingsRow>;
  requestChange: (token: string, payload: SettingChangeRequest) => Promise<AskedChange>;
}

/// Only the settings on the list, and only a value the list holds, whatever the
/// function returned.
export function settingsView(row: SettingsRow) {
  const held = new Map((Array.isArray(row?.settings) ? row.settings : []).map((s) => [s?.setting, s]));
  return {
    settings: SETTING_NAMES.map((name) => {
      const choices: readonly string[] = SETTINGS[name];
      const got = held.get(name);
      const value = typeof got?.value === 'string' && choices.includes(got.value) ? got.value : null;
      const appDefault = typeof got?.app_default === 'string' && choices.includes(got.app_default) ? got.app_default : choices[0];
      return { setting: name, value, choices: [...choices], app_default: appDefault };
    }),
  };
}

/// Names the setting only when it has the shape of one, so text a caller put in
/// its place is not repeated.
export function settingRefusal(setting: unknown): string {
  const named = typeof setting === 'string' && /^[a-z][a-z0-9_]{0,63}$/.test(setting) ? `the setting "${setting}"` : 'that setting';
  return `Nothing was changed and nothing was asked: a connected app cannot change ${named}. Only the runner can, in Threkir under Settings. You can ask to change only ${SETTING_NAMES.join(', ')}.`;
}

/// The one setting null cannot be asked for: without its key the profile's
/// own copy of the unit decides, so there is no default to go back to.
export const NO_DEFAULT: SettingName = 'preferred_unit';

export function valueRefusal(setting: SettingName): string {
  const or = setting === NO_DEFAULT ? '. It has no default to go back to, so null is not taken' : ", or null for the app's own default";
  return `Nothing was changed and nothing was asked: "value" for ${setting} must be one of ${SETTINGS[setting].join(', ')}${or}.`;
}

function refusal(text: string) {
  return { content: [{ type: 'text' as const, text }], isError: true };
}

function refused(err: unknown) {
  if (!(err instanceof GymWriteError)) throw err;
  return refusal(ownDataErrorText(err) ?? err.message);
}

const LIST_TEXT = SETTING_NAMES.map((n) => `${n} (${MEANS[n]}: ${SETTINGS[n].join(', ')})`).join('; ');

export function registerSettingsTools(
  server: McpServer,
  deps: SettingsDeps,
  /// Whether this app may ask to change what the runner entered.
  canAsk: boolean,
  tokenOf: (authInfo: unknown) => string,
  question?: ChatQuestion,
): void {
  server.registerTool(
    'list_settings',
    {
      title: 'Display settings',
      description:
        `Five of the runner's display settings in Threkir, and no others: ${LIST_TEXT}. "value" is what the runner chose, or null when they have not chosen, in which case the app uses "app_default"; preferred_unit is the unit the runner sees, from their profile when they never chose one in Settings (except that an unset week_start_day shows as the usual day for the runner's region, and an unset weight_unit follows the distance unit). One of the runner's devices can be set differently from this. No other setting can be read here: nothing about privacy, sharing, safety, notifications, health or the account.`,
      inputSchema: fromJsonSchema<Record<string, never>>({ type: 'object', properties: {}, additionalProperties: false }),
      annotations: { readOnlyHint: true, destructiveHint: false, idempotentHint: true, openWorldHint: false },
    },
    async (_args, ctx) => {
      try {
        const body = settingsView(await deps.list(tokenOf(ctx.http?.authInfo)));
        return { content: [{ type: 'text' as const, text: JSON.stringify(body) }], structuredContent: body };
      } catch (err) {
        if (!(err instanceof GymWriteError)) throw err;
        return refusal(err.message);
      }
    },
  );

  if (!canAsk) return;

  server.registerTool(
    'request_setting_change',
    {
      title: 'Ask the runner to approve a change to a display setting',
      description:
        `Asks the runner to approve a new value for one display setting, one setting a call: ${LIST_TEXT}. Use it only when the runner asks for that setting to change; call list_settings first and tell them the old value and the new one. "value" null asks to go back to the app's own default, except for preferred_unit, which takes only km or mi. Changing preferred_unit also moves units_pace_format between min_per_km and min_per_mi to match, as Threkir's own unit picker does, and leaves kph or mph alone: when the reply's "also_changes" names units_pace_format, tell the runner that too. Threkir shows them both. Every other setting is refused by name and can only be changed by the runner in Threkir: privacy, sharing, safety, notifications, health, payments, the account, connected apps and anything set per device. ${ANSWERED_BY_THE_RUNNER} Threkir stores the request, and the runner answers it ${WHERE_TO_ANSWER}. Where the app they are using can show it, Threkir may also put its own question to the runner in this chat while you call this, and their yes on it applies the request at once, within this call. A yes the runner types to you does not count, and you cannot answer Threkir's question for them. So read the reply: say it is done only when the reply says it is; otherwise say that it is waiting for them there, for 24 hours. They can undo it in Threkir afterwards. If the runner changes the setting themselves before they answer, the request is closed and nothing is overwritten. A new request about the same setting replaces your earlier one still waiting. At most ${OWN_CHANGES_WAITING} requests can wait at a time, and connected apps can ask for at most ${OWN_EDITS_A_DAY} edits a day.`,
      inputSchema: strictInput<SettingChangeRequest>({
        type: 'object',
        properties: {
          request_id: {
            type: 'string',
            pattern: REQUEST_ID_PATTERN,
            description:
              'A new UUID you make up for this one request. Send the same request_id again only to retry the same call (after a timeout or a lost reply): a repeat answers how the first one stands and asks nothing new.',
          },
          setting: { type: 'string', minLength: 1, maxLength: 64, description: `One of ${SETTING_NAMES.join(', ')}.` },
          value: { type: ['string', 'null'], maxLength: 32, description: "One of the setting's choices, or null for the app's own default (not for preferred_unit)." },
        },
        required: ['request_id', 'setting', 'value'],
        additionalProperties: false,
      }),
      annotations: { readOnlyHint: false, destructiveHint: true, idempotentHint: true, openWorldHint: false },
    },
    async (args, ctx) => {
      if (!isSettingName(args.setting)) return refusal(settingRefusal(args.setting));
      const choices: readonly string[] = SETTINGS[args.setting];
      if (args.value === null ? args.setting === NO_DEFAULT : !choices.includes(args.value)) return refusal(valueRefusal(args.setting));
      const { setting, value } = args;
      const token = tokenOf(ctx.http?.authInfo);
      try {
        return await askOrWait(
          question,
          ctx,
          token,
          'request_setting_change',
          async () => {
            const asked = await deps.requestChange(token, { request_id: args.request_id, setting, value });
            return {
              change_id: asked.change_id,
              kind: 'setting' as const,
              setting,
              action: 'edit' as const,
              also_changes: Array.isArray(asked.fields) && asked.fields.includes('units_pace_format') ? ['units_pace_format'] : [],
              status: asked.status,
              expires_at: asked.expires_at,
              repeated: asked.repeated === true,
            };
          },
          (body) => ({
            content: [{ type: 'text' as const, text: askedText({ ...body, fields: null }) }],
            structuredContent: body,
          }),
        );
      } catch (err) {
        return refused(err);
      }
    },
  );
}
