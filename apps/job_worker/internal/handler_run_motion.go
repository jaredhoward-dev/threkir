package internal

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"net/http"

	"github.com/jaredhoward-dev/threkir/apps/job_worker/internal/schema"
)

// RunMotionPayload is kind='run_motion' (migration 20280320100000, decisions
// § 3123): one run whose track landed or changed, or, with Backfill set, the
// next page of runs with a track after AfterRunID.
type RunMotionPayload struct {
	RunID      string `json:"run_id,omitempty"`
	UserID     string `json:"user_id,omitempty"`
	Backfill   bool   `json:"backfill,omitempty"`
	AfterRunID string `json:"after_run_id,omitempty"`
}

// runMotionBackfillPage bounds one backfill job, as runClimbBackfillPage.
const runMotionBackfillPage = 50

func (w *Worker) handleRunMotion(ctx context.Context, job *Job) error {
	var p RunMotionPayload
	if err := json.Unmarshal(job.Payload, &p); err != nil {
		return fmt.Errorf("bad payload: %w", err)
	}
	if p.Backfill {
		return w.backfillRunMotion(ctx, p.AfterRunID)
	}
	if !reRunUUID.MatchString(p.RunID) {
		return fmt.Errorf("payload run_id %q is not a uuid", p.RunID)
	}
	run, err := w.Backend.ReadRunForMotion(ctx, p.RunID)
	if errors.Is(err, ErrRunNotFound) {
		w.Log.Info("run motion skipped", "run_id", p.RunID, "reason", "run no longer exists")
		return nil
	}
	if err != nil {
		return fmt.Errorf("read run: %w", err)
	}
	if p.UserID != "" && p.UserID != run.UserID {
		return fmt.Errorf("payload user_id does not own run %s", p.RunID)
	}
	_, err = w.storeRunMotion(ctx, run)
	return err
}

// backfillRunMotion stores one page and queues the next from the last id it
// read. A run whose stored figures are current is passed over without a
// download, so a restarted walk costs one read per run already done.
func (w *Worker) backfillRunMotion(ctx context.Context, afterID string) error {
	if afterID != "" && !reRunUUID.MatchString(afterID) {
		return fmt.Errorf("payload after_run_id %q is not a uuid", afterID)
	}
	runs, err := w.Backend.ListRunsWithTrack(ctx, afterID, runMotionBackfillPage)
	if err != nil {
		return fmt.Errorf("list runs: %w", err)
	}
	stored := 0
	for i := range runs {
		wrote, err := w.storeRunMotion(ctx, &runs[i])
		if err != nil {
			if isTransient(err) || ctx.Err() != nil {
				return err
			}
			w.Log.Warn("run motion backfill passed over a run", "run_id", runs[i].ID, "err", err)
			continue
		}
		if wrote {
			stored++
		}
	}
	w.Log.Info("run motion backfill page done", "runs", len(runs), "stored", stored)
	if len(runs) < runMotionBackfillPage {
		return nil
	}
	if err := w.Backend.EnqueueRunMotionBackfill(ctx, runs[len(runs)-1].ID); err != nil {
		return fmt.Errorf("queue next page: %w", err)
	}
	return nil
}

func (w *Worker) storeRunMotion(ctx context.Context, run *MotionRun) (bool, error) {
	skip := func(reason string) (bool, error) {
		w.Log.Info("run motion skipped", "run_id", run.ID, "reason", reason)
		return false, nil
	}
	if run.TrackURL == nil || *run.TrackURL == "" {
		return skip("no track")
	}
	meta, err := decodeRunMetadata(run.Metadata)
	if err != nil {
		return false, fmt.Errorf("run %s metadata: %w", run.ID, err)
	}
	if metaIsTrue(meta, schema.MetaInProgress) {
		return skip("run is still in progress")
	}
	src, err := w.Backend.ReadRunTrackSource(ctx, run.ID)
	if err != nil {
		return false, fmt.Errorf("read track version: %w", err)
	}
	if src.URL != *run.TrackURL {
		return skip("track changed since the run was read")
	}
	if src.Version == "" {
		return skip("track object missing")
	}
	stored, err := w.Backend.StoredMotionSource(ctx, run.ID)
	if err != nil {
		return false, fmt.Errorf("read stored motion: %w", err)
	}
	axis := motionSplitAxisM(run.Source, run.DistanceM)
	if stored.Track == src && sameMetres(stored.AxisDistanceM, axis) {
		return skip("already stored for this track and distance")
	}
	track, err := w.Backend.DownloadRecordedTrack(ctx, *run.TrackURL)
	var hErr *HTTPError
	if errors.As(err, &hErr) && (hErr.StatusCode == http.StatusNotFound || hErr.StatusCode == http.StatusBadRequest) {
		return skip("track object missing")
	}
	if err != nil {
		return false, fmt.Errorf("download track: %w", err)
	}
	movingS, km, mi := runMotionOf(track.Points, run.Source, run.DistanceM)
	wrote, err := w.Backend.RecordRunMotion(ctx, run.ID, *run.TrackURL, src.Version, axis, movingS, km, mi)
	if err != nil {
		return false, fmt.Errorf("record motion: %w", err)
	}
	w.Log.Info("run motion done", "run_id", run.ID, "stored", wrote)
	return wrote, nil
}

// runMotionOf is what the run page shows for the track: moving time (nil when
// no hop can be timed) and the split table per km and per mile on the axis
// splitAxisTotalMetres picks.
func runMotionOf(pts []RecordedTrackPoint, source string, distanceM *float64) (*int64, []MotionSplit, []MotionSplit) {
	var movingS *int64
	if s, ok := MovingTimeS(pts); ok {
		movingS = &s
	}
	total := motionSplitAxisTotalM(source, distanceM)
	return movingS, RealSplits(pts, 1000, total), RealSplits(pts, metresPerMile, total)
}

func sameMetres(a, b *float64) bool {
	if a == nil || b == nil {
		return a == nil && b == nil
	}
	return *a == *b
}
