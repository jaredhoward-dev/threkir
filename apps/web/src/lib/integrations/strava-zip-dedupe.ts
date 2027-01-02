/// How a stored run looks to the Strava archive import: whether it is already
/// that activity, and what it is still missing. In its own file so it runs
/// under `npx tsx --test` without the supabase chain.
///
/// The Strava id is read from BOTH `metadata.strava_id` and an
/// `external_id` of `strava:<id>`: rows from before the metadata key, and rows
/// that lost it in a partial restore, carry only the second. The run's
/// `source` is not asked: a Strava activity saved again by another path is
/// still that activity.
import { METADATA_KEYS } from '../core/schema';
import type { ExistingRun } from './strava-zip';

export interface StoredRunRow {
	id: string;
	source: string;
	started_at: string;
	distance_m: number | null;
	duration_s: number | null;
	external_id: string | null;
	track_url: string | null;
	hr_series_url?: string | null;
	run_gear?: readonly unknown[];
	metadata: unknown;
}

const EXTERNAL_PREFIX = 'strava:';

/// [storedMaps] are the runs whose map file is there, null when not known.
export function toExistingRun(row: StoredRunRow, storedMaps: ReadonlySet<string> | null = null): ExistingRun {
	const metadata = (row.metadata ?? {}) as Record<string, unknown>;
	const tagged = metadata[METADATA_KEYS.strava_id];
	const external = row.external_id?.startsWith(EXTERNAL_PREFIX)
		? row.external_id.slice(EXTERNAL_PREFIX.length)
		: '';
	const pending = metadata[METADATA_KEYS.import_pending_photos];
	return {
		id: row.id,
		source: row.source,
		started_at: row.started_at,
		distance_m: row.distance_m,
		duration_s: row.duration_s,
		stravaId: tagged ? String(tagged) : external || null,
		hasTrack: row.track_url !== null,
		linked:
			metadata[METADATA_KEYS.import_provenance] != null || metadata[METADATA_KEYS.strava_track] === 'stored',
		mapMayBeLost: row.track_url !== null && storedMaps !== null && !storedMaps.has(row.id),
		hasAverageHeartRate: metadata[METADATA_KEYS.avg_bpm] != null,
		hasHeartRateSeries: row.hr_series_url != null,
		hasGear: (row.run_gear?.length ?? 0) > 0,
		pendingPhotos: Array.isArray(pending) ? pending.filter((p): p is string => typeof p === 'string') : [],
	};
}
