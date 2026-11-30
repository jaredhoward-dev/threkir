/// Signal-quality findings for one stored track (issue #1455 Phase 3,
/// decisions § 2640). LOG-ONLY: segment-match computes these for a run it
/// scored against at least one catalogue segment and stores them through
/// `record_run_signal_quality` in `run_signal_quality`, a service-role-only
/// table. Nothing here changes an effort, its state or a board.
///
/// Every threshold below is a named constant and every one is UNTUNED: none
/// has a primary source for this use. The plan is log first, tune on real
/// tracks, then enforce (docs/features/park_courses.md § Signal quality).
/// Each detector is a pure function of the track (and the run's metadata),
/// so the tuning pass can replay stored tracks through the same code.

import { embeddedHaversineM } from '../_shared/strava.ts';

/// Bumped whenever a detector or a threshold changes, so rows computed under
/// different rules can be told apart when tuning.
export const SIGNAL_QUALITY_VERSION = 1;

// ─────────────────────────── thresholds (UNTUNED) ───────────────────────────

/// Accuracy: flag a run whose 90th-percentile horizontal accuracy is worse
/// than this. UNTUNED. The phone recorder already drops fixes worse than 20 m
/// from the line, and canopy runs keep off-track fixes of 30-50 m.
export const ACCURACY_P90_SUSPECT_M = 25;

/// GNSS: flag a run whose median count of satellites used in the fix is
/// below this. Four is the minimum for a 3D fix; the flag says "rarely had
/// one", not "faked". UNTUNED as a run-level cut.
export const GNSS_USED_MEDIAN_SUSPECT = 4;

/// GNSS: flag a run whose median C/N0 of the strongest four used satellites
/// is below this, in dB-Hz. UNTUNED.
export const GNSS_CN0_MEDIAN_SUSPECT_DBHZ = 25;

/// Cadence vs speed: step frequency rises with running speed (Van Oeveren et
/// al. 2019), so a fast run at a walking cadence is suspect. A run averaging
/// at least this speed (m/s, 4.0 = 4:10/km) ... UNTUNED.
export const CADENCE_CHECK_MIN_SPEED_MPS = 4.0;
/// ... with an average cadence below this (steps a minute, both feet) is
/// flagged. UNTUNED: walking cadence is commonly quoted around 100-130.
export const CADENCE_WALKING_MAX_SPM = 140;

/// Timestamps: at least this many intervals before the regularity and line
/// checks say anything. UNTUNED.
export const SHAPE_MIN_INTERVALS = 60;

/// Timestamps: flag when this share of intervals or more equals the modal
/// interval to the millisecond. UNTUNED, and on its own weak: many receivers
/// report fixes on whole seconds, so this is only flagged together with an
/// even pace (`fabricated_shape`).
export const TIMESTAMP_MODE_SHARE_SUSPECT = 0.98;

/// Pace: the coefficient of variation of the hop speeds below which a run is
/// "evenly paced to the metre", what a route tool's invented timestamps
/// produce. UNTUNED.
export const HOP_SPEED_CV_SUSPECT = 0.03;

/// Line: a hop-to-hop heading change below this (degrees) counts as
/// "straight". UNTUNED.
export const STRAIGHT_TURN_DEG = 0.5;
/// Line: flag when this share of turns or more is straight. Real fixes carry
/// metres of noise, so collinear runs of three are rare; a line drawn between
/// a route tool's vertices is mostly collinear. UNTUNED.
export const STRAIGHT_SHARE_SUSPECT = 0.8;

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

export function lineFindings(points: readonly Point[]): SignalFindings['line'] {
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
    if (d < STRAIGHT_TURN_DEG) straight++;
  }
  return { turns, straight_share: turns > 0 ? round(straight / turns, 3) : null };
}

/// Which findings trip their (untuned) threshold.
export function signalFlags(f: SignalFindings): SignalFlag[] {
  const flags: SignalFlag[] = [];
  if (f.accuracy.p90_m !== null && f.accuracy.p90_m > ACCURACY_P90_SUSPECT_M) flags.push('poor_accuracy');
  if (
    (f.gnss.used_median !== null && f.gnss.used_median < GNSS_USED_MEDIAN_SUSPECT) ||
    (f.gnss.cn0_median_dbhz !== null && f.gnss.cn0_median_dbhz < GNSS_CN0_MEDIAN_SUSPECT_DBHZ)
  ) {
    flags.push('weak_gnss');
  }
  if (
    f.cadence.checked && f.cadence.speed_mps !== null && f.cadence.spm !== null &&
    f.cadence.speed_mps >= CADENCE_CHECK_MIN_SPEED_MPS && f.cadence.spm < CADENCE_WALKING_MAX_SPM
  ) {
    flags.push('walking_cadence_at_speed');
  }
  if (
    f.timing.intervals >= SHAPE_MIN_INTERVALS &&
    f.timing.mode_share !== null && f.timing.mode_share >= TIMESTAMP_MODE_SHARE_SUSPECT &&
    f.timing.hop_speed_cv !== null && f.timing.hop_speed_cv < HOP_SPEED_CV_SUSPECT
  ) {
    flags.push('fabricated_shape');
  }
  if (
    f.line.turns >= SHAPE_MIN_INTERVALS &&
    f.line.straight_share !== null && f.line.straight_share >= STRAIGHT_SHARE_SUSPECT
  ) {
    flags.push('over_smooth_line');
  }
  return flags;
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
