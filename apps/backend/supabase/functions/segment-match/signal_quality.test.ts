/// The signal-quality detectors (issue #1455, decisions § 2640) on synthetic
/// tracks: what each finding measures and which flag its untuned threshold
/// trips, and which flags a version's review set sends to review (§ 2694).
///
/// Run with `cd apps/backend && deno test supabase/functions/segment-match/signal_quality.test.ts`.

import { assertEquals } from 'https://deno.land/std@0.224.0/assert/mod.ts';
import {
  accuracyFindings,
  assessSignalQuality,
  cadenceFindings,
  CURRENT_THRESHOLDS,
  gnssFindings,
  lineFindings,
  percentile,
  reviewFlags,
  signalFlags,
  SIGNAL_QUALITY_REVIEW_FLAGS,
  SIGNAL_QUALITY_THRESHOLDS,
  type Point,
  SIGNAL_QUALITY_VERSION,
  timingFindings,
} from './signal_quality.ts';

const T0 = Date.parse('2026-09-01T09:00:00Z');

/// A deterministic pseudo-random sequence in [-1, 1), so the "real" track is
/// noisy without being flaky.
function noise(seed: number): () => number {
  let s = seed >>> 0;
  return () => {
    s = (s * 1664525 + 1013904223) >>> 0;
    return (s / 2 ** 32) * 2 - 1;
  };
}

/// What a route tool exports: fixes exactly every `dtMs` along a ruler-straight
/// line, `stepDeg` of latitude apart, so the pace is even to the metre.
function fabricated(n: number, dtMs = 1000, stepDeg = 0.00003): { lat: number; lng: number; ts: string }[] {
  return Array.from({ length: n }, (_, i) => ({
    lat: 37.5 + i * stepDeg,
    lng: -77.5,
    ts: new Date(T0 + i * dtMs).toISOString(),
  }));
}

/// What a receiver records: whole-second fixes, a few metres of position
/// noise, a varying pace and an accuracy on every fix.
function recorded(n: number, acc = 5): Point[] {
  const r = noise(7);
  let lat = 37.5;
  return Array.from({ length: n }, (_, i) => {
    lat += 0.00003 * (1 + 0.3 * r());
    return {
      lat: lat + 0.00002 * r(),
      lng: -77.5 + 0.00002 * r(),
      ts: new Date(T0 + i * 1000).toISOString(),
      accuracyMetres: acc + 2 * r(),
    };
  });
}

Deno.test('percentile is nearest-rank', () => {
  assertEquals(percentile([5, 1, 3, 2, 4], 0.5), 3);
  assertEquals(percentile([1, 2, 3, 4, 5, 6, 7, 8, 9, 10], 0.9), 9);
  assertEquals(percentile([7], 0.9), 7);
});

Deno.test('accuracy reads accuracyMetres where a fix has one', () => {
  const pts = [
    { lat: 0, lng: 0, accuracyMetres: 4 },
    { lat: 0, lng: 0, accuracyMetres: 6 },
    { lat: 0, lng: 0 },
    { lat: 0, lng: 0, accuracyMetres: 'bad' },
    { lat: 0, lng: 0, accuracyMetres: 40 },
  ];
  assertEquals(accuracyFindings(pts), { fixes: 5, with_accuracy: 3, median_m: 6, p90_m: 40 });
  assertEquals(accuracyFindings([{ lat: 0, lng: 0 }]), { fixes: 1, with_accuracy: 0, median_m: null, p90_m: null });
});

Deno.test('poor accuracy past the threshold flags poor_accuracy', () => {
  assertEquals(assessSignalQuality(recorded(120, 5), {}, 'run').flags, []);
  const bad = recorded(120, CURRENT_THRESHOLDS.ACCURACY_P90_SUSPECT_M + 10);
  assertEquals(assessSignalQuality(bad, {}, 'run').flags, ['poor_accuracy']);
});

Deno.test('the gnss summary is read off metadata.gnss_signal and a weak one flags weak_gnss', () => {
  assertEquals(gnssFindings({}), { present: false, used_median: null, cn0_median_dbhz: null, cn0_p10_dbhz: null });
  assertEquals(gnssFindings(null).present, false);
  const strong = { gnss_signal: { samples: 600, used_median: 12, cn0_median_dbhz: 38.2, cn0_p10_dbhz: 31.5 } };
  assertEquals(gnssFindings(strong), { present: true, used_median: 12, cn0_median_dbhz: 38.2, cn0_p10_dbhz: 31.5 });
  assertEquals(assessSignalQuality(recorded(120), strong, 'run').flags, []);
  const fewSats = { gnss_signal: { samples: 600, used_median: 3 } };
  assertEquals(assessSignalQuality(recorded(120), fewSats, 'run').flags, ['weak_gnss']);
  const faint = { gnss_signal: { samples: 600, used_median: 8, cn0_median_dbhz: 20 } };
  assertEquals(assessSignalQuality(recorded(120), faint, 'run').flags, ['weak_gnss']);
});

Deno.test('a fast run at a walking cadence flags walking_cadence_at_speed', () => {
  // 0.00005 deg of latitude a second is about 5.56 m/s (3:00/km).
  const fast = fabricated(30, 1000, 0.00005);
  // 29 s elapsed: 58 steps is 120 spm, a walk; 87 steps is 180 spm, a run.
  const walking = cadenceFindings(fast, { steps: 58 }, 'run');
  assertEquals(walking, { spm: 120, source: 'steps', speed_mps: 5.56, checked: true });
  assertEquals(assessSignalQuality(fast, { steps: 58 }, 'run').flags, ['walking_cadence_at_speed']);
  assertEquals(assessSignalQuality(fast, { steps: 87 }, 'run').flags, []);
  // A stored FIT cadence wins over steps; a stringified steps count is read.
  assertEquals(cadenceFindings(fast, { cadence_spm: 176, steps: 58 }, 'run').source, 'cadence_spm');
  assertEquals(cadenceFindings(fast, { steps: '58' }, 'run').spm, 120);
  // A ride is never checked, and a slow run at a walking cadence is a walk.
  assertEquals(assessSignalQuality(fast, { steps: 58 }, 'cycle').flags, []);
  assertEquals(assessSignalQuality(fabricated(30, 1000, 0.00001), { steps: 58 }, 'run').flags, []);
  // No steps and no cadence: nothing to compare.
  assertEquals(cadenceFindings(fast, {}, 'run').checked, false);
});

Deno.test('invented timestamps at an even pace flag fabricated_shape; a recorded track does not', () => {
  const fake = timingFindings(fabricated(120));
  assertEquals(fake.intervals, 119);
  assertEquals(fake.mode_ms, 1000);
  assertEquals(fake.mode_share, 1);
  assertEquals(fake.hop_speed_cv !== null && fake.hop_speed_cv < 0.001, true);
  assertEquals(assessSignalQuality(fabricated(120), {}, 'run').flags.includes('fabricated_shape'), true);

  // Whole-second fixes alone are normal for a receiver; the uneven pace clears it.
  const real = timingFindings(recorded(120));
  assertEquals(real.mode_share, 1);
  assertEquals(real.hop_speed_cv !== null && real.hop_speed_cv > 0.1, true);
  assertEquals(assessSignalQuality(recorded(120), {}, 'run').flags, []);

  // Too short a track says nothing.
  assertEquals(assessSignalQuality(fabricated(30), {}, 'run').flags, []);
});

Deno.test('a ruler-straight line flags over_smooth_line; a noisy one does not', () => {
  assertEquals(lineFindings(fabricated(120)), { turns: 118, straight_share: 1 });
  const flags = assessSignalQuality(fabricated(120), {}, 'run').flags;
  assertEquals(flags, ['fabricated_shape', 'over_smooth_line']);
  const real = lineFindings(recorded(120));
  assertEquals(real.straight_share !== null && real.straight_share < 0.5, true);
});

Deno.test('off-track fixes and timestamp-less fixes are left out of the line checks', () => {
  const pts: Point[] = fabricated(5);
  pts.splice(2, 0, { lat: 40, lng: -70, ts: new Date(T0 + 1500).toISOString(), offTrack: true });
  pts.push({ lat: 41, lng: -71 });
  assertEquals(timingFindings(pts).intervals, 4);
  assertEquals(lineFindings(pts.slice(0, 6)).straight_share, 1);
});

Deno.test('assessSignalQuality stamps the detector version', () => {
  const q = assessSignalQuality([], {}, null);
  assertEquals(q.version, SIGNAL_QUALITY_VERSION);
  assertEquals(q.flags, []);
  assertEquals(q.findings.timing, { intervals: 0, mode_ms: null, mode_share: null, hop_speed_cv: null });
  assertEquals(q.findings.line, { turns: 0, straight_share: null });
});

Deno.test('every version up to the current one has its own thresholds row', () => {
  // The admin page reads a version's percentiles against that version's row
  // (decisions § 2653), so a bump without a row would leave it with none.
  const versions = Object.keys(SIGNAL_QUALITY_THRESHOLDS).map(Number).sort((a, b) => a - b);
  assertEquals(versions, Array.from({ length: SIGNAL_QUALITY_VERSION }, (_, i) => i + 1));
  assertEquals(CURRENT_THRESHOLDS, SIGNAL_QUALITY_THRESHOLDS[SIGNAL_QUALITY_VERSION]);
});

Deno.test('version 1 is frozen: its shipped thresholds never change', () => {
  // Rows computed under version 1 are read against this row. Tuning adds a
  // new version; it never edits a shipped one.
  assertEquals(SIGNAL_QUALITY_THRESHOLDS[1], {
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
  });
});

Deno.test('signalFlags reads the thresholds it is given, so a replay can use any version', () => {
  const findings = assessSignalQuality(recorded(120, 30), {}, 'run').findings;
  assertEquals(signalFlags(findings).includes('poor_accuracy'), true);
  const looser = { ...CURRENT_THRESHOLDS, ACCURACY_P90_SUSPECT_M: 40 };
  assertEquals(signalFlags(findings, looser).includes('poor_accuracy'), false);
});

Deno.test('every version has a review set, and version 1, untuned, sends nothing to review', () => {
  // Enforcement follows tuning (decisions § 2694): a flag joins a review set
  // only in a new, tuned version, so the shipped version 1 stays empty.
  const versions = Object.keys(SIGNAL_QUALITY_REVIEW_FLAGS).map(Number).sort((a, b) => a - b);
  assertEquals(versions, Object.keys(SIGNAL_QUALITY_THRESHOLDS).map(Number).sort((a, b) => a - b));
  assertEquals(SIGNAL_QUALITY_REVIEW_FLAGS[1], []);
  assertEquals(reviewFlags({ version: 1, flags: ['fabricated_shape', 'weak_gnss'] }), []);
});

Deno.test('reviewFlags keeps only the flags its version names, and none for an unknown version', () => {
  const table = { 2: ['fabricated_shape', 'over_smooth_line'] as const };
  assertEquals(reviewFlags({ version: 2, flags: ['weak_gnss', 'fabricated_shape'] }, table), ['fabricated_shape']);
  assertEquals(reviewFlags({ version: 2, flags: ['weak_gnss'] }, table), []);
  assertEquals(reviewFlags({ version: 3, flags: ['fabricated_shape'] }, table), []);
});
