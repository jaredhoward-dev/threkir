/// The signal-quality thresholds of every detector version (issue #1455,
/// decisions § 2640, § 2650, § 2653): the ONE source for them. The detector
/// (`signal_quality.ts`) reads the current version's row; the operator's
/// tuning page (/admin/signal-quality) keeps a copy per version that its unit
/// test (`apps/web/.../signal_quality.test.ts`) imports this file to pin, so
/// the page compares a version's percentiles against that version's cuts.
///
/// This file imports nothing, so the web unit job can load it as it is.
///
/// To tune: add a NEW row under the next version number with the changed
/// values and bump `SIGNAL_QUALITY_VERSION`. Never edit a shipped row: rows
/// already computed under it are read against it (`signal_quality.test.ts`
/// pins version 1).

/// Bumped whenever a detector or a threshold changes, so rows computed under
/// different rules can be told apart when tuning.
export const SIGNAL_QUALITY_VERSION = 1;

/// Every threshold is UNTUNED: none has a primary source for this use. The
/// plan is log first, tune on real tracks, then enforce
/// (docs/features/park_courses.md § Signal quality).
export type SignalThresholds = {
  /// Accuracy: flag a run whose 90th-percentile horizontal accuracy is worse
  /// than this (m). The phone recorder already drops fixes worse than 20 m
  /// from the line, and canopy runs keep off-track fixes of 30-50 m.
  ACCURACY_P90_SUSPECT_M: number;
  /// GNSS: flag a run whose median count of satellites used in the fix is
  /// below this. Four is the minimum for a 3D fix; the flag says "rarely had
  /// one", not "faked".
  GNSS_USED_MEDIAN_SUSPECT: number;
  /// GNSS: flag a run whose median C/N0 of the strongest four used satellites
  /// is below this, in dB-Hz.
  GNSS_CN0_MEDIAN_SUSPECT_DBHZ: number;
  /// Cadence vs speed: step frequency rises with running speed (Van Oeveren
  /// et al. 2019), so a fast run at a walking cadence is suspect. A run
  /// averaging at least this speed (m/s, 4.0 = 4:10/km) ...
  CADENCE_CHECK_MIN_SPEED_MPS: number;
  /// ... with an average cadence below this (steps a minute, both feet) is
  /// flagged. Walking cadence is commonly quoted around 100-130.
  CADENCE_WALKING_MAX_SPM: number;
  /// Timestamps: at least this many intervals before the regularity and line
  /// checks say anything.
  SHAPE_MIN_INTERVALS: number;
  /// Timestamps: flag when this share of intervals or more equals the modal
  /// interval to the millisecond. On its own weak: many receivers report
  /// fixes on whole seconds, so this is only flagged together with an even
  /// pace (`fabricated_shape`).
  TIMESTAMP_MODE_SHARE_SUSPECT: number;
  /// Pace: the coefficient of variation of the hop speeds below which a run
  /// is "evenly paced to the metre", what a route tool's invented timestamps
  /// produce.
  HOP_SPEED_CV_SUSPECT: number;
  /// Line: a hop-to-hop heading change below this (degrees) counts as
  /// "straight".
  STRAIGHT_TURN_DEG: number;
  /// Line: flag when this share of turns or more is straight. Real fixes
  /// carry metres of noise, so collinear runs of three are rare; a line drawn
  /// between a route tool's vertices is mostly collinear.
  STRAIGHT_SHARE_SUSPECT: number;
};

/// The thresholds of each detector version, keyed by version number.
export const SIGNAL_QUALITY_THRESHOLDS: Readonly<Record<number, Readonly<SignalThresholds>>> = {
  1: {
    ACCURACY_P90_SUSPECT_M: 25,
    GNSS_USED_MEDIAN_SUSPECT: 4,
    GNSS_CN0_MEDIAN_SUSPECT_DBHZ: 25,
    CADENCE_CHECK_MIN_SPEED_MPS: 4.0,
    CADENCE_WALKING_MAX_SPM: 140,
    SHAPE_MIN_INTERVALS: 60,
    TIMESTAMP_MODE_SHARE_SUSPECT: 0.98,
    HOP_SPEED_CV_SUSPECT: 0.03,
    STRAIGHT_TURN_DEG: 0.5,
    STRAIGHT_SHARE_SUSPECT: 0.8,
  },
};
