/// The dashboard's readiness score (web training/readiness.ts), for the one
/// input the dashboard gives it: form. Edge Functions cannot import from
/// apps/web; apps/web/src/lib/training/training_load_cases.test.ts compares the
/// two across the whole range of form (decisions § 3203).

export type ReadinessBand = 'low' | 'moderate' | 'high';
export type FormReason =
  | 'heavyFatigue'
  | 'fatigued'
  | 'slightFatigue'
  | 'formNeutral'
  | 'fresh'
  | 'veryFresh'
  | 'overTapered';

export type FormReadiness = { score: number; band: ReadinessBand; reason: FormReason };

const BASELINE_SCORE = 75;

function formDelta(form: number): [number, FormReason] {
  if (form < -20) return [-20, 'heavyFatigue'];
  if (form < -10) return [-12, 'fatigued'];
  if (form < -5) return [-6, 'slightFatigue'];
  if (form <= 5) return [0, 'formNeutral'];
  if (form <= 15) return [8, 'fresh'];
  if (form <= 25) return [5, 'veryFresh'];
  return [-3, 'overTapered'];
}

export function formReadiness(form: number): FormReadiness {
  const [delta, reason] = formDelta(form);
  const score = BASELINE_SCORE + delta;
  return { score, band: score >= 70 ? 'high' : score >= 40 ? 'moderate' : 'low', reason };
}
