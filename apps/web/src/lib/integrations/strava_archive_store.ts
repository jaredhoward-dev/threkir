/// The account side of the Strava archive import (`strava-zip.ts`).

import {
	addRunPhoto,
	attachRunTrack,
	fetchMyGear,
	fetchStoredMapIds,
	fillRunHeartRate,
	saveRun,
	setImportPendingPhotos,
	setRunGear,
	setRunShoeWhereNone,
} from '../core/data';
import { AppError } from '../core/app_error';
import { walkKeyset } from '../core/keyset_page';
import { TABLES } from '../core/schema';
import { supabase } from '../core/supabase';
import { isDuplicateKeyError } from '../core/supabase_error';
import { auth } from '../stores/auth.svelte';
import { RUN_DEDUPE_ORDER } from './garmin_dedupe';
import type { DeletedRun } from '../settings/recently_deleted';
import { trashedRuns } from '../settings/recently_deleted_api';
import { knownRun } from './exported_run_id';
import { ImportRefusedError } from './import_refusal';
import { toExistingRun } from './strava-zip-dedupe';
import type { StravaArchiveStore } from './strava-zip';
import { NEAR_RUN_RULE } from './strava_other_upload';
import { stravaPhotoId } from './strava_photo_id';

/// The signed-in account, held for the whole import: a sign-out part-way must
/// not carry one runner's archive into the next one's account.
export function stravaArchiveStore(): StravaArchiveStore {
	const uid = auth.user?.id;
	const owned = new Set<string>();
	let deleted: ReadonlyMap<string, DeletedRun> = new Map();
	return {
		signedIn: () => uid !== undefined && auth.user?.id === uid,
		existingRuns: async () => {
			const walk = await walkKeyset(RUN_DEDUPE_ORDER, (after, limit) => {
				let q = supabase
					.from(TABLES.runs)
					.select('id, source, started_at, distance_m, duration_s, external_id, track_url, hr_series_url, metadata, run_gear(gear_id)')
					.eq('user_id', uid!);
				if (after) q = q.or(after);
				for (const k of RUN_DEDUPE_ORDER) {
					q = q.order(k.column, { ascending: k.ascending, nullsFirst: k.nullsFirst });
				}
				return q.limit(limit);
			});
			if (!walk.complete) {
				console.warn('strava import: the existing runs were not read to the end', walk.error);
				throw new ImportRefusedError('existing_runs_unread');
			}
			try {
				deleted = await trashedRuns();
			} catch (err) {
				console.warn('strava import: Recently deleted could not be read', err);
				throw new ImportRefusedError('existing_runs_unread');
			}
			for (const r of walk.rows) owned.add(r.id);
			const maps = walk.rows.some((r) => r.track_url !== null) ? await fetchStoredMapIds() : null;
			return walk.rows.map((r) => toExistingRun(r, maps));
		},
		knownRun: (file) => knownRun(uid!, file, owned, deleted),
		shoes: fetchMyGear,
		saveRun: (run) => saveRun({ ...run, near: NEAR_RUN_RULE }),
		attachTrack: attachRunTrack,
		giveHeartRate: fillRunHeartRate,
		giveShoe: setRunShoeWhereNone,
		addPhoto: async (runId, archivePath, file) => {
			try {
				await addRunPhoto({ run_id: runId, file, photo_id: await stravaPhotoId(runId, archivePath) });
				return 'added';
			} catch (err) {
				if (isDuplicateKeyError(err)) return 'already_there';
				if (err instanceof AppError && (err.key === 'errorCopy.imageType' || err.key === 'errorCopy.imageTooLarge')) {
					return 'unusable';
				}
				throw err;
			}
		},
		setPendingPhotos: setImportPendingPhotos,
		setShoe: (runId, shoeId) => setRunGear(runId, [shoeId]),
	};
}
