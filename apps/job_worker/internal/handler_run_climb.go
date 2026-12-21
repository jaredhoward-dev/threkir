package internal

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"math"
	"net/http"

	"github.com/jaredhoward-dev/threkir/apps/job_worker/internal/schema"
)

// RunClimbPayload is kind='run_climb' (migration 20280303100000, decisions
// § 3107): one run whose track landed without a stored climb, or, with
// Backfill set, the next page of every such run after AfterRunID.
type RunClimbPayload struct {
	RunID      string `json:"run_id,omitempty"`
	UserID     string `json:"user_id,omitempty"`
	Backfill   bool   `json:"backfill,omitempty"`
	AfterRunID string `json:"after_run_id,omitempty"`
}

// runClimbBackfillPage bounds one backfill job: a page of track downloads has
// to fit the generic HandleTimeout, and the queue gets a turn between pages.
const runClimbBackfillPage = 50

// The two noise bands, kElevationGainMinDeltaM (core_models
// elevation_gain.dart) and kElevationGainGpsMinDeltaM (run_altitude.dart).
const (
	climbMinDeltaM    = 3
	climbGpsMinDeltaM = 10
)

func (w *Worker) handleRunClimb(ctx context.Context, job *Job) error {
	var p RunClimbPayload
	if err := json.Unmarshal(job.Payload, &p); err != nil {
		return fmt.Errorf("bad payload: %w", err)
	}
	if p.Backfill {
		return w.backfillRunClimb(ctx, p.AfterRunID)
	}
	if !reRunUUID.MatchString(p.RunID) {
		return fmt.Errorf("payload run_id %q is not a uuid", p.RunID)
	}
	run, err := w.Backend.ReadRunForClimb(ctx, p.RunID)
	if errors.Is(err, ErrRunNotFound) {
		w.Log.Info("run climb skipped", "run_id", p.RunID, "reason", "run no longer exists")
		return nil
	}
	if err != nil {
		return fmt.Errorf("read run: %w", err)
	}
	if p.UserID != "" && p.UserID != run.UserID {
		return fmt.Errorf("payload user_id does not own run %s", p.RunID)
	}
	_, err = w.storeRunClimb(ctx, run)
	return err
}

// backfillRunClimb fills one page and queues the next from the last id it
// read, so the walk ends even though a run whose track has no altitude keeps
// its null. A run that can never be read is logged and passed over; a
// transient failure fails the page, whose retry skips the runs already filled.
func (w *Worker) backfillRunClimb(ctx context.Context, afterID string) error {
	if afterID != "" && !reRunUUID.MatchString(afterID) {
		return fmt.Errorf("payload after_run_id %q is not a uuid", afterID)
	}
	runs, err := w.Backend.ListRunsMissingClimb(ctx, afterID, runClimbBackfillPage)
	if err != nil {
		return fmt.Errorf("list runs: %w", err)
	}
	stored := 0
	for i := range runs {
		wrote, err := w.storeRunClimb(ctx, &runs[i])
		if err != nil {
			if isTransient(err) || ctx.Err() != nil {
				return err
			}
			w.Log.Warn("run climb backfill passed over a run", "run_id", runs[i].ID, "err", err)
			continue
		}
		if wrote {
			stored++
		}
	}
	w.Log.Info("run climb backfill page done", "runs", len(runs), "stored", stored)
	if len(runs) < runClimbBackfillPage {
		return nil
	}
	if err := w.Backend.EnqueueRunClimbBackfill(ctx, runs[len(runs)-1].ID); err != nil {
		return fmt.Errorf("queue next page: %w", err)
	}
	return nil
}

func (w *Worker) storeRunClimb(ctx context.Context, run *ClimbRun) (bool, error) {
	skip := func(reason string) (bool, error) {
		w.Log.Info("run climb skipped", "run_id", run.ID, "reason", reason)
		return false, nil
	}
	if run.ElevationGainM != nil {
		return skip("already stored")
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
	// The path stays when a track is uploaded again, so the version read here
	// is what record_run_climb checks the figure against.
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
	track, err := w.Backend.DownloadRecordedTrack(ctx, *run.TrackURL)
	var hErr *HTTPError
	if errors.As(err, &hErr) && (hErr.StatusCode == http.StatusNotFound || hErr.StatusCode == http.StatusBadRequest) {
		// Storage answers a missing object with 400 or 404.
		return skip("track object missing")
	}
	if err != nil {
		return false, fmt.Errorf("download track: %w", err)
	}
	climb, ok := runClimbM(track.Points, run.Source)
	if !ok {
		return skip("track has no altitude")
	}
	wrote, err := w.Backend.RecordRunClimb(ctx, run.ID, *run.TrackURL, src.Version, climb)
	if err != nil {
		return false, fmt.Errorf("record climb: %w", err)
	}
	w.Log.Info("run climb done", "run_id", run.ID, "stored", wrote)
	return wrote, nil
}

// runClimbM is the climb the run page shows for a stored track, in whole
// metres, or false when no point on the line carries an altitude. A port of
// storableRunClimbMetres in packages/core_models/lib/src/run_altitude.dart
// (docs/architecture/parity_pairs.md): the barometer's series alone when any
// point has one, else GPS altitude, gated at 10 m on a phone recording and
// 3 m on anything else.
func runClimbM(pts []RecordedTrackPoint, source string) (float64, bool) {
	finite := func(v *float64) bool { return v != nil && !math.IsNaN(*v) && !math.IsInf(*v, 0) }
	barometric := false
	for _, p := range pts {
		if !p.OffTrack && finite(p.BaroElevationM) {
			barometric = true
			break
		}
	}
	band := float64(climbMinDeltaM)
	if !barometric && source == "app" {
		band = climbGpsMinDeltaM
	}
	gain, ref, seen := 0.0, 0.0, false
	for _, p := range pts {
		ele := p.ElevationM
		if barometric {
			ele = p.BaroElevationM
		}
		if p.OffTrack || !finite(ele) {
			continue
		}
		if !seen {
			ref, seen = *ele, true
			continue
		}
		if d := *ele - ref; d >= band {
			gain += d
			ref = *ele
		} else if d <= -band {
			ref = *ele
		}
	}
	if !seen || math.IsInf(gain, 0) || math.IsNaN(gain) {
		return 0, false
	}
	return math.Round(gain), true
}
