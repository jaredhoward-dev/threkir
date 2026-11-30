/// Shaping for the operator's signal-quality tuning page
/// (/admin/signal-quality, issue #1455, decisions § 2650, § 2653).
///
/// The thresholds are segment-match's, one row per detector version
/// (`segment-match/signal_quality_thresholds.ts`). SQL deliberately holds no
/// copy; this one is pinned to that file, version by version, by
/// `signal_quality.test.ts`, so a tuned version that is not copied here fails
/// the unit job. A version the page does not know (a detector deployed ahead
/// of the web) has no thresholds here, and the page says so rather than
/// comparing its percentiles against another version's cuts.

export type SignalMetric =
	| 'accuracy_p90_m'
	| 'gnss_used_median'
	| 'gnss_cn0_median_dbhz'
	| 'cadence_spm'
	| 'cadence_speed_mps'
	| 'timing_mode_share'
	| 'timing_hop_speed_cv'
	| 'line_straight_share';

export type SignalFlag =
	| 'poor_accuracy'
	| 'weak_gnss'
	| 'walking_cadence_at_speed'
	| 'fabricated_shape'
	| 'over_smooth_line';

export const SIGNAL_FLAGS: readonly SignalFlag[] = [
	'poor_accuracy',
	'weak_gnss',
	'walking_cadence_at_speed',
	'fabricated_shape',
	'over_smooth_line',
];

/** How a value meets its threshold: `gt` over it, `gte` at or over, `lt` under it. */
export type ThresholdSide = 'gt' | 'gte' | 'lt';

export type MetricUnit = 'm' | 'count' | 'dbhz' | 'spm' | 'mps' | 'share' | 'ratio';

export const METRIC_UNITS: Record<SignalMetric, MetricUnit> = {
	accuracy_p90_m: 'm',
	gnss_used_median: 'count',
	gnss_cn0_median_dbhz: 'dbhz',
	cadence_spm: 'spm',
	cadence_speed_mps: 'mps',
	timing_mode_share: 'share',
	timing_hop_speed_cv: 'ratio',
	line_straight_share: 'share',
};

export interface MetricThreshold {
	/** The field's name in segment-match's `SignalThresholds`. */
	constant: string;
	value: number;
	side: ThresholdSide;
}

export type VersionThresholds = Record<SignalMetric, MetricThreshold>;

/** Each detector version's thresholds, keyed by `SIGNAL_QUALITY_VERSION`. */
export const THRESHOLDS_BY_VERSION: Readonly<Record<number, VersionThresholds>> = {
	1: {
		accuracy_p90_m: { constant: 'ACCURACY_P90_SUSPECT_M', value: 25, side: 'gt' },
		gnss_used_median: { constant: 'GNSS_USED_MEDIAN_SUSPECT', value: 4, side: 'lt' },
		gnss_cn0_median_dbhz: { constant: 'GNSS_CN0_MEDIAN_SUSPECT_DBHZ', value: 25, side: 'lt' },
		cadence_spm: { constant: 'CADENCE_WALKING_MAX_SPM', value: 140, side: 'lt' },
		cadence_speed_mps: { constant: 'CADENCE_CHECK_MIN_SPEED_MPS', value: 4.0, side: 'gte' },
		timing_mode_share: { constant: 'TIMESTAMP_MODE_SHARE_SUSPECT', value: 0.98, side: 'gte' },
		timing_hop_speed_cv: { constant: 'HOP_SPEED_CV_SUSPECT', value: 0.03, side: 'lt' },
		line_straight_share: { constant: 'STRAIGHT_SHARE_SUSPECT', value: 0.8, side: 'gte' },
	},
};

/** A version's thresholds, or null for a version this page does not know. */
export function thresholdsFor(version: number | null): VersionThresholds | null {
	if (version === null || !Object.hasOwn(THRESHOLDS_BY_VERSION, version)) return null;
	return THRESHOLDS_BY_VERSION[version];
}

export function isSignalMetric(metric: string): metric is SignalMetric {
	return Object.hasOwn(METRIC_UNITS, metric);
}

export function isSignalFlag(flag: string): flag is SignalFlag {
	return (SIGNAL_FLAGS as readonly string[]).includes(flag);
}

/** Whether a measured value lies on the flagging side of its threshold;
 *  never, when the version's thresholds are unknown. */
export function beyondThreshold(
	thresholds: VersionThresholds | null,
	metric: SignalMetric,
	value: number | null,
): boolean {
	if (!thresholds || value === null || !Number.isFinite(value)) return false;
	const t = thresholds[metric];
	if (t.side === 'gt') return value > t.value;
	if (t.side === 'gte') return value >= t.value;
	return value < t.value;
}

/** A measured value in its unit, in the reader's locale; null stays null. */
export function formatMetricValue(metric: SignalMetric, value: number | null, locale: string): string | null {
	if (value === null || !Number.isFinite(value)) return null;
	const unit = METRIC_UNITS[metric];
	if (unit === 'share') {
		return new Intl.NumberFormat(locale, { style: 'percent', maximumFractionDigits: 1 }).format(value);
	}
	const digits = unit === 'ratio' ? 3 : unit === 'count' || unit === 'spm' ? 0 : 1;
	const n = new Intl.NumberFormat(locale, { maximumFractionDigits: digits }).format(value);
	switch (unit) {
		case 'm':
			return `${n} m`;
		case 'dbhz':
			return `${n} dB-Hz`;
		case 'spm':
			return `${n} spm`;
		case 'mps':
			return `${n} m/s`;
		default:
			return n;
	}
}

/** The threshold as the operator reads it: "> 25 m", "< 4", ">= 98 %"; null
 *  when the version's thresholds are unknown. */
export function formatThreshold(
	thresholds: VersionThresholds | null,
	metric: SignalMetric,
	locale: string,
): string | null {
	if (!thresholds) return null;
	const t = thresholds[metric];
	const sign = t.side === 'gt' ? '>' : t.side === 'gte' ? '≥' : '<';
	return `${sign} ${formatMetricValue(metric, t.value, locale)}`;
}

/**
 * The flagged share of the measured runs, or null with nothing measured. The
 * summary counts `flagged` only over the runs that had the row's value
 * (migration 20280112110100), so this is a share of that row and never
 * passes 1.
 */
export function flaggedShare(flagged: number, measured: number): number | null {
	return measured > 0 ? flagged / measured : null;
}

type FindingsObject = { [k: string]: unknown };

function numberAt(findings: unknown, section: string, key: string): number | null {
	if (!findings || typeof findings !== 'object' || Array.isArray(findings)) return null;
	const s = (findings as FindingsObject)[section];
	if (!s || typeof s !== 'object' || Array.isArray(s)) return null;
	const v = (s as FindingsObject)[key];
	return typeof v === 'number' && Number.isFinite(v) ? v : null;
}

/** Each metric's value in one run's stored findings, as the summary reads it:
 *  the cadence pair only for a run the detector checked. */
export function metricValues(findings: unknown): Record<SignalMetric, number | null> {
	const cadence =
		findings && typeof findings === 'object' && !Array.isArray(findings)
			? (findings as FindingsObject).cadence
			: undefined;
	const checked =
		!!cadence && typeof cadence === 'object' && !Array.isArray(cadence) && (cadence as FindingsObject).checked === true;
	return {
		accuracy_p90_m: numberAt(findings, 'accuracy', 'p90_m'),
		gnss_used_median: numberAt(findings, 'gnss', 'used_median'),
		gnss_cn0_median_dbhz: numberAt(findings, 'gnss', 'cn0_median_dbhz'),
		cadence_spm: checked ? numberAt(findings, 'cadence', 'spm') : null,
		cadence_speed_mps: checked ? numberAt(findings, 'cadence', 'speed_mps') : null,
		timing_mode_share: numberAt(findings, 'timing', 'mode_share'),
		timing_hop_speed_cv: numberAt(findings, 'timing', 'hop_speed_cv'),
		line_straight_share: numberAt(findings, 'line', 'straight_share'),
	};
}
