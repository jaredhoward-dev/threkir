package internal

import (
	"bytes"
	"compress/gzip"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"net/http"

	"github.com/jaredhoward-dev/threkir/apps/job_worker/internal/schema"
)

// HealthHrErasePayload is what private.erase_health_records enqueues for
// kind='health_hr_erase' (migration 20271227100008, decisions § 2514): one
// runner whose health-data consent was withdrawn, or whose held backlog the
// purge erased.
type HealthHrErasePayload struct {
	UserID string `json:"user_id"`
}

// HealthEraseRun is the slice of a run the erase reads: where its track and
// sidecar live, and whether the row holds heart rate right now.
type HealthEraseRun struct {
	ID          string  `json:"id"`
	TrackURL    *string `json:"track_url"`
	HRSeriesURL *string `json:"hr_series_url"`
	// HasHR is true when the row carries a heart-rate key or a sidecar path.
	// The database keeps those only under consent, so a run that has one was
	// stored after the runner consented again and is left alone.
	HasHR bool `json:"-"`
}

const healthErasePage = 200

// handleHealthHrErase erases the Storage copies of a runner's heart rate,
// which SQL cannot reach: every {user_id}/{run_id}.hr.json.gz sidecar, and
// the per-point bpm inside each {user_id}/{run_id}.json.gz track. The rows
// were erased in the withdrawal's own transaction. A run that holds heart
// rate again (consent given again since) is skipped, so the blob keeps
// agreeing with its row. Idempotent: a retry finds nothing left to strip.
func (w *Worker) handleHealthHrErase(ctx context.Context, job *Job) error {
	var p HealthHrErasePayload
	if err := json.Unmarshal(job.Payload, &p); err != nil {
		return fmt.Errorf("bad payload: %w", err)
	}
	if !reRunUUID.MatchString(p.UserID) {
		return fmt.Errorf("payload user_id %q is not a uuid", p.UserID)
	}

	scrubbed, sidecars := 0, 0
	eraseTrashed := func() error {
		runs, err := w.Backend.ListTrashedRunsForHealthErase(ctx, p.UserID)
		if err != nil {
			return fmt.Errorf("list trashed runs: %w", err)
		}
		for len(runs) > 0 {
			page := runs[:min(len(runs), healthErasePage)]
			runs = runs[len(page):]
			if err := w.eraseRunHeartRate(ctx, p.UserID, page, &scrubbed, &sidecars); err != nil {
				return err
			}
		}
		return nil
	}

	// The trash is read before the live runs and again after, so a run
	// restored or deleted while this works is in one of the reads.
	if err := eraseTrashed(); err != nil {
		return err
	}
	after := ""
	for {
		runs, err := w.Backend.ListRunsForHealthErase(ctx, p.UserID, after, healthErasePage)
		if err != nil {
			return fmt.Errorf("list runs: %w", err)
		}
		if len(runs) == 0 {
			break
		}
		if err := w.eraseRunHeartRate(ctx, p.UserID, runs, &scrubbed, &sidecars); err != nil {
			return err
		}
		after = runs[len(runs)-1].ID
		if len(runs) < healthErasePage {
			break
		}
	}
	if err := eraseTrashed(); err != nil {
		return err
	}
	w.Log.Info("health heart rate erased from storage",
		"user_id", p.UserID, "tracks_rewritten", scrubbed, "sidecar_paths_cleared", sidecars)
	return nil
}

func (w *Worker) eraseRunHeartRate(ctx context.Context, userID string, runs []HealthEraseRun, scrubbed, sidecars *int) error {
	var paths []string
	for _, r := range runs {
		if r.HasHR {
			continue
		}
		paths = append(paths, userID+"/"+r.ID+".hr.json.gz")
		if r.TrackURL == nil || *r.TrackURL == "" {
			continue
		}
		changed, err := w.scrubTrackHeartRate(ctx, r.ID, *r.TrackURL)
		if err != nil {
			return fmt.Errorf("run %s track: %w", r.ID, err)
		}
		if changed {
			*scrubbed++
		}
	}
	if len(paths) == 0 {
		return nil
	}
	if err := w.Backend.DeleteStorageObjects(ctx, schema.BucketRuns, paths); err != nil {
		return fmt.Errorf("delete sidecars: %w", err)
	}
	*sidecars += len(paths)
	return nil
}

// scrubTrackHeartRate rewrites one stored track without its per-point bpm.
// It reports false when the track carries none, is missing, or is not a
// JSON array (nothing this job may safely rewrite).
//
// Dropping `bpm` leaves every altitude sample as it was, so before the upload
// it declares that for the version it read first (decisions § 3107): the
// run's climb stands rather than being cleared and computed again. The
// version is read before the download, so a client upload in between makes
// the declaration name bytes that are gone, and the climb is recomputed. A
// failed declaration costs only that recompute.
func (w *Worker) scrubTrackHeartRate(ctx context.Context, runID, path string) (bool, error) {
	fromVersion := ""
	if src, err := w.Backend.ReadRunTrackSource(ctx, runID); err != nil {
		w.Log.Warn("health erase could not read the track version; the climb will be recomputed", "run_id", runID, "err", err)
	} else if src.URL == path {
		fromVersion = src.Version
	}
	body, err := w.Backend.DownloadRunsObject(ctx, path)
	var hErr *HTTPError
	if errors.As(err, &hErr) && (hErr.StatusCode == http.StatusNotFound || hErr.StatusCode == http.StatusBadRequest) {
		return false, nil
	}
	if err != nil {
		return false, err
	}
	out, changed, err := stripTrackBpm(body)
	if err != nil {
		w.Log.Warn("health erase left a track it could not parse", "path", path, "err", err)
		return false, nil
	}
	if !changed {
		return false, nil
	}
	if fromVersion != "" {
		if err := w.Backend.MarkRunTrackSameSamples(ctx, runID, fromVersion); err != nil {
			w.Log.Warn("health erase could not keep the climb; it will be recomputed", "run_id", runID, "err", err)
		}
	}
	if err := w.Backend.UploadRunsObject(ctx, path, out, "application/gzip"); err != nil {
		return false, err
	}
	return true, nil
}

// stripTrackBpm removes the `bpm` key from every point of a stored track
// (gzipped or plain JSON) and returns the gzipped result. Every other key is
// kept as it was.
func stripTrackBpm(body []byte) ([]byte, bool, error) {
	raw, err := gunzipIfGzipped(body)
	if err != nil {
		return nil, false, err
	}
	var pts []map[string]json.RawMessage
	if err := json.Unmarshal(raw, &pts); err != nil {
		return nil, false, err
	}
	changed := false
	for _, pt := range pts {
		if _, ok := pt["bpm"]; ok {
			delete(pt, "bpm")
			changed = true
		}
	}
	if !changed {
		return nil, false, nil
	}
	enc, err := json.Marshal(pts)
	if err != nil {
		return nil, false, err
	}
	var buf bytes.Buffer
	zw := gzip.NewWriter(&buf)
	if _, err := zw.Write(enc); err != nil {
		return nil, false, err
	}
	if err := zw.Close(); err != nil {
		return nil, false, err
	}
	return buf.Bytes(), true, nil
}
