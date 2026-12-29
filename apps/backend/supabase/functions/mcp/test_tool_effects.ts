/// What every connector tool does to the runner's data, flagged ones included,
/// and so what its MCP hints must say (decisions § 3159). Only tests import it:
/// tool_hints_guard.test.ts holds it to the served tools and to what each
/// tool's SQL function writes, and connector_e2e.test.ts to a live server.

export type ToolEffect = {
  /// read: changes nothing. add: only puts something new there. change:
  /// overwrites or replaces what is there. delete: takes something away.
  does: 'read' | 'add' | 'change' | 'delete';
  /// Whether the same call again changes nothing more.
  repeatable: boolean;
  /// Why an `add` tool may reach a function that updates or deletes rows.
  adds_only_because?: string;
  /// Set on a `delete` whose item goes to Recently deleted while that switch is
  /// on for the runner (decisions § 3215).
  restorable?: true;
  /// Set on a request tool named in QUESTION_TOOLS (change_question.ts): the
  /// request it adds can be approved by the runner on Threkir's own question
  /// in the chat, so the same call can end with their data changed or deleted
  /// (decisions § 3568).
  runner_may_answer_in_call?: 'change' | 'delete';
};

const REPLACES_OWN_REQUEST = 'the delete drops only this app\'s own unanswered request for the same workout';

const read: ToolEffect = { does: 'read', repeatable: true };

export const TOOL_EFFECTS: Readonly<Record<string, ToolEffect>> = {
  get_goals: read,
  get_nutrition_plan: read,
  get_nutrition_targets: read,
  get_run: read,
  get_saved_meal: read,
  get_session_plan: read,
  get_training_load: read,
  get_training_plan: read,
  get_weekly_totals: read,
  get_workout_session: read,
  list_badges_and_streaks: read,
  list_challenges: read,
  list_food_log: read,
  list_gear: read,
  list_gym_routines: read,
  list_gym_workouts: read,
  list_personal_records: read,
  list_recent_runs: read,
  list_run_notes: read,
  list_saved_meals: read,
  list_saved_routes: read,
  list_session_plans: read,
  list_settings: read,
  list_upcoming_races: read,
  list_waiting_changes: read,
  list_workout_sessions: read,
  search_race_calendar: read,

  // A repeat carries the same request_id, which answers with the first result.
  add_water: {
    does: 'add',
    repeatable: true,
    adds_only_because: "a day's water is one row, and here its count only goes up",
  },
  add_gear: { does: 'add', repeatable: true },
  create_gym_routine: { does: 'add', repeatable: true },
  create_session_plan: {
    does: 'add',
    repeatable: true,
    adds_only_because: 'it shares its writer with update_session_plan, and here that writer only fills the plan just inserted',
  },
  log_body_weight: {
    does: 'add',
    repeatable: true,
    adds_only_because: 'the update sets the settings mirror of the newest weight entry, as the app does with each entry it saves',
  },
  log_food: { does: 'add', repeatable: true },
  log_gym_workout: { does: 'add', repeatable: true },
  log_session: { does: 'add', repeatable: true },
  log_saved_meal: { does: 'add', repeatable: true },
  // No request_id: a second plan is refused while the first is followed, so a repeat is not hinted as safe.
  set_nutrition_plan: { does: 'add', repeatable: false },
  // Its request_id is optional; without one a repeat overlaps the first run and is refused.
  log_manual_run: {
    does: 'add',
    repeatable: true,
    adds_only_because: 'the update marks a challenge the new run completes, as any added run does',
  },
  // The request is all a request tool's own function writes. Only the runner's
  // answer changes their data: in Threkir, or on Threkir's question in the chat,
  // where their yes applies it before the call returns.
  request_gym_workout_delete: {
    does: 'add',
    repeatable: true,
    adds_only_because: REPLACES_OWN_REQUEST,
    runner_may_answer_in_call: 'delete',
  },
  request_gym_workout_edit: {
    does: 'add',
    repeatable: true,
    adds_only_because: REPLACES_OWN_REQUEST,
    runner_may_answer_in_call: 'change',
  },
  request_session_delete: {
    does: 'add',
    repeatable: true,
    adds_only_because: REPLACES_OWN_REQUEST,
    runner_may_answer_in_call: 'delete',
  },
  request_session_edit: {
    does: 'add',
    repeatable: true,
    adds_only_because: REPLACES_OWN_REQUEST,
    runner_may_answer_in_call: 'change',
  },
  request_saved_meal_edit: {
    does: 'add',
    repeatable: true,
    adds_only_because: REPLACES_OWN_REQUEST,
    runner_may_answer_in_call: 'change',
  },
  request_saved_meal_delete: {
    does: 'add',
    repeatable: true,
    adds_only_because: REPLACES_OWN_REQUEST,
    runner_may_answer_in_call: 'delete',
  },
  request_run_edit: {
    does: 'add',
    repeatable: true,
    adds_only_because: REPLACES_OWN_REQUEST,
    runner_may_answer_in_call: 'change',
  },
  request_setting_change: {
    does: 'add',
    repeatable: true,
    adds_only_because: REPLACES_OWN_REQUEST,
    runner_may_answer_in_call: 'change',
  },
  request_run_delete: {
    does: 'add',
    repeatable: true,
    adds_only_because: REPLACES_OWN_REQUEST,
    runner_may_answer_in_call: 'delete',
  },
  request_plan_end: {
    does: 'add',
    repeatable: true,
    adds_only_because: REPLACES_OWN_REQUEST,
    runner_may_answer_in_call: 'change',
  },
  request_gym_routine_edit: {
    does: 'add',
    repeatable: true,
    adds_only_because: REPLACES_OWN_REQUEST,
    runner_may_answer_in_call: 'change',
  },
  request_gym_routine_delete: {
    does: 'add',
    repeatable: true,
    adds_only_because: REPLACES_OWN_REQUEST,
    runner_may_answer_in_call: 'delete',
  },
  request_water_total: {
    does: 'add',
    repeatable: true,
    adds_only_because: REPLACES_OWN_REQUEST,
    runner_may_answer_in_call: 'change',
  },
  request_food_entry_delete: {
    does: 'add',
    repeatable: true,
    adds_only_because: REPLACES_OWN_REQUEST,
    runner_may_answer_in_call: 'delete',
  },
  request_food_entry_edit: {
    does: 'add',
    repeatable: true,
    adds_only_because: REPLACES_OWN_REQUEST,
    runner_may_answer_in_call: 'change',
  },

  // Each call makes a new draft and drops the open one, whose id then stops working.
  draft_plan_change: { does: 'change', repeatable: false },
  draft_race_change: { does: 'change', repeatable: false },
  // Drops the whole-plan draft already waiting in the app.
  draft_training_plan: { does: 'change', repeatable: true },
  correct_added_water: { does: 'change', repeatable: true },
  mark_planned_workout: { does: 'change', repeatable: true },
  pause_training_plan: { does: 'change', repeatable: true },
  rename_training_plan: { does: 'change', repeatable: true },
  resume_training_plan: { does: 'change', repeatable: true },
  link_run_to_route: { does: 'change', repeatable: true },
  rename_route: { does: 'change', repeatable: true },
  save_plan_change: { does: 'change', repeatable: true },
  // Each sets a state, so a repeat finds it set.
  retire_gear: { does: 'change', repeatable: true },
  set_goals: { does: 'change', repeatable: true },
  tag_run_gear: { does: 'change', repeatable: true },
  undo_plan_change: { does: 'change', repeatable: true },
  update_food_entry: { does: 'change', repeatable: true },
  update_session_plan: { does: 'change', repeatable: true },

  delete_food_entry: { does: 'delete', repeatable: true, restorable: true },
  delete_gym_routine: { does: 'delete', repeatable: true, restorable: true },
  delete_session_plan: { does: 'delete', repeatable: true, restorable: true },
  discard_training_plan_draft: { does: 'delete', repeatable: true },
  undo_gym_workout: { does: 'delete', repeatable: true, restorable: true },
  undo_manual_run: { does: 'delete', repeatable: true, restorable: true },
};

/// The four hints an effect calls for. destructiveHint is true for a change as
/// well as a delete: the MCP specification keeps false for tools that only add,
/// and Anthropic's review criteria ask for true on "modify or delete data". It
/// is also true for a request the runner may approve within the call.
export function hintsFor(effect: ToolEffect) {
  return {
    readOnlyHint: effect.does === 'read',
    destructiveHint: effect.does === 'change' || effect.does === 'delete' || effect.runner_may_answer_in_call !== undefined,
    idempotentHint: effect.repeatable,
    // Every tool works on the runner's own Threkir data and nothing outside it.
    openWorldHint: false,
  };
}
