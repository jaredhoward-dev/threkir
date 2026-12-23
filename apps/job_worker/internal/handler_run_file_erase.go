package internal

import (
	"context"
	"fmt"
)

// Erases the files of a run that is gone for good (kind='run_file_erase',
// migration 20280501100000, decisions § 3224): its track, the files derived
// from it and its photos.
//
// Deleting a run into Recently deleted leaves its files, so a restore finds
// them. The SQL tier decides what may go (`run_file_erase_paths` lists only
// runs deleted for good or purged after 28 days, never one that is live or in
// the trash) and this handler erases through the Storage API, because a
// `storage.objects` row delete leaves the bytes on the backend (decisions
// § 1049). The payload is always `{}`; the worklist is read again after every
// batch, and once more at the end so the finished runs leave it.

const (
	// RunFileEraseBatchSize is the worklist page.
	RunFileEraseBatchSize = 100
	// RunFileEraseMaxBatches bounds one run; the nightly purge queues the rest.
	RunFileEraseMaxBatches = 20
)

// RunFileToErase is one row of `run_file_erase_paths`.
type RunFileToErase struct {
	Bucket string `json:"bucket"`
	Path   string `json:"path"`
}

func (w *Worker) handleRunFileErase(ctx context.Context, _ *Job) error {
	deleted := 0
	erased := make(map[RunFileToErase]struct{})
	for batches := 0; ; batches++ {
		batch, err := w.Backend.RunFilesToErase(ctx, RunFileEraseBatchSize)
		if err != nil {
			return fmt.Errorf("run_file_erase: worklist (%d already erased): %w", deleted, err)
		}
		if len(batch) == 0 || batches == RunFileEraseMaxBatches {
			w.Log.Info("run files erased", "batches", batches, "deleted", deleted, "more_remaining", len(batch) > 0)
			return nil
		}
		byBucket := make(map[string][]string)
		for _, f := range batch {
			// Still listed after a DELETE that was accepted: asking again would
			// loop, so fail and let the job retry.
			if _, seen := erased[f]; seen {
				return fmt.Errorf("run_file_erase: storage did not erase an object it accepted (%d already erased)", deleted)
			}
			byBucket[f.Bucket] = append(byBucket[f.Bucket], f.Path)
		}
		for bucket, paths := range byBucket {
			if err := w.Backend.DeleteStorageObjects(ctx, bucket, paths); err != nil {
				return fmt.Errorf("run_file_erase: delete %d object(s) (%d already erased): %w", len(paths), deleted, err)
			}
			deleted += len(paths)
		}
		for _, f := range batch {
			erased[f] = struct{}{}
		}
	}
}
