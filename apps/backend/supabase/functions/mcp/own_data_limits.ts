/// The limits and the place every request tool names. They live apart from
/// own_data_tools.ts, which re-exports them, because change_question.ts and
/// food_entry_requests.ts read them while they load and own_data_tools.ts
/// imports both.

export const OWN_EDITS_A_DAY = 50;
export const OWN_DELETES_A_DAY = 20;
export const OWN_CHANGES_WAITING = 5;

export const WHERE_TO_ANSWER = 'in Threkir, under Waiting for you';

export const ANSWERED_BY_THE_RUNNER =
  'Nothing changes on your say: it happens only after the runner approves it themselves.';

/// `done` is what the runner's yes does: "applies the request", "deletes the run".
export function answeredInChat(done: string): string {
  return `Where the app they are using can show it, Threkir may also put its own question to the runner in this chat while you call this, and their yes on it ${done} at once, within this call. A yes the runner types to you does not count, and you cannot answer Threkir's question for them. So read the reply: say it is done only when the reply says it is; otherwise say that it is waiting for them there, for 24 hours.`;
}

export const WHO_ANSWERS =
  `${ANSWERED_BY_THE_RUNNER} Threkir stores the request, and the runner answers it ${WHERE_TO_ANSWER}. ${answeredInChat('applies the request')}`;
