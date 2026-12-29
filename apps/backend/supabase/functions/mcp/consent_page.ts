/// What the consent page an app was approved on lets each tool do (issue #1684
/// P0.6, decisions § 3189). The rule is the database's: every policy and
/// function the connector's role reaches asks private.mcp_page_lists()
/// (migration 20280410100000), so a client calling it with its own token gets no
/// further. This says so in the reply, where a bare read would come back empty
/// and be taken for an empty account.

/// The version that first listed what the tool does: the first version of
/// private.mcp_first_page_listing() for the capabilities behind it.
export const TOOL_PAGES: Readonly<Record<string, number>> = {
  get_run: 1,
  get_session_plan: 1,
  get_training_plan: 1,
  get_weekly_totals: 1,
  get_workout_session: 1,
  list_personal_records: 1,
  list_recent_runs: 1,
  list_session_plans: 1,
  list_upcoming_races: 1,
  list_workout_sessions: 1,
  create_session_plan: 1,
  update_session_plan: 1,
  delete_session_plan: 1,

  get_goals: 2,
  get_nutrition_targets: 2,
  list_food_log: 2,
  list_gym_routines: 2,
  list_gym_workouts: 2,
  create_gym_routine: 2,
  delete_gym_routine: 2,
  delete_food_entry: 2,
  log_food: 2,
  update_food_entry: 2,
  log_manual_run: 2,
  draft_plan_change: 2,
  save_plan_change: 2,
  undo_plan_change: 2,
  draft_training_plan: 2,
  discard_training_plan_draft: 2,
  set_goals: 2,

  log_gym_workout: 3,
  undo_gym_workout: 3,
  log_session: 3,
  request_gym_workout_edit: 3,
  request_gym_workout_delete: 3,
  request_session_edit: 3,
  request_session_delete: 3,
  request_water_total: 3,
  request_saved_meal_edit: 3,
  request_saved_meal_delete: 3,
  request_run_edit: 3,
  request_run_delete: 3,
  request_gym_routine_edit: 3,
  request_gym_routine_delete: 3,
  request_food_entry_edit: 3,
  request_food_entry_delete: 3,
  list_waiting_changes: 3,
  mark_planned_workout: 3,
  pause_training_plan: 3,
  resume_training_plan: 3,
  rename_training_plan: 3,
  end_training_plan: 3,
  get_training_load: 3,
  list_badges_and_streaks: 3,
  list_challenges: 3,
  list_saved_meals: 3,
  get_saved_meal: 3,
  log_saved_meal: 3,
  list_saved_routes: 3,
  list_settings: 3,
  request_setting_change: 3,
  rename_route: 3,
  link_run_to_route: 3,
  search_race_calendar: 3,
  draft_race_change: 3,
  add_water: 3,
  correct_added_water: 3,
  get_nutrition_plan: 3,
  set_nutrition_plan: 3,
  log_body_weight: 3,

  add_gear: 3,
  list_gear: 3,
  retire_gear: 3,
  tag_run_gear: 3,

  undo_manual_run: 4,
  list_run_notes: 4,
};

const APPROVE_AGAIN =
  'To allow it, the runner connects this app to Threkir again and chooses Allow on the Threkir page that opens. Tell them so; you cannot do it for them.';

export const PAGE_REFUSAL =
  `The Threkir page the runner approved this app on did not list this, so nothing was read or saved. ${APPROVE_AGAIN}`;

export const PAGE_UNREAD =
  'Threkir could not check what the runner approved for this app, so nothing was read or saved. Try again in a moment.';

/// Tools page 1 listed in part, and what of their reply it did not list. The
/// database blanks those fields, so without the note a zero reads as a fact.
const PARTIAL: Readonly<Record<string, string>> = {
  get_run: 'moving time and pace, splits, laps and whether the run was typed in',
  list_recent_runs: 'moving pace, whether a run was typed in and how many activities are left out (hidden_activity_count)',
  get_weekly_totals:
    'how many activities are left out (hidden_activity_count, so "complete" is not certain) and the workouts marked done',
  get_training_plan:
    'past workouts, steps, notes, how each workout was completed, who wrote the plan and its target time',
  list_upcoming_races: "a race's target time and who wrote the plan",
  list_personal_records: 'whether a time was typed in and whether a left-out activity holds a faster one',
};

/// The page version the handler read for this request, or undefined when it
/// could not. A tool nobody gave a page is refused, as the database refuses a
/// capability nobody registered.
export function pageRefusal(tool: string, page: unknown): string | null {
  const needs = TOOL_PAGES[tool];
  if (needs === 1) return null;
  if (typeof page !== 'number') return PAGE_UNREAD;
  return needs !== undefined && page >= needs ? null : PAGE_REFUSAL;
}

export function partialNote(tool: string, page: unknown): string | null {
  const missing = PARTIAL[tool];
  if (missing === undefined || (typeof page === 'number' && page >= 2)) return null;
  if (typeof page !== 'number') {
    return `Threkir could not check what the runner approved for this app. If it did not cover ${missing}, a blank, false or zero there means not shared, not none.`;
  }
  return `Not included, because the Threkir page the runner approved this app on did not list it: ${missing}. A blank, false or zero there means not shared, not none. ${APPROVE_AGAIN}`;
}

/// Adds the note to a tool's answer, in the text and in the structured part, as
/// a client may show the model either one.
export function withPartialNote(result: unknown, note: string | null): unknown {
  const r = result as { content?: unknown; structuredContent?: unknown; isError?: unknown } | null;
  if (note === null || !r || r.isError === true || !Array.isArray(r.content)) return result;
  const body = r.structuredContent;
  return {
    ...r,
    content: [...r.content, { type: 'text', text: note }],
    ...(body && typeof body === 'object' && !Array.isArray(body) ? { structuredContent: { ...body, not_shared: note } } : {}),
  };
}

export function parseConsentPage(data: unknown): number {
  if (typeof data !== 'number' || !Number.isInteger(data) || data < 1) throw new Error('consent_page_unreadable');
  return data;
}
