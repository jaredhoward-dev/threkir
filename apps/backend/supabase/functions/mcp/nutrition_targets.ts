/// The day's nutrition targets for the connector (issue #1672 B4, decisions
/// § 3109). The database works them out (public.mcp_nutrition_targets,
/// migration 20280305100000) as the app's nutrition page does, and returns
/// only targets, what is left, what is unknown and why, and how many hidden
/// activities the day holds; this file turns its reasons into the notes
/// Claude passes on.

import type { TargetNutrient } from './nutrition.ts';

export type NutrientBudget = {
  target: number;
  eaten_at_least: number;
  /// Null when an entry lacks this value, because the rest may already be eaten.
  left: number | null;
  left_at_most: number;
  entries_missing: number;
};

export type Unknown = { value: string; reason: string; entries?: number };

/// What public.mcp_nutrition_targets returns.
export type NutritionTargetsRow = {
  date: string;
  time_zone: string;
  source: 'nutrition_plan' | 'body_metrics' | null;
  targets: Record<TargetNutrient, NutrientBudget | null> | null;
  unknown: Unknown[];
  hidden_activities: number;
  entry_count: number;
  estimated_entries: number;
};

export type TargetsReply = NutritionTargetsRow & {
  /// True when the day holds activities Claude cannot see and the target, worked
  /// out from body metrics, leaves their calories out.
  leaves_out_hidden_activities: boolean;
  notes: string[];
};

const MISSING: Record<string, string> = {
  weight: 'their weight',
  height: 'their height',
  date_of_birth: 'their date of birth',
  body_metrics_out_of_range: 'body metrics Threkir can use (one is out of range)',
  nutrition_plan_calories: 'a calorie target in their nutrition plan',
};

export function targetsReply(row: NutritionTargetsRow): TargetsReply {
  const notes: string[] = [];
  const missing = row.unknown.filter((u) => u.value === 'targets').map((u) => MISSING[u.reason] ?? u.reason);
  if (row.targets === null) {
    notes.push(
      `The runner has no nutrition targets: Threkir is missing ${missing.join(', ') || 'what it needs'}. Do not make a target up; they can set it in Threkir under Settings, Body metrics, with health data consent.`,
    );
  } else {
    if (row.unknown.some((u) => u.reason === 'entries_without_value')) {
      notes.push('Some entries lack a value, so "left" is null there and "left_at_most" is the most that can remain. Say so.');
    }
    if (row.unknown.some((u) => u.reason === 'not_in_nutrition_plan')) {
      notes.push('The runner\'s nutrition plan sets no target for a macro that is null; do not invent one.');
    }
    if (row.estimated_entries > 0) notes.push('Some entries are estimates, so what is left is approximate.');
    if (row.source === 'body_metrics' && row.hidden_activities > 0) {
      notes.push(
        `This target leaves out ${row.hidden_activities} activit${row.hidden_activities === 1 ? 'y' : 'ies'} from Apple Health, Health Connect, Strava or Garmin that connected apps cannot see, so it is lower than the target Threkir shows for the day. Tell the runner, and point them to the app for the full figure.`,
      );
    }
  }
  return { ...row, leaves_out_hidden_activities: row.targets !== null && row.source === 'body_metrics' && row.hidden_activities > 0, notes };
}
