package internal

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"net/http"
	"net/url"
	"strconv"

	"github.com/jaredhoward-dev/threkir/apps/job_worker/internal/schema"
)

// MotionRun is the projection of `runs` moving time and splits are computed
// from: the source and distance pick the split axis (motionSplitAxisTotalM).
type MotionRun struct {
	ID        string          `json:"id"`
	UserID    string          `json:"user_id"`
	Source    string          `json:"source"`
	DistanceM *float64        `json:"distance_m"`
	TrackURL  *string         `json:"track_url"`
	Metadata  json.RawMessage `json:"metadata"`
}

const motionRunColumns = "id,user_id,source,distance_m,track_url,metadata"

func (c *SupabaseClient) ReadRunForMotion(ctx context.Context, runID string) (*MotionRun, error) {
	q := url.Values{}
	q.Set("id", "eq."+runID)
	rows, err := c.motionRuns(ctx, q)
	if err != nil {
		return nil, err
	}
	if len(rows) == 0 {
		return nil, ErrRunNotFound
	}
	return &rows[0], nil
}

// ListRunsWithTrack is up to limit runs after afterID ("" for the first
// page), in id order, that have a track.
func (c *SupabaseClient) ListRunsWithTrack(ctx context.Context, afterID string, limit int) ([]MotionRun, error) {
	q := url.Values{}
	if afterID != "" {
		q.Set("id", "gt."+afterID)
	}
	q.Set("track_url", "not.is.null")
	q.Set("order", "id.asc")
	q.Set("limit", strconv.Itoa(limit))
	return c.motionRuns(ctx, q)
}

func (c *SupabaseClient) motionRuns(ctx context.Context, q url.Values) ([]MotionRun, error) {
	q.Set("select", motionRunColumns)
	u := c.BaseURL + "/rest/v1/" + schema.TableRuns + "?" + q.Encode()
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, u, nil)
	if err != nil {
		return nil, err
	}
	body, err := c.do(ctx, req)
	if err != nil {
		return nil, err
	}
	var rows []MotionRun
	if err := json.Unmarshal(body, &rows); err != nil {
		return nil, fmt.Errorf("decode runs: %w", err)
	}
	return rows, nil
}

// StoredMotion is what run_motion's figures for a run were computed from.
type StoredMotion struct {
	Track         TrackSource
	AxisDistanceM *float64
}

// StoredMotionSource is the track and split axis distance run_motion's
// figures for the run were computed from, zero when it holds none. It selects
// every column because the worker ships before the migration that adds
// axis_distance_m (20280525100000), and naming a missing column is a 400.
func (c *SupabaseClient) StoredMotionSource(ctx context.Context, runID string) (StoredMotion, error) {
	q := url.Values{}
	q.Set("run_id", "eq."+runID)
	q.Set("select", "*")
	u := c.BaseURL + "/rest/v1/" + schema.TableRunMotion + "?" + q.Encode()
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, u, nil)
	if err != nil {
		return StoredMotion{}, err
	}
	body, err := c.do(ctx, req)
	if err != nil {
		return StoredMotion{}, err
	}
	var rows []struct {
		TrackURL      string   `json:"track_url"`
		TrackVersion  string   `json:"track_version"`
		AxisDistanceM *float64 `json:"axis_distance_m"`
	}
	if err := json.Unmarshal(body, &rows); err != nil {
		return StoredMotion{}, fmt.Errorf("decode run_motion: %w", err)
	}
	if len(rows) == 0 {
		return StoredMotion{}, nil
	}
	return StoredMotion{
		Track:         TrackSource{URL: rows[0].TrackURL, Version: rows[0].TrackVersion},
		AxisDistanceM: rows[0].AxisDistanceM,
	}, nil
}

// RecordRunMotion writes through `record_run_motion`, which stores only while
// trackVersion is still the stored object's and axisM (nil for an import) is
// still the run's split axis distance. movingS nil stores null. A database
// without p_axis_distance_m yet answers 404 and is called without it.
func (c *SupabaseClient) RecordRunMotion(ctx context.Context, runID, trackURL, trackVersion string, axisM *float64, movingS *int64, km, mi []MotionSplit) (bool, error) {
	var wrote bool
	params := map[string]any{
		"p_run_id": runID, "p_track_url": trackURL, "p_track_version": trackVersion, "p_axis_distance_m": axisM,
		"p_moving_time_s": movingS, "p_splits_km": km, "p_splits_mi": mi,
	}
	err := c.rpc(ctx, "record_run_motion", params, &wrote)
	var hErr *HTTPError
	if errors.As(err, &hErr) && hErr.StatusCode == http.StatusNotFound {
		delete(params, "p_axis_distance_m")
		err = c.rpc(ctx, "record_run_motion", params, &wrote)
	}
	if err != nil {
		return false, err
	}
	return wrote, nil
}

// EnqueueRunMotionBackfill queues the backfill page after afterID.
func (c *SupabaseClient) EnqueueRunMotionBackfill(ctx context.Context, afterID string) error {
	var queued bool
	return c.rpc(ctx, "enqueue_run_motion_backfill", map[string]any{"p_after": afterID}, &queued)
}
