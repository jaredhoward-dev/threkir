package internal

import (
	"context"
	"fmt"

	"github.com/jaredhoward-dev/threkir/apps/job_worker/internal/schema"
)

// The club-logo orphan sweep (kind='club_logo_orphan_sweep', migration
// 20280213110000, decisions § 2979).
//
// A club's logo lives at `avatars/clubs/{club_id}/logo.{ext}`, and only that
// club's admins may remove it. Deleting the club drops the admin rows the
// Storage policy reads, so the client cannot remove the logo afterwards. The
// SQL tier decides WHAT is orphaned (`club_logo_orphan_paths` returns only
// `clubs/<uuid>/logo.{jpg,png,webp}` objects whose club row is gone, and nothing while the
// `club_logo_orphan_sweep` flag is off) and this handler erases through the
// Storage API, because a `storage.objects` row delete leaves the bytes on the
// backend (decisions § 1049). The payload is always `{}`; the worklist is
// re-read after every batch, as in the route-photo and dm-image sweeps.

const (
	// ClubLogoOrphanBatchSize is the worklist page and the DELETE body size.
	ClubLogoOrphanBatchSize = 100
	// ClubLogoOrphanMaxBatches bounds one run; a larger backlog is finished
	// by the next night's run.
	ClubLogoOrphanMaxBatches = 20
)

// ClubLogoOrphanSweepResult reports what one run did, as counts only.
type ClubLogoOrphanSweepResult struct {
	Batches   int
	Deleted   int
	Exhausted bool
}

func (w *Worker) handleClubLogoOrphanSweep(ctx context.Context, _ *Job) error {
	res, err := w.sweepClubLogoOrphans(ctx)
	w.Log.Info("club logo orphan sweep",
		"batches", res.Batches,
		"deleted", res.Deleted,
		"more_remaining", res.Exhausted)
	return err
}

func (w *Worker) sweepClubLogoOrphans(ctx context.Context) (ClubLogoOrphanSweepResult, error) {
	var res ClubLogoOrphanSweepResult
	erased := make(map[string]struct{})
	for res.Batches < ClubLogoOrphanMaxBatches {
		batch, err := w.Backend.ClubLogoOrphanPaths(ctx, ClubLogoOrphanBatchSize)
		if err != nil {
			return res, fmt.Errorf("club_logo_orphan_sweep: worklist (%d already erased): %w", res.Deleted, err)
		}
		if len(batch) == 0 {
			return res, nil
		}
		// A path already sent to DELETE that the worklist still reports was
		// not erased. Looping on it would spin to the batch bound and report
		// success, so fail and let the job retry.
		for _, path := range batch {
			if _, seen := erased[path]; seen {
				return res, fmt.Errorf("club_logo_orphan_sweep: storage did not erase an object it accepted (%d already erased)", res.Deleted)
			}
		}
		res.Batches++
		if err := w.Backend.DeleteStorageObjects(ctx, schema.BucketAvatars, batch); err != nil {
			return res, fmt.Errorf("club_logo_orphan_sweep: delete %d object(s) (%d already erased): %w", len(batch), res.Deleted, err)
		}
		for _, path := range batch {
			erased[path] = struct{}{}
		}
		res.Deleted += len(batch)
		if len(batch) < ClubLogoOrphanBatchSize {
			return res, nil
		}
	}
	res.Exhausted = true
	return res, nil
}
