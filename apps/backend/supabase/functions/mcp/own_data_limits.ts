/// The limits and the place every request tool names. They live apart from
/// own_data_tools.ts, which re-exports them, because change_question.ts and
/// food_entry_requests.ts read them while they load and own_data_tools.ts
/// imports both.

export const OWN_EDITS_A_DAY = 50;
export const OWN_DELETES_A_DAY = 20;
export const OWN_CHANGES_WAITING = 5;

export const WHERE_TO_ANSWER = 'in Threkir, under Waiting for you';
