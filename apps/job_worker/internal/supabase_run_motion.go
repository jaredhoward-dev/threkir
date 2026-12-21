package internal

import (
	"context"
	"encoding/json"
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

// StoredMotionSource is the track path and version run_motion's figures for
// the run were computed from, zero when it holds none.
func (c *SupabaseClient) StoredMotionSource(ctx context.Context, runID string) (TrackSource, error) {
	q := url.Values{}
	q.Set("run_id", "eq."+runID)
	q.Set("select", "track_url,track_version")
	u := c.BaseURL + "/rest/v1/" + schema.TableRunMotion + "?" + q.Encode()
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, u, nil)
	if err != nil {
		return TrackSource{}, err
	}
	body, err := c.do(ctx, req)
	if err != nil {
		return TrackSource{}, err
	}
	var rows []struct {
		TrackURL     string `json:"track_url"`
		TrackVersion string `json:"track_version"`
	}
	if err := json.Unmarshal(body, &rows); err != nil {
		return TrackSource{}, fmt.Errorf("decode run_motion: %w", err)
	}
	if len(rows) == 0 {
		return TrackSource{}, nil
	}
	return TrackSource{URL: rows[0].TrackURL, Version: rows[0].TrackVersion}, nil
}

// RecordRunMotion writes through `record_run_motion`, which stores only while
// trackVersion is still the stored object's. movingS nil stores null.
func (c *SupabaseClient) RecordRunMotion(ctx context.Context, runID, trackURL, trackVersion string, movingS *int64, km, mi []MotionSplit) (bool, error) {
	var wrote bool
	params := map[string]any{
		"p_run_id": runID, "p_track_url": trackURL, "p_track_version": trackVersion,
		"p_moving_time_s": movingS, "p_splits_km": km, "p_splits_mi": mi,
	}
	if err := c.rpc(ctx, "record_run_motion", params, &wrote); err != nil {
		return false, err
	}
	return wrote, nil
}

// EnqueueRunMotionBackfill queues the backfill page after afterID.
func (c *SupabaseClient) EnqueueRunMotionBackfill(ctx context.Context, afterID string) error {
	var queued bool
	return c.rpc(ctx, "enqueue_run_motion_backfill", map[string]any{"p_after": afterID}, &queued)
}
