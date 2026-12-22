/// The connector is for adults (issue #1672 K4, decisions § 3114). The rule is
/// the database's: private.mcp_session_live() lets no token of an under-18 or
/// unconfirmed account read or write anything (migration 20280310140000). This
/// only says why, before a tool runs into a refusal that reads as a revoked
/// connection.

export const AGE_STATES = ['ok', 'under_18', 'age_unconfirmed'] as const;
export type AgeState = (typeof AGE_STATES)[number];

export function parseAgeState(data: unknown): AgeState {
  const state = AGE_STATES.find((s) => s === data);
  if (!state) throw new Error('age_state_unreadable');
  return state;
}

const REFUSALS: Record<Exclude<AgeState, 'ok'>, string> = {
  under_18:
    'Threkir only connects to other apps for runners aged 18 and over, and the birth date on this account is under 18, so nothing was read or saved. If the date is wrong, the runner can correct it in the Threkir app under Settings, Account.',
  age_unconfirmed:
    'This Threkir account has not confirmed its age yet, so nothing was read or saved. The runner can sign in at threkir.com, confirm it there, and then ask again.',
};

/// The refusal for the state the handler read for this request, or null to go
/// on. An unread state goes on: the database still refuses.
export function ageRefusal(state: unknown): string | null {
  return state === 'under_18' || state === 'age_unconfirmed' ? REFUSALS[state] : null;
}
