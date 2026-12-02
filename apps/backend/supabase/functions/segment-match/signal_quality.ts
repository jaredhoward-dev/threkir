/// Signal-quality findings for one stored track (issue #1455 Phase 3,
/// decisions § 2640). segment-match computes these for a run it scored
/// against at least one catalogue segment and stores them through
/// `record_run_signal_quality` in `run_signal_quality`, a service-role-only
/// table. A flag changes an effort only when its version's review set names
/// it and the review gate is on (`SIGNAL_QUALITY_REVIEW_FLAGS`, § 2694).
///
/// Every threshold is UNTUNED and lives, per detector version, in
/// `signal_quality_thresholds.ts` (decisions § 2653); the constants below are
/// the current version's row. The plan is log first, tune on real tracks,
/// then enforce (docs/features/park_courses.md § Signal quality). Each
/// detector is a pure function of the track (and the run's metadata), and
/// `signalFlags` takes a version's thresholds, so the tuning pass can replay
/// stored tracks through the same code under any version's cuts.

import { embeddedHaversineM } from '../_shared/strava.ts';

import {
  SIGNAL_QUALITY_THRESHOLDS,
  SIGNAL_QUALITY_VERSION,
  type SignalThresholds,
} from './signal_quality_thresholds.ts';

export { SIGNAL_QUALITY_THRESHOLDS, SIGNAL_QUALITY_VERSION, type SignalThresholds };

// ─────────────────────────── thresholds (UNTUNED) ───────────────────────────

/// The current version's thresholds; each one's meaning is documented on
/// `SignalThresholds`.
export const CURRENT_THRESHOLDS: Readonly<SignalThresholds> = SIGNAL_QUALITY_THRESHOLDS[SIGNAL_QUALITY_VERSION];


/// Hops shorter than this (metres) carry no usable heading.
const MIN_HOP_FOR_HEADING_M = 1;

// ─────────────────────────── types ───────────────────────────

export type SignalFlag =
  | 'poor_accuracy'
  | 'weak_gnss'
  | 'walking_cadence_at_speed'
  | 'fabricated_shape'
  | 'over_smooth_line';

/// A type alias, not an interface: only an alias is assignable to the RPC's `Json`.
export type SignalFindings = {
  accuracy: {
    fixes: number;
    with_accuracy: number;
    median_m: number | null;
    p90_m: number | null;
  };
  gnss: {
    present: boolean;
    used_median: number | null;
    cn0_median_dbhz: number | null;
    cn0_p10_dbhz: number | null;
  };
  cadence: {
    spm: number | null;
    source: 'cadence_spm' | 'steps' | null;
    speed_mps: number | null;
    checked: boolean;
  };
  timing: {
    intervals: number;
    mode_ms: number | null;
    mode_share: number | null;
    hop_speed_cv: number | null;
  };
  line: {
    turns: number;
    straight_share: number | null;
  };
};

export interface SignalQuality {
  version: number;
  findings: SignalFindings;
  flags: SignalFlag[];
}

export type Point = { lat: number; lng: number; [k: string]: unknown };

// ─────────────────────────── helpers ───────────────────────────

function finite(v: unknown): v is number {
  return typeof v === 'number' && Number.isFinite(v);
}

function round(v: number, places: number): number {
  const f = 10 ** places;
  return Math.round(v * f) / f;
}

/// Nearest-rank percentile (q in 0..1) of a non-empty list.
export function percentile(values: readonly number[], q: number): number {
  const sorted = [...values].sort((a, b) => a - b);
  const rank = Math.max(1, Math.ceil(q * sorted.length));
  return sorted[rank - 1];
}

const rad = (d: number) => (d * Math.PI) / 180;

/// The canonical great-circle distance (`_shared/great_circle_sources.test.ts`).
function haversineM(a: Point, b: Point): number {
  return embeddedHaversineM(a.lat, a.lng, b.lat, b.lng);
}

function bearingDeg(a: Point, b: Point): number {
  const y = Math.sin(rad(b.lng - a.lng)) * Math.cos(rad(b.lat));
  const x = Math.cos(rad(a.lat)) * Math.sin(rad(b.lat)) -
    Math.sin(rad(a.lat)) * Math.cos(rad(b.lat)) * Math.cos(rad(b.lng - a.lng));
  return ((Math.atan2(y, x) * 180) / Math.PI + 360) % 360;
}

function tsMs(p: Point): number | null {
  if (typeof p.ts !== 'string') return null;
  const t = Date.parse(p.ts);
  return Number.isFinite(t) ? t : null;
}

/// The fixes the line checks read: on the line (not `offTrack`) with a
/// readable timestamp, in stored order.
function timedLine(points: readonly Point[]): { p: Point; t: number }[] {
  const out: { p: Point; t: number }[] = [];
  for (const p of points) {
    if (p.offTrack === true) continue;
    const t = tsMs(p);
    if (t !== null) out.push({ p, t });
  }
  return out;
}

// ─────────────────────────── detectors ───────────────────────────

export function accuracyFindings(points: readonly Point[]): SignalFindings['accuracy'] {
  const acc = points.map((p) => p.accuracyMetres).filter((v): v is number => finite(v) && v >= 0);
  return {
    fixes: points.length,
    with_accuracy: acc.length,
    median_m: acc.length ? round(percentile(acc, 0.5), 1) : null,
    p90_m: acc.length ? round(percentile(acc, 0.9), 1) : null,
  };
}

export function gnssFindings(metadata: unknown): SignalFindings['gnss'] {
  const g = metadata && typeof metadata === 'object' && !Array.isArray(metadata)
    ? (metadata as Record<string, unknown>).gnss_signal
    : undefined;
  if (!g || typeof g !== 'object' || Array.isArray(g)) {
    return { present: false, used_median: null, cn0_median_dbhz: null, cn0_p10_dbhz: null };
  }
  const s = g as Record<string, unknown>;
  return {
    present: true,
    used_median: finite(s.used_median) ? s.used_median : null,
    cn0_median_dbhz: finite(s.cn0_median_dbhz) ? s.cn0_median_dbhz : null,
    cn0_p10_dbhz: finite(s.cn0_p10_dbhz) ? s.cn0_p10_dbhz : null,
  };
}

/// Average cadence against average speed over the timed line. The cadence is
/// the stored `cadence_spm` (a FIT import) or `steps` over the track's elapsed
/// minutes; speed is the line's length over the same elapsed time. Both are
/// run averages, so a run with long stops reads slow and is not checked: a
/// false negative, never a false positive. A ride is never checked.
export function cadenceFindings(
  points: readonly Point[],
  metadata: unknown,
  activityType: string | null,
): SignalFindings['cadence'] {
  const meta = metadata && typeof metadata === 'object' && !Array.isArray(metadata)
    ? metadata as Record<string, unknown>
    : {};
  const line = timedLine(points);
  let speed: number | null = null;
  let elapsedS = 0;
  if (line.length >= 2) {
    elapsedS = (line[line.length - 1].t - line[0].t) / 1000;
    let dist = 0;
    for (let i = 1; i < line.length; i++) dist += haversineM(line[i - 1].p, line[i].p);
    if (elapsedS > 0) speed = round(dist / elapsedS, 2);
  }
  let spm: number | null = null;
  let source: SignalFindings['cadence']['source'] = null;
  if (finite(meta.cadence_spm) && meta.cadence_spm > 0) {
    spm = round(meta.cadence_spm, 1);
    source = 'cadence_spm';
  } else {
    const steps = typeof meta.steps === 'string' ? Number(meta.steps) : meta.steps;
    if (finite(steps) && steps > 0 && elapsedS > 0) {
      spm = round(steps / (elapsedS / 60), 1);
      source = 'steps';
    }
  }
  const checked = activityType !== 'cycle' && spm !== null && speed !== null;
  return { spm, source, speed_mps: speed, checked };
}

export function timingFindings(points: readonly Point[]): SignalFindings['timing'] {
  const line = timedLine(points);
  const intervals: number[] = [];
  const speeds: number[] = [];
  for (let i = 1; i < line.length; i++) {
    const dt = line[i].t - line[i - 1].t;
    if (dt <= 0) continue;
    intervals.push(dt);
    speeds.push(haversineM(line[i - 1].p, line[i].p) / (dt / 1000));
  }
  if (intervals.length === 0) return { intervals: 0, mode_ms: null, mode_share: null, hop_speed_cv: null };
  const counts = new Map<number, number>();
  let mode = intervals[0];
  for (const dt of intervals) {
    const c = (counts.get(dt) ?? 0) + 1;
    counts.set(dt, c);
    if (c > (counts.get(mode) ?? 0) || (c === counts.get(mode) && dt < mode)) mode = dt;
  }
  const mean = speeds.reduce((a, b) => a + b, 0) / speeds.length;
  const sd = Math.sqrt(speeds.reduce((a, b) => a + (b - mean) ** 2, 0) / speeds.length);
  return {
    intervals: intervals.length,
    mode_ms: mode,
    mode_share: round((counts.get(mode) ?? 0) / intervals.length, 3),
    hop_speed_cv: mean > 0 ? round(sd / mean, 4) : null,
  };
}

export function lineFindings(
  points: readonly Point[],
  t: Readonly<SignalThresholds> = CURRENT_THRESHOLDS,
): SignalFindings['line'] {
  const pts = points.filter((p) => p.offTrack !== true);
  const headings: number[] = [];
  let prev: Point | null = null;
  for (const p of pts) {
    if (prev && haversineM(prev, p) >= MIN_HOP_FOR_HEADING_M) {
      headings.push(bearingDeg(prev, p));
      prev = p;
    } else if (!prev) {
      prev = p;
    }
  }
  let turns = 0;
  let straight = 0;
  for (let i = 1; i < headings.length; i++) {
    const d = Math.abs(((headings[i] - headings[i - 1] + 540) % 360) - 180);
    turns++;
    if (d < t.STRAIGHT_TURN_DEG) straight++;
  }
  return { turns, straight_share: turns > 0 ? round(straight / turns, 3) : null };
}

/// Which findings trip their (untuned) threshold, under the current version's
/// thresholds unless a version's row is passed.
export function signalFlags(f: SignalFindings, t: Readonly<SignalThresholds> = CURRENT_THRESHOLDS): SignalFlag[] {
  const flags: SignalFlag[] = [];
  if (f.accuracy.p90_m !== null && f.accuracy.p90_m > t.ACCURACY_P90_SUSPECT_M) flags.push('poor_accuracy');
  if (
    (f.gnss.used_median !== null && f.gnss.used_median < t.GNSS_USED_MEDIAN_SUSPECT) ||
    (f.gnss.cn0_median_dbhz !== null && f.gnss.cn0_median_dbhz < t.GNSS_CN0_MEDIAN_SUSPECT_DBHZ)
  ) {
    flags.push('weak_gnss');
  }
  if (
    f.cadence.checked && f.cadence.speed_mps !== null && f.cadence.spm !== null &&
    f.cadence.speed_mps >= t.CADENCE_CHECK_MIN_SPEED_MPS && f.cadence.spm < t.CADENCE_WALKING_MAX_SPM
  ) {
    flags.push('walking_cadence_at_speed');
  }
  if (
    f.timing.intervals >= t.SHAPE_MIN_INTERVALS &&
    f.timing.mode_share !== null && f.timing.mode_share >= t.TIMESTAMP_MODE_SHARE_SUSPECT &&
    f.timing.hop_speed_cv !== null && f.timing.hop_speed_cv < t.HOP_SPEED_CV_SUSPECT
  ) {
    flags.push('fabricated_shape');
  }
  if (
    f.line.turns >= t.SHAPE_MIN_INTERVALS &&
    f.line.straight_share !== null && f.line.straight_share >= t.STRAIGHT_SHARE_SUSPECT
  ) {
    flags.push('over_smooth_line');
  }
  return flags;
}

// ─────────────────────────── enforcement (decisions § 2694) ───────────────────────────

/// The flags that put a run's park course times under review, per detector
/// version. Enforcement is the step after tuning: a flag goes in here only in
/// a NEW version whose thresholds were tuned on the logged tracks, and never
/// in a shipped version's list (rows already computed under it were judged by
/// it). Version 1 is untuned, so it names none. A flagged time is held
/// `under_review` for a person to decide, never `excluded`, and only while the
/// `park_course_signal_quality_review` gate is on (`review_run_signal_quality`).
export const SIGNAL_QUALITY_REVIEW_FLAGS: Readonly<Record<number, readonly SignalFlag[]>> = {
  1: [],
};

/// The flags of one assessment its version's review set names; none for a
/// version the table has no entry for.
export function reviewFlags(
  quality: Pick<SignalQuality, 'version' | 'flags'>,
  table: Readonly<Record<number, readonly SignalFlag[]>> = SIGNAL_QUALITY_REVIEW_FLAGS,
): SignalFlag[] {
  const set = table[quality.version] ?? [];
  return quality.flags.filter((f) => set.includes(f));
}

/// Every finding and flag for one stored track.
export function assessSignalQuality(
  points: readonly Point[],
  metadata: unknown,
  activityType: string | null,
): SignalQuality {
  const findings: SignalFindings = {
    accuracy: accuracyFindings(points),
    gnss: gnssFindings(metadata),
    cadence: cadenceFindings(points, metadata, activityType),
    timing: timingFindings(points),
    line: lineFindings(points),
  };
  return { version: SIGNAL_QUALITY_VERSION, findings, flags: signalFlags(findings) };
}
