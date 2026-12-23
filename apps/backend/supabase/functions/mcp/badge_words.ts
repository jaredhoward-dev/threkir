/// The app's English name and description of each badge (web social/badges.ts
/// over the en catalogue, distances in km), by badge and level. Edge Functions
/// cannot import from apps/web; apps/web/src/lib/social/badge_words_copy.test.ts
/// holds this copy, and the thresholds in migration 20280410130000, to them
/// (decisions § 3203).

export const BADGE_WORDS: Readonly<Record<string, Readonly<Record<string, readonly [label: string, description: string]>>>> = {
  distance_single: {
    bronze: ['First 5K', 'Ran 5 km in a single run'],
    silver: ['Half marathon', 'Ran 21.1 km in a single run'],
    gold: ['Marathon', 'Ran 42.2 km in a single run'],
    platinum: ['Ultra', 'Ran 50 km or more in a single run'],
  },
  distance_lifetime: {
    bronze: ['100 km club', '100 km logged all-time'],
    silver: ['500 km', '500 km logged all-time'],
    gold: ['1,000 km club', '1,000 km logged all-time'],
    platinum: ['5,000 km', '5,000 km logged all-time'],
  },
  streak: {
    bronze: ['Week streak', 'Ran 7 days in a row'],
    silver: ['Month streak', 'Ran 30 days in a row'],
    gold: ['Century streak', 'Ran 100 days in a row'],
    platinum: ['Year streak', 'Ran 365 days in a row'],
  },
  pr: {
    bronze: ['First PR', 'Set your first personal record'],
    silver: ['Triple PR', 'Hold personal records at 3 distances'],
    gold: ['PR collector', 'Hold personal records at every distance'],
  },
  plan_finisher: {
    bronze: ['Plan finisher', 'Completed a training plan'],
    silver: ['Triple finisher', 'Completed 3 training plans'],
    gold: ['Plan veteran', 'Completed 10 training plans'],
  },
  park_courses: {
    bronze: ['First park course', 'Completed a park course'],
    silver: ['Park regular', 'Completed 5 different park courses'],
    gold: ['Trail collector', 'Completed 10 different park courses'],
    platinum: ['Park explorer', 'Completed 25 different park courses'],
  },
  park_complete: {
    bronze: ['Park finisher', 'Completed every course in a park'],
    silver: ['Three parks finished', 'Completed every course in 3 parks'],
    gold: ['Park completionist', 'Completed every course in 10 parks'],
  },
  park_passport: {
    bronze: ['Park passport', 'Completed a course in every park of a state'],
    silver: ['Passport stamped', 'Completed a park passport in 3 states'],
    gold: ['Passport collector', 'Completed a park passport in 10 states'],
  },
  park_months: {
    bronze: ['Park months', 'Completed a park course in 3 different months'],
    silver: ['Half a year of parks', 'Completed a park course in 6 different months'],
    gold: ['A year of parks', 'Completed a park course in 12 different months'],
    platinum: ['Two years of parks', 'Completed a park course in 24 different months'],
  },
  park_collection: {
    bronze: ['Collection started', 'Ran a park course in a quarter of a park collection\'s parks'],
    silver: ['Half a collection', 'Ran a park course in half of a park collection\'s parks'],
    gold: ['Three quarters of a collection', 'Ran a park course in three quarters of a park collection\'s parks'],
    platinum: ['Collection complete', 'Ran a park course in every park of a park collection'],
  },
  park_local: {
    bronze: ['Local park', 'Ran a park course near your saved place'],
    silver: ['Three local parks', 'Ran park courses in 3 parks near your saved place'],
    gold: ['Five local parks', 'Ran park courses in 5 parks near your saved place'],
  },
};
